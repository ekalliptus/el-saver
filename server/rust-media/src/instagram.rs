use std::path::Path;
use std::time::Duration;

use async_trait::async_trait;
use reqwest::redirect::Policy;
use reqwest::StatusCode;
use serde_json::{json, Value};
use url::Url;

use crate::config::{THREADS_MAX_BYTES, THREADS_TIMEOUT_SECS};
use crate::media::sanitize_title;
use crate::security::{validate_source_url, DnsResolver};
use crate::threads::{parse_threads_html_for_code, threads_info_response, HttpThreadsFetcher, ThreadsPost};

pub const INSTAGRAM_HOSTS: &[&str] = &["instagram.com", "www.instagram.com", "m.instagram.com"];
pub const INSTAGRAM_SHARE_HOSTS: &[&str] = &[
    "instagram.com",
    "www.instagram.com",
    "m.instagram.com",
    "instagr.am",
];

fn is_valid_shortcode(code: &str) -> bool {
    (4..=64).contains(&code.len())
        && code
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// Extract canonical post `(kind, shortcode)` from an Instagram post/reel/TV URL.
pub fn extract_instagram_post_target(raw_url: &str) -> Option<(String, String)> {
    let parsed = Url::parse(raw_url).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return None;
    }
    let host = parsed.host_str()?.to_lowercase();
    if !INSTAGRAM_HOSTS.contains(&host.as_str()) {
        return None;
    }

    let parts: Vec<&str> = parsed.path().split('/').filter(|p| !p.is_empty()).collect();
    let (raw_kind, shortcode) = if parts.len() >= 2 && matches!(parts[0], "p" | "reel" | "reels" | "tv") {
        (parts[0], parts[1])
    } else if parts.len() >= 3 && matches!(parts[1], "p" | "reel" | "reels" | "tv") {
        (parts[1], parts[2])
    } else {
        return None;
    };

    if !is_valid_shortcode(shortcode) {
        return None;
    }
    let kind = if raw_kind == "reels" { "reel" } else { raw_kind };
    Some((kind.to_string(), shortcode.to_string()))
}

pub fn is_instagram_post_url(raw_url: &str) -> bool {
    extract_instagram_post_target(raw_url).is_some()
}

/// Detect Instagram app share links (`/share/<code...>`, `/share/reel/<code...>`,
/// `/share/p/<code...>`, `/share/tv/<code...>`) including `instagr.am/share/...`.
pub fn is_instagram_share_url(raw_url: &str) -> bool {
    let Ok(parsed) = Url::parse(raw_url) else {
        return false;
    };
    if !matches!(parsed.scheme(), "http" | "https") {
        return false;
    }
    let Some(host) = parsed.host_str().map(|h| h.to_lowercase()) else {
        return false;
    };
    if !INSTAGRAM_SHARE_HOSTS.contains(&host.as_str()) {
        return false;
    }

    let parts: Vec<&str> = parsed.path().split('/').filter(|p| !p.is_empty()).collect();
    if parts.len() < 2 || parts[0] != "share" {
        return false;
    }
    if matches!(parts[1], "reel" | "reels" | "p" | "tv") {
        return parts.len() >= 3 && !parts[2].is_empty();
    }
    !parts[1].is_empty()
}

/// Read a Netscape HTTP cookie file into an HTTP `Cookie` request header string.
pub fn read_netscape_cookie_header(cookie_file: &Path) -> Option<String> {
    let raw = std::fs::read_to_string(cookie_file).ok()?;
    let mut pairs = Vec::new();

    for line in raw.lines() {
        let trimmed = line.trim_matches(&['\r', '\n', ' '][..]);
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let cols: Vec<&str> = trimmed.split('\t').collect();
        if cols.len() < 7 {
            continue;
        }
        let name = cols[5].trim();
        let value = cols[6].trim_end_matches(&['\r', '\n'][..]);
        if name.is_empty()
            || name.contains([';', '\t', '\r', '\n'])
            || value.contains(['\t', '\r', '\n'])
        {
            continue;
        }
        pairs.push(format!("{name}={value}"));
    }

    if pairs.is_empty() {
        None
    } else {
        Some(pairs.join("; "))
    }
}

#[async_trait]
pub trait InstagramFetcher: Send + Sync {
    async fn fetch_html(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String>;

    async fn resolve_share_url(
        &self,
        url: &str,
        _cookie_header: Option<&str>,
        _dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        Ok(url.to_string())
    }
}

pub struct HttpInstagramFetcher {
    client: reqwest::Client,
}

impl Default for HttpInstagramFetcher {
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

async fn validate_instagram_url_with_hosts(
    raw_url: &str,
    dns: &dyn DnsResolver,
    allowed_hosts: &[&str],
) -> Result<Url, String> {
    validate_source_url(raw_url, dns).await?;
    let parsed = Url::parse(raw_url).map_err(|_| "Invalid Instagram URL".to_string())?;
    let host = parsed.host_str().map(|h| h.to_lowercase()).unwrap_or_default();
    if parsed.scheme() != "https"
        || !allowed_hosts.contains(&host.as_str())
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || !matches!(parsed.port(), None | Some(443))
    {
        return Err("Only public HTTPS Instagram URLs are supported".to_string());
    }
    Ok(parsed)
}

async fn validate_instagram_https_url(raw_url: &str, dns: &dyn DnsResolver) -> Result<Url, String> {
    validate_instagram_url_with_hosts(raw_url, dns, INSTAGRAM_HOSTS).await
}

async fn validate_instagram_share_https_url(
    raw_url: &str,
    dns: &dyn DnsResolver,
) -> Result<Url, String> {
    validate_instagram_url_with_hosts(raw_url, dns, INSTAGRAM_SHARE_HOSTS).await
}

fn build_instagram_get_request(
    client: &reqwest::Client,
    url: Url,
    cookie_header: Option<&str>,
) -> reqwest::RequestBuilder {
    let attach_cookies = url
        .host_str()
        .map(|h| INSTAGRAM_HOSTS.contains(&h.to_lowercase().as_str()))
        .unwrap_or(false);
    let mut req = client
        .get(url)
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
    req
}

#[async_trait]
impl InstagramFetcher for HttpInstagramFetcher {
    async fn fetch_html(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        let mut current = validate_instagram_https_url(url, dns).await?;
        const MAX_REDIRECTS: usize = 5;

        for _ in 0..=MAX_REDIRECTS {
            let req = build_instagram_get_request(&self.client, current.clone(), cookie_header);
            let mut resp = req.send().await.map_err(|e| e.to_string())?;
            let status = resp.status();

            if status.is_redirection() {
                let loc = resp
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or_else(|| "Redirect without Location".to_string())?;
                let next_str = HttpThreadsFetcher::validate_redirect_target(loc, &current)?;
                let lower_path = next_str.to_lowercase();
                if lower_path.contains("/accounts/login") || lower_path.contains("/challenge") {
                    return Err("Instagram login required".to_string());
                }
                current = validate_instagram_https_url(&next_str, dns).await?;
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
                    return Err("Instagram response too large".to_string());
                }
            }

            let mut body = Vec::new();
            while let Some(chunk) = resp.chunk().await.map_err(|e| e.to_string())? {
                if body.len() + chunk.len() > THREADS_MAX_BYTES {
                    return Err("Instagram response too large".to_string());
                }
                body.extend_from_slice(&chunk);
            }

            return Ok(String::from_utf8_lossy(&body).into_owned());
        }

        Err("Too many redirects".to_string())
    }

    async fn resolve_share_url(
        &self,
        url: &str,
        cookie_header: Option<&str>,
        dns: &dyn DnsResolver,
    ) -> Result<String, String> {
        let mut current = validate_instagram_share_https_url(url, dns).await?;
        const MAX_REDIRECTS: usize = 5;

        for _ in 0..=MAX_REDIRECTS {
            if extract_instagram_post_target(current.as_str()).is_some() {
                return Ok(current.to_string());
            }

            let req = build_instagram_get_request(&self.client, current.clone(), cookie_header);
            let resp = req.send().await.map_err(|e| e.to_string())?;
            let status = resp.status();

            if status.is_redirection() {
                let loc = resp
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or_else(|| "Redirect without Location".to_string())?;
                let next_url = current
                    .join(loc)
                    .map_err(|_| "Invalid Instagram redirect URL".to_string())?;
                let lower_path = next_url.path().to_lowercase();
                if lower_path.contains("/accounts/login") || lower_path.contains("/challenge") {
                    return Err("Instagram login required".to_string());
                }
                let next_str = if next_url.scheme() == "http" {
                    let mut upgraded = next_url;
                    let _ = upgraded.set_scheme("https");
                    upgraded.to_string()
                } else {
                    next_url.to_string()
                };
                current = validate_instagram_share_https_url(&next_str, dns).await?;
                continue;
            }

            if status == StatusCode::TOO_MANY_REQUESTS {
                return Err("HTTP Error 429: Too Many Requests".to_string());
            }
            if extract_instagram_post_target(current.as_str()).is_some() {
                return Ok(current.to_string());
            }
            return Err("Could not resolve Instagram share link".to_string());
        }

        Err("Too many redirects".to_string())
    }
}

/// Resolve an Instagram `/share/...` link to its canonical `/p/` or `/reel/` URL.
pub async fn resolve_instagram_share_url(
    url: &str,
    cookie_dir: &Path,
    dns: &dyn DnsResolver,
    fetcher: &dyn InstagramFetcher,
) -> Result<String, String> {
    let normalized = match Url::parse(url) {
        Ok(mut parsed) if parsed.scheme() == "http" => {
            let _ = parsed.set_scheme("https");
            parsed.to_string()
        }
        _ => url.to_string(),
    };
    validate_instagram_share_https_url(&normalized, dns).await?;
    let cookie_header = read_netscape_cookie_header(&cookie_dir.join("instagram.txt"));
    let resolved = fetcher
        .resolve_share_url(&normalized, cookie_header.as_deref(), dns)
        .await?;
    validate_source_url(&resolved, dns).await?;
    Ok(resolved)
}

pub async fn extract_instagram_post(
    url: &str,
    cookie_dir: &Path,
    dns: &dyn DnsResolver,
    fetcher: &dyn InstagramFetcher,
) -> Result<ThreadsPost, String> {
    validate_instagram_https_url(url, dns).await?;
    let (kind, shortcode) = extract_instagram_post_target(url)
        .ok_or_else(|| "Unsupported Instagram URL".to_string())?;
    let canonical = format!("https://www.instagram.com/{kind}/{shortcode}/");

    let cookie_header = read_netscape_cookie_header(&cookie_dir.join("instagram.txt"));
    let html = fetcher
        .fetch_html(&canonical, cookie_header.as_deref(), dns)
        .await?;

    let mut parsed = parse_threads_html_for_code(&html, Some(&shortcode));
    if parsed.media.is_empty() {
        let lower_html = html.to_lowercase();
        if lower_html.contains("login_required")
            || lower_html.contains("checkpoint_required")
            || lower_html.contains("/accounts/login/")
        {
            return Err("Instagram login required".to_string());
        }
        return Err("No Instagram media found".to_string());
    }

    if parsed.title.is_empty() || parsed.title == "Instagram" || parsed.title == "Threads post" {
        let desc_clean = sanitize_title(&parsed.description, "");
        parsed.title = if desc_clean.is_empty() {
            "Instagram Post".to_string()
        } else {
            desc_clean
        };
    }

    if parsed.thumbnail.is_empty() {
        if let Some(first_image) = parsed.media.iter().find(|m| m.media_kind == "image") {
            parsed.thumbnail = first_image.url.clone();
        }
    }

    Ok(parsed)
}

pub fn instagram_info_response(post: &ThreadsPost) -> Value {
    let mut body = threads_info_response(post);
    body["experimentalExtractor"] = json!("instagram-ssr");
    body
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{IpAddr, Ipv4Addr};
    use tempfile::TempDir;

    struct GlobalDnsResolver;

    #[async_trait]
    impl DnsResolver for GlobalDnsResolver {
        async fn resolve(&self, _host: &str) -> Result<Vec<IpAddr>, String> {
            Ok(vec![IpAddr::V4(Ipv4Addr::new(93, 184, 216, 34))])
        }
    }

    struct StaticInstagramFetcher(Result<String, String>);

    #[async_trait]
    impl InstagramFetcher for StaticInstagramFetcher {
        async fn fetch_html(
            &self,
            _url: &str,
            _cookie_header: Option<&str>,
            _dns: &dyn DnsResolver,
        ) -> Result<String, String> {
            self.0.clone()
        }
    }

    #[test]
    fn extract_instagram_post_target_handles_post_reel_tv_and_user_prefix() {
        assert_eq!(
            extract_instagram_post_target("https://www.instagram.com/p/BsOGulcndj-/?igsh=abc"),
            Some(("p".to_string(), "BsOGulcndj-".to_string()))
        );
        assert_eq!(
            extract_instagram_post_target("https://instagram.com/reels/C8v_5t5S7X-/"),
            Some(("reel".to_string(), "C8v_5t5S7X-".to_string()))
        );
        assert_eq!(
            extract_instagram_post_target("https://www.instagram.com/natgeo/reel/AbCdEf123/"),
            Some(("reel".to_string(), "AbCdEf123".to_string()))
        );
        assert_eq!(
            extract_instagram_post_target("https://m.instagram.com/tv/XyZ_1234/"),
            Some(("tv".to_string(), "XyZ_1234".to_string()))
        );
        assert_eq!(
            extract_instagram_post_target("https://www.instagram.com/stories/user/12345/"),
            None
        );
        assert_eq!(
            extract_instagram_post_target("https://example.com/p/BsOGulcndj-/"),
            None
        );
    }

    #[test]
    fn is_instagram_share_url_detects_share_variants_only() {
        assert!(is_instagram_share_url("https://www.instagram.com/share/BAABC12345"));
        assert!(is_instagram_share_url("https://instagram.com/share/reel/BAABC12345/?igsh=x"));
        assert!(is_instagram_share_url("https://www.instagram.com/share/p/BAABC12345/"));
        assert!(is_instagram_share_url("http://instagr.am/share/BAABC12345"));
        assert!(!is_instagram_share_url("https://www.instagram.com/share/"));
        assert!(!is_instagram_share_url("https://www.instagram.com/share/reel/"));
        assert!(!is_instagram_share_url("https://www.instagram.com/p/BsOGulcndj-/"));
        assert!(!is_instagram_share_url("https://www.instagram.com/stories/user/12345/"));
        assert!(!is_instagram_share_url("https://example.com/share/BAABC12345"));
    }

    #[test]
    fn read_netscape_cookie_header_skips_comments_and_control_chars() {
        let tmp = TempDir::new().unwrap();
        let file = tmp.path().join("instagram.txt");
        std::fs::write(
            &file,
            "# Netscape HTTP Cookie File\n\
             \n\
             .instagram.com\tTRUE\t/\tTRUE\t1900000000\tsessionid\tabc123\n\
             .instagram.com\tTRUE\t/\tTRUE\t1900000000\tds_user_id\t42\n\
             .instagram.com\tTRUE\t/\tTRUE\t1900000000\tbad;key\tx\n\
             badline\n",
        )
        .unwrap();

        assert_eq!(
            read_netscape_cookie_header(&file),
            Some("sessionid=abc123; ds_user_id=42".to_string())
        );
    }

    #[tokio::test]
    async fn extract_instagram_post_parses_single_photo_reel_and_mixed_carousel() {
        let tmp = TempDir::new().unwrap();
        let dns = GlobalDnsResolver;

        let photo_html = r#"
        <html><head><title>Instagram</title></head><body>
        <script type="application/json">{"require":[[{"code":"BsOGulcndj-","caption":{"text":"World record egg"},"image_versions2":{"candidates":[{"width":584,"height":584,"url":"https:\/\/scontent.cdninstagram.com\/egg.jpg"}]}}]]}</script>
        </body></html>"#;

        let photo = extract_instagram_post(
            "https://www.instagram.com/p/BsOGulcndj-/",
            tmp.path(),
            &dns,
            &StaticInstagramFetcher(Ok(photo_html.to_string())),
        )
        .await
        .unwrap();
        assert_eq!(photo.title, "World record egg");
        assert_eq!(photo.media.len(), 1);
        assert_eq!(photo.media[0].media_kind, "image");
        assert_eq!(photo.media[0].extension, ".jpg");

        let carousel_html = r#"
        <html><head><title>Instagram</title></head><body>
        <script type="application/json">{"item":{"code":"Car0uSel9","carousel_media":[{"video_versions":[{"width":720,"height":1280,"url":"https://cdn.example/clip1.mp4"}]},{"image_versions2":{"candidates":[{"width":1080,"height":1080,"url":"https://cdn.example/pic2.jpg"}]}}]}}</script>
        </body></html>"#;

        let carousel = extract_instagram_post(
            "https://www.instagram.com/reel/Car0uSel9/",
            tmp.path(),
            &dns,
            &StaticInstagramFetcher(Ok(carousel_html.to_string())),
        )
        .await
        .unwrap();
        assert_eq!(carousel.media.len(), 2);
        assert_eq!(carousel.media[0].extension, ".mp4");
        assert_eq!(carousel.media[1].extension, ".jpg");
    }

    #[tokio::test]
    async fn extract_instagram_post_flags_login_gate_when_no_media() {
        let tmp = TempDir::new().unwrap();
        let dns = GlobalDnsResolver;
        let err = extract_instagram_post(
            "https://www.instagram.com/p/BsOGulcndj-/",
            tmp.path(),
            &dns,
            &StaticInstagramFetcher(Ok("<html><body>checkpoint_required</body></html>".to_string())),
        )
        .await
        .unwrap_err();
        assert_eq!(err, "Instagram login required");
    }
}
