use std::time::Duration;

use async_trait::async_trait;
use reqwest::redirect::Policy;
use reqwest::StatusCode;
use url::Url;

use crate::config::THREADS_TIMEOUT_SECS;
use crate::security::{validate_source_url, DnsResolver};

pub const BILIBILI_SHORT_HOSTS: &[&str] = &["bili.im", "www.bili.im", "b23.tv", "www.b23.tv"];

pub const BILIBILI_TARGET_HOSTS: &[&str] = &[
    "bilibili.tv",
    "www.bilibili.tv",
    "m.bilibili.tv",
    "biliintl.com",
    "www.biliintl.com",
    "m.biliintl.com",
    "bilibili.com",
    "www.bilibili.com",
    "m.bilibili.com",
];

/// Return true when `raw_url` points to a known Bilibili/Bstation shortlink with a non-empty code path.
pub fn is_bilibili_short_url(raw_url: &str) -> bool {
    let Ok(parsed) = Url::parse(raw_url.trim()) else {
        return false;
    };
    if !matches!(parsed.scheme(), "http" | "https") {
        return false;
    }
    let Some(host) = parsed.host_str().map(str::to_lowercase) else {
        return false;
    };
    if !BILIBILI_SHORT_HOSTS.contains(&host.as_str()) {
        return false;
    }
    parsed.path().split('/').any(|seg| !seg.is_empty())
}

/// Normalize Bilibili mobile hosts (`m.bilibili.tv`, `m.biliintl.com`, `m.bilibili.com`)
/// to their canonical `www.*` HTTPS equivalents so yt-dlp's extractors match them cleanly.
pub fn normalize_bilibili_url(raw_url: &str) -> String {
    let Ok(mut parsed) = Url::parse(raw_url.trim()) else {
        return raw_url.to_string();
    };
    let Some(host) = parsed.host_str().map(str::to_lowercase) else {
        return raw_url.to_string();
    };
    let mapped_host = match host.as_str() {
        "m.bilibili.tv" => Some("www.bilibili.tv"),
        "m.biliintl.com" => Some("www.biliintl.com"),
        "m.bilibili.com" => Some("www.bilibili.com"),
        _ => None,
    };
    if let Some(target_host) = mapped_host {
        if parsed.set_host(Some(target_host)).is_ok() {
            let _ = parsed.set_scheme("https");
            return parsed.to_string();
        }
    }
    raw_url.to_string()
}

fn upgrade_http_to_https(raw_url: &str) -> String {
    match Url::parse(raw_url.trim()) {
        Ok(mut parsed) if parsed.scheme() == "http" => {
            let _ = parsed.set_scheme("https");
            parsed.to_string()
        }
        _ => raw_url.trim().to_string(),
    }
}

fn is_allowed_bilibili_host(host: &str, allowed_hosts: &[&str]) -> bool {
    allowed_hosts.contains(&host.to_lowercase().as_str())
}

async fn validate_bilibili_https_url(
    raw_url: &str,
    dns: &dyn DnsResolver,
    allowed_hosts: &[&str],
) -> Result<Url, String> {
    let upgraded = upgrade_http_to_https(raw_url);
    validate_source_url(&upgraded, dns).await?;
    let parsed = Url::parse(&upgraded).map_err(|_| "Invalid Bilibili URL".to_string())?;
    let host = parsed.host_str().map(str::to_lowercase).unwrap_or_default();
    if parsed.scheme() != "https"
        || !is_allowed_bilibili_host(&host, allowed_hosts)
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || !matches!(parsed.port(), None | Some(443))
    {
        return Err("Only public HTTPS Bilibili URLs are supported".to_string());
    }
    Ok(parsed)
}

#[async_trait]
pub trait BilibiliResolver: Send + Sync {
    async fn resolve_short_url(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String>;
}

pub struct HttpBilibiliResolver {
    client: reqwest::Client,
}

impl Default for HttpBilibiliResolver {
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

#[async_trait]
impl BilibiliResolver for HttpBilibiliResolver {
    async fn resolve_short_url(&self, url: &str, dns: &dyn DnsResolver) -> Result<String, String> {
        let mut current = validate_bilibili_https_url(url, dns, BILIBILI_SHORT_HOSTS).await?;
        const MAX_REDIRECTS: usize = 5;

        let allowed_redirect_hosts: Vec<&str> = BILIBILI_SHORT_HOSTS
            .iter()
            .chain(BILIBILI_TARGET_HOSTS.iter())
            .copied()
            .collect();

        for _ in 0..=MAX_REDIRECTS {
            let host = current.host_str().unwrap_or_default();
            if is_allowed_bilibili_host(host, BILIBILI_TARGET_HOSTS) {
                return Ok(normalize_bilibili_url(current.as_str()));
            }

            // Use GET (not HEAD): bili.im rejects HEAD with HTTP 405 Method Not Allowed.
            let resp = self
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
                .send()
                .await
                .map_err(|e| e.to_string())?;

            let status = resp.status();
            if status == StatusCode::TOO_MANY_REQUESTS {
                return Err("HTTP Error 429: Too Many Requests".to_string());
            }

            if status.is_redirection() {
                let loc = resp
                    .headers()
                    .get(reqwest::header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or_else(|| "Redirect without Location".to_string())?;
                let next_url = current
                    .join(loc)
                    .map_err(|_| "Invalid Bilibili redirect URL".to_string())?;
                current =
                    validate_bilibili_https_url(next_url.as_str(), dns, &allowed_redirect_hosts)
                        .await?;
                continue;
            }

            return Err("Could not resolve Bilibili share link".to_string());
        }

        Err("Too many redirects".to_string())
    }
}

/// Resolve a Bilibili/Bstation shortlink or normalize a mobile Bilibili URL to a canonical `www.*` URL.
pub async fn resolve_bilibili_url(
    url: &str,
    dns: &dyn DnsResolver,
    resolver: &dyn BilibiliResolver,
) -> Result<String, String> {
    if is_bilibili_short_url(url) {
        let resolved = resolver.resolve_short_url(url, dns).await?;
        let normalized = normalize_bilibili_url(&resolved);
        validate_bilibili_https_url(&normalized, dns, BILIBILI_TARGET_HOSTS).await?;
        return Ok(normalized);
    }

    Ok(normalize_bilibili_url(url))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn is_bilibili_short_url_validates_host_and_code_path() {
        assert!(is_bilibili_short_url("https://bili.im/NbJJu0u"));
        assert!(is_bilibili_short_url("http://www.bili.im/NbJJu0u"));
        assert!(is_bilibili_short_url("https://b23.tv/abc123"));
        assert!(is_bilibili_short_url("https://www.b23.tv/abc123"));

        assert!(!is_bilibili_short_url("https://www.bilibili.tv/en/video/4801896785779200"));
        assert!(!is_bilibili_short_url("https://evil-bili.im/NbJJu0u"));
        assert!(!is_bilibili_short_url("https://bili.im/"));
        assert!(!is_bilibili_short_url("ftp://bili.im/NbJJu0u"));
    }

    #[test]
    fn normalize_bilibili_url_rewrites_mobile_hosts_to_www_https() {
        assert_eq!(
            normalize_bilibili_url("https://m.bilibili.tv/en/video/4801896785779200?from=COPY"),
            "https://www.bilibili.tv/en/video/4801896785779200?from=COPY"
        );
        assert_eq!(
            normalize_bilibili_url("http://m.biliintl.com/en/play/37976/375835"),
            "https://www.biliintl.com/en/play/37976/375835"
        );
        assert_eq!(
            normalize_bilibili_url("https://m.bilibili.com/video/BV1xx411c7mD?p=1"),
            "https://www.bilibili.com/video/BV1xx411c7mD?p=1"
        );
        assert_eq!(
            normalize_bilibili_url("https://www.bilibili.tv/en/video/4801896785779200"),
            "https://www.bilibili.tv/en/video/4801896785779200"
        );
    }
}
