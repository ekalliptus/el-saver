use std::io::SeekFrom;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::body::Body;
use axum::extract::{ConnectInfo, Extension, Path as AxumPath, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::io::{AsyncReadExt, AsyncSeekExt};
use tokio::sync::{OwnedSemaphorePermit, RwLock, Semaphore};
use tokio_util::io::ReaderStream;
use uuid::Uuid;

use crate::cache::InfoCache;
use crate::bilibili::{
    is_bilibili_short_url, normalize_bilibili_url, resolve_bilibili_url, BilibiliResolver,
};
use crate::config::{
    DOWNLOAD_RATE_LIMIT, INFO_RATE_LIMIT, JOBS_POLL_RATE_LIMIT, YTDLP_DOWNLOAD_TIMEOUT_SECS,
    YTDLP_INFO_TIMEOUT_SECS,
};
use crate::errors::{busy_response, classify_error, error_response, simple_error};
use crate::instagram::{
    extract_instagram_post, instagram_info_response, is_instagram_post_url,
    is_instagram_share_url, resolve_instagram_share_url, InstagramFetcher,
};
use crate::jobs::DownloadJobStore;
use crate::media::{
    build_info_response, content_type_for_served_file, cookie_platform, download_response,
    is_manifest_stream_url, prepare_cookie_args, sanitize_title,
};
use crate::security::{
    extract_client_ip, resolve_served_file, validate_source_url, verify_api_key, DnsResolver,
    RateLimiter,
};
use crate::threads::{
    extract_threads_with_cookies, is_threads_url, threads_info_response, ThreadsFetcher,
};
use crate::youtube::{extract_youtube_video_id, YoutubeInfoFetcher};
use crate::ytdlp::YtdlpRunner;
use url::Url;

const HEALTH_CACHE_TTL: Duration = Duration::from_secs(300);
const FILES_RATE_LIMIT: (usize, u64) = (120, 60);

#[derive(Debug, Clone)]
pub struct CachedHealth {
    pub version: String,
    pub ffmpeg_available: bool,
    pub deno_available: bool,
}

pub struct AppState {
    pub config: crate::config::AppConfig,
    pub rate_limiter: RateLimiter,
    pub dns: Arc<dyn DnsResolver>,
    pub ytdlp: Arc<dyn YtdlpRunner>,
    pub youtube_info: Arc<dyn YoutubeInfoFetcher>,
    pub threads: Arc<dyn ThreadsFetcher>,
    pub instagram: Arc<dyn InstagramFetcher>,
    pub bilibili: Arc<dyn BilibiliResolver>,
    pub info_semaphore: Arc<Semaphore>,
    pub download_semaphore: Arc<Semaphore>,
    pub info_cache: InfoCache,
    pub download_cache: InfoCache,
    pub jobs: DownloadJobStore,
    pub health_cache: RwLock<Option<(Instant, CachedHealth)>>,
}

fn download_cache_key(url: &str, mode: &str, quality: &str) -> String {
    let normalized_quality = if mode == "audio" { "audio" } else { quality };
    format!("{mode}|{normalized_quality}|{url}")
}

async fn get_valid_cached_download(state: &AppState, key: &str) -> Option<Value> {
    let cached = state.download_cache.get(key)?;
    if cached.get("status").and_then(Value::as_str) != Some("tunnel") {
        return Some(cached);
    }
    let url = cached.get("url").and_then(Value::as_str).unwrap_or("");
    let Some(file_name) = url.rsplit('/').next().filter(|s| !s.is_empty()) else {
        state.download_cache.remove(key);
        return None;
    };
    let Some(filepath) = resolve_served_file(&state.config.download_dir, file_name) else {
        state.download_cache.remove(key);
        return None;
    };
    match tokio::fs::metadata(&filepath).await {
        Ok(meta) if meta.is_file() && meta.len() > 0 => Some(cached),
        _ => {
            state.download_cache.remove(key);
            None
        }
    }
}

fn default_quality() -> String {
    "720".to_string()
}

fn default_mode() -> String {
    "video".to_string()
}

#[derive(Debug, Deserialize)]
pub struct VideoRequest {
    pub url: String,
    #[serde(default = "default_quality")]
    pub quality: String,
    #[serde(default = "default_mode")]
    pub mode: String,
}

fn check_api_key(headers: &HeaderMap, state: &AppState) -> Result<(), Response> {
    let provided = headers.get("x-api-key").and_then(|v| v.to_str().ok());
    if !verify_api_key(provided, &state.config.api_key) {
        return Err(simple_error(StatusCode::UNAUTHORIZED, "Invalid API key"));
    }
    Ok(())
}

fn check_rate_limit(
    headers: &HeaderMap,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    state: &AppState,
    scope: &str,
    limit: usize,
    window_secs: u64,
) -> Result<(), Response> {
    let peer = connect_info.map(|Extension(ConnectInfo(addr))| addr);
    let ip = extract_client_ip(headers, peer);
    if !state.rate_limiter.check(&ip, scope, limit, window_secs) {
        return Err(simple_error(
            StatusCode::TOO_MANY_REQUESTS,
            "Terlalu banyak permintaan, coba lagi nanti",
        ));
    }
    Ok(())
}

async fn acquire_slot(
    sem: &Arc<Semaphore>,
    wait_secs: u64,
) -> Result<OwnedSemaphorePermit, Response> {
    match tokio::time::timeout(
        Duration::from_secs(wait_secs),
        sem.clone().acquire_owned(),
    )
    .await
    {
        Ok(Ok(permit)) => Ok(permit),
        _ => Err(busy_response()),
    }
}

fn target_host_for_log(raw_url: &str) -> String {
    url::Url::parse(raw_url.trim())
        .ok()
        .and_then(|u| u.host_str().map(|h| h.to_lowercase()))
        .filter(|h| !h.is_empty())
        .unwrap_or_else(|| "invalid-url".to_string())
}

fn warn_ytdlp_failure(endpoint: &str, err: &str) {
    let preview: String = err.chars().take(200).collect();
    tracing::warn!("yt-dlp {endpoint} failed: {preview}");
}

fn warn_threads_failure(endpoint: &str, err: &str) {
    let preview: String = err.chars().take(200).collect();
    tracing::warn!("threads {endpoint} failed: {preview}");
}

fn is_stale_cookie_bot_error(err: &str) -> bool {
    let lower = err.to_lowercase();
    lower.contains("cookies are no longer valid") || classify_error(err) == "bot-challenge"
}

async fn run_ytdlp_with_cookie_fallback(
    state: &AppState,
    target_url: &str,
    base_args: &[String],
    timeout_secs: u64,
    endpoint_label: &str,
) -> Result<crate::ytdlp::YtdlpOutput, String> {
    let cookie_guard = prepare_cookie_args(target_url, &state.config.cookie_dir);
    let had_cookies = !cookie_guard.args.is_empty();

    let mut args = base_args.to_vec();
    args.extend(cookie_guard.args.iter().cloned());
    args.push("--".to_string());
    args.push(target_url.to_string());

    let out = state.ytdlp.run(&args, timeout_secs).await;
    drop(cookie_guard);

    match out {
        Ok(ok) => Ok(ok),
        Err(err)
            if had_cookies
                && cookie_platform(target_url) == Some("youtube")
                && is_stale_cookie_bot_error(&err) =>
        {
            tracing::warn!(
                "YouTube {endpoint_label} hit bot/stale-cookie rejection with cookies; retrying without cookies"
            );
            let mut no_cookie_args = base_args.to_vec();
            no_cookie_args.push("--".to_string());
            no_cookie_args.push(target_url.to_string());
            state.ytdlp.run(&no_cookie_args, timeout_secs).await
        }
        Err(err) => Err(err),
    }
}

fn normalize_threads_scheme(raw_url: &str) -> String {
    if is_threads_url(raw_url) {
        if let Ok(mut parsed) = Url::parse(raw_url) {
            if parsed.scheme() == "http" {
                let _ = parsed.set_scheme("https");
                return parsed.to_string();
            }
        }
    }
    raw_url.to_string()
}

fn resolve_threads_error_type(err: &str) -> &'static str {
    let kind = classify_error(err);
    if kind == "extractor-error" {
        "temporarily-unavailable"
    } else {
        kind
    }
}

async fn resolve_share_target_result(state: &AppState, raw_url: &str) -> Result<String, String> {
    if is_instagram_share_url(raw_url) {
        return resolve_instagram_share_url(
            raw_url,
            &state.config.cookie_dir,
            state.dns.as_ref(),
            state.instagram.as_ref(),
        )
        .await
        .map_err(|err| {
            let preview: String = err.chars().take(200).collect();
            tracing::warn!("instagram share resolve failed: {preview}");
            err
        });
    }
    if is_bilibili_short_url(raw_url) || normalize_bilibili_url(raw_url) != raw_url {
        return resolve_bilibili_url(raw_url, state.dns.as_ref(), state.bilibili.as_ref())
            .await
            .map_err(|err| {
                let preview: String = err.chars().take(200).collect();
                tracing::warn!("bilibili url resolve failed: {preview}");
                err
            });
    }
    Ok(raw_url.to_string())
}

async fn resolve_share_target(state: &AppState, raw_url: &str) -> Result<String, Response> {
    resolve_share_target_result(state, raw_url)
        .await
        .map_err(|err| error_response(err, None))
}

pub async fn get_info(
    State(state): State<Arc<AppState>>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    Json(req): Json<VideoRequest>,
) -> Response {
    let started = Instant::now();
    let raw_url = req.url.trim().to_string();
    let host_log = target_host_for_log(&raw_url);
    let (resp, source_tag) = get_info_inner(state, connect_info, headers, raw_url).await;
    tracing::info!(
        endpoint = "/info",
        status = resp.status().as_u16(),
        latency_ms = started.elapsed().as_millis() as u64,
        host = %host_log,
        source = source_tag,
        "request completed"
    );
    resp
}

async fn get_info_inner(
    state: Arc<AppState>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    raw_url: String,
) -> (Response, &'static str) {
    if let Err(resp) = check_api_key(&headers, &state) {
        return (resp, "auth-error");
    }
    if let Err(resp) = check_rate_limit(
        &headers,
        connect_info,
        &state,
        "info",
        INFO_RATE_LIMIT.0,
        INFO_RATE_LIMIT.1,
    ) {
        return (resp, "rate-limit");
    }

    if let Err(err) = validate_source_url(&raw_url, state.dns.as_ref()).await {
        return (error_response(err, None), "invalid-url");
    }

    if let Some(cached) = state.info_cache.get(&raw_url) {
        return ((StatusCode::OK, Json(cached)).into_response(), "cache");
    }

    let _permit = match acquire_slot(
        &state.info_semaphore,
        state.config.queue_wait_timeout_secs,
    )
    .await
    {
        Ok(p) => p,
        Err(resp) => return (resp, "busy"),
    };

    let target_url = match resolve_share_target(&state, &raw_url).await {
        Ok(url) => url,
        Err(resp) => return (resp, "share-error"),
    };

    if target_url != raw_url {
        if let Some(cached) = state.info_cache.get(&target_url) {
            state.info_cache.insert(raw_url, cached.clone());
            return ((StatusCode::OK, Json(cached)).into_response(), "cache");
        }
    }

    let cache_info = |body: Value| {
        if target_url != raw_url {
            state.info_cache.insert(raw_url.clone(), body.clone());
        }
        state.info_cache.insert(target_url.clone(), body.clone());
        body
    };

    if is_threads_url(&target_url) {
        let normalized_url = normalize_threads_scheme(&target_url);
        return match extract_threads_with_cookies(
            &normalized_url,
            &state.config.cookie_dir,
            state.dns.as_ref(),
            state.threads.as_ref(),
        )
        .await
        {
            Ok(post) => {
                let body = cache_info(threads_info_response(&post));
                ((StatusCode::OK, Json(body)).into_response(), "threads")
            }
            Err(err) => {
                warn_threads_failure("/info", &err);
                (error_response(&err, Some(resolve_threads_error_type(&err))), "error")
            }
        };
    }

    if let Some(video_id) = extract_youtube_video_id(&target_url) {
        match state
            .youtube_info
            .fetch_info(&video_id, &state.config.cookie_dir)
            .await
        {
            Ok(body) => {
                let cached = cache_info(body);
                return ((StatusCode::OK, Json(cached)).into_response(), "youtube-innertube");
            }
            Err(reason) => {
                let preview: String = reason.chars().take(160).collect();
                tracing::debug!("youtube innertube fast-path skipped: {preview}");
            }
        }
    }

    let args = vec![
        "-j".to_string(),
        "--no-playlist".to_string(),
        "--no-check-formats".to_string(),
    ];

    let out = match run_ytdlp_with_cookie_fallback(
        &state,
        &target_url,
        &args,
        YTDLP_INFO_TIMEOUT_SECS,
        "/info",
    )
    .await
    {
        Ok(out) => out,
        Err(err) => {
            warn_ytdlp_failure("/info", &err);
            if is_instagram_post_url(&target_url) {
                match extract_instagram_post(
                    &target_url,
                    &state.config.cookie_dir,
                    state.dns.as_ref(),
                    state.instagram.as_ref(),
                )
                .await
                {
                    Ok(post) => {
                        let body = cache_info(instagram_info_response(&post));
                        return ((StatusCode::OK, Json(body)).into_response(), "instagram-ssr");
                    }
                    Err(fb_err) => return (error_response(fb_err, None), "error"),
                }
            }
            return (error_response(err, None), "error");
        }
    };

    let data: Value = match serde_json::from_str(&out.stdout) {
        Ok(val) => val,
        Err(err) => return (error_response(err.to_string(), None), "error"),
    };

    let body = build_info_response(&data);
    let formats_empty = body
        .get("formats")
        .and_then(Value::as_array)
        .map(|a| a.is_empty())
        .unwrap_or(true);
    if formats_empty && is_instagram_post_url(&target_url) {
        if let Ok(post) = extract_instagram_post(
            &target_url,
            &state.config.cookie_dir,
            state.dns.as_ref(),
            state.instagram.as_ref(),
        )
        .await
        {
            let fb_body = cache_info(instagram_info_response(&post));
            return ((StatusCode::OK, Json(fb_body)).into_response(), "instagram-ssr");
        }
    }
    let cached = cache_info(body);
    ((StatusCode::OK, Json(cached)).into_response(), "ytdlp")
}

pub async fn get_download(
    State(state): State<Arc<AppState>>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    Json(req): Json<VideoRequest>,
) -> Response {
    let started = Instant::now();
    let raw_url = req.url.trim().to_string();
    let quality = req.quality.trim().to_string();
    let mode = req.mode.trim().to_string();
    let host_log = target_host_for_log(&raw_url);
    let (resp, source_tag) = get_download_inner(
        state,
        connect_info,
        headers,
        raw_url,
        quality.clone(),
        mode.clone(),
    )
    .await;
    tracing::info!(
        endpoint = "/download",
        status = resp.status().as_u16(),
        latency_ms = started.elapsed().as_millis() as u64,
        host = %host_log,
        mode = %mode,
        quality = %quality,
        source = source_tag,
        "request completed"
    );
    resp
}

async fn get_download_inner(
    state: Arc<AppState>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    raw_url: String,
    quality: String,
    mode: String,
) -> (Response, &'static str) {
    if let Err(resp) = check_api_key(&headers, &state) {
        return (resp, "auth-error");
    }
    if let Err(resp) = check_rate_limit(
        &headers,
        connect_info,
        &state,
        "download",
        DOWNLOAD_RATE_LIMIT.0,
        DOWNLOAD_RATE_LIMIT.1,
    ) {
        return (resp, "rate-limit");
    }

    if let Err(err) = validate_source_url(&raw_url, state.dns.as_ref()).await {
        return (error_response(err, None), "invalid-url");
    }

    let raw_key = download_cache_key(&raw_url, &mode, &quality);
    if let Some(cached) = get_valid_cached_download(&state, &raw_key).await {
        return ((StatusCode::OK, Json(cached)).into_response(), "cache");
    }

    let _permit = match acquire_slot(
        &state.download_semaphore,
        state.config.queue_wait_timeout_secs,
    )
    .await
    {
        Ok(p) => p,
        Err(resp) => return (resp, "busy"),
    };

    let target_url = match resolve_share_target(&state, &raw_url).await {
        Ok(url) => url,
        Err(resp) => return (resp, "share-error"),
    };

    let target_key = download_cache_key(&target_url, &mode, &quality);
    if target_url != raw_url {
        if let Some(cached) = get_valid_cached_download(&state, &target_key).await {
            state.download_cache.insert(raw_key, cached.clone());
            return ((StatusCode::OK, Json(cached)).into_response(), "cache");
        }
    }

    match execute_download_core(&state, &target_url, &quality, &mode).await {
        Ok((body, source_tag)) => {
            if body.get("status").and_then(Value::as_str) == Some("tunnel") {
                state.download_cache.insert(target_key, body.clone());
                if target_url != raw_url {
                    state.download_cache.insert(raw_key, body.clone());
                }
            }
            ((StatusCode::OK, Json(body)).into_response(), source_tag)
        }
        Err((err, kind)) => (error_response(err, kind), "error"),
    }
}

async fn execute_download_core(
    state: &AppState,
    target_url: &str,
    quality: &str,
    mode: &str,
) -> Result<(Value, &'static str), (String, Option<&'static str>)> {
    if is_threads_url(target_url) {
        let selected = quality.trim_end_matches(['p', 'P']);
        let index: Option<usize> = if !selected.is_empty()
            && selected.len() <= 2
            && selected.chars().all(|c| c.is_ascii_digit())
        {
            selected.parse::<usize>().ok().and_then(|n| n.checked_sub(1))
        } else {
            Some(0)
        };

        if let Some(cached) = state.info_cache.get(target_url) {
            if cached.get("experimentalExtractor").and_then(Value::as_str) == Some("threads-public")
            {
                if let Some(formats) = cached.get("formats").and_then(Value::as_array) {
                    if !formats.is_empty() {
                        let Some(item) = index.and_then(|i| formats.get(i)) else {
                            return Err(("Threads media unavailable".to_string(), Some("unavailable")));
                        };
                        if let Some(item_url) = item.get("url").and_then(Value::as_str) {
                            let raw_title = cached
                                .get("title")
                                .and_then(Value::as_str)
                                .unwrap_or("Threads post");
                            let safe_title = sanitize_title(raw_title, "Threads post");
                            let ext = item
                                .get("extension")
                                .and_then(Value::as_str)
                                .filter(|s| !s.is_empty())
                                .unwrap_or(".mp4");
                            let filename = format!("{safe_title}{ext}");
                            return Ok((
                                download_response(
                                    "redirect",
                                    item_url,
                                    &safe_title,
                                    &filename,
                                    &state.config.public_base_url,
                                ),
                                "threads-cache",
                            ));
                        }
                    }
                }
            }
        }

        let normalized_url = normalize_threads_scheme(target_url);
        let post = extract_threads_with_cookies(
            &normalized_url,
            &state.config.cookie_dir,
            state.dns.as_ref(),
            state.threads.as_ref(),
        )
        .await
        .map_err(|err| {
            warn_threads_failure("/download", &err);
            let kind = resolve_threads_error_type(&err);
            (err, Some(kind))
        })?;
        let Some(item) = index.and_then(|i| post.media.get(i)) else {
            return Err(("Threads media unavailable".to_string(), Some("unavailable")));
        };
        let safe_title = sanitize_title(&post.title, "Threads post");
        let filename = format!("{safe_title}{}", item.extension);
        return Ok((
            download_response(
                "redirect",
                &item.url,
                &safe_title,
                &filename,
                &state.config.public_base_url,
            ),
            "threads",
        ));
    }

    if mode == "audio" {
        return download_audio(state, target_url)
            .await
            .map(|body| (body, "ytdlp-audio"))
            .map_err(|err| {
                warn_ytdlp_failure("/download", &err);
                (err, None)
            });
    }

    let height = quality.trim_end_matches(['p', 'P']).to_string();
    if is_instagram_post_url(target_url)
        && (1..=2).contains(&height.len())
        && height.chars().all(|c| c.is_ascii_digit())
    {
        let Some(index) = height.parse::<usize>().ok().and_then(|n| n.checked_sub(1)) else {
            return Err(("Instagram media unavailable".to_string(), Some("unavailable")));
        };
        return instagram_redirect_response(state, target_url, index)
            .await
            .map(|body| (body, "instagram-ssr"))
            .map_err(|err| {
                let kind = if err == "Instagram media unavailable" {
                    Some("unavailable")
                } else {
                    None
                };
                (err, kind)
            });
    }

    if !(3..=4).contains(&height.len()) || !height.chars().all(|c| c.is_ascii_digit()) {
        return Err((format!("Invalid quality: {}", quality), Some("unavailable")));
    }

    // YouTube CDN URLs are locked to the extractor IP and Bilibili Global serves separate
    // DASH streams requiring a Referer header; merge and serve both via /files.
    if matches!(cookie_platform(target_url), Some("youtube" | "bilibili")) {
        return download_merged(state, target_url, &height)
            .await
            .map(|body| (body, "ytdlp-merged"))
            .map_err(|err| {
                warn_ytdlp_failure("/download", &err);
                (err, None)
            });
    }

    let muxed_spec = format!("best[height<={height}][ext=mp4]/best[height<={height}]/best");
    let args = vec![
        "-f".to_string(),
        muxed_spec,
        "--no-playlist".to_string(),
        "--print".to_string(),
        "%(urls)s|@@|%(title)s|@@|%(ext)s".to_string(),
    ];

    let out = match run_ytdlp_with_cookie_fallback(
        state,
        target_url,
        &args,
        YTDLP_INFO_TIMEOUT_SECS,
        "/download",
    )
    .await
    {
        Ok(out) => out,
        Err(err) => {
            if err.to_lowercase().contains("requested format is not available") {
                return download_merged(state, target_url, &height)
                    .await
                    .map(|body| (body, "ytdlp-merged"))
                    .map_err(|fb_err| {
                        warn_ytdlp_failure("/download", &fb_err);
                        (fb_err, None)
                    });
            }
            warn_ytdlp_failure("/download", &err);
            if is_instagram_post_url(target_url) {
                return instagram_redirect_response(state, target_url, 0)
                    .await
                    .map(|body| (body, "instagram-ssr"))
                    .map_err(|fb_err| (fb_err, None));
            }
            return Err((err, None));
        }
    };

    let trimmed = out.stdout.trim();
    if let Some((url, metadata)) = trimmed.split_once("|@@|") {
        if let Some((raw_title, raw_ext)) = metadata.rsplit_once("|@@|") {
            let direct_ok = url.starts_with("http")
                && !url.contains('\n')
                && !url.contains('\r')
                && !is_manifest_stream_url(url);
            if direct_ok {
                let ext = {
                    let t = raw_ext.trim();
                    if t.is_empty() {
                        "mp4"
                    } else {
                        t
                    }
                };
                let title = sanitize_title(raw_title, "video");
                let filename = format!("{title}.{ext}");
                return Ok((
                    download_response(
                        "redirect",
                        url,
                        &title,
                        &filename,
                        &state.config.public_base_url,
                    ),
                    "ytdlp-direct",
                ));
            }
        }
    }

    match download_merged(state, target_url, &height).await {
        Ok(body) => Ok((body, "ytdlp-merged")),
        Err(err) => {
            warn_ytdlp_failure("/download", &err);
            if is_instagram_post_url(target_url) {
                return instagram_redirect_response(state, target_url, 0)
                    .await
                    .map(|body| (body, "instagram-ssr"))
                    .map_err(|fb_err| (fb_err, None));
            }
            Err((err, None))
        }
    }
}

pub async fn create_download_job(
    State(state): State<Arc<AppState>>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    Json(req): Json<VideoRequest>,
) -> Response {
    if let Err(resp) = check_api_key(&headers, &state) {
        return resp;
    }
    if let Err(resp) = check_rate_limit(
        &headers,
        connect_info,
        &state,
        "download",
        DOWNLOAD_RATE_LIMIT.0,
        DOWNLOAD_RATE_LIMIT.1,
    ) {
        return resp;
    }

    let raw_url = req.url.trim().to_string();
    let quality = req.quality.trim().to_string();
    let mode = req.mode.trim().to_string();

    if let Err(err) = validate_source_url(&raw_url, state.dns.as_ref()).await {
        return error_response(err, None);
    }

    let raw_key = download_cache_key(&raw_url, &mode, &quality);
    if let Some(cached) = get_valid_cached_download(&state, &raw_key).await {
        return (
            StatusCode::OK,
            Json(json!({
                "status": "done",
                "result": cached,
            })),
        )
            .into_response();
    }

    let Ok((job_id, is_new)) = state.jobs.get_or_create_job(&raw_key) else {
        return busy_response();
    };
    if !is_new {
        return (
            StatusCode::ACCEPTED,
            Json(json!({
                "jobId": job_id,
                "status": "queued",
            })),
        )
            .into_response();
    }

    let host_log = target_host_for_log(&raw_url);
    let state_bg = state.clone();
    let job_id_bg = job_id.clone();

    tokio::spawn(async move {
        let started = Instant::now();
        let wait_secs = state_bg.config.queue_wait_timeout_secs.max(60);
        let _permit = match acquire_slot(&state_bg.download_semaphore, wait_secs).await {
            Ok(p) => p,
            Err(_) => {
                state_bg.jobs.set_error(
                    &job_id_bg,
                    "Server sedang sibuk memproses unduhan lain, coba lagi sebentar".to_string(),
                    "temporarily-unavailable".to_string(),
                );
                tracing::info!(
                    endpoint = "/jobs/download",
                    job_id = %job_id_bg,
                    status = 503,
                    latency_ms = started.elapsed().as_millis() as u64,
                    host = %host_log,
                    mode = %mode,
                    quality = %quality,
                    source = "busy",
                    "async download job finished"
                );
                return;
            }
        };

        state_bg.jobs.set_processing(&job_id_bg);

        let target_url = match resolve_share_target_result(&state_bg, &raw_url).await {
            Ok(url) => url,
            Err(err) => {
                let truncated: String = err.chars().take(500).collect();
                let kind = classify_error(&truncated).to_string();
                state_bg.jobs.set_error(&job_id_bg, truncated, kind);
                tracing::info!(
                    endpoint = "/jobs/download",
                    job_id = %job_id_bg,
                    status = 500,
                    latency_ms = started.elapsed().as_millis() as u64,
                    host = %host_log,
                    mode = %mode,
                    quality = %quality,
                    source = "share-error",
                    "async download job finished"
                );
                return;
            }
        };

        let target_key = download_cache_key(&target_url, &mode, &quality);
        if target_url != raw_url {
            if let Some(cached) = get_valid_cached_download(&state_bg, &target_key).await {
                state_bg.download_cache.insert(raw_key, cached.clone());
                state_bg.jobs.set_done(&job_id_bg, cached);
                tracing::info!(
                    endpoint = "/jobs/download",
                    job_id = %job_id_bg,
                    status = 200,
                    latency_ms = started.elapsed().as_millis() as u64,
                    host = %host_log,
                    mode = %mode,
                    quality = %quality,
                    source = "cache",
                    "async download job finished"
                );
                return;
            }
        }

        match execute_download_core(&state_bg, &target_url, &quality, &mode).await {
            Ok((body, source_tag)) => {
                if body.get("status").and_then(Value::as_str) == Some("tunnel") {
                    state_bg.download_cache.insert(target_key, body.clone());
                    if target_url != raw_url {
                        state_bg.download_cache.insert(raw_key, body.clone());
                    }
                }
                state_bg.jobs.set_done(&job_id_bg, body);
                tracing::info!(
                    endpoint = "/jobs/download",
                    job_id = %job_id_bg,
                    status = 200,
                    latency_ms = started.elapsed().as_millis() as u64,
                    host = %host_log,
                    mode = %mode,
                    quality = %quality,
                    source = source_tag,
                    "async download job finished"
                );
            }
            Err((err, kind_opt)) => {
                let truncated: String = err.chars().take(500).collect();
                let resolved_kind = kind_opt.unwrap_or_else(|| classify_error(&truncated));
                state_bg
                    .jobs
                    .set_error(&job_id_bg, truncated, resolved_kind.to_string());
                tracing::info!(
                    endpoint = "/jobs/download",
                    job_id = %job_id_bg,
                    status = 500,
                    latency_ms = started.elapsed().as_millis() as u64,
                    host = %host_log,
                    mode = %mode,
                    quality = %quality,
                    source = "error",
                    "async download job finished"
                );
            }
        }
    });

    (
        StatusCode::ACCEPTED,
        Json(json!({
            "jobId": job_id,
            "status": "queued",
        })),
    )
        .into_response()
}

pub async fn get_download_job(
    State(state): State<Arc<AppState>>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    AxumPath(job_id): AxumPath<String>,
) -> Response {
    if let Err(resp) = check_api_key(&headers, &state) {
        return resp;
    }
    if let Err(resp) = check_rate_limit(
        &headers,
        connect_info,
        &state,
        "jobs-poll",
        JOBS_POLL_RATE_LIMIT.0,
        JOBS_POLL_RATE_LIMIT.1,
    ) {
        return resp;
    }
    match state.jobs.get_json(&job_id) {
        Some(body) => (
            StatusCode::OK,
            [(header::CACHE_CONTROL, HeaderValue::from_static("no-store"))],
            Json(body),
        )
            .into_response(),
        None => (
            StatusCode::NOT_FOUND,
            [(header::CACHE_CONTROL, HeaderValue::from_static("no-store"))],
            Json(json!({ "detail": "Job not found", "errorType": "not-found" })),
        )
            .into_response(),
    }
}

async fn instagram_redirect_response(
    state: &AppState,
    url: &str,
    index: usize,
) -> Result<Value, String> {
    let post = extract_instagram_post(
        url,
        &state.config.cookie_dir,
        state.dns.as_ref(),
        state.instagram.as_ref(),
    )
    .await?;
    let item = post
        .media
        .get(index)
        .ok_or_else(|| "Instagram media unavailable".to_string())?;
    let safe_title = sanitize_title(&post.title, "Instagram Post");
    let filename = format!("{safe_title}{}", item.extension);
    Ok(download_response(
        "redirect",
        &item.url,
        &safe_title,
        &filename,
        &state.config.public_base_url,
    ))
}

async fn cleanup_token_files(download_dir: &Path, token: &str) {
    let prefix = format!("{token}.");
    if let Ok(mut entries) = tokio::fs::read_dir(download_dir).await {
        while let Ok(Some(entry)) = entries.next_entry().await {
            if let Some(name) = entry.file_name().to_str() {
                if name.starts_with(&prefix) {
                    let _ = tokio::fs::remove_file(entry.path()).await;
                }
            }
        }
    }
}

async fn find_token_file(download_dir: &Path, token: &str, exact_ext: Option<&str>) -> Option<PathBuf> {
    let prefix = format!("{token}.");
    let expected_name = exact_ext.map(|ext| format!("{token}{ext}"));
    let mut entries = tokio::fs::read_dir(download_dir).await.ok()?;
    while let Ok(Some(entry)) = entries.next_entry().await {
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        let matches = match &expected_name {
            Some(exact) => name_str == exact,
            None => name_str.starts_with(&prefix),
        };
        if matches {
            if let Ok(meta) = entry.metadata().await {
                if meta.is_file() && meta.len() > 0 {
                    return Some(entry.path());
                }
            }
        }
    }
    None
}

struct TokenCleanupGuard {
    download_dir: PathBuf,
    token: String,
    armed: bool,
}

impl TokenCleanupGuard {
    fn new(download_dir: PathBuf, token: String) -> Self {
        Self {
            download_dir,
            token,
            armed: true,
        }
    }

    fn disarm(&mut self) {
        self.armed = false;
    }
}

impl Drop for TokenCleanupGuard {
    fn drop(&mut self) {
        if self.armed {
            let dir = self.download_dir.clone();
            let token = std::mem::take(&mut self.token);
            if let Ok(handle) = tokio::runtime::Handle::try_current() {
                handle.spawn(async move {
                    cleanup_token_files(&dir, &token).await;
                });
            }
        }
    }
}

async fn download_and_serve(
    state: &AppState,
    url: &str,
    fmt_args: &[String],
    exact_fallback_ext: Option<&str>,
    served_ext: &str,
    default_title: &str,
    empty_error: &str,
) -> Result<Value, String> {
    if let Err(err) = tokio::fs::create_dir_all(&state.config.download_dir).await {
        return Err(format!("Failed to prepare download dir: {err}"));
    }

    let token = Uuid::new_v4().simple().to_string();
    let mut cleanup_guard = TokenCleanupGuard::new(state.config.download_dir.clone(), token.clone());
    let out_tmpl = state
        .config
        .download_dir
        .join(format!("{token}.%(ext)s"))
        .to_string_lossy()
        .into_owned();

    let mut args = fmt_args.to_vec();
    args.extend([
        "-o".to_string(),
        out_tmpl,
        "--no-playlist".to_string(),
        "--print".to_string(),
        "after_move:%(title)s|@@|%(filepath)s".to_string(),
    ]);

    let result = async {
        let out = run_ytdlp_with_cookie_fallback(
            state,
            url,
            &args,
            YTDLP_DOWNLOAD_TIMEOUT_SECS,
            "/download-file",
        )
        .await?;

        let trimmed = out.stdout.trim();
        let (title_raw, path_str) = match trimmed.rsplit_once("|@@|") {
            Some((t, p)) => (t.trim(), p.trim()),
            None => ("", trimmed),
        };
        let title = sanitize_title(title_raw, default_title);

        let reported_valid = if !path_str.is_empty() {
            let p = PathBuf::from(path_str);
            match tokio::fs::metadata(&p).await {
                Ok(m) if m.is_file() && m.len() > 0 => Some(p),
                _ => None,
            }
        } else {
            None
        };

        let final_path = match reported_valid {
            Some(p) => p,
            None => find_token_file(&state.config.download_dir, &token, exact_fallback_ext)
                .await
                .ok_or_else(|| empty_error.to_string())?,
        };

        let file_name = final_path
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or_else(|| empty_error.to_string())?;

        Ok(download_response(
            "tunnel",
            &format!("/files/{file_name}"),
            &title,
            &format!("{title}{served_ext}"),
            &state.config.public_base_url,
        ))
    }
    .await;

    cleanup_guard.disarm();
    if result.is_err() {
        cleanup_token_files(&state.config.download_dir, &token).await;
    }

    result
}

async fn download_merged(state: &AppState, url: &str, height: &str) -> Result<Value, String> {
    let format_spec = format!(
        "bestvideo[height={height}][vcodec^=avc1][filesize<=?500M]+bestaudio[ext=m4a][filesize<=?500M]/\
         bestvideo[height={height}][vcodec^=avc1][filesize<=?500M]+bestaudio[acodec^=mp4a][filesize<=?500M]/\
         bestvideo[height={height}][filesize<=?500M]+bestaudio[acodec^=mp4a][filesize<=?500M]/\
         bestvideo[height={height}][filesize<=?500M]+bestaudio[filesize<=?500M]/\
         bestvideo[height<={height}][vcodec^=avc1][filesize<=?500M]+bestaudio[ext=m4a][filesize<=?500M]/\
         bestvideo[height<={height}][vcodec^=avc1][filesize<=?500M]+bestaudio[acodec^=mp4a][filesize<=?500M]/\
         bestvideo[height<={height}][ext=mp4][filesize<=?500M]+bestaudio[ext=m4a][filesize<=?500M]/\
         bestvideo[height<={height}][filesize<=?500M]+bestaudio[filesize<=?500M]/\
         best[height<={height}][filesize<=?500M]/best[filesize<=?500M]"
    );
    let args = vec![
        "-f".to_string(),
        format_spec,
        "--merge-output-format".to_string(),
        "mp4".to_string(),
        "--concurrent-fragments".to_string(),
        "4".to_string(),
    ];
    download_and_serve(
        state,
        url,
        &args,
        None,
        ".mp4",
        "video",
        "Download failed: empty or missing output",
    )
    .await
}

async fn download_audio(state: &AppState, url: &str) -> Result<Value, String> {
    let args = vec![
        "-f".to_string(),
        "bestaudio/best".to_string(),
        "--extract-audio".to_string(),
        "--audio-format".to_string(),
        "mp3".to_string(),
        "--audio-quality".to_string(),
        "0".to_string(),
        "--concurrent-fragments".to_string(),
        "4".to_string(),
    ];
    download_and_serve(
        state,
        url,
        &args,
        Some(".mp3"),
        ".mp3",
        "audio",
        "Audio extraction failed: empty output",
    )
    .await
}

/// Parse single RFC 9110 byte range (`bytes=start-end`, `bytes=start-`, `bytes=-suffix`).
/// Returns `Ok(None)` if no valid unit header, `Ok(Some((start, end)))` on valid range,
/// or `Err(())` when range is malformed or out of bounds (HTTP 416).
fn parse_byte_range(raw: &str, total: u64) -> Result<Option<(u64, u64)>, ()> {
    let Some((unit, spec)) = raw.trim().split_once('=') else {
        return Err(());
    };
    if !unit.trim().eq_ignore_ascii_case("bytes") {
        return Ok(None);
    }
    let spec = spec.trim();
    if spec.contains(',') {
        return Err(());
    }
    let Some((start_str, end_str)) = spec.split_once('-') else {
        return Err(());
    };
    let start_s = start_str.trim();
    let end_s = end_str.trim();

    if start_s.is_empty() {
        let suffix: u64 = end_s.parse().map_err(|_| ())?;
        if suffix == 0 || total == 0 {
            return Err(());
        }
        let start = total.saturating_sub(suffix);
        return Ok(Some((start, total - 1)));
    }

    let start: u64 = start_s.parse().map_err(|_| ())?;
    if start >= total {
        return Err(());
    }

    if end_s.is_empty() {
        return Ok(Some((start, total - 1)));
    }

    let end: u64 = end_s.parse().map_err(|_| ())?;
    if start > end {
        return Err(());
    }
    Ok(Some((start, end.min(total - 1))))
}

pub async fn serve_file(
    State(state): State<Arc<AppState>>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    AxumPath(filename): AxumPath<String>,
) -> Response {
    let started = Instant::now();
    let resp = serve_file_inner(state, connect_info, headers, filename).await;
    tracing::info!(
        endpoint = "/files",
        status = resp.status().as_u16(),
        latency_ms = started.elapsed().as_millis() as u64,
        "request completed"
    );
    resp
}

async fn serve_file_inner(
    state: Arc<AppState>,
    connect_info: Option<Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    filename: String,
) -> Response {
    if let Err(resp) = check_rate_limit(
        &headers,
        connect_info,
        &state,
        "files",
        FILES_RATE_LIMIT.0,
        FILES_RATE_LIMIT.1,
    ) {
        return resp;
    }

    let Some(filepath) = resolve_served_file(&state.config.download_dir, &filename) else {
        return simple_error(StatusCode::NOT_FOUND, "File not found");
    };

    let mut file = match tokio::fs::File::open(&filepath).await {
        Ok(f) => f,
        Err(_) => return simple_error(StatusCode::NOT_FOUND, "File not found"),
    };

    let total_size = match file.metadata().await {
        Ok(m) if m.len() > 0 => m.len(),
        _ => return simple_error(StatusCode::NOT_FOUND, "File not found"),
    };

    let content_type = content_type_for_served_file(&filename);

    let byte_range = match headers.get(header::RANGE).and_then(|v| v.to_str().ok()) {
        Some(raw) => match parse_byte_range(raw, total_size) {
            Ok(opt) => opt,
            Err(()) => {
                let mut resp = Response::new(Body::empty());
                *resp.status_mut() = StatusCode::RANGE_NOT_SATISFIABLE;
                if let Ok(cr) = HeaderValue::from_str(&format!("bytes */{total_size}")) {
                    resp.headers_mut().insert(header::CONTENT_RANGE, cr);
                }
                return resp;
            }
        },
        None => None,
    };

    let (status, body, length, content_range) = if let Some((start, end)) = byte_range {
        if file.seek(SeekFrom::Start(start)).await.is_err() {
            return simple_error(StatusCode::INTERNAL_SERVER_ERROR, "Failed to seek media file");
        }
        let len = end - start + 1;
        let stream = ReaderStream::new(file.take(len));
        (
            StatusCode::PARTIAL_CONTENT,
            Body::from_stream(stream),
            len,
            Some(format!("bytes {start}-{end}/{total_size}")),
        )
    } else {
        let stream = ReaderStream::new(file);
        (StatusCode::OK, Body::from_stream(stream), total_size, None)
    };

    let mut response = Response::new(body);
    *response.status_mut() = status;
    let resp_headers = response.headers_mut();
    resp_headers.insert(header::CONTENT_TYPE, HeaderValue::from_static(content_type));
    resp_headers.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    resp_headers.insert(
        header::CONTENT_LENGTH,
        HeaderValue::from_str(&length.to_string()).expect("numeric length header"),
    );
    if let Some(cr) = content_range {
        if let Ok(val) = HeaderValue::from_str(&cr) {
            resp_headers.insert(header::CONTENT_RANGE, val);
        }
    }
    if let Ok(disp) = HeaderValue::from_str(&format!("attachment; filename=\"{filename}\"")) {
        resp_headers.insert(header::CONTENT_DISPOSITION, disp);
    }
    response
}

pub async fn health(State(state): State<Arc<AppState>>) -> Response {
    let cached = {
        let guard = state.health_cache.read().await;
        guard
            .as_ref()
            .filter(|(captured_at, _)| captured_at.elapsed() < HEALTH_CACHE_TTL)
            .map(|(_, entry)| entry.clone())
    };

    let info = match cached {
        Some(entry) => entry,
        None => {
            let (version, ffmpeg_available, deno_available) = tokio::join!(
                state.ytdlp.version(),
                state.ytdlp.ffmpeg_available(),
                state.ytdlp.deno_available()
            );
            let fresh = CachedHealth {
                version,
                ffmpeg_available,
                deno_available,
            };
            let mut guard = state.health_cache.write().await;
            *guard = Some((Instant::now(), fresh.clone()));
            fresh
        }
    };

    let max_downloads = state.config.max_concurrent_downloads;
    let active_downloads = max_downloads.saturating_sub(state.download_semaphore.available_permits());

    (
        StatusCode::OK,
        Json(json!({
            "status": "ok",
            "ytdlp_version": info.version,
            "ffmpeg_available": info.ffmpeg_available,
            "deno_available": info.deno_available,
            "active_downloads": active_downloads,
            "max_concurrent_downloads": max_downloads,
        })),
    )
        .into_response()
}
