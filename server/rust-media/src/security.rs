use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime};

use async_trait::async_trait;
use axum::http::HeaderMap;
use regex::Regex;
use subtle::ConstantTimeEq;
use url::{Host, Url};

pub const INVALID_PUBLIC_URL_MSG: &str = "Only public HTTP(S) URLs are supported";

/// Constant-time verification of the X-Api-Key header against the configured secret.
pub fn verify_api_key(provided: Option<&str>, expected: &str) -> bool {
    let Some(candidate) = provided else {
        return false;
    };
    if candidate.is_empty() || expected.is_empty() {
        return false;
    }
    bool::from(candidate.as_bytes().ct_eq(expected.as_bytes()))
}

const MAX_RATE_LIMIT_BUCKETS: usize = 4096;

/// Fixed-window per-IP rate limiter with stale bucket eviction and capacity bound.
#[derive(Debug, Default)]
pub struct RateLimiter {
    hits: Mutex<HashMap<String, (Duration, Vec<Instant>)>>,
}

impl RateLimiter {
    pub fn check(&self, client_ip: &str, scope: &str, limit: usize, window_secs: u64) -> bool {
        let bucket_key = format!("{scope}:{client_ip}");
        let now = Instant::now();
        let window = Duration::from_secs(window_secs);
        let mut map = self.hits.lock().expect("rate limiter mutex poisoned");

        if map.len() > 512 {
            map.retain(|_, (win, ts)| {
                ts.retain(|&t| now.saturating_duration_since(t) < *win);
                !ts.is_empty()
            });
        }

        if !map.contains_key(&bucket_key) && map.len() >= MAX_RATE_LIMIT_BUCKETS {
            if let Some(oldest_key) = map
                .iter()
                .min_by_key(|(_, (_, ts))| ts.last().copied().unwrap_or(now))
                .map(|(k, _)| k.clone())
            {
                map.remove(&oldest_key);
            }
        }

        let (stored_win, recent) = map
            .entry(bucket_key)
            .or_insert_with(|| (window, Vec::new()));
        *stored_win = window;
        recent.retain(|&t| now.saturating_duration_since(t) < window);
        if recent.len() >= limit {
            return false;
        }
        recent.push(now);
        true
    }

    pub fn prune_stale(&self) {
        let now = Instant::now();
        let mut map = self.hits.lock().expect("rate limiter mutex poisoned");
        map.retain(|_, (win, ts)| {
            ts.retain(|&t| now.saturating_duration_since(t) < *win);
            !ts.is_empty()
        });
    }

    pub fn len(&self) -> usize {
        self.hits.lock().expect("rate limiter mutex poisoned").len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }
}

/// Delete downloaded and leftover partial files older than max_age.
pub async fn sweep_expired_downloads(download_dir: &Path, max_age: Duration) -> usize {
    if max_age.is_zero() || !download_dir.exists() {
        return 0;
    }
    let Ok(mut entries) = tokio::fs::read_dir(download_dir).await else {
        return 0;
    };
    let now = SystemTime::now();
    let mut removed = 0;
    while let Ok(Some(entry)) = entries.next_entry().await {
        let Ok(meta) = entry.metadata().await else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Ok(modified) = meta.modified() else {
            continue;
        };
        let Ok(age) = now.duration_since(modified) else {
            continue;
        };
        if age >= max_age && tokio::fs::remove_file(entry.path()).await.is_ok() {
            removed += 1;
        }
    }
    removed
}

/// Resolve client IP, trusting proxy headers only when traffic arrives from a local proxy
/// (or in-process test requests where peer address is absent).
pub fn extract_client_ip(headers: &HeaderMap, peer: Option<SocketAddr>) -> String {
    let trust_proxy = peer.map(|addr| addr.ip().is_loopback()).unwrap_or(true);
    if trust_proxy {
        for header_name in ["x-real-client-ip", "cf-connecting-ip"] {
            if let Some(raw) = headers.get(header_name).and_then(|v| v.to_str().ok()) {
                if let Ok(ip) = raw.trim().parse::<IpAddr>() {
                    if !ip.is_loopback() {
                        return ip.to_string();
                    }
                }
            }
        }
        if let Some(xff) = headers.get("x-forwarded-for").and_then(|v| v.to_str().ok()) {
            for part in xff.rsplit(',') {
                let candidate = part.trim();
                if let Ok(ip) = candidate.parse::<IpAddr>() {
                    if !ip.is_loopback() {
                        return ip.to_string();
                    }
                }
            }
        }
    }
    peer.map(|addr| addr.ip().to_string())
        .unwrap_or_else(|| "unknown".to_string())
}

#[async_trait]
pub trait DnsResolver: Send + Sync {
    async fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String>;
}

#[derive(Debug, Default)]
pub struct SystemDnsResolver;

#[async_trait]
impl DnsResolver for SystemDnsResolver {
    async fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String> {
        let addrs = tokio::net::lookup_host((host, 0))
            .await
            .map_err(|e| e.to_string())?;
        Ok(addrs.map(|sa| sa.ip()).collect())
    }
}

const MAX_DNS_CACHE_ENTRIES: usize = 512;

/// In-memory TTL cache around any [DnsResolver] to eliminate redundant OS DNS lookups.
pub struct CachedDnsResolver<R> {
    inner: Arc<R>,
    ttl: Duration,
    entries: Mutex<HashMap<String, (Instant, Vec<IpAddr>)>>,
}

impl<R> CachedDnsResolver<R> {
    pub fn new(inner: R, ttl: Duration) -> Self {
        Self {
            inner: Arc::new(inner),
            ttl,
            entries: Mutex::new(HashMap::new()),
        }
    }
}

#[async_trait]
impl<R: DnsResolver + 'static> DnsResolver for CachedDnsResolver<R> {
    async fn resolve(&self, host: &str) -> Result<Vec<IpAddr>, String> {
        let normalized = host.trim().to_lowercase();
        let now = Instant::now();
        {
            let mut map = self.entries.lock().expect("dns cache mutex poisoned");
            if let Some((inserted_at, cached)) = map.get(&normalized) {
                if now.saturating_duration_since(*inserted_at) < self.ttl {
                    return Ok(cached.clone());
                }
            }
            map.remove(&normalized);
        }

        let ips = self.inner.resolve(&normalized).await?;
        if !ips.is_empty() && !self.ttl.is_zero() {
            let mut map = self.entries.lock().expect("dns cache mutex poisoned");
            if map.len() >= MAX_DNS_CACHE_ENTRIES {
                map.retain(|_, (t, _)| now.saturating_duration_since(*t) < self.ttl);
                if map.len() >= MAX_DNS_CACHE_ENTRIES {
                    if let Some(oldest_key) = map
                        .iter()
                        .min_by_key(|(_, (t, _))| *t)
                        .map(|(k, _)| k.clone())
                    {
                        map.remove(&oldest_key);
                    }
                }
            }
            map.insert(normalized, (Instant::now(), ips.clone()));
        }
        Ok(ips)
    }
}

fn is_global_ipv4(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    let non_global = o[0] == 0
        || o[0] == 10
        || (o[0] == 100 && (64..=127).contains(&o[1]))
        || o[0] == 127
        || (o[0] == 169 && o[1] == 254)
        || (o[0] == 172 && (16..=31).contains(&o[1]))
        || (o[0] == 192 && o[1] == 0 && o[2] == 0)
        || (o[0] == 192 && o[1] == 0 && o[2] == 2)
        || (o[0] == 192 && o[1] == 88 && o[2] == 99)
        || (o[0] == 192 && o[1] == 168)
        || (o[0] == 198 && (18..=19).contains(&o[1]))
        || (o[0] == 198 && o[1] == 51 && o[2] == 100)
        || (o[0] == 203 && o[1] == 0 && o[2] == 113)
        || o[0] >= 224;
    !non_global
}

fn is_global_ipv6(ip: Ipv6Addr) -> bool {
    if ip.is_unspecified() || ip.is_loopback() {
        return false;
    }
    if let Some(v4) = ip.to_ipv4_mapped() {
        return is_global_ipv4(v4);
    }
    let s = ip.segments();
    let is_v4_translated = s[0] == 0 && s[1] == 0 && s[2] == 0 && s[3] == 0 && s[4] == 0xffff && s[5] == 0;
    if is_v4_translated {
        let embedded = Ipv4Addr::new((s[6] >> 8) as u8, s[6] as u8, (s[7] >> 8) as u8, s[7] as u8);
        return is_global_ipv4(embedded);
    }
    let non_global = (s[0] == 0 && s[1] == 0 && s[2] == 0 && s[3] == 0 && s[4] == 0 && s[5] == 0)
        || (s[0] == 0x0064 && s[1] == 0xff9b && ((s[2] == 0 && s[3] == 0 && s[4] == 0 && s[5] == 0) || s[2] == 0x0001))
        || (s[0] == 0x0100 && s[1] == 0 && s[2] == 0 && s[3] == 0)
        || (s[0] == 0x2001 && s[1] == 0x0000)
        || (s[0] == 0x2001 && s[1] == 0x0002 && s[2] == 0)
        || (s[0] == 0x2001 && (s[1] & 0xfff0) == 0x0010)
        || (s[0] == 0x2001 && (s[1] & 0xfff0) == 0x0020)
        || (s[0] == 0x2001 && s[1] == 0x0db8)
        || s[0] == 0x2002
        || (s[0] & 0xfe00) == 0xfc00
        || (s[0] & 0xffc0) == 0xfe80
        || (s[0] & 0xffc0) == 0xfec0
        || (s[0] & 0xff00) == 0xff00;
    !non_global
}

pub fn is_global_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_global_ipv4(v4),
        IpAddr::V6(v6) => is_global_ipv6(v6),
    }
}

fn has_numeric_raw_host(raw_url: &str) -> bool {
    let Some((_, rest)) = raw_url.split_once("://") else {
        return false;
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host_part = authority.rsplit('@').next().unwrap_or("");
    if host_part.starts_with('[') {
        return false;
    }
    let host_only = host_part.split(':').next().unwrap_or("");
    let trimmed = host_only.trim_end_matches('.');
    !trimmed.is_empty() && trimmed.chars().all(|c| c.is_ascii_digit())
}

/// Reject local/non-HTTP/credentialed/private-DNS URLs before passing to extractors.
pub async fn validate_source_url(raw_url: &str, dns: &dyn DnsResolver) -> Result<Url, String> {
    if has_numeric_raw_host(raw_url) {
        return Err(INVALID_PUBLIC_URL_MSG.to_string());
    }
    let parsed = Url::parse(raw_url).map_err(|_| INVALID_PUBLIC_URL_MSG.to_string())?;
    if !matches!(parsed.scheme(), "http" | "https")
        || !parsed.username().is_empty()
        || parsed.password().is_some()
    {
        return Err(INVALID_PUBLIC_URL_MSG.to_string());
    }

    let Some(host) = parsed.host() else {
        return Err(INVALID_PUBLIC_URL_MSG.to_string());
    };

    match host {
        Host::Ipv4(v4) => {
            if !is_global_ip(IpAddr::V4(v4)) {
                return Err(INVALID_PUBLIC_URL_MSG.to_string());
            }
        }
        Host::Ipv6(v6) => {
            if !is_global_ip(IpAddr::V6(v6)) {
                return Err(INVALID_PUBLIC_URL_MSG.to_string());
            }
        }
        Host::Domain(domain) => {
            let normalized = domain.to_lowercase().trim_end_matches('.').to_string();
            if normalized.is_empty()
                || normalized == "localhost"
                || normalized.chars().all(|c| c.is_ascii_digit())
            {
                return Err(INVALID_PUBLIC_URL_MSG.to_string());
            }
            let ips = dns
                .resolve(&normalized)
                .await
                .map_err(|_| INVALID_PUBLIC_URL_MSG.to_string())?;
            if ips.is_empty() || ips.into_iter().any(|ip| !is_global_ip(ip)) {
                return Err(INVALID_PUBLIC_URL_MSG.to_string());
            }
        }
    }

    Ok(parsed)
}

fn served_file_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"^[0-9a-f]{32}\.(mp4|mp3|mkv|webm|m4a|opus|mov)$").expect("valid file regex")
    })
}

pub fn is_valid_served_filename(filename: &str) -> bool {
    served_file_regex().is_match(filename)
}

/// Resolve a served filename strictly inside download_dir, requiring a non-empty regular file.
pub fn resolve_served_file(download_dir: &Path, filename: &str) -> Option<PathBuf> {
    if !is_valid_served_filename(filename) {
        return None;
    }
    let canon_dir = download_dir.canonicalize().ok()?;
    let target = download_dir.join(filename).canonicalize().ok()?;
    if !target.starts_with(&canon_dir) {
        return None;
    }
    let meta = target.metadata().ok()?;
    if !meta.is_file() || meta.len() == 0 {
        return None;
    }
    Some(target)
}
