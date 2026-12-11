use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::time::Duration;

use async_trait::async_trait;
use html_escape::decode_html_entities;
use reqwest::redirect::Policy;
use reqwest::StatusCode;
use scraper::{Html, Selector};
use serde_json::{json, Value};
use url::Url;

use crate::config::{THREADS_MAX_BYTES, THREADS_TIMEOUT_SECS};
use crate::instagram::read_netscape_cookie_header;
use crate::media::{extension_from_url, media_metadata};
use crate::security::{validate_source_url, DnsResolver};

pub const THREADS_HOSTS: &[&str] = &[
    "threads.net",
    "www.threads.net",
    "m.threads.net",
    "threads.com",
    "www.threads.com",
    "m.threads.com",
];
const INVALID_THREADS_URL_MSG: &str = "Only public HTTPS Threads URLs are supported";

fn is_reserved_threads_segment(seg: &str) -> bool {
    matches!(
        seg,
        "login"
            | "accounts"
            | "intent"
            | "ajax"
            | "api"
            | "graphql"
            | "settings"
            | "search"
            | "activity"
            | "explore"
            | "privacy"
            | "terms"
    )
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreadsMediaItem {
    pub url: String,
    pub extension: String,
    pub media_kind: String,
    pub content_type: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreadsPost {
    pub title: String,
    pub description: String,
    pub thumbnail: String,
    pub media: Vec<ThreadsMediaItem>,
}

pub fn is_threads_url(raw_url: &str) -> bool {
    let Ok(parsed) = Url::parse(raw_url) else {
        return false;
    };
    parsed
        .host_str()
        .map(|h| THREADS_HOSTS.contains(&h.to_lowercase().as_str()))
        .unwrap_or(false)
}

pub async fn validate_threads_url(raw_url: &str, dns: &dyn DnsResolver) -> Result<Url, String> {
    validate_source_url(raw_url, dns)
        .await
        .map_err(|_| INVALID_THREADS_URL_MSG.to_string())?;
    let parsed = Url::parse(raw_url).map_err(|_| INVALID_THREADS_URL_MSG.to_string())?;
    let host = parsed
        .host_str()
        .map(|h| h.to_lowercase())
        .unwrap_or_default();
    let parts: Vec<&str> = parsed.path().split('/').filter(|p| !p.is_empty()).collect();
    let first_lower = parts.first().map(|s| s.to_lowercase()).unwrap_or_default();
    let is_post = (parts.len() >= 3
        && matches!(parts[1], "post" | "t")
        && !parts[2].is_empty()
        && !is_reserved_threads_segment(&first_lower))
        || (parts.len() >= 2 && matches!(parts[0], "t" | "post" | "share") && !parts[1].is_empty());

    if parsed.scheme() != "https"
        || !THREADS_HOSTS.contains(&host.as_str())
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || !matches!(parsed.port(), None | Some(443))
        || !is_post
    {
        return Err(INVALID_THREADS_URL_MSG.to_string());
    }
    Ok(parsed)
}

pub fn extract_threads_shortcode(raw_url: &str) -> Option<String> {
    let parsed = Url::parse(raw_url).ok()?;
    let parts: Vec<&str> = parsed.path().split('/').filter(|p| !p.is_empty()).collect();
    let first_lower = parts.first().map(|s| s.to_lowercase()).unwrap_or_default();
    if parts.len() >= 3
        && matches!(parts[1], "post" | "t")
        && !parts[2].is_empty()
        && !is_reserved_threads_segment(&first_lower)
    {
        return Some(parts[2].to_string());
    }
    if parts.len() >= 2 && matches!(parts[0], "t" | "post") && !parts[1].is_empty() {
        return Some(parts[1].to_string());
    }
    None
}

fn safe_media_url(raw: &str) -> Option<String> {
    let unescaped = decode_html_entities(raw).replace("\\/", "/");
    let parsed = Url::parse(&unescaped).ok()?;
    if !matches!(parsed.scheme(), "http" | "https")
        || !parsed.has_host()
        || !parsed.username().is_empty()
        || parsed.password().is_some()
    {
        return None;
    }
    Some(unescaped)
}

fn collect_hydration_media(
    value: &Value,
    key: &str,
    media_kind: Option<&'static str>,
    out: &mut Vec<(String, &'static str)>,
) {
    match value {
        Value::Object(map) => {
            for (raw_child_key, child) in map {
                let child_key = raw_child_key.to_lowercase();
                let child_kind = match child_key.as_str() {
                    "video" | "video_versions" => Some("video"),
                    "image" | "image_versions2" => Some("image"),
                    _ => media_kind,
                };
                collect_hydration_media(child, &child_key, child_kind, out);
            }
        }
        Value::Array(arr) => {
            for child in arr {
                collect_hydration_media(child, key, media_kind, out);
            }
        }
        Value::String(s) => {
            let kind = match key {
                "playable_url" | "playable_url_quality_hd" | "video_url" => Some("video"),
                "image_url" | "display_url" | "thumbnailurl" | "thumbnail_url" => Some("image"),
                "url" | "contenturl" | "content_url" => media_kind,
                _ => None,
            };
            if let Some(k) = kind {
                if let Some(url) = safe_media_url(s) {
                    out.push((url, k));
                }
            }
        }
        _ => {}
    }
}

fn pick_best_version_url(arr: &[Value]) -> Option<String> {
    let mut best: Option<(u64, String)> = None;
    for entry in arr {
        let Some(raw) = entry.get("url").and_then(Value::as_str) else {
            continue;
        };
        let Some(clean) = safe_media_url(raw) else {
            continue;
        };
        let w = entry.get("width").and_then(Value::as_u64).unwrap_or(0);
        let h = entry.get("height").and_then(Value::as_u64).unwrap_or(0);
        let area = w.saturating_mul(h);
        if best.as_ref().map(|(prev, _)| area > *prev).unwrap_or(true) {
            best = Some((area, clean));
        }
    }
    best.map(|(_, url)| url)
}

fn find_threads_post_node<'a>(
    value: &'a Value,
    target_code: &str,
) -> Option<&'a serde_json::Map<String, Value>> {
    match value {
        Value::Object(map) => {
            if map.get("code").and_then(Value::as_str) == Some(target_code)
                && (map.contains_key("video_versions")
                    || map.contains_key("image_versions2")
                    || map.contains_key("carousel_media"))
            {
                return Some(map);
            }
            for child in map.values() {
                if let Some(found) = find_threads_post_node(child, target_code) {
                    return Some(found);
                }
            }
            None
        }
        Value::Array(arr) => {
            for child in arr {
                if let Some(found) = find_threads_post_node(child, target_code) {
                    return Some(found);
                }
            }
            None
        }
        _ => None,
    }
}

fn extract_target_post_media(
    node: &serde_json::Map<String, Value>,
) -> (Vec<(String, &'static str)>, Option<String>) {
    let mut out = Vec::new();
    let caption = node
        .get("caption")
        .and_then(|c| c.get("text"))
        .and_then(Value::as_str)
        .map(|s| s.to_string());

    if let Some(carousel) = node.get("carousel_media").and_then(Value::as_array) {
        if !carousel.is_empty() {
            for item in carousel {
                if let Some(v_url) = item
                    .get("video_versions")
                    .and_then(Value::as_array)
                    .and_then(|a| pick_best_version_url(a))
                {
                    out.push((v_url, "video"));
                } else if let Some(i_url) = item
                    .get("image_versions2")
                    .and_then(|iv| iv.get("candidates"))
                    .and_then(Value::as_array)
                    .and_then(|a| pick_best_version_url(a))
                {
                    out.push((i_url, "image"));
                }
            }
            return (out, caption);
        }
    }

    if let Some(v_url) = node
        .get("video_versions")
        .and_then(Value::as_array)
        .and_then(|a| pick_best_version_url(a))
    {
        out.push((v_url, "video"));
        return (out, caption);
    }

    if let Some(i_url) = node
        .get("image_versions2")
        .and_then(|iv| iv.get("candidates"))
        .and_then(Value::as_array)
        .and_then(|a| pick_best_version_url(a))
    {
        out.push((i_url, "image"));
    }

    (out, caption)
}

pub fn parse_threads_html(document: &str) -> ThreadsPost {
    parse_threads_html_for_code(document, None)
}

pub fn parse_threads_html_for_code(document: &str, target_code: Option<&str>) -> ThreadsPost {
    let html = Html::parse_document(document);
    let meta_sel = Selector::parse("meta").expect("valid meta selector");
    let script_sel = Selector::parse("script").expect("valid script selector");

    let mut meta: HashMap<String, String> = HashMap::new();
    for el in html.select(&meta_sel) {
        let attr = el.value();
        let name = attr
            .attr("property")
            .or_else(|| attr.attr("name"))
            .unwrap_or("")
            .to_lowercase();
        if name.starts_with("og:") {
            if let Some(content) = attr.attr("content").filter(|c| !c.is_empty()) {
                meta.insert(name, decode_html_entities(content).into_owned());
            }
        }
    }

    let mut json_scripts: Vec<Value> = Vec::new();
    for el in html.select(&script_sel) {
        let script_type = el.value().attr("type").unwrap_or("").to_lowercase();
        if script_type == "application/json" || script_type == "application/ld+json" {
            let body: String = el.text().collect();
            if let Ok(parsed_json) = serde_json::from_str::<Value>(&body) {
                json_scripts.push(parsed_json);
            }
        }
    }

    let mut target_caption: Option<String> = None;
    let mut owned_candidates: Vec<(String, &'static str)> = Vec::new();
    let effective_code = target_code
        .map(str::to_string)
        .or_else(|| meta.get("og:url").and_then(|u| extract_threads_shortcode(u)));
    if let Some(code) = effective_code.as_deref() {
        for parsed_json in &json_scripts {
            if let Some(node) = find_threads_post_node(parsed_json, code) {
                let (media, caption) = extract_target_post_media(node);
                if target_caption.is_none() {
                    target_caption = caption;
                }
                if !media.is_empty() {
                    owned_candidates = media;
                    break;
                }
            }
        }
    }

    if owned_candidates.is_empty() {
        let og_video = meta.get("og:video").map(|s| s.as_str());
        let og_image = meta.get("og:image").map(|s| s.as_str());
        if let Some(u) = og_video {
            owned_candidates.push((u.to_string(), "video"));
        }
        if let Some(u) = og_image {
            owned_candidates.push((u.to_string(), "image"));
        }
        for parsed_json in &json_scripts {
            collect_hydration_media(parsed_json, "", None, &mut owned_candidates);
        }
    }

    let mut typed_media: Vec<ThreadsMediaItem> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for (candidate, kind) in owned_candidates {
        let Some(url) = safe_media_url(&candidate) else {
            continue;
        };
        if !seen.insert(url.clone()) {
            continue;
        }
        let fallback_ext = if kind == "video" { ".mp4" } else { ".jpg" };
        let extension = extension_from_url(&url, fallback_ext);
        let meta_info = media_metadata(&extension);
        typed_media.push(ThreadsMediaItem {
            url,
            extension: meta_info.extension,
            media_kind: meta_info.media_kind,
            content_type: meta_info.content_type,
        });
    }

    // Video posts frequently expose only og:image plus hydration video URLs.
    // Keep videos first so the default quality cannot resolve to the thumbnail.
    typed_media.sort_by_key(|item| item.media_kind != "video");
    typed_media.truncate(8);

    ThreadsPost {
        title: meta
            .get("og:title")
            .cloned()
            .unwrap_or_else(|| "Threads post".to_string()),
        description: meta
            .get("og:description")
            .cloned()
            .or(target_caption)
            .unwrap_or_default(),
        thumbnail: meta.get("og:image").cloned().unwrap_or_default(),
        media: typed_media,
    }
}

fn capitalize_kind(kind: &str) -> String {
    let mut chars = kind.chars();
    match chars.next() {
        None => String::new(),
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
    }
}

pub fn threads_info_response(post: &ThreadsPost) -> Value {
    let formats: Vec<Value> = post
        .media
        .iter()
        .take(8)
        .enumerate()
        .map(|(idx, item)| {
            let index = idx + 1;
            let ext = item.extension.trim_start_matches('.');
            json!({
                "quality": format!("{} {}", capitalize_kind(&item.media_kind), index),
                "height": index,
                "ext": ext,
                "filesize": Value::Null,
                "url": item.url,
                "extension": item.extension,
                "mediaKind": item.media_kind,
                "contentType": item.content_type,
            })
        })
        .collect();

    json!({
        "status": "ok",
        "title": post.title,
        "thumbnail": post.thumbnail,
        "duration": Value::Null,
        "uploader": "",
        "formats": formats,
        "audio": Value::Null,
        "description": post.description,
        "experimentalExtractor": "threads-public",
    })
}

#[async_trait]
pub trait ThreadsFetcher: Send + Sync {
    async fn fetch_html(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String>;

    async fn fetch_html_with_cookies(
        &self,
        url: &str,
        _cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        self.fetch_html(url, dns).await
    }
}

pub struct HttpThreadsFetcher {
    client: reqwest::Client,
}

impl Default for HttpThreadsFetcher {
    fn default() -> Self {
        let client = reqwest::Client::builder()
            .redirect(Policy::none())
            .timeout(Duration::from_secs(THREADS_TIMEOUT_SECS))
            .pool_idle_timeout(Duration::from_secs(90))
            .tcp_keepalive(Duration::from_secs(30))
            .build()
            .expect("reqwest client builds");
        Self { client }
    }
}

impl HttpThreadsFetcher {
    pub fn validate_redirect_target(location: &str, base: &Url) -> Result<String, String> {
        let resolved = base
            .join(location)
            .map_err(|_| INVALID_THREADS_URL_MSG.to_string())?;
        Ok(resolved.to_string())
    }

    async fn fetch_html_inner(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        let mut current = validate_threads_url(url, dns).await?;
        const MAX_REDIRECTS: usize = 5;

        for _ in 0..=MAX_REDIRECTS {
            let attach_cookies = current
                .host_str()
                .map(|h| THREADS_HOSTS.contains(&h.to_lowercase().as_str()))
                .unwrap_or(false);
            let mut req = self
                .client
                .get(current.clone())
                .header(
                    reqwest::header::USER_AGENT,
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                )
                .header(
                    reqwest::header::ACCEPT,
                    "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                )
                .header(reqwest::header::ACCEPT_LANGUAGE, "en-US,en;q=0.9")
                .header("Sec-Fetch-Mode", "navigate")
                .header("Sec-Fetch-Dest", "document")
                .header("Sec-Fetch-Site", "none");

            if attach_cookies {
                if let Some(cookies) = cookie_header.filter(|c| !c.is_empty()) {
                    req = req.header(reqwest::header::COOKIE, cookies);
                }
            }

            let mut resp = req.send().await.map_err(|e| e.to_string())?;

            let status = resp.status();
            if status.is_redirection() {
                let loc = resp
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or_else(|| "Redirect without Location".to_string())?;
                let next_str = Self::validate_redirect_target(loc, &current)?;
                let mut next_parsed =
                    Url::parse(&next_str).map_err(|_| INVALID_THREADS_URL_MSG.to_string())?;
                let lower_path = next_parsed.path().to_lowercase();
                if lower_path.starts_with("/login")
                    || lower_path.contains("/accounts/login")
                    || lower_path.contains("/challenge")
                {
                    return Err("Threads login required".to_string());
                }
                if next_parsed.scheme() == "http" {
                    let is_threads_host = next_parsed
                        .host_str()
                        .map(|h| THREADS_HOSTS.contains(&h.to_lowercase().as_str()))
                        .unwrap_or(false);
                    if is_threads_host {
                        let _ = next_parsed.set_scheme("https");
                    }
                }
                current = validate_threads_url(next_parsed.as_str(), dns).await?;
                continue;
            }

            if status == StatusCode::TOO_MANY_REQUESTS {
                return Err("HTTP Error 429: Too Many Requests".to_string());
            }
            if status != StatusCode::OK {
                return Err(format!("HTTP Error {}", status.as_u16()));
            }

            if let Some(len) = resp.content_length() {
                if len > THREADS_MAX_BYTES as u64 {
                    return Err("Threads response too large".to_string());
                }
            }

            let mut body = Vec::new();
            while let Some(chunk) = resp.chunk().await.map_err(|e| e.to_string())? {
                if body.len() + chunk.len() > THREADS_MAX_BYTES {
                    return Err("Threads response too large".to_string());
                }
                body.extend_from_slice(&chunk);
            }

            return Ok(String::from_utf8_lossy(&body).into_owned());
        }

        Err("Too many redirects".to_string())
    }
}

#[async_trait]
impl ThreadsFetcher for HttpThreadsFetcher {
    async fn fetch_html(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String> {
        self.fetch_html_inner(url, None, dns).await
    }

    async fn fetch_html_with_cookies(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        self.fetch_html_inner(url, cookie_header, dns).await
    }
}

async fn attempt_extract_threads(
    url: &str,
    cookie_header: Option<&str>,
    dns: &dyn DnsResolver,
    fetcher: &dyn ThreadsFetcher,
) -> Result<ThreadsPost, String> {
    let html = fetcher
        .fetch_html_with_cookies(url, cookie_header, dns)
        .await?;
    let target_code = extract_threads_shortcode(url);
    let parsed = parse_threads_html_for_code(&html, target_code.as_deref());
    if parsed.media.is_empty() {
        let lower_html = html.to_lowercase();
        if lower_html.contains("login_required") || lower_html.contains("checkpoint_required") {
            return Err("Threads login required".to_string());
        }
        return Err("No public Threads media found".to_string());
    }
    Ok(parsed)
}

pub async fn extract_threads(
    url: &str,
    dns: &dyn DnsResolver,
    fetcher: &dyn ThreadsFetcher,
) -> Result<ThreadsPost, String> {
    let inner = async {
        validate_threads_url(url, dns).await?;
        attempt_extract_threads(url, None, dns, fetcher).await
    };

    inner
        .await
        .map_err(|err| format!("Threads temporarily unavailable: {err}"))
}

/// Extract a Threads post, retrying once with Instagram session cookies when public HTML yields no media.
pub async fn extract_threads_with_cookies(
    url: &str,
    cookie_dir: &Path,
    dns: &dyn DnsResolver,
    fetcher: &dyn ThreadsFetcher,
) -> Result<ThreadsPost, String> {
    let inner = async {
        validate_threads_url(url, dns).await?;
        match attempt_extract_threads(url, None, dns, fetcher).await {
            Ok(post) => Ok(post),
            Err(first_err) => {
                let should_retry_with_cookies = first_err == "No public Threads media found"
                    || first_err == "Threads login required"
                    || first_err.contains("HTTP Error 401")
                    || first_err.contains("HTTP Error 403");
                if should_retry_with_cookies {
                    if let Some(cookies) =
                        read_netscape_cookie_header(&cookie_dir.join("instagram.txt"))
                    {
                        if let Ok(post) =
                            attempt_extract_threads(url, Some(&cookies), dns, fetcher).await
                        {
                            return Ok(post);
                        }
                    }
                }
                Err(first_err)
            }
        }
    };

    inner
        .await
        .map_err(|err| format!("Threads temporarily unavailable: {err}"))
}
