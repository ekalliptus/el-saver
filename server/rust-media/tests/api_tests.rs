use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use async_trait::async_trait;
use axum::body::Body;
use axum::http::{HeaderMap, Request, StatusCode};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use tempfile::TempDir;
use tokio::sync::{RwLock, Semaphore};
use tower::ServiceExt;
use url::Url;

use el_saver_media::bilibili::BilibiliResolver;
use el_saver_media::build_router;
use el_saver_media::cache::InfoCache;
use el_saver_media::config::AppConfig;
use el_saver_media::errors::classify_error;
use el_saver_media::handlers::AppState;
use el_saver_media::instagram::InstagramFetcher;
use el_saver_media::jobs::DownloadJobStore;
use el_saver_media::media::{
    build_info_response, cookie_args, cookie_platform, download_response, is_manifest_stream_url,
    sanitize_title,
};
use el_saver_media::security::{
    extract_client_ip, sweep_expired_downloads, validate_source_url, CachedDnsResolver,
    DnsResolver, RateLimiter,
};
use el_saver_media::threads::{
    extract_threads, extract_threads_shortcode, extract_threads_with_cookies, parse_threads_html,
    parse_threads_html_for_code, validate_threads_url, HttpThreadsFetcher, ThreadsFetcher,
};
use el_saver_media::youtube::YoutubeInfoFetcher;
use el_saver_media::ytdlp::{YtdlpOutput, YtdlpRunner};

const TEST_API_KEY: &str = "test-api-key";
const THREADS_HTML: &str = r#"
<html><head>
<meta property="og:title" content="Public thread">
<meta property="og:description" content="A public post">
<meta property="og:image" content="https://cdn.example/thumb.jpg">
<meta property="og:video" content="https://cdn.example/video.mp4">
<script type="application/ld+json">
{"video": {"contentUrl": "https://cdn.example/video.mp4"},
 "carousel": [{"image_url": "https://cdn.example/photo.jpg"},
              {"image_url": "https://cdn.example/photo.jpg"}],
 "video_versions": [{"url": "https://cdn.example/alternate.mp4"}],
 "image_versions2": {"candidates": [{"url": "https://cdn.example/alternate.jpg"}]}}
</script>
</head></html>
"#;

struct MockDnsResolver {
    responses: HashMap<String, Result<Vec<IpAddr>, String>>,
    default_ip: IpAddr,
}

impl MockDnsResolver {
    fn global_only() -> Self {
        Self {
            responses: HashMap::new(),
            default_ip: IpAddr::V4(Ipv4Addr::new(93, 184, 216, 34)),
        }
    }

    fn with_entry(mut self, host: &str, result: Result<Vec<IpAddr>, String>) -> Self {
        self.responses.insert(host.to_string(), result);
        self
    }
}

#[async_trait]
impl DnsResolver for MockDnsResolver {
    async fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String> {
        if let Some(entry) = self.responses.get(host) {
            return entry.clone();
        }
        Ok(vec![self.default_ip])
    }
}

type RunnerFn = dyn Fn(&[String], u64) -> Result<YtdlpOutput, String> + Send + Sync;

struct MockYtdlpRunner {
    calls: Arc<AtomicUsize>,
    recorded_args: Arc<Mutex<Vec<Vec<String>>>>,
    handler: Arc<RunnerFn>,
    version: String,
}

impl MockYtdlpRunner {
    fn from_fn<F>(f: F) -> Self
    where
        F: Fn(&[String], u64) -> Result<YtdlpOutput, String> + Send + Sync + 'static,
    {
        Self {
            calls: Arc::new(AtomicUsize::new(0)),
            recorded_args: Arc::new(Mutex::new(Vec::new())),
            handler: Arc::new(f),
            version: "2026.01.01".to_string(),
        }
    }

    fn returning_ok(stdout: &str) -> Self {
        let out = stdout.to_string();
        Self::from_fn(move |_, _| {
            Ok(YtdlpOutput {
                stdout: out.clone(),
                stderr: String::new(),
            })
        })
    }

    fn returning_err(err: &str) -> Self {
        let msg = err.to_string();
        Self::from_fn(move |_, _| Err(msg.clone()))
    }
}

#[async_trait]
impl YtdlpRunner for MockYtdlpRunner {
    async fn run(&self, args: &[String], timeout_secs: u64) -> Result<YtdlpOutput, String> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        self.recorded_args.lock().unwrap().push(args.to_vec());
        (self.handler)(args, timeout_secs)
    }

    async fn version(&self) -> String {
        self.version.clone()
    }
}

struct MockThreadsFetcher {
    result: Result<String, String>,
    calls: Arc<AtomicUsize>,
}

impl MockThreadsFetcher {
    fn ok(html: &str) -> Self {
        Self {
            result: Ok(html.to_string()),
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn err(msg: &str) -> Self {
        Self {
            result: Err(msg.to_string()),
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }
}

#[async_trait]
impl ThreadsFetcher for MockThreadsFetcher {
    async fn fetch_html(&self, _url: &str, _dns: &dyn DnsResolver) -> Result<String, String> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        self.result.clone()
    }
}

struct MockInstagramFetcher {
    result: Result<String, String>,
    share_result: Option<Result<String, String>>,
    seen_cookies: Arc<Mutex<Vec<Option<String>>>>,
}

impl MockInstagramFetcher {
    fn ok(html: &str) -> Self {
        Self {
            result: Ok(html.to_string()),
            share_result: None,
            seen_cookies: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn err(msg: &str) -> Self {
        Self {
            result: Err(msg.to_string()),
            share_result: None,
            seen_cookies: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn with_share_result(mut self, result: Result<String, String>) -> Self {
        self.share_result = Some(result);
        self
    }
}

#[async_trait]
impl InstagramFetcher for MockInstagramFetcher {
    async fn fetch_html(
        &self,
        _url: &str,
        cookie_header: Option<&str>,
        _dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        self.seen_cookies
            .lock()
            .unwrap()
            .push(cookie_header.map(|s| s.to_string()));
        self.result.clone()
    }

    async fn resolve_share_url(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        _dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        self.seen_cookies
            .lock()
            .unwrap()
            .push(cookie_header.map(|s| s.to_string()));
        match &self.share_result {
            Some(res) => res.clone(),
            None => Ok(url.to_string()),
        }
    }
}

struct MockYoutubeInfoFetcher {
    result: Result<Value, String>,
    calls: Arc<AtomicUsize>,
}

impl MockYoutubeInfoFetcher {
    fn err(msg: &str) -> Self {
        Self {
            result: Err(msg.to_string()),
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn ok(value: Value) -> Self {
        Self {
            result: Ok(value),
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }
}

#[async_trait]
impl YoutubeInfoFetcher for MockYoutubeInfoFetcher {
    async fn fetch_info(&self, _video_id: &str, _cookie_dir: &std::path::Path) -> Result<Value, String> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        self.result.clone()
    }
}

struct MockBilibiliResolver {
    result: Result<String, String>,
    calls: Arc<AtomicUsize>,
}

impl MockBilibiliResolver {
    fn passthrough() -> Self {
        Self {
            result: Ok(String::new()),
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn resolving(result: Result<String, String>) -> Self {
        Self {
            result,
            calls: Arc::new(AtomicUsize::new(0)),
        }
    }
}

#[async_trait]
impl BilibiliResolver for MockBilibiliResolver {
    async fn resolve_short_url(&self, url: &str, _dns: &dyn DnsResolver) -> Result<String, String> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        match &self.result {
            Ok(target) if target.is_empty() => Ok(url.to_string()),
            other => other.clone(),
        }
    }
}

fn make_state_with_bilibili(
    temp_dir: &TempDir,
    ytdlp: Arc<dyn YtdlpRunner>,
    threads: Arc<dyn ThreadsFetcher>,
    instagram: Arc<dyn InstagramFetcher>,
    youtube_info: Arc<dyn YoutubeInfoFetcher>,
    bilibili: Arc<dyn BilibiliResolver>,
) -> Arc<AppState> {
    let download_dir = temp_dir.path().join("downloads");
    let cookie_dir = temp_dir.path().join("cookies");
    std::fs::create_dir_all(&download_dir).unwrap();
    std::fs::create_dir_all(&cookie_dir).unwrap();

    Arc::new(AppState {
        config: AppConfig {
            api_key: TEST_API_KEY.to_string(),
            download_dir,
            public_base_url: String::new(),
            cookie_dir,
            ytdlp_bin: "yt-dlp".to_string(),
            bind_addr: "127.0.0.1:9002".to_string(),
            max_concurrent_info: 8,
            max_concurrent_downloads: 4,
            queue_wait_timeout_secs: 1,
            info_cache_ttl_secs: 120,
            info_cache_max_entries: 64,
            download_ttl_secs: 3600,
        },
        rate_limiter: RateLimiter::default(),
        dns: Arc::new(MockDnsResolver::global_only()),
        ytdlp,
        youtube_info,
        threads,
        instagram,
        bilibili,
        info_semaphore: Arc::new(Semaphore::new(8)),
        download_semaphore: Arc::new(Semaphore::new(4)),
        info_cache: InfoCache::new(Duration::from_secs(120), 64),
        download_cache: InfoCache::new(Duration::from_secs(3600), 64),
        jobs: DownloadJobStore::new(),
        health_cache: RwLock::new(None),
    })
}

fn make_state_with_all(
    temp_dir: &TempDir,
    ytdlp: Arc<dyn YtdlpRunner>,
    threads: Arc<dyn ThreadsFetcher>,
    instagram: Arc<dyn InstagramFetcher>,
    youtube_info: Arc<dyn YoutubeInfoFetcher>,
) -> Arc<AppState> {
    make_state_with_bilibili(
        temp_dir,
        ytdlp,
        threads,
        instagram,
        youtube_info,
        Arc::new(MockBilibiliResolver::passthrough()),
    )
}

fn make_state_with_instagram(
    temp_dir: &TempDir,
    ytdlp: Arc<dyn YtdlpRunner>,
    threads: Arc<dyn ThreadsFetcher>,
    instagram: Arc<dyn InstagramFetcher>,
) -> Arc<AppState> {
    make_state_with_all(
        temp_dir,
        ytdlp,
        threads,
        instagram,
        Arc::new(MockYoutubeInfoFetcher::err("skip in generic tests")),
    )
}

fn make_state(
    temp_dir: &TempDir,
    ytdlp: Arc<dyn YtdlpRunner>,
    threads: Arc<dyn ThreadsFetcher>,
) -> Arc<AppState> {
    make_state_with_instagram(
        temp_dir,
        ytdlp,
        threads,
        Arc::new(MockInstagramFetcher::err("mock instagram error")),
    )
}

async fn json_body(response: axum::response::Response) -> Value {
    let bytes = response.into_body().collect().await.unwrap().to_bytes();
    serde_json::from_slice(&bytes).unwrap()
}

fn post_json(uri: &str, api_key: Option<&str>, xff: Option<&str>, body: Value) -> Request<Body> {
    let mut builder = Request::builder()
        .method("POST")
        .uri(uri)
        .header("content-type", "application/json");
    if let Some(key) = api_key {
        builder = builder.header("x-api-key", key);
    }
    if let Some(ip) = xff {
        builder = builder.header("x-forwarded-for", ip);
    }
    builder.body(Body::from(body.to_string())).unwrap()
}

// --- Error Classifier Tests -------------------------------------------------

#[test]
fn class_error_common_ytdlp_failures() {
    let cases = [
        ("This video is private; login required", "auth-required"),
        ("Please login to access this content", "auth-required"),
        ("Redirected to the login page", "auth-required"),
        ("This private account requires authentication", "auth-required"),
        ("Sign in to confirm your age", "auth-required"),
        ("This content is not available in your country", "geo-restricted"),
        ("The uploader has not made this video available in your country", "geo-restricted"),
        ("This video is DRM protected", "drm-protected"),
        ("Available for registered users only", "auth-required"),
        ("This video is age-restricted; use cookies", "auth-required"),
        ("This video is only available to channel members", "auth-required"),
        ("Video blocked in your country", "geo-restricted"),
        ("Video unavailable", "unavailable"),
        ("This video is no longer available", "unavailable"),
        ("HTTP Error 429: Too Many Requests", "temporarily-unavailable"),
    ];
    for (message, expected) in cases {
        assert_eq!(classify_error(message), expected, "message: {message}");
    }
}

#[test]
fn youtube_bot_challenge_is_not_user_auth() {
    for message in [
        "Sign in to confirm you\u{2019}re not a bot. Use --cookies-from-browser",
        "Sign in to confirm you're not a bot",
        "Sign in to confirm you are not a bot",
    ] {
        assert_eq!(classify_error(message), "bot-challenge");
    }
}

#[tokio::test]
async fn endpoint_error_keeps_status_detail_truncation_and_type() {
    let tmp = TempDir::new().unwrap();
    let long_err = format!("Video unavailable {}", "x".repeat(600));
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_err(&long_err)),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://youtube.com/watch?v=x"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "unavailable");
    assert_eq!(body["detail"].as_str().unwrap().chars().count(), 500);
}

// --- Source Validation (SSRF) Tests -----------------------------------------

#[tokio::test]
async fn accepts_only_public_http_source_urls() {
    let dns = MockDnsResolver::global_only();
    validate_source_url("https://example.com/video", &dns)
        .await
        .unwrap();
    validate_source_url("http://example.com/video", &dns)
        .await
        .unwrap();

    for bad_url in [
        "file:///etc/passwd",
        "https://user:pass@example.com/video",
        "https://localhost/video",
        "https://localhost./video",
        "https://127.0.0.1/video",
        "https://[::1]/video",
        "https://169.254.169.254/latest/meta-data",
        "https://10.0.0.1/video",
        "https://100.64.0.1/video",
        "http://2130706433/",
        "not a url",
    ] {
        assert!(
            validate_source_url(bad_url, &dns).await.is_err(),
            "expected error for {bad_url}"
        );
    }
}

#[tokio::test]
async fn hostname_resolving_to_private_ip_is_rejected() {
    let dns = MockDnsResolver::global_only().with_entry(
        "rebind.example",
        Ok(vec![IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1))]),
    );
    assert!(validate_source_url("https://rebind.example/video", &dns)
        .await
        .is_err());
}

#[tokio::test]
async fn unresolvable_hostname_is_rejected() {
    let dns = MockDnsResolver::global_only().with_entry(
        "nx.example",
        Err("Name unknown".to_string()),
    );
    assert!(validate_source_url("https://nx.example/video", &dns)
        .await
        .is_err());
}

// --- Cookie Routing Tests ---------------------------------------------------

#[test]
fn routes_bilibili_global_tiktok_and_youtube_music() {
    let cases = [
        ("https://www.bilibili.tv/en/video/1", "bilibili"),
        ("https://biliintl.com/video/1", "bilibili"),
        ("https://bili.im/NbJJu0u", "bilibili"),
        ("https://www.bilibili.com/video/BV1xx411c7mD", "bilibili"),
        ("https://www.tiktok.com/@u/video/1", "tiktok"),
        ("https://music.youtube.com/watch?v=x", "youtube"),
    ];
    for (url, expected) in cases {
        assert_eq!(cookie_platform(url), Some(expected));
    }
}

#[test]
fn threads_share_instagram_cookie_session() {
    for url in [
        "https://threads.net/@u/post/x",
        "https://www.threads.com/@u/post/x",
    ] {
        assert_eq!(cookie_platform(url), Some("instagram"));
    }
}

#[test]
fn cookie_routing_uses_hostname_not_substring() {
    assert_eq!(
        cookie_platform("https://youtube.com.evil.test/watch?v=x"),
        None
    );
}

#[test]
fn cookie_args_select_existing_valid_netscape_file_and_ignore_empty() {
    let tmp = TempDir::new().unwrap();
    let valid_cookie = tmp.path().join("tiktok.txt");
    std::fs::write(
        &valid_cookie,
        "# Netscape HTTP Cookie File\n.tiktok.com\tTRUE\t/\tTRUE\t1893456000\tsessionid\tabc\n",
    )
    .unwrap();
    let empty_cookie = tmp.path().join("instagram.txt");
    std::fs::write(&empty_cookie, "").unwrap();
    let header_only_cookie = tmp.path().join("facebook.txt");
    std::fs::write(&header_only_cookie, "# Netscape HTTP Cookie File\n").unwrap();

    assert_eq!(
        cookie_args("https://tiktok.com/@u/video/1", tmp.path()),
        vec![
            "--cookies".to_string(),
            valid_cookie.to_string_lossy().into_owned()
        ]
    );
    assert!(cookie_args("https://instagram.com/reel/abc", tmp.path()).is_empty());
    assert!(cookie_args("https://facebook.com/reel/abc", tmp.path()).is_empty());
    assert!(cookie_args("https://youtube.com/watch?v=1", tmp.path()).is_empty());
}

// --- Metadata & Download Response Tests -------------------------------------

#[test]
fn info_formats_are_deduplicated_capped_and_typed() {
    let mut formats = Vec::new();
    for height in [144, 240, 360, 480, 720, 1080, 1440, 2160, 4320] {
        formats.push(json!({
            "height": height,
            "vcodec": "avc1",
            "acodec": "none",
            "ext": if height == 720 { "webm" } else { "mp4" },
            "filesize": height,
        }));
    }
    formats.push(json!({
        "height": 720,
        "vcodec": "avc1",
        "acodec": "none",
        "ext": "webm",
        "filesize": 9999,
    }));
    formats.push(json!({
        "vcodec": "none",
        "acodec": "opus",
        "ext": "webm",
    }));

    let resp = build_info_response(&json!({"title": "x", "formats": formats}));
    let list = resp["formats"].as_array().unwrap();
    assert_eq!(list.len(), 8);

    let heights: std::collections::HashSet<i64> =
        list.iter().map(|i| i["height"].as_i64().unwrap()).collect();
    assert_eq!(heights.len(), 8);

    let item = list.iter().find(|i| i["height"] == 720).unwrap();
    assert_eq!(item["ext"], "webm");
    assert_eq!(item["extension"], ".webm");
    assert_eq!(item["mediaKind"], "video");
    assert_eq!(item["contentType"], "video/webm");
    assert_eq!(item["filesize"], 9999);
    assert_eq!(resp["audio"]["extension"], ".mp3");
    assert_eq!(resp["audio"]["mediaKind"], "audio");
    assert_eq!(resp["audio"]["contentType"], "audio/mpeg");
}

#[test]
fn invalid_public_base_url_keeps_relative_compatibility() {
    let resp = download_response("tunnel", "/files/a.mp4", "x", "x.mp4", "javascript:alert(1)");
    assert_eq!(resp["url"], "/files/a.mp4");
}

#[test]
fn download_metadata_and_public_base_url() {
    let resp = download_response(
        "tunnel",
        "/files/a.mp3",
        "track",
        "track.mp3",
        "https://media.example/base/?redirect=bad",
    );
    assert_eq!(resp["url"], "https://media.example/base/files/a.mp3");
    assert_eq!(resp["extension"], ".mp3");
    assert_eq!(resp["mediaKind"], "audio");
    assert_eq!(resp["contentType"], "audio/mpeg");
}

#[test]
fn relative_tunnel_url_stays_relative_without_public_base() {
    let resp = download_response("tunnel", "/files/a.mp4", "x", "x.mp4", "");
    assert_eq!(resp["url"], "/files/a.mp4");
}

#[tokio::test]
async fn direct_download_reports_selected_extension() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok(
            "https://cdn.example/video.webm|@@|clip|@@|webm\n",
        )),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://example.com/video", "quality": "720"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(body["status"], "redirect");
    assert_eq!(body["filename"], "clip.webm");
    assert_eq!(body["extension"], ".webm");
    assert_eq!(body["contentType"], "video/webm");
}

#[tokio::test]
async fn multiple_direct_urls_fall_back_to_server_merge_and_stream_file() {
    let tmp = TempDir::new().unwrap();
    let call_counter = Arc::new(AtomicUsize::new(0));
    let counter_clone = call_counter.clone();

    let runner = MockYtdlpRunner::from_fn(move |args, _| {
        let step = counter_clone.fetch_add(1, Ordering::SeqCst);
        if step == 0 {
            // Multiple URLs returned -> must fall back to _download_merged.
            Ok(YtdlpOutput {
                stdout: "https://cdn.example/video\nhttps://cdn.example/audio|@@|clip|@@|mp4\n"
                    .to_string(),
                stderr: String::new(),
            })
        } else {
            // Find `-o <dir>/<token>.%(ext)s` and materialize merged MP4.
            let o_idx = args.iter().position(|a| a == "-o").unwrap();
            let tmpl = &args[o_idx + 1];
            let actual = PathBuf::from(tmpl.replace("%(ext)s", "mp4"));
            std::fs::write(&actual, b"merged-mp4-bytes").unwrap();
            Ok(YtdlpOutput {
                stdout: format!("clip|@@|{}", actual.display()),
                stderr: String::new(),
            })
        }
    });

    let state = make_state(&tmp, Arc::new(runner), Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let resp = app
        .clone()
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://example.com/video", "quality": "720"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(call_counter.load(Ordering::SeqCst), 2);
    assert_eq!(body["status"], "tunnel");
    let file_url = body["url"].as_str().unwrap().to_string();
    assert!(file_url.starts_with("/files/") && file_url.ends_with(".mp4"));

    // Stream served file via /files/{filename}.
    let file_resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(&file_url)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(file_resp.status(), StatusCode::OK);
    assert_eq!(
        file_resp.headers().get("content-type").unwrap(),
        "video/mp4"
    );
    let bytes = file_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(bytes.as_ref(), b"merged-mp4-bytes");
}

#[tokio::test]
async fn youtube_forces_server_side_merge_and_audio_cleans_up_on_error() {
    let tmp = TempDir::new().unwrap();
    let runner = MockYtdlpRunner::from_fn(move |args, _| {
        let o_idx = args.iter().position(|a| a == "-o").unwrap();
        let tmpl = &args[o_idx + 1];
        let partial = PathBuf::from(tmpl.replace("%(ext)s", "webm"));
        std::fs::write(&partial, b"partial-temp").unwrap();
        Err("ffmpeg postprocessing failed".to_string())
    });

    let state = make_state(&tmp, Arc::new(runner), Arc::new(MockThreadsFetcher::ok("")));
    let download_dir = state.config.download_dir.clone();
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://youtube.com/watch?v=abc", "mode": "audio"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    // Partial files must be unlinked on failure.
    assert_eq!(std::fs::read_dir(&download_dir).unwrap().count(), 0);
}

#[tokio::test]
async fn invalid_quality_is_typed_unavailable() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://example.com/video", "quality": "9;9"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "unavailable");
}

// --- Threads Extractor Tests ------------------------------------------------

#[tokio::test]
async fn validates_public_threads_hosts_at_url_boundary() {
    let dns = MockDnsResolver::global_only();
    for ok_url in [
        "https://threads.net/@u/post/abc",
        "https://www.threads.com/@u/post/abc",
        "https://threads.net/@u/t/abc",
        "https://www.threads.com/t/abc",
    ] {
        validate_threads_url(ok_url, &dns).await.unwrap();
    }
    assert_eq!(
        extract_threads_shortcode("https://www.threads.com/t/Dgps-VkkfXs").as_deref(),
        Some("Dgps-VkkfXs")
    );
    assert_eq!(
        extract_threads_shortcode("https://threads.net/@zuck/post/Dgps-VkkfXs").as_deref(),
        Some("Dgps-VkkfXs")
    );

    for bad_url in [
        "http://threads.net/@u/post/abc",
        "https://threads.net.evil.test/@u/post/abc",
        "https://user:pass@threads.net/@u/post/abc",
        "https://threads.net:444/@u/post/abc",
        "https://threads.net/",
        "https://threads.net/login",
        "https://private.example/post/abc",
    ] {
        assert!(
            validate_threads_url(bad_url, &dns).await.is_err(),
            "expected error for {bad_url}"
        );
    }
}

#[tokio::test]
async fn threads_redirect_validator_rejects_non_threads_hosts() {
    let dns = MockDnsResolver::global_only();
    let base = Url::parse("https://threads.net/@u/post/abc").unwrap();
    let next = HttpThreadsFetcher::validate_redirect_target("https://private.example/post/abc", &base)
        .unwrap();
    assert!(validate_threads_url(&next, &dns).await.is_err());
}

#[test]
fn threads_html_parser_caps_media_at_eight() {
    let carousel: Vec<Value> = (0..100)
        .map(|i| json!({"image_url": format!("https://cdn.example/{i}.jpg")}))
        .collect();
    let html = format!(
        r#"<script type="application/json">{}</script>"#,
        json!({"carousel": carousel})
    );
    let parsed = parse_threads_html(&html);
    assert!(parsed.media.len() <= 8);
}

#[test]
fn open_graph_media_kind_does_not_depend_on_url_extension() {
    let parsed = parse_threads_html(
        r#"<meta property="og:video" content="https://cdn.example/asset?id=v"><meta property="og:image" content="https://cdn.example/asset?id=i">"#,
    );
    let kinds: Vec<&str> = parsed.media.iter().map(|m| m.media_kind.as_str()).collect();
    assert_eq!(kinds, vec!["video", "image"]);
}

#[test]
fn hydration_video_precedes_thumbnail_without_og_video() {
    let payload = json!({
        "video_versions": [{"url": "https://cdn.example/asset?id=video"}],
        "image_versions2": {"candidates": [{"url": "https://cdn.example/asset?id=image"}]}
    });
    let html = format!(
        r#"<meta property="og:image" content="https://cdn.example/thumb"><script type="application/json">{payload}</script>"#
    );
    let parsed = parse_threads_html(&html);
    assert_eq!(parsed.media[0].media_kind, "video");
    assert_eq!(parsed.media[0].extension, ".mp4");
    assert_eq!(parsed.media[1].media_kind, "image");
    assert_eq!(parsed.media[1].extension, ".jpg");
}

#[test]
fn parses_open_graph_and_hydration_media_offline() {
    let parsed = parse_threads_html(THREADS_HTML);
    assert_eq!(parsed.title, "Public thread");
    assert_eq!(parsed.description, "A public post");
    assert_eq!(parsed.thumbnail, "https://cdn.example/thumb.jpg");

    let pairs: Vec<(&str, &str)> = parsed
        .media
        .iter()
        .map(|m| (m.url.as_str(), m.media_kind.as_str()))
        .collect();
    assert_eq!(
        pairs,
        vec![
            ("https://cdn.example/video.mp4", "video"),
            ("https://cdn.example/alternate.mp4", "video"),
            ("https://cdn.example/thumb.jpg", "image"),
            ("https://cdn.example/photo.jpg", "image"),
            ("https://cdn.example/alternate.jpg", "image"),
        ]
    );
}

#[test]
fn targets_specific_threads_post_node_and_picks_highest_resolution_video_and_carousel() {
    let payload = json!({
        "posts": [
            {
                "code": "OTHER_REPLY",
                "image_versions2": {
                    "candidates": [{"url": "https://cdn.example/unrelated-reply.jpg", "width": 1000, "height": 1000}]
                }
            },
            {
                "code": "TARGET123",
                "caption": {"text": "Post caption"},
                "video_versions": [
                    {"url": "https://cdn.example/low.mp4", "width": 360, "height": 640},
                    {"url": "https://cdn.example/hd.mp4", "width": 720, "height": 1280}
                ],
                "image_versions2": {
                    "candidates": [{"url": "https://cdn.example/cover.jpg", "width": 720, "height": 1280}]
                }
            },
            {
                "code": "CAROUSEL456",
                "carousel_media": [
                    {
                        "video_versions": [{"url": "https://cdn.example/slide1.mp4", "width": 720, "height": 720}]
                    },
                    {
                        "image_versions2": {
                            "candidates": [
                                {"url": "https://cdn.example/slide2-sm.jpg", "width": 320, "height": 320},
                                {"url": "https://cdn.example/slide2-lg.jpg", "width": 1080, "height": 1080}
                            ]
                        }
                    }
                ]
            }
        ]
    });
    let html = format!(r#"<script type="application/json">{payload}</script>"#);

    let single = parse_threads_html_for_code(&html, Some("TARGET123"));
    assert_eq!(single.media.len(), 1);
    assert_eq!(single.media[0].url, "https://cdn.example/hd.mp4");
    assert_eq!(single.media[0].media_kind, "video");
    assert_eq!(single.description, "Post caption");

    let carousel = parse_threads_html_for_code(&html, Some("CAROUSEL456"));
    assert_eq!(carousel.media.len(), 2);
    assert_eq!(carousel.media[0].url, "https://cdn.example/slide1.mp4");
    assert_eq!(carousel.media[0].media_kind, "video");
    assert_eq!(carousel.media[1].url, "https://cdn.example/slide2-lg.jpg");
    assert_eq!(carousel.media[1].media_kind, "image");
}

#[tokio::test]
async fn threads_info_uses_public_extractor_without_ytdlp() {
    let tmp = TempDir::new().unwrap();
    let runner = MockYtdlpRunner::returning_ok("{}");
    let calls = runner.calls.clone();
    let state = make_state(
        &tmp,
        Arc::new(runner),
        Arc::new(MockThreadsFetcher::ok(THREADS_HTML)),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://threads.net/@u/post/abc"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(calls.load(Ordering::SeqCst), 0);
    let body = json_body(resp).await;
    assert_eq!(body["status"], "ok");
    assert_eq!(body["experimentalExtractor"], "threads-public");
    assert_eq!(body["formats"][0]["extension"], ".mp4");
    assert_eq!(body["formats"][0]["quality"], "Video 1");
    assert_eq!(body["formats"][0]["height"], 1);
    assert_eq!(body["formats"][1]["mediaKind"], "video");
    assert_eq!(body["formats"][2]["mediaKind"], "image");
}

#[tokio::test]
async fn threads_download_returns_selected_and_default_public_media() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok(THREADS_HTML)),
    );
    let app = build_router(state);

    // Selected index 3
    let resp3 = app
        .clone()
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://threads.com/@u/post/abc", "quality": "3"}),
        ))
        .await
        .unwrap();
    let body3 = json_body(resp3).await;
    assert_eq!(body3["url"], "https://cdn.example/thumb.jpg");
    assert_eq!(body3["mediaKind"], "image");

    // Default quality (720 -> index 0)
    let resp1 = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://threads.com/@u/post/abc"}),
        ))
        .await
        .unwrap();
    let body1 = json_body(resp1).await;
    assert_eq!(body1["status"], "redirect");
    assert_eq!(body1["url"], "https://cdn.example/video.mp4");
    assert_eq!(body1["mediaKind"], "video");
    assert_eq!(body1["contentType"], "video/mp4");
}

#[tokio::test]
async fn threads_invalid_media_selection_is_typed_unavailable() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok(THREADS_HTML)),
    );
    let app = build_router(state);

    for bad_quality in ["99", "0"] {
        let resp = app
            .clone()
            .oneshot(post_json(
                "/download",
                Some(TEST_API_KEY),
                Some("10.8.0.1"),
                json!({"url": "https://threads.net/@u/post/abc", "quality": bad_quality}),
            ))
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
        let body = json_body(resp).await;
        assert_eq!(body["errorType"], "unavailable");
    }
}

#[tokio::test]
async fn threads_fetch_failure_is_typed_temporarily_unavailable() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::err("Threads fetch failed")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://threads.net/@u/post/abc"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "temporarily-unavailable");
}

#[tokio::test]
async fn threads_oversized_response_is_rejected() {
    let dns = MockDnsResolver::global_only();
    let fetcher = MockThreadsFetcher::err("Threads response too large");
    let err = extract_threads("https://threads.net/@u/post/abc", &dns, &fetcher)
        .await
        .unwrap_err();
    assert!(err.contains("Threads temporarily unavailable"));
    assert!(err.contains("too large"));
}

// --- Auth, Rate Limiting, Health & /files Security Tests --------------------

#[tokio::test]
async fn missing_or_wrong_api_key_returns_401() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("{}")),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    let missing = app
        .clone()
        .oneshot(post_json(
            "/info",
            None,
            Some("10.8.0.1"),
            json!({"url": "https://example.com/v"}),
        ))
        .await
        .unwrap();
    assert_eq!(missing.status(), StatusCode::UNAUTHORIZED);
    assert_eq!(json_body(missing).await["detail"], "Invalid API key");

    let wrong = app
        .oneshot(post_json(
            "/download",
            Some("wrong-key"),
            Some("10.8.0.1"),
            json!({"url": "https://example.com/v"}),
        ))
        .await
        .unwrap();
    assert_eq!(wrong.status(), StatusCode::UNAUTHORIZED);
    assert_eq!(json_body(wrong).await["detail"], "Invalid API key");
}

#[tokio::test]
async fn rate_limiting_is_enforced_per_ip_via_xff() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok(r#"{"title":"t","formats":[]}"#)),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    for _ in 0..40 {
        let ok = app
            .clone()
            .oneshot(post_json(
                "/info",
                Some(TEST_API_KEY),
                Some("198.51.100.10"),
                json!({"url": "https://example.com/v"}),
            ))
            .await
            .unwrap();
        assert_eq!(ok.status(), StatusCode::OK);
    }

    let throttled = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("198.51.100.10"),
            json!({"url": "https://example.com/v"}),
        ))
        .await
        .unwrap();
    assert_eq!(throttled.status(), StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(
        json_body(throttled).await["detail"],
        "Terlalu banyak permintaan, coba lagi nanti"
    );

    // Separate client IP remains unthrottled.
    let other_ip = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("198.51.100.11"),
            json!({"url": "https://example.com/v"}),
        ))
        .await
        .unwrap();
    assert_eq!(other_ip.status(), StatusCode::OK);
}

#[tokio::test]
async fn youtube_nocookie_forces_server_side_merge() {
    let tmp = TempDir::new().unwrap();
    let runner = MockYtdlpRunner::from_fn(move |args, _| {
        assert!(args.iter().any(|a| a == "--merge-output-format"));
        let o_idx = args.iter().position(|a| a == "-o").unwrap();
        let tmpl = &args[o_idx + 1];
        let actual = PathBuf::from(tmpl.replace("%(ext)s", "mp4"));
        std::fs::write(&actual, b"nocookie-mp4").unwrap();
        Ok(YtdlpOutput {
            stdout: format!("Embed Clip|@@|{}", actual.display()),
            stderr: String::new(),
        })
    });

    let state = make_state(&tmp, Arc::new(runner), Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.12"),
            json!({"url": "https://www.youtube-nocookie.com/embed/abc", "quality": "720p"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(body["status"], "tunnel");
    assert_eq!(body["filename"], "Embed Clip.mp4");
}

#[tokio::test]
async fn files_endpoint_enforces_uuid_whitelist_and_serves_valid_media() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let dir = state.config.download_dir.clone();
    let valid_mp3 = "0123456789abcdef0123456789abcdef.mp3";
    let empty_mp4 = "fedcba9876543210fedcba9876543210.mp4";
    std::fs::write(dir.join(valid_mp3), b"mp3-bytes").unwrap();
    std::fs::write(dir.join(empty_mp4), b"").unwrap();
    std::fs::write(dir.join("not-a-uuid.mp4"), b"nope").unwrap();

    let app = build_router(state);

    for bad_path in [
        "/files/../secret.mp4",
        "/files/not-a-uuid.mp4",
        &format!("/files/{empty_mp4}"),
        "/files/0123456789abcdef0123456789abcdef.txt",
    ] {
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(bad_path)
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::NOT_FOUND, "path: {bad_path}");
    }

    let ok_resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!("/files/{valid_mp3}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(ok_resp.status(), StatusCode::OK);
    assert_eq!(ok_resp.headers().get("content-type").unwrap(), "audio/mpeg");
    let body = ok_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(body.as_ref(), b"mp3-bytes");
}

#[tokio::test]
async fn health_endpoint_works_without_api_key() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri("/health")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(body["status"], "ok");
    assert_eq!(body["ytdlp_version"], "2026.01.01");
    assert_eq!(body["ffmpeg_available"], true);
    assert_eq!(body["deno_available"], true);
    assert_eq!(body["active_downloads"], 0);
    assert_eq!(body["max_concurrent_downloads"], 4);
}

// --- Hardening, Concurrency, Cache, Range & HLS Tests -----------------------

#[test]
fn extended_platform_cookie_routes_and_instagram_wait_error() {
    assert_eq!(
        cookie_platform("https://www.youtube-nocookie.com/embed/abc"),
        Some("youtube")
    );
    assert_eq!(cookie_platform("https://instagr.am/p/xyz"), Some("instagram"));
    assert_eq!(cookie_platform("https://fb.com/watch/?v=1"), Some("facebook"));
    assert_eq!(cookie_platform("https://b23.tv/abc123"), Some("bilibili"));

    assert_eq!(
        classify_error("Instagram API: Please wait a few minutes before you try again."),
        "temporarily-unavailable"
    );
    assert!(is_manifest_stream_url("https://video.twimg.com/ext_tw_video/1/pu/pl/master.m3u8?tag=12"));
    assert!(is_manifest_stream_url("https://cdn.example/stream/manifest.mpd"));
    assert!(!is_manifest_stream_url("https://cdn.example/video.mp4"));
    assert_eq!(sanitize_title("  Hello\r\n\tWorld  ", "fallback"), "Hello World");
}

#[tokio::test]
async fn hls_manifest_direct_url_falls_back_to_server_merge() {
    let tmp = TempDir::new().unwrap();
    let calls = Arc::new(AtomicUsize::new(0));
    let calls_ref = calls.clone();

    let runner = MockYtdlpRunner::from_fn(move |args, _| {
        let step = calls_ref.fetch_add(1, Ordering::SeqCst);
        if step == 0 {
            Ok(YtdlpOutput {
                stdout: "https://video.twimg.com/ext/pl/master.m3u8?tag=12|@@|tweet clip|@@|mp4\n"
                    .to_string(),
                stderr: String::new(),
            })
        } else {
            let o_idx = args.iter().position(|a| a == "-o").unwrap();
            let tmpl = &args[o_idx + 1];
            let actual = PathBuf::from(tmpl.replace("%(ext)s", "mp4"));
            std::fs::write(&actual, b"remuxed-mp4").unwrap();
            Ok(YtdlpOutput {
                stdout: format!("tweet clip|@@|{}", actual.display()),
                stderr: String::new(),
            })
        }
    });

    let state = make_state(&tmp, Arc::new(runner), Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.5"),
            json!({"url": "https://x.com/user/status/123", "quality": "720"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(calls.load(Ordering::SeqCst), 2);
    assert_eq!(body["status"], "tunnel");
    assert_eq!(body["filename"], "tweet clip.mp4");
}

#[tokio::test]
async fn info_cache_avoids_duplicate_ytdlp_and_does_not_cache_errors() {
    let tmp = TempDir::new().unwrap();
    let calls = Arc::new(AtomicUsize::new(0));
    let calls_ref = calls.clone();

    let runner = MockYtdlpRunner::from_fn(move |_, _| {
        let idx = calls_ref.fetch_add(1, Ordering::SeqCst);
        if idx == 0 {
            Err("Video unavailable".to_string())
        } else {
            Ok(YtdlpOutput {
                stdout: r#"{"title":"Cached Video","formats":[]}"#.to_string(),
                stderr: String::new(),
            })
        }
    });

    let state = make_state(&tmp, Arc::new(runner), Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    // 1st call fails -> must NOT be cached
    let err_resp = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.6"),
            json!({"url": "https://youtube.com/watch?v=cache1"}),
        ))
        .await
        .unwrap();
    assert_eq!(err_resp.status(), StatusCode::INTERNAL_SERVER_ERROR);

    // 2nd call succeeds and populates cache
    let ok1 = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.6"),
            json!({"url": "https://youtube.com/watch?v=cache1"}),
        ))
        .await
        .unwrap();
    assert_eq!(ok1.status(), StatusCode::OK);
    assert_eq!(json_body(ok1).await["title"], "Cached Video");

    // 3rd call hits cache -> yt-dlp run count stays 2
    let ok2 = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.6"),
            json!({"url": "https://youtube.com/watch?v=cache1"}),
        ))
        .await
        .unwrap();
    assert_eq!(ok2.status(), StatusCode::OK);
    assert_eq!(json_body(ok2).await["title"], "Cached Video");
    assert_eq!(calls.load(Ordering::SeqCst), 2);
}

#[tokio::test]
async fn concurrency_saturation_returns_503_temporarily_unavailable() {
    let tmp = TempDir::new().unwrap();
    let mut state_inner = Arc::try_unwrap(make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
    ))
    .ok()
    .unwrap();
    state_inner.config.queue_wait_timeout_secs = 1;
    let permit = state_inner.download_semaphore.clone().acquire_many_owned(4).await.unwrap();
    let app = build_router(Arc::new(state_inner));

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.7"),
            json!({"url": "https://example.com/video", "quality": "720"}),
        ))
        .await
        .unwrap();

    drop(permit);
    assert_eq!(resp.status(), StatusCode::SERVICE_UNAVAILABLE);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "temporarily-unavailable");
}

#[tokio::test]
async fn files_endpoint_supports_http_range_requests_and_416() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let webm_name = "0123456789abcdef0123456789abcdef.webm";
    std::fs::write(state.config.download_dir.join(webm_name), b"0123456789abcdef").unwrap();
    let app = build_router(state);

    // Partial slice 0-3
    let r1 = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!("/files/{webm_name}"))
                .header("range", "bytes=0-3")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(r1.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(r1.headers().get("content-type").unwrap(), "video/webm");
    assert_eq!(r1.headers().get("accept-ranges").unwrap(), "bytes");
    assert_eq!(r1.headers().get("content-range").unwrap(), "bytes 0-3/16");
    assert_eq!(r1.headers().get("content-length").unwrap(), "4");
    assert_eq!(r1.into_body().collect().await.unwrap().to_bytes().as_ref(), b"0123");

    // Suffix -4
    let r2 = app
        .clone()
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!("/files/{webm_name}"))
                .header("range", "bytes=-4")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(r2.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(r2.headers().get("content-range").unwrap(), "bytes 12-15/16");
    assert_eq!(r2.into_body().collect().await.unwrap().to_bytes().as_ref(), b"cdef");

    // Out-of-bounds range -> 416
    let r3 = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(format!("/files/{webm_name}"))
                .header("range", "bytes=100-200")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(r3.status(), StatusCode::RANGE_NOT_SATISFIABLE);
    assert_eq!(r3.headers().get("content-range").unwrap(), "bytes */16");
}

#[tokio::test]
async fn rate_limiter_evicts_expired_buckets_and_sweep_removes_stale_files() {
    let limiter = RateLimiter::default();
    assert!(limiter.check("1.1.1.1", "info", 5, 0));
    assert_eq!(limiter.len(), 1);
    limiter.prune_stale();
    assert_eq!(limiter.len(), 0);

    let tmp = TempDir::new().unwrap();
    let old_file = tmp.path().join("old.part");
    std::fs::write(&old_file, b"stale").unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;
    let removed = sweep_expired_downloads(tmp.path(), Duration::from_millis(20)).await;
    assert_eq!(removed, 1);
    assert!(!old_file.exists());
}

#[tokio::test]
async fn client_ip_extraction_prefers_verified_proxy_headers_and_ipv6_ssrf_blocks_6to4() {
    let mut headers = HeaderMap::new();
    headers.insert("x-forwarded-for", "203.0.113.10, 172.64.10.5".parse().unwrap());
    headers.insert("x-real-client-ip", "198.51.100.42".parse().unwrap());
    assert_eq!(
        extract_client_ip(&headers, Some("127.0.0.1:4567".parse::<SocketAddr>().unwrap())),
        "198.51.100.42"
    );

    // Non-loopback peer must not trust spoofed headers
    assert_eq!(
        extract_client_ip(&headers, Some("192.0.2.9:4567".parse::<SocketAddr>().unwrap())),
        "192.0.2.9"
    );

    let dns = MockDnsResolver::global_only();
    for bad in [
        "https://[2002:7f00:0001::1]/video",
        "https://[::ffff:127.0.0.1]/video",
    ] {
        assert!(validate_source_url(bad, &dns).await.is_err(), "expected {bad} rejected");
    }
}

#[tokio::test]
async fn health_caches_tool_checks_and_cors_restricts_origin() {
    struct CountingRunner(Arc<AtomicUsize>);
    #[async_trait]
    impl YtdlpRunner for CountingRunner {
        async fn run(&self, _args: &[String], _timeout_secs: u64) -> Result<YtdlpOutput, String> {
            Ok(YtdlpOutput {
                stdout: String::new(),
                stderr: String::new(),
            })
        }
        async fn version(&self) -> String {
            self.0.fetch_add(1, Ordering::SeqCst);
            "2026.02.01".to_string()
        }
    }

    let tmp = TempDir::new().unwrap();
    let calls = Arc::new(AtomicUsize::new(0));
    let state = make_state(
        &tmp,
        Arc::new(CountingRunner(calls.clone())),
        Arc::new(MockThreadsFetcher::ok("")),
    );
    let app = build_router(state);

    for _ in 0..3 {
        let resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri("/health")
                    .header("origin", "https://evil.example")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert!(resp.headers().get("access-control-allow-credentials").is_none());
    }

    assert_eq!(calls.load(Ordering::SeqCst), 1);
}

#[tokio::test]
async fn instagram_info_and_download_fall_back_to_ssr_with_netscape_cookies() {
    let tmp = TempDir::new().unwrap();
    let html = r#"
    <html><head><title>Instagram</title></head><body>
    <script type="application/json">{"data":{"code":"BsOGulcndj-","caption":{"text":"Sample IG carousel"},"carousel_media":[{"video_versions":[{"width":720,"height":1280,"url":"https://scontent.cdninstagram.com/reel1.mp4"}]},{"image_versions2":{"candidates":[{"width":1080,"height":1080,"url":"https://scontent.cdninstagram.com/photo2.jpg"}]}}]}}</script>
    </body></html>"#;

    let ig_fetcher = Arc::new(MockInstagramFetcher::ok(html));
    let seen_cookies = ig_fetcher.seen_cookies.clone();

    let state = make_state_with_instagram(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_err(
            "ERROR: [Instagram] BsOGulcndj-: No video formats found!",
        )),
        Arc::new(MockThreadsFetcher::ok("")),
        ig_fetcher,
    );
    std::fs::write(
        state.config.cookie_dir.join("instagram.txt"),
        "# Netscape HTTP Cookie File\n.instagram.com\tTRUE\t/\tTRUE\t1900000000\tsessionid\tsess99\n.instagram.com\tTRUE\t/\tTRUE\t1900000000\tds_user_id\t12345\n",
    )
    .unwrap();

    let app = build_router(state);

    let info_resp = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://www.instagram.com/p/BsOGulcndj-/"}),
        ))
        .await
        .unwrap();
    assert_eq!(info_resp.status(), StatusCode::OK);
    let info_body = json_body(info_resp).await;
    assert_eq!(info_body["experimentalExtractor"], "instagram-ssr");
    assert_eq!(info_body["formats"][0]["mediaKind"], "video");
    assert_eq!(info_body["formats"][1]["mediaKind"], "image");

    let recorded = seen_cookies.lock().unwrap().clone();
    assert_eq!(recorded, vec![Some("sessionid=sess99; ds_user_id=12345".to_string())]);

    let dl_indexed = app
        .clone()
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://www.instagram.com/p/BsOGulcndj-/", "quality": "2"}),
        ))
        .await
        .unwrap();
    assert_eq!(dl_indexed.status(), StatusCode::OK);
    let body2 = json_body(dl_indexed).await;
    assert_eq!(body2["status"], "redirect");
    assert_eq!(body2["url"], "https://scontent.cdninstagram.com/photo2.jpg");
    assert_eq!(body2["extension"], ".jpg");

    let dl_default = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://www.instagram.com/p/BsOGulcndj-/", "quality": "1080"}),
        ))
        .await
        .unwrap();
    assert_eq!(dl_default.status(), StatusCode::OK);
    let body_default = json_body(dl_default).await;
    assert_eq!(body_default["status"], "redirect");
    assert_eq!(body_default["url"], "https://scontent.cdninstagram.com/reel1.mp4");
    assert_eq!(body_default["extension"], ".mp4");
}

#[tokio::test]
async fn instagram_ssr_login_gate_maps_to_auth_required() {
    let tmp = TempDir::new().unwrap();
    let state = make_state_with_instagram(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_err("HTTP Error 400: Bad Request")),
        Arc::new(MockThreadsFetcher::ok("")),
        Arc::new(MockInstagramFetcher::ok("<html><body>login_required</body></html>")),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.1"),
            json!({"url": "https://www.instagram.com/reel/Private1234/"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "auth-required");
}

#[tokio::test]
async fn info_and_download_trim_whitespace_around_url() {
    let tmp = TempDir::new().unwrap();
    let runner = Arc::new(MockYtdlpRunner::returning_ok(
        r#"{"title":"Upin & Ipin","formats":[{"height":720,"ext":"mp4"}]}"#,
    ));
    let recorded = runner.recorded_args.clone();
    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.2"),
            json!({"url": "  https://youtu.be/X4OW-LJW7jk  "}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let calls = recorded.lock().unwrap().clone();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].last().unwrap(), "https://youtu.be/X4OW-LJW7jk");
}

#[tokio::test]
async fn instagram_share_url_resolves_before_extraction_on_info_and_download() {
    let tmp = TempDir::new().unwrap();
    let html = r#"
    <html><head><title>Instagram</title></head><body>
    <script type="application/json">{"data":{"code":"C8v_5t5S7X-","caption":{"text":"Shared IG reel"},"video_versions":[{"width":720,"height":1280,"url":"https://scontent.cdninstagram.com/shared.mp4"}]}}</script>
    </body></html>"#;

    let ig_fetcher = Arc::new(
        MockInstagramFetcher::ok(html)
            .with_share_result(Ok("https://www.instagram.com/reel/C8v_5t5S7X-/".to_string())),
    );
    let runner = Arc::new(MockYtdlpRunner::returning_err(
        "ERROR: [Instagram] C8v_5t5S7X-: No video formats found!",
    ));
    let recorded = runner.recorded_args.clone();
    let state = make_state_with_instagram(
        &tmp,
        runner,
        Arc::new(MockThreadsFetcher::ok("")),
        ig_fetcher,
    );
    let app = build_router(state);

    let info_resp = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.3"),
            json!({"url": "https://www.instagram.com/share/BAABC12345"}),
        ))
        .await
        .unwrap();
    assert_eq!(info_resp.status(), StatusCode::OK);
    let info_body = json_body(info_resp).await;
    assert_eq!(info_body["experimentalExtractor"], "instagram-ssr");
    assert_eq!(info_body["title"], "Shared IG reel");

    let dl_resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.3"),
            json!({"url": "https://www.instagram.com/share/BAABC12345", "quality": "1"}),
        ))
        .await
        .unwrap();
    assert_eq!(dl_resp.status(), StatusCode::OK);
    let dl_body = json_body(dl_resp).await;
    assert_eq!(dl_body["status"], "redirect");
    assert_eq!(dl_body["url"], "https://scontent.cdninstagram.com/shared.mp4");

    let calls = recorded.lock().unwrap().clone();
    assert_eq!(calls.len(), 1);
    assert_eq!(
        calls[0].last().unwrap(),
        "https://www.instagram.com/reel/C8v_5t5S7X-/"
    );
}

#[tokio::test]
async fn instagram_share_redirect_to_login_maps_to_auth_required() {
    let tmp = TempDir::new().unwrap();
    let ig_fetcher = Arc::new(
        MockInstagramFetcher::err("unused")
            .with_share_result(Err("Instagram login required".to_string())),
    );
    let state = make_state_with_instagram(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok("")),
        ig_fetcher,
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.4"),
            json!({"url": "https://www.instagram.com/share/Private99"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    let body = json_body(resp).await;
    assert_eq!(body["errorType"], "auth-required");
}

#[tokio::test]
async fn ytdlp_uses_disposable_cookie_copy_without_mutating_canonical_file() {
    let tmp = TempDir::new().unwrap();
    let cookie_content = "# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t1900000000\tLOGIN_INFO\tsecret123\n";
    let captured_cookie_path = Arc::new(Mutex::new(None::<PathBuf>));
    let captured_ref = captured_cookie_path.clone();
    let canonical_cookie_path_holder = Arc::new(Mutex::new(None::<PathBuf>));
    let canonical_ref = canonical_cookie_path_holder.clone();

    let runner = Arc::new(MockYtdlpRunner::from_fn(move |args, _| {
        let idx = args
            .iter()
            .position(|a| a == "--cookies")
            .expect("--cookies arg present");
        let passed_path = PathBuf::from(&args[idx + 1]);
        let canonical = canonical_ref.lock().unwrap().clone().unwrap();
        assert_ne!(passed_path, canonical);
        let content = std::fs::read_to_string(&passed_path).unwrap();
        assert!(content.contains("LOGIN_INFO\tsecret123"));
        std::fs::write(&passed_path, "corrupted").unwrap();
        *captured_ref.lock().unwrap() = Some(passed_path);
        Ok(YtdlpOutput {
            stdout: r#"{"title":"Protected Video","formats":[{"height":720,"ext":"mp4"}]}"#.to_string(),
            stderr: String::new(),
        })
    }));

    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    let canonical_cookie = state.config.cookie_dir.join("youtube.txt");
    std::fs::write(&canonical_cookie, cookie_content).unwrap();
    *canonical_cookie_path_holder.lock().unwrap() = Some(canonical_cookie.clone());

    let app = build_router(state);
    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.5"),
            json!({"url": "https://youtu.be/X4OW-LJW7jk"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(
        std::fs::read_to_string(&canonical_cookie).unwrap(),
        cookie_content
    );
    let used_temp = captured_cookie_path.lock().unwrap().clone().unwrap();
    assert!(!used_temp.exists());
}

struct CookieAwareThreadsFetcher {
    unauth_html: String,
    auth_html: String,
    seen_cookies: Arc<Mutex<Vec<Option<String>>>>,
}

#[async_trait]
impl ThreadsFetcher for CookieAwareThreadsFetcher {
    async fn fetch_html(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String> {
        self.fetch_html_with_cookies(url, None, dns).await
    }

    async fn fetch_html_with_cookies(
        &self,
        _url: &str,
        cookie_header: Option<&str>,
        _dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        self.seen_cookies
            .lock()
            .unwrap()
            .push(cookie_header.map(str::to_string));
        if cookie_header.is_some() {
            Ok(self.auth_html.clone())
        } else {
            Ok(self.unauth_html.clone())
        }
    }
}

#[tokio::test]
async fn threads_validator_accepts_encoded_handles_post_share_and_mobile_hosts() {
    let dns = MockDnsResolver::global_only();
    for ok_url in [
        "https://www.threads.com/%40zuck/post/Dgps-VkkfXs",
        "https://www.threads.com/post/Dgps-VkkfXs",
        "https://www.threads.com/zuck/post/Dgps-VkkfXs",
        "https://m.threads.com/@zuck/post/Dgps-VkkfXs",
        "https://m.threads.net/t/Dgps-VkkfXs",
        "https://www.threads.com/share/Abc123",
    ] {
        validate_threads_url(ok_url, &dns).await.unwrap();
    }

    assert_eq!(
        extract_threads_shortcode("https://www.threads.com/%40zuck/post/Dgps-VkkfXs").as_deref(),
        Some("Dgps-VkkfXs")
    );
    assert_eq!(
        extract_threads_shortcode("https://www.threads.com/post/Dgps-VkkfXs").as_deref(),
        Some("Dgps-VkkfXs")
    );
    assert_eq!(
        extract_threads_shortcode("https://www.threads.com/zuck/post/Dgps-VkkfXs").as_deref(),
        Some("Dgps-VkkfXs")
    );

    for bad_url in [
        "https://www.threads.com/accounts/post/Dgps-VkkfXs",
        "https://www.threads.com/login/post/Dgps-VkkfXs",
        "https://www.threads.com/login",
        "https://www.threads.com/",
    ] {
        assert!(
            validate_threads_url(bad_url, &dns).await.is_err(),
            "expected error for {bad_url}"
        );
    }
}

#[tokio::test]
async fn threads_download_treats_1080_quality_as_default_first_item() {
    let tmp = TempDir::new().unwrap();
    let state = make_state(
        &tmp,
        Arc::new(MockYtdlpRunner::returning_ok("")),
        Arc::new(MockThreadsFetcher::ok(THREADS_HTML)),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.6"),
            json!({
                "url": "https://www.threads.com/%40zuck/post/Dgps-VkkfXs",
                "quality": "1080"
            }),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let body = json_body(resp).await;
    assert_eq!(body["status"], "redirect");
    assert_eq!(body["url"], "https://cdn.example/video.mp4");
}

#[tokio::test]
async fn threads_falls_back_to_instagram_cookies_when_unauthenticated_has_no_media() {
    let tmp = TempDir::new().unwrap();
    let dns = MockDnsResolver::global_only();
    let cookie_dir = tmp.path().join("cookies");
    std::fs::create_dir_all(&cookie_dir).unwrap();
    std::fs::write(
        cookie_dir.join("instagram.txt"),
        "# Netscape HTTP Cookie File\n.instagram.com\tTRUE\t/\tTRUE\t1900000000\tsessionid\tsecret99\n",
    )
    .unwrap();

    let fetcher = CookieAwareThreadsFetcher {
        unauth_html: "<html><body><div>Empty shell</div></body></html>".to_string(),
        auth_html: THREADS_HTML.to_string(),
        seen_cookies: Arc::new(Mutex::new(Vec::new())),
    };

    let post = extract_threads_with_cookies(
        "https://www.threads.com/%40u/post/abc",
        &cookie_dir,
        &dns,
        &fetcher,
    )
    .await
    .unwrap();
    assert!(!post.media.is_empty());

    let seen = fetcher.seen_cookies.lock().unwrap().clone();
    assert_eq!(
        seen,
        vec![None, Some("sessionid=secret99".to_string())]
    );
}

#[tokio::test]
async fn async_download_job_lifecycle_for_youtube_and_files_serving() {
    let tmp = TempDir::new().unwrap();
    let runner = Arc::new(MockYtdlpRunner::from_fn(|args, _| {
        let f_idx = args.iter().position(|a| a == "-f").unwrap();
        assert!(args[f_idx + 1].contains("[vcodec^=avc1][filesize<=?500M]+bestaudio[ext=m4a]"));
        assert!(args.windows(2).any(|w| w == ["--concurrent-fragments", "4"]));

        let o_idx = args.iter().position(|a| a == "-o").unwrap();
        let tmpl = &args[o_idx + 1];
        let actual = PathBuf::from(tmpl.replace("%(ext)s", "mp4"));
        std::fs::write(&actual, b"yt-merged-bytes").unwrap();
        Ok(YtdlpOutput {
            stdout: format!("Upin & Ipin|@@|{}", actual.display()),
            stderr: String::new(),
        })
    }));
    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let create_resp = app
        .clone()
        .oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.7"),
            json!({
                "url": "https://youtu.be/X4OW-LJW7jk",
                "quality": "1080",
                "mode": "video"
            }),
        ))
        .await
        .unwrap();
    assert_eq!(create_resp.status(), StatusCode::ACCEPTED);
    let create_body = json_body(create_resp).await;
    let job_id = create_body["jobId"].as_str().unwrap().to_string();
    assert_eq!(create_body["status"], "queued");

    let mut final_body = Value::Null;
    for _ in 0..40 {
        let poll_resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(&format!("/jobs/{job_id}"))
                    .header("x-api-key", TEST_API_KEY)
                    .header("x-forwarded-for", "10.8.0.7")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(poll_resp.status(), StatusCode::OK);
        let body = json_body(poll_resp).await;
        if body["status"] == "done" {
            final_body = body;
            break;
        }
        tokio::time::sleep(Duration::from_millis(15)).await;
    }

    assert_eq!(final_body["status"], "done");
    assert_eq!(final_body["result"]["status"], "tunnel");
    let file_url = final_body["result"]["url"].as_str().unwrap().to_string();
    assert!(file_url.starts_with("/files/") && file_url.ends_with(".mp4"));

    let file_resp = app
        .oneshot(
            Request::builder()
                .method("GET")
                .uri(&file_url)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(file_resp.status(), StatusCode::OK);
    let bytes = file_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(bytes.as_ref(), b"yt-merged-bytes");
}

#[tokio::test]
async fn async_download_job_reports_error_and_rejects_unknown_job_ids() {
    let tmp = TempDir::new().unwrap();
    let runner = Arc::new(MockYtdlpRunner::returning_err(
        "ERROR: Sign in to confirm you're not a bot",
    ));
    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    let app = build_router(state);

    let create_resp = app
        .clone()
        .oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.8"),
            json!({
                "url": "https://youtu.be/X4OW-LJW7jk",
                "quality": "720",
                "mode": "video"
            }),
        ))
        .await
        .unwrap();
    assert_eq!(create_resp.status(), StatusCode::ACCEPTED);
    let job_id = json_body(create_resp).await["jobId"]
        .as_str()
        .unwrap()
        .to_string();

    let mut err_body = Value::Null;
    for _ in 0..40 {
        let poll_resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(&format!("/jobs/{job_id}"))
                    .header("x-api-key", TEST_API_KEY)
                    .header("x-forwarded-for", "10.8.0.8")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        let body = json_body(poll_resp).await;
        if body["status"] == "error" {
            err_body = body;
            break;
        }
        tokio::time::sleep(Duration::from_millis(15)).await;
    }

    assert_eq!(err_body["status"], "error");
    assert_eq!(err_body["errorType"], "bot-challenge");

    for bad_id in ["not-a-valid-id", "00000000000000000000000000000000"] {
        let not_found = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(&format!("/jobs/{bad_id}"))
                    .header("x-api-key", TEST_API_KEY)
                    .header("x-forwarded-for", "10.8.0.8")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(not_found.status(), StatusCode::NOT_FOUND);
    }
}

#[tokio::test]
async fn youtube_info_uses_native_innertube_fast_path_without_spawning_ytdlp() {
    let tmp = TempDir::new().unwrap();
    let runner = MockYtdlpRunner::returning_err("should not be called");
    let runner_calls = runner.calls.clone();
    let yt_fetcher = MockYoutubeInfoFetcher::ok(json!({
        "status": "ok",
        "title": "Fast InnerTube Video",
        "thumbnail": "https://i.ytimg.com/vi/meFcPRAMVzw/hqdefault.jpg",
        "duration": 180,
        "uploader": "TestChannel",
        "formats": [{"height": 1080, "ext": "mp4", "quality": "1080p", "filesize": 123456}],
        "audio": {"quality": "Audio (MP3)", "ext": "mp3", "height": 0, "filesize": null, "mode": "audio"}
    }));
    let yt_calls = yt_fetcher.calls.clone();

    let state = make_state_with_all(
        &tmp,
        Arc::new(runner),
        Arc::new(MockThreadsFetcher::ok("")),
        Arc::new(MockInstagramFetcher::err("unused")),
        Arc::new(yt_fetcher),
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.20"),
            json!({"url": "https://youtu.be/meFcPRAMVzw?si=jGGAJ"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(yt_calls.load(Ordering::SeqCst), 1);
    assert_eq!(runner_calls.load(Ordering::SeqCst), 0);
    let body = json_body(resp).await;
    assert_eq!(body["title"], "Fast InnerTube Video");
    assert_eq!(body["formats"][0]["quality"], "1080p");
}

#[tokio::test]
async fn youtube_stale_cookie_bot_challenge_retries_without_cookies() {
    let tmp = TempDir::new().unwrap();
    let recorded = Arc::new(Mutex::new(Vec::<Vec<String>>::new()));
    let recorded_ref = recorded.clone();
    let calls = Arc::new(AtomicUsize::new(0));
    let calls_ref = calls.clone();

    let runner = Arc::new(MockYtdlpRunner::from_fn(move |args, _| {
        let step = calls_ref.fetch_add(1, Ordering::SeqCst);
        recorded_ref.lock().unwrap().push(args.to_vec());
        if step == 0 {
            assert!(args.iter().any(|a| a == "--cookies"));
            Err("WARNING: The provided YouTube account cookies are no longer valid. ERROR: Sign in to confirm you're not a bot".to_string())
        } else {
            assert!(!args.iter().any(|a| a == "--cookies"));
            Ok(YtdlpOutput {
                stdout: r#"{"title":"PO Token Video","formats":[{"height":720,"ext":"mp4"}]}"#.to_string(),
                stderr: String::new(),
            })
        }
    }));

    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    std::fs::write(
        state.config.cookie_dir.join("youtube.txt"),
        "# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t1900000000\tLOGIN_INFO\tstale\n",
    )
    .unwrap();
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.21"),
            json!({"url": "https://youtu.be/meFcPRAMVzw"}),
        ))
        .await
        .unwrap();

    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(calls.load(Ordering::SeqCst), 2);
    let body = json_body(resp).await;
    assert_eq!(body["title"], "PO Token Video");
}

struct CountingDnsResolver {
    calls: Arc<AtomicUsize>,
    ip: IpAddr,
}

#[async_trait]
impl DnsResolver for CountingDnsResolver {
    async fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        if host == "private.internal.test" {
            return Ok(vec![IpAddr::V4(Ipv4Addr::new(10, 0, 0, 5))]);
        }
        Ok(vec![self.ip])
    }
}

#[tokio::test]
async fn cached_dns_resolver_caches_lookup_within_ttl_and_keeps_ssrf_block() {
    let calls = Arc::new(AtomicUsize::new(0));
    let resolver = CachedDnsResolver::new(
        CountingDnsResolver {
            calls: calls.clone(),
            ip: IpAddr::V4(Ipv4Addr::new(93, 184, 216, 34)),
        },
        Duration::from_secs(60),
    );

    validate_source_url("https://Example.COM/a", &resolver)
        .await
        .unwrap();
    validate_source_url("https://example.com/b", &resolver)
        .await
        .unwrap();
    assert_eq!(calls.load(Ordering::SeqCst), 1);

    assert!(validate_source_url("https://private.internal.test/a", &resolver)
        .await
        .is_err());
}

#[tokio::test]
async fn bilibili_short_url_resolves_before_info_and_forces_merged_download() {
    let tmp = TempDir::new().unwrap();
    let resolver = Arc::new(MockBilibiliResolver::resolving(Ok(
        "https://www.bilibili.tv/en/video/4801896785779200?from=COPY".to_string(),
    )));
    let resolver_calls = resolver.calls.clone();

    let runner = Arc::new(MockYtdlpRunner::from_fn(|args, _| {
        if args.iter().any(|a| a == "-j") {
            return Ok(YtdlpOutput {
                stdout: json!({
                    "title": "Spider-Man Bstation",
                    "thumbnail": "https://pic.bstarstatic.com/thumb.jpg",
                    "formats": [
                        {"height": 532, "ext": "mp4", "vcodec": "hev1.1.6.L120.90", "acodec": "none", "filesize": 299894289},
                        {"height": 0, "ext": "mp4", "vcodec": "none", "acodec": "mp4a.40.2", "filesize": 93669577}
                    ]
                })
                .to_string(),
                stderr: String::new(),
            });
        }
        let out_idx = args.iter().position(|a| a == "-o").expect("-o arg present");
        let target_path = args[out_idx + 1].replace("%(ext)s", "mp4");
        std::fs::write(&target_path, b"\x00\x00\x00\x18ftypmp42bilibilidata").unwrap();
        Ok(YtdlpOutput {
            stdout: format!("Spider-Man Bstation|@@|{target_path}"),
            stderr: String::new(),
        })
    }));
    let runner_calls = runner.calls.clone();
    let recorded_args = runner.recorded_args.clone();

    let state = make_state_with_bilibili(
        &tmp,
        runner,
        Arc::new(MockThreadsFetcher::ok("")),
        Arc::new(MockInstagramFetcher::err("unused")),
        Arc::new(MockYoutubeInfoFetcher::err("unused")),
        resolver,
    );
    let app = build_router(state);

    let info_resp = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.22"),
            json!({"url": "https://bili.im/NbJJu0u"}),
        ))
        .await
        .unwrap();
    assert_eq!(info_resp.status(), StatusCode::OK);
    let info_body = json_body(info_resp).await;
    assert_eq!(info_body["title"], "Spider-Man Bstation");
    assert_eq!(info_body["formats"][0]["quality"], "532p");
    assert_eq!(resolver_calls.load(Ordering::SeqCst), 1);
    assert_eq!(runner_calls.load(Ordering::SeqCst), 1);

    // Resolved URL hits the info_cache seeded by the shortlink extraction.
    let cached_resp = app
        .clone()
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.22"),
            json!({"url": "https://www.bilibili.tv/en/video/4801896785779200?from=COPY"}),
        ))
        .await
        .unwrap();
    assert_eq!(cached_resp.status(), StatusCode::OK);
    assert_eq!(runner_calls.load(Ordering::SeqCst), 1);

    let dl_resp = app
        .oneshot(post_json(
            "/download",
            Some(TEST_API_KEY),
            Some("10.8.0.22"),
            json!({"url": "https://bili.im/NbJJu0u", "quality": "532", "mode": "video"}),
        ))
        .await
        .unwrap();
    assert_eq!(dl_resp.status(), StatusCode::OK);
    let dl_body = json_body(dl_resp).await;
    assert_eq!(dl_body["status"], "tunnel");
    assert!(dl_body["url"].as_str().unwrap().starts_with("/files/"));

    let calls = recorded_args.lock().unwrap().clone();
    assert_eq!(calls.len(), 2);
    assert_eq!(
        calls[0].last().unwrap(),
        "https://www.bilibili.tv/en/video/4801896785779200?from=COPY"
    );
    assert!(calls[1].iter().any(|a| a == "--merge-output-format"));
    assert!(calls[1].iter().any(|a| a.contains("filesize<=?500M")));
    assert_eq!(
        calls[1].last().unwrap(),
        "https://www.bilibili.tv/en/video/4801896785779200?from=COPY"
    );
}

#[tokio::test]
async fn bilibili_mobile_host_normalizes_to_www_before_ytdlp() {
    let tmp = TempDir::new().unwrap();
    let resolver = Arc::new(MockBilibiliResolver::resolving(Err(
        "should not call shortlink resolver".to_string(),
    )));
    let resolver_calls = resolver.calls.clone();
    let runner = Arc::new(MockYtdlpRunner::returning_ok(
        r#"{"title":"Mobile Bili","formats":[{"height":356,"ext":"mp4"}]}"#,
    ));
    let recorded_args = runner.recorded_args.clone();

    let state = make_state_with_bilibili(
        &tmp,
        runner,
        Arc::new(MockThreadsFetcher::ok("")),
        Arc::new(MockInstagramFetcher::err("unused")),
        Arc::new(MockYoutubeInfoFetcher::err("unused")),
        resolver,
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.23"),
            json!({"url": "https://m.bilibili.tv/en/video/4801896785779200?from=COPY"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(resolver_calls.load(Ordering::SeqCst), 0);

    let calls = recorded_args.lock().unwrap().clone();
    assert_eq!(calls.len(), 1);
    assert_eq!(
        calls[0].last().unwrap(),
        "https://www.bilibili.tv/en/video/4801896785779200?from=COPY"
    );
}

#[tokio::test]
async fn bilibili_short_url_rejects_non_bilibili_redirect_target() {
    let tmp = TempDir::new().unwrap();
    let resolver = Arc::new(MockBilibiliResolver::resolving(Ok(
        "https://evil.example/video".to_string(),
    )));
    let runner = Arc::new(MockYtdlpRunner::returning_ok("{}"));
    let runner_calls = runner.calls.clone();

    let state = make_state_with_bilibili(
        &tmp,
        runner,
        Arc::new(MockThreadsFetcher::ok("")),
        Arc::new(MockInstagramFetcher::err("unused")),
        Arc::new(MockYoutubeInfoFetcher::err("unused")),
        resolver,
    );
    let app = build_router(state);

    let resp = app
        .oneshot(post_json(
            "/info",
            Some(TEST_API_KEY),
            Some("10.8.0.24"),
            json!({"url": "https://bili.im/NbJJu0u"}),
        ))
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::INTERNAL_SERVER_ERROR);
    assert_eq!(runner_calls.load(Ordering::SeqCst), 0);
}

#[tokio::test]
async fn async_download_job_reuses_cached_file_and_deduplicates_inflight_jobs() {
    let tmp = TempDir::new().unwrap();
    let calls = Arc::new(AtomicUsize::new(0));
    let calls_ref = calls.clone();

    let runner = Arc::new(MockYtdlpRunner::from_fn(move |args, _| {
        calls_ref.fetch_add(1, Ordering::SeqCst);
        std::thread::sleep(Duration::from_millis(80));
        let o_idx = args.iter().position(|a| a == "-o").unwrap();
        let actual = PathBuf::from(args[o_idx + 1].replace("%(ext)s", "mp4"));
        std::fs::write(&actual, b"\x00\x00\x00\x18ftypisombilicache").unwrap();
        Ok(YtdlpOutput {
            stdout: format!("Cached Bili Video|@@|{}", actual.display()),
            stderr: String::new(),
        })
    }));

    let state = make_state(&tmp, runner, Arc::new(MockThreadsFetcher::ok("")));
    let download_dir = state.config.download_dir.clone();
    let app = build_router(state);

    let (r1, r2) = tokio::join!(
        app.clone().oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.25"),
            json!({"url": "https://www.bilibili.tv/en/video/4801896785779200", "quality": "532", "mode": "video"}),
        )),
        app.clone().oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.25"),
            json!({"url": "https://www.bilibili.tv/en/video/4801896785779200", "quality": "532", "mode": "video"}),
        )),
    );
    let r1 = r1.unwrap();
    let r2 = r2.unwrap();
    assert_eq!(r1.status(), StatusCode::ACCEPTED);
    assert_eq!(r2.status(), StatusCode::ACCEPTED);
    let j1 = json_body(r1).await;
    let j2 = json_body(r2).await;
    assert_eq!(j1["jobId"], j2["jobId"]);
    let job_id = j1["jobId"].as_str().unwrap().to_string();

    let mut done_url = String::new();
    for _ in 0..40 {
        let poll_resp = app
            .clone()
            .oneshot(
                Request::builder()
                    .method("GET")
                    .uri(&format!("/jobs/{job_id}"))
                    .header("x-api-key", TEST_API_KEY)
                    .header("x-forwarded-for", "10.8.0.25")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(
            poll_resp.headers().get("cache-control").and_then(|v| v.to_str().ok()),
            Some("no-store")
        );
        let body = json_body(poll_resp).await;
        if body["status"] == "done" {
            done_url = body["result"]["url"].as_str().unwrap().to_string();
            break;
        }
        tokio::time::sleep(Duration::from_millis(15)).await;
    }
    assert!(done_url.starts_with("/files/"));
    assert_eq!(calls.load(Ordering::SeqCst), 1);

    // Subsequent job request returns immediate 200 done from download_cache without spawning yt-dlp.
    let cached_resp = app
        .clone()
        .oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.25"),
            json!({"url": "https://www.bilibili.tv/en/video/4801896785779200", "quality": "532", "mode": "video"}),
        ))
        .await
        .unwrap();
    assert_eq!(cached_resp.status(), StatusCode::OK);
    let cached_body = json_body(cached_resp).await;
    assert_eq!(cached_body["status"], "done");
    assert_eq!(cached_body["result"]["url"], done_url);
    assert_eq!(calls.load(Ordering::SeqCst), 1);

    // Deleting the file from disk invalidates the cache entry so the next request re-runs yt-dlp.
    let file_name = done_url.rsplit('/').next().unwrap();
    std::fs::remove_file(download_dir.join(file_name)).unwrap();
    let invalidated_resp = app
        .oneshot(post_json(
            "/jobs/download",
            Some(TEST_API_KEY),
            Some("10.8.0.25"),
            json!({"url": "https://www.bilibili.tv/en/video/4801896785779200", "quality": "532", "mode": "video"}),
        ))
        .await
        .unwrap();
    assert_eq!(invalidated_resp.status(), StatusCode::ACCEPTED);
}
