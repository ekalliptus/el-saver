use std::env;
use std::path::PathBuf;

pub const THREADS_MAX_BYTES: usize = 4 * 1024 * 1024;
pub const THREADS_TIMEOUT_SECS: u64 = 10;
pub const INFO_RATE_LIMIT: (usize, u64) = (40, 60);
pub const DOWNLOAD_RATE_LIMIT: (usize, u64) = (20, 60);
pub const JOBS_POLL_RATE_LIMIT: (usize, u64) = (180, 60);
pub const YTDLP_INFO_TIMEOUT_SECS: u64 = 60;
pub const YTDLP_DOWNLOAD_TIMEOUT_SECS: u64 = 300;
pub const YTDLP_VERSION_TIMEOUT_SECS: u64 = 5;

#[derive(Debug, Clone)]
pub struct AppConfig {
    pub api_key: String,
    pub download_dir: PathBuf,
    pub public_base_url: String,
    pub cookie_dir: PathBuf,
    pub ytdlp_bin: String,
    pub bind_addr: String,
    pub max_concurrent_info: usize,
    pub max_concurrent_downloads: usize,
    pub queue_wait_timeout_secs: u64,
    pub info_cache_ttl_secs: u64,
    pub info_cache_max_entries: usize,
    pub download_ttl_secs: u64,
}

fn env_usize(name: &str, default: usize) -> usize {
    env::var(name)
        .ok()
        .and_then(|v| v.trim().parse::<usize>().ok())
        .filter(|&v| v > 0)
        .unwrap_or(default)
}

fn env_u64_allow_zero(name: &str, default: u64) -> u64 {
    env::var(name)
        .ok()
        .and_then(|v| v.trim().parse::<u64>().ok())
        .unwrap_or(default)
}

impl AppConfig {
    /// Load configuration from environment variables, failing fast on weak or unset API keys.
    pub fn from_env() -> Result<Self, String> {
        let api_key = env::var("API_KEY").unwrap_or_else(|_| "change-me".to_string());
        if api_key.is_empty() || api_key == "change-me" {
            return Err("API_KEY must be set to a strong secret in the environment".to_string());
        }

        let download_dir = env::var("DOWNLOAD_DIR")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| env::temp_dir().join("ytdlp-downloads"));

        let public_base_url = env::var("PUBLIC_BASE_URL")
            .unwrap_or_default()
            .trim_end_matches('/')
            .to_string();

        let cookie_dir = env::var("COOKIE_DIR")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/opt/anrsaver/cookies"));

        let ytdlp_bin = env::var("YTDLP_BIN")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| "yt-dlp".to_string());

        let bind_addr = env::var("BIND_ADDR")
            .ok()
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| "127.0.0.1:9002".to_string());

        Ok(Self {
            api_key,
            download_dir,
            public_base_url,
            cookie_dir,
            ytdlp_bin,
            bind_addr,
            max_concurrent_info: env_usize("MAX_CONCURRENT_INFO", 8),
            max_concurrent_downloads: env_usize("MAX_CONCURRENT_DOWNLOADS", 4),
            queue_wait_timeout_secs: env_usize("QUEUE_WAIT_TIMEOUT_SECS", 15) as u64,
            info_cache_ttl_secs: env_u64_allow_zero("INFO_CACHE_TTL_SECS", 120),
            info_cache_max_entries: env_usize("INFO_CACHE_MAX_ENTRIES", 256),
            download_ttl_secs: env_u64_allow_zero("DOWNLOAD_TTL_SECS", 3600),
        })
    }
}
