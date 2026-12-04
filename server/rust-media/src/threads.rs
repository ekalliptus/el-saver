use std::collections::{HashMap, HashSet};
use std::time::Duration;

use async_trait::async_trait;
use html_escape::decode_html_entities;
use reqwest::redirect::Policy;
use reqwest::StatusCode;
use scraper::{Html, Selector};
use serde_json::{json, Value};
use url::Url;

use crate::config::{THREADS_MAX_BYTES, THREADS_TIMEOUT_SECS};
use crate::media::{extension_from_url, media_metadata};
use crate::security::{validate_source_url, DnsResolver};

pub const THREADS_HOSTS: &[&str] = &[
    "threads.net",
    "www.threads.net",
    "threads.com",
    "www.threads.com",
];
const INVALID_THREADS_URL_MSG: &str = "Only public HTTPS Threads URLs are supported";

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
    let is_post =
        parts.len() >= 3 && parts[0].starts_with('@') && matches!(parts[1], "post" | "t");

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

pub fn parse_threads_html(document: &str) -> ThreadsPost {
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

    let mut candidates: Vec<(Option<&str>, &'static str)> = Vec::new();
    let og_video = meta.get("og:video").map(|s| s.as_str());
    let og_image = meta.get("og:image").map(|s| s.as_str());
    candidates.push((og_video, "video"));
    candidates.push((og_image, "image"));

    let mut owned_candidates: Vec<(String, &'static str)> = Vec::new();
    for (maybe_url, kind) in candidates {
        if let Some(u) = maybe_url {
            owned_candidates.push((u.to_string(), kind));
        }
    }

    for el in html.select(&script_sel) {
        let script_type = el.value().attr("type").unwrap_or("").to_lowercase();
        if script_type == "application/json" || script_type == "application/ld+json" {
            let body: String = el.text().collect();
            if let Ok(parsed_json) = serde_json::from_str::<Value>(&body) {
                collect_hydration_media(&parsed_json, "", None, &mut owned_candidates);
            }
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
        description: meta.get("og:description").cloned().unwrap_or_default(),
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
}

pub struct HttpThreadsFetcher {
    client: reqwest::Client,
}

impl Default for HttpThreadsFetcher {
    fn default() -> Self {
        let client = reqwest::Client::builder()
            .redirect(Policy::none())
            .timeout(Duration::from_secs(THREADS_TIMEOUT_SECS))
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
}

#[async_trait]
impl ThreadsFetcher for HttpThreadsFetcher {
    async fn fetch_html(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String> {
        let mut current = validate_threads_url(url, dns).await?;
        const MAX_REDIRECTS: usize = 5;

        for _ in 0..=MAX_REDIRECTS {
            let mut resp = self
                .client
                .get(current.clone())
                .header(reqwest::header::USER_AGENT, "Mozilla/5.0 EL-Saver/1.0")
                .send()
                .await
                .map_err(|e| e.to_string())?;

            let status = resp.status();
            if status.is_redirection() {
                let loc = resp
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or_else(|| "Redirect without Location".to_string())?;
                let next_str = Self::validate_redirect_target(loc, &current)?;
                current = validate_threads_url(&next_str, dns).await?;
                continue;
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

pub async fn extract_threads(
    url: &str,
    dns: &dyn DnsResolver,
    fetcher: &dyn ThreadsFetcher,
) -> Result<ThreadsPost, String> {
    let inner = async {
        validate_threads_url(url, dns).await?;
        let html = fetcher.fetch_html(url, dns).await?;
        let parsed = parse_threads_html(&html);
        if parsed.media.is_empty() {
            return Err("No public Threads media found".to_string());
        }
        Ok(parsed)
    };

    inner
        .await
        .map_err(|err| format!("Threads temporarily unavailable: {err}"))
}
