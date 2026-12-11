use std::collections::HashMap;
use std::fs::OpenOptions;
use std::io::Write;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use url::Url;
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaMetadata {
    pub extension: String,
    pub media_kind: String,
    pub content_type: String,
}

pub fn host_matches(host: &str, domain: &str) -> bool {
    host == domain || host.ends_with(&format!(".{domain}"))
}

/// Map a URL hostname to its cookie file; YouTube Music/embed shares YouTube cookies.
pub fn cookie_platform(raw_url: &str) -> Option<&'static str> {
    let parsed = Url::parse(raw_url).ok()?;
    let host = parsed.host_str()?.to_lowercase();
    let routes: &[(&[&str], &str)] = &[
        (&["youtube.com", "youtu.be", "youtube-nocookie.com"], "youtube"),
        (&["instagram.com", "instagr.am", "threads.net", "threads.com"], "instagram"),
        (&["twitter.com", "x.com"], "twitter"),
        (&["facebook.com", "fb.watch", "fb.com"], "facebook"),
        (&["bilibili.tv", "biliintl.com", "bili.im", "b23.tv", "bilibili.com"], "bilibili"),
        (&["tiktok.com"], "tiktok"),
    ];
    for (domains, platform) in routes {
        if domains.iter().any(|domain| host_matches(&host, domain)) {
            return Some(platform);
        }
    }
    None
}

fn has_valid_netscape_cookies(cookie_file: &Path) -> bool {
    let Ok(meta) = std::fs::metadata(cookie_file) else {
        return false;
    };
    if !meta.is_file() || meta.len() == 0 {
        return false;
    }
    let Ok(raw) = std::fs::read_to_string(cookie_file) else {
        return false;
    };
    raw.lines().any(|line| {
        let trimmed = line.trim();
        !trimmed.is_empty() && !trimmed.starts_with('#') && trimmed.split('\t').count() >= 7
    })
}

/// Return ["--cookies", path] only if a non-empty valid Netscape cookie file exists.
pub fn cookie_args(raw_url: &str, cookie_dir: &Path) -> Vec<String> {
    let Some(platform) = cookie_platform(raw_url) else {
        return Vec::new();
    };
    let cookie_file = cookie_dir.join(format!("{platform}.txt"));
    if has_valid_netscape_cookies(&cookie_file) {
        vec![
            "--cookies".to_string(),
            cookie_file.to_string_lossy().into_owned(),
        ]
    } else {
        Vec::new()
    }
}

/// Guard owning a disposable copy of a Netscape cookie file passed to yt-dlp.
/// Deletes the temp file on drop so yt-dlp's cookie-jar writes never corrupt canonical cookies.
pub struct PreparedCookieArgs {
    pub args: Vec<String>,
    temp_path: Option<PathBuf>,
}

impl Drop for PreparedCookieArgs {
    fn drop(&mut self) {
        if let Some(path) = self.temp_path.take() {
            let _ = std::fs::remove_file(path);
        }
    }
}

/// Copy a valid canonical Netscape cookie file to a unique 0600 temp file for one yt-dlp call.
pub fn prepare_cookie_args(raw_url: &str, cookie_dir: &Path) -> PreparedCookieArgs {
    let empty = || PreparedCookieArgs {
        args: Vec::new(),
        temp_path: None,
    };
    let Some(platform) = cookie_platform(raw_url) else {
        return empty();
    };
    let cookie_file = cookie_dir.join(format!("{platform}.txt"));
    if !has_valid_netscape_cookies(&cookie_file) {
        return empty();
    }

    let bytes = match std::fs::read(&cookie_file) {
        Ok(data) => data,
        Err(err) => {
            tracing::warn!("Failed to read {platform} cookie file: {err}");
            return empty();
        }
    };

    let temp_path =
        std::env::temp_dir().join(format!("elsaver-cookie-{}.txt", Uuid::new_v4().simple()));
    let mut opts = OpenOptions::new();
    opts.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opts.mode(0o600);
    }

    let mut file = match opts.open(&temp_path) {
        Ok(f) => f,
        Err(err) => {
            tracing::warn!("Failed to create disposable {platform} cookie file: {err}");
            return empty();
        }
    };

    if let Err(err) = file.write_all(&bytes).and_then(|()| file.flush()) {
        drop(file);
        let _ = std::fs::remove_file(&temp_path);
        tracing::warn!("Failed to populate disposable {platform} cookie file: {err}");
        return empty();
    }

    PreparedCookieArgs {
        args: vec![
            "--cookies".to_string(),
            temp_path.to_string_lossy().into_owned(),
        ],
        temp_path: Some(temp_path),
    }
}

/// Detect streaming manifest URLs (.m3u8 / .mpd) so /download remuxes them server-side
/// instead of returning a playlist URL that mobile file validation rejects.
pub fn is_manifest_stream_url(raw_url: &str) -> bool {
    let Ok(parsed) = Url::parse(raw_url) else {
        return false;
    };
    let path = parsed.path().to_lowercase();
    path.ends_with(".m3u8") || path.ends_with(".mpd") || path.contains("/hls/")
}

/// Clean control characters and bound title length safely.
pub fn sanitize_title(raw: &str, fallback: &str) -> String {
    let cleaned: String = raw
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if cleaned.is_empty() {
        fallback.to_string()
    } else {
        cleaned.chars().take(180).collect()
    }
}

pub fn content_type_for_served_file(filename: &str) -> &'static str {
    let lower = filename.to_lowercase();
    if lower.ends_with(".mp3") {
        "audio/mpeg"
    } else if lower.ends_with(".m4a") {
        "audio/mp4"
    } else if lower.ends_with(".opus") {
        "audio/opus"
    } else if lower.ends_with(".webm") {
        "video/webm"
    } else if lower.ends_with(".mkv") {
        "video/x-matroska"
    } else if lower.ends_with(".mov") {
        "video/quicktime"
    } else if lower.ends_with(".mp4") {
        "video/mp4"
    } else {
        "application/octet-stream"
    }
}

pub fn media_metadata(extension: &str) -> MediaMetadata {
    let ext = {
        let lower = extension.to_lowercase();
        if lower.starts_with('.') {
            lower
        } else {
            format!(".{lower}")
        }
    };
    let content_type = match ext.as_str() {
        ".mp3" => "audio/mpeg",
        ".m4a" => "audio/mp4",
        ".jpg" | ".jpeg" => "image/jpeg",
        ".png" => "image/png",
        ".webp" => "image/webp",
        ".gif" => "image/gif",
        ".mp4" => "video/mp4",
        ".webm" => "video/webm",
        ".mov" => "video/quicktime",
        ".mkv" => "video/x-matroska",
        ".opus" => "audio/opus",
        _ => "application/octet-stream",
    }
    .to_string();

    let prefix = content_type.split('/').next().unwrap_or("");
    let media_kind = match prefix {
        "audio" | "image" | "video" => prefix.to_string(),
        _ => "video".to_string(),
    };

    MediaMetadata {
        extension: ext,
        media_kind,
        content_type,
    }
}

pub fn extension_from_url(raw_url: &str, fallback: &str) -> String {
    let Ok(parsed) = Url::parse(raw_url) else {
        return fallback.to_string();
    };
    let filename = parsed.path().rsplit('/').next().unwrap_or("");
    if let Some((stem, ext)) = filename.rsplit_once('.') {
        if !stem.is_empty() && !ext.is_empty() && ext.len() <= 5 {
            return format!(".{}", ext.to_lowercase());
        }
    }
    fallback.to_string()
}

pub fn download_response(
    status: &str,
    url: &str,
    title: &str,
    filename: &str,
    public_base_url: &str,
) -> Value {
    let mut final_url = url.to_string();
    if final_url.starts_with('/') && !public_base_url.is_empty() {
        if let Ok(mut parsed_base) = Url::parse(public_base_url) {
            if matches!(parsed_base.scheme(), "http" | "https") && parsed_base.has_host() {
                parsed_base.set_query(None);
                parsed_base.set_fragment(None);
                let normalized = parsed_base.to_string();
                let trimmed = normalized.trim_end_matches('/');
                final_url = format!("{trimmed}{final_url}");
            }
        }
    }

    let suffix = Path::new(filename)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{e}"))
        .unwrap_or_else(|| ".mp4".to_string());
    let meta = media_metadata(&suffix);

    json!({
        "status": status,
        "url": final_url,
        "title": title,
        "filename": filename,
        "extension": meta.extension,
        "mediaKind": meta.media_kind,
        "contentType": meta.content_type,
    })
}

pub fn build_info_response(data: &Value) -> Value {
    let mut by_height: HashMap<i64, Value> = HashMap::new();
    let mut has_audio = false;

    if let Some(items) = data.get("formats").and_then(Value::as_array) {
        for item in items {
            let vcodec = item.get("vcodec").and_then(Value::as_str).unwrap_or("none");
            let acodec = item.get("acodec").and_then(Value::as_str).unwrap_or("none");
            if acodec != "none" && vcodec == "none" {
                has_audio = true;
            }
            let height = item.get("height").and_then(Value::as_i64).unwrap_or(0);
            if vcodec == "none" || height <= 0 {
                continue;
            }
            let size = item
                .get("filesize")
                .and_then(Value::as_u64)
                .or_else(|| item.get("filesize_approx").and_then(Value::as_u64));

            let prev_size = by_height
                .get(&height)
                .and_then(|prev| prev.get("filesize").and_then(Value::as_u64))
                .unwrap_or(0);

            let should_replace = !by_height.contains_key(&height)
                || size.map(|s| prev_size < s).unwrap_or(false);

            if should_replace {
                let raw_ext = item.get("ext").and_then(Value::as_str).unwrap_or("mp4");
                let ext = raw_ext.trim_start_matches('.');
                let dot_ext = format!(".{ext}");
                let meta = media_metadata(&dot_ext);
                by_height.insert(
                    height,
                    json!({
                        "height": height,
                        "ext": ext,
                        "filesize": size,
                        "quality": format!("{height}p"),
                        "extension": meta.extension,
                        "mediaKind": meta.media_kind,
                        "contentType": meta.content_type,
                    }),
                );
            }
        }
    }

    let mut formats: Vec<Value> = by_height.into_values().collect();
    formats.sort_by(|a, b| {
        let ha = a.get("height").and_then(Value::as_i64).unwrap_or(0);
        let hb = b.get("height").and_then(Value::as_i64).unwrap_or(0);
        hb.cmp(&ha)
    });
    formats.truncate(8);

    let audio = if has_audio || formats.is_empty() {
        let meta = media_metadata(".mp3");
        json!({
            "quality": "Audio (MP3)",
            "ext": "mp3",
            "height": 0,
            "filesize": Value::Null,
            "mode": "audio",
            "extension": meta.extension,
            "mediaKind": meta.media_kind,
            "contentType": meta.content_type,
        })
    } else {
        Value::Null
    };

    json!({
        "status": "ok",
        "title": data.get("title").and_then(Value::as_str).unwrap_or(""),
        "thumbnail": data.get("thumbnail").and_then(Value::as_str).unwrap_or(""),
        "duration": data.get("duration").cloned().unwrap_or(Value::Null),
        "uploader": data.get("uploader").and_then(Value::as_str).unwrap_or(""),
        "formats": formats,
        "audio": audio,
    })
}
