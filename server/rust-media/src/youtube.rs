use std::path::Path;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use async_trait::async_trait;
use reqwest::header::{AUTHORIZATION, COOKIE, ORIGIN, USER_AGENT};
use serde_json::{json, Value};
use url::Url;

use crate::media::{build_info_response, host_matches};

fn is_valid_video_id(candidate: &str) -> bool {
    candidate.len() == 11
        && candidate
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// Extract an 11-character YouTube video ID from standard watch, shorts, share, embed, or music URLs.
pub fn extract_youtube_video_id(raw_url: &str) -> Option<String> {
    let parsed = Url::parse(raw_url.trim()).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return None;
    }
    let host = parsed.host_str()?.to_lowercase();

    if host == "youtu.be" {
        let id = parsed
            .path()
            .split('/')
            .find(|s| !s.is_empty())
            .filter(|s| is_valid_video_id(s))?;
        return Some(id.to_string());
    }

    if host_matches(&host, "youtube.com") || host_matches(&host, "youtube-nocookie.com") {
        for (k, v) in parsed.query_pairs() {
            if k == "v" && is_valid_video_id(&v) {
                return Some(v.into_owned());
            }
        }
        let parts: Vec<&str> = parsed.path().split('/').filter(|s| !s.is_empty()).collect();
        if parts.len() >= 2
            && matches!(parts[0], "shorts" | "embed" | "live" | "v")
            && is_valid_video_id(parts[1])
        {
            return Some(parts[1].to_string());
        }
    }

    None
}

/// Pure-Rust RFC 3174 SHA-1 digest rendered as lowercase hex (for SAPISIDHASH).
pub fn sha1_hex(input: &[u8]) -> String {
    let mut msg = input.to_vec();
    let bit_len = (input.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bit_len.to_be_bytes());

    let mut h0: u32 = 0x6745_2301;
    let mut h1: u32 = 0xEFCD_AB89;
    let mut h2: u32 = 0x98BA_DCFE;
    let mut h3: u32 = 0x1032_5476;
    let mut h4: u32 = 0xC3D2_E1F0;

    for chunk in msg.chunks_exact(64) {
        let mut w = [0u32; 80];
        for i in 0..16 {
            let off = i * 4;
            w[i] = u32::from_be_bytes([chunk[off], chunk[off + 1], chunk[off + 2], chunk[off + 3]]);
        }
        for i in 16..80 {
            w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotate_left(1);
        }

        let (mut a, mut b, mut c, mut d, mut e) = (h0, h1, h2, h3, h4);
        for (i, &wi) in w.iter().enumerate() {
            let (f, k) = match i {
                0..=19 => ((b & c) | ((!b) & d), 0x5A82_7999),
                20..=39 => (b ^ c ^ d, 0x6ED9_EBA1),
                40..=59 => ((b & c) | (b & d) | (c & d), 0x8F1B_BCDC),
                _ => (b ^ c ^ d, 0xCA62_C1D6),
            };
            let temp = a
                .rotate_left(5)
                .wrapping_add(f)
                .wrapping_add(e)
                .wrapping_add(k)
                .wrapping_add(wi);
            e = d;
            d = c;
            c = b.rotate_left(30);
            b = a;
            a = temp;
        }

        h0 = h0.wrapping_add(a);
        h1 = h1.wrapping_add(b);
        h2 = h2.wrapping_add(c);
        h3 = h3.wrapping_add(d);
        h4 = h4.wrapping_add(e);
    }

    format!("{h0:08x}{h1:08x}{h2:08x}{h3:08x}{h4:08x}")
}

fn sapisidhash_header(sapisid: &str, origin: &str) -> String {
    let now_secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let digest = sha1_hex(format!("{now_secs} {sapisid} {origin}").as_bytes());
    format!("SAPISIDHASH {now_secs}_{digest}")
}

/// Read non-expired YouTube Netscape cookies plus SAPISID for authenticated InnerTube calls.
pub fn read_youtube_cookie_auth(cookie_dir: &Path) -> Option<(String, Option<String>)> {
    let raw = std::fs::read_to_string(cookie_dir.join("youtube.txt")).ok()?;
    let now_secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);

    let mut pairs = Vec::new();
    let mut sapisid = None;
    let mut secure_3p = None;
    let mut secure_1p = None;

    for line in raw.lines() {
        let trimmed = line.trim_matches(&['\r', '\n', ' '][..]);
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let cols: Vec<&str> = trimmed.split('\t').collect();
        if cols.len() < 7 {
            continue;
        }
        let exp = cols[4].trim().parse::<u64>().unwrap_or(0);
        if exp > 0 && exp < now_secs {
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
        match name {
            "SAPISID" if !value.is_empty() => sapisid = Some(value.to_string()),
            "__Secure-3PAPISID" if !value.is_empty() => secure_3p = Some(value.to_string()),
            "__Secure-1PAPISID" if !value.is_empty() => secure_1p = Some(value.to_string()),
            _ => {}
        }
        pairs.push(format!("{name}={value}"));
    }

    if pairs.is_empty() {
        None
    } else {
        Some((pairs.join("; "), sapisid.or(secure_3p).or(secure_1p)))
    }
}

fn normalize_mime_ext(mime: &str) -> (&str, String) {
    let media_part = mime.split(';').next().unwrap_or("").trim();
    let (kind, subtype) = media_part.split_once('/').unwrap_or(("video", "mp4"));
    let ext = match subtype.to_lowercase().as_str() {
        "3gpp" => "mp4".to_string(),
        other => other.to_string(),
    };
    (kind, ext)
}

/// Transform a raw InnerTube `/youtubei/v1/player` JSON payload into `/info` response schema.
pub fn parse_innertube_player_info(player: &Value) -> Result<Value, String> {
    let playability = player.get("playabilityStatus").and_then(Value::as_object);
    let status = playability
        .and_then(|p| p.get("status"))
        .and_then(Value::as_str)
        .unwrap_or("");
    if status != "OK" {
        let reason = playability
            .and_then(|p| p.get("reason"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .unwrap_or("InnerTube playback unavailable");
        return Err(reason.to_string());
    }

    let vd = player
        .get("videoDetails")
        .and_then(Value::as_object)
        .ok_or_else(|| "Missing videoDetails in InnerTube response".to_string())?;

    if vd.get("isLive").and_then(Value::as_bool) == Some(true)
        || vd.get("isUpcoming").and_then(Value::as_bool) == Some(true)
    {
        return Err("Live streams are not supported".to_string());
    }

    let streaming = player
        .get("streamingData")
        .and_then(Value::as_object)
        .ok_or_else(|| "Missing streamingData in InnerTube response".to_string())?;

    let mut normalized_formats = Vec::new();
    for key in ["formats", "adaptiveFormats"] {
        if let Some(arr) = streaming.get(key).and_then(Value::as_array) {
            for item in arr {
                let mime = item.get("mimeType").and_then(Value::as_str).unwrap_or("");
                if mime.is_empty() {
                    continue;
                }
                let (kind, ext) = normalize_mime_ext(mime);
                let size = item.get("contentLength").and_then(|v| {
                    v.as_u64()
                        .or_else(|| v.as_str().and_then(|s| s.parse::<u64>().ok()))
                });

                if kind.eq_ignore_ascii_case("audio") {
                    normalized_formats.push(json!({
                        "vcodec": "none",
                        "acodec": if ext == "webm" { "opus" } else { "aac" },
                        "ext": ext,
                        "filesize": size,
                    }));
                } else if kind.eq_ignore_ascii_case("video") {
                    let height = item.get("height").and_then(Value::as_i64).unwrap_or(0);
                    if height <= 0 {
                        continue;
                    }
                    let has_audio = key == "formats"
                        || item.get("audioQuality").is_some()
                        || item.get("audioChannels").is_some();
                    normalized_formats.push(json!({
                        "height": height,
                        "vcodec": if mime.contains("avc1") { "avc1" } else if mime.contains("vp9") { "vp9" } else { "video" },
                        "acodec": if has_audio { "aac" } else { "none" },
                        "ext": ext,
                        "filesize": size,
                    }));
                }
            }
        }
    }

    let title = vd.get("title").and_then(Value::as_str).unwrap_or("");
    let uploader = vd.get("author").and_then(Value::as_str).unwrap_or("");
    let duration = vd
        .get("lengthSeconds")
        .and_then(|v| {
            v.as_u64()
                .or_else(|| v.as_str().and_then(|s| s.parse::<u64>().ok()))
        });
    let thumbnail = vd
        .get("thumbnail")
        .and_then(|t| t.get("thumbnails"))
        .and_then(Value::as_array)
        .and_then(|thumbs| thumbs.last())
        .and_then(|last| last.get("url"))
        .and_then(Value::as_str)
        .unwrap_or("");

    let synthetic = json!({
        "title": title,
        "thumbnail": thumbnail,
        "duration": duration,
        "uploader": uploader,
        "formats": normalized_formats,
    });
    let info = build_info_response(&synthetic);
    let formats_empty = info
        .get("formats")
        .and_then(Value::as_array)
        .map(|a| a.is_empty())
        .unwrap_or(true);
    let audio_null = info.get("audio").map(Value::is_null).unwrap_or(true);
    if formats_empty && audio_null {
        return Err("No playable formats in InnerTube response".to_string());
    }

    Ok(info)
}

#[async_trait]
pub trait YoutubeInfoFetcher: Send + Sync {
    async fn fetch_info(&self, video_id: &str, cookie_dir: &Path) -> Result<Value, String>;
}

pub struct HttpYoutubeInfoFetcher {
    client: reqwest::Client,
    pot_base_url: String,
}

impl Default for HttpYoutubeInfoFetcher {
    fn default() -> Self {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(8))
            .pool_idle_timeout(Duration::from_secs(90))
            .tcp_keepalive(Duration::from_secs(30))
            .build()
            .expect("reqwest youtube client builds");
        let pot_base_url = std::env::var("POT_SERVER_URL")
            .ok()
            .map(|s| s.trim().trim_end_matches('/').to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "http://127.0.0.1:4416".to_string());
        Self {
            client,
            pot_base_url,
        }
    }
}

impl HttpYoutubeInfoFetcher {
    async fn fetch_po_token(&self, video_id: &str) -> Option<String> {
        let resp = self
            .client
            .post(format!("{}/get_pot", self.pot_base_url))
            .timeout(Duration::from_secs(2))
            .json(&json!({ "content_binding": video_id }))
            .send()
            .await
            .ok()?;
        if !resp.status().is_success() {
            return None;
        }
        let data: Value = resp.json().await.ok()?;
        data.get("poToken")
            .or_else(|| data.get("po_token"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
    }

    async fn query_mweb(
        &self,
        video_id: &str,
        cookie_auth: Option<&(String, Option<String>)>,
        po_token: Option<&str>,
    ) -> Result<Value, String> {
        let mut body = json!({
            "videoId": video_id,
            "context": {
                "client": {
                    "clientName": "MWEB",
                    "clientVersion": "2.20250101.00.00",
                    "hl": "en",
                    "gl": "US",
                }
            },
        });
        if let Some(pot) = po_token {
            body["serviceIntegrityDimensions"] = json!({ "poToken": pot });
        }

        let mut req = self
            .client
            .post("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
            .header(
                USER_AGENT,
                "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36",
            )
            .json(&body);

        if let Some((cookies, sapisid)) = cookie_auth {
            req = req
                .header(COOKIE, cookies.as_str())
                .header(ORIGIN, "https://www.youtube.com");
            if let Some(sid) = sapisid {
                req = req.header(AUTHORIZATION, sapisidhash_header(sid, "https://www.youtube.com"));
            }
        }

        let resp = req.send().await.map_err(|e| e.to_string())?;
        if !resp.status().is_success() {
            return Err(format!("InnerTube HTTP {}", resp.status().as_u16()));
        }
        let player: Value = resp.json().await.map_err(|e| e.to_string())?;
        parse_innertube_player_info(&player)
    }
}

#[async_trait]
impl YoutubeInfoFetcher for HttpYoutubeInfoFetcher {
    async fn fetch_info(&self, video_id: &str, cookie_dir: &Path) -> Result<Value, String> {
        let cookie_auth = read_youtube_cookie_auth(cookie_dir);
        let po_token = self.fetch_po_token(video_id).await;

        if let Some(auth) = cookie_auth.as_ref() {
            if let Ok(info) = self
                .query_mweb(video_id, Some(auth), po_token.as_deref())
                .await
            {
                return Ok(info);
            }
        }

        self.query_mweb(video_id, None, po_token.as_deref()).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn sha1_hex_matches_rfc_vector() {
        assert_eq!(
            sha1_hex(b"abc"),
            "a9993e364706816aba3e25717850c26c9cd0d89d"
        );
    }

    #[test]
    fn extract_youtube_video_id_handles_all_url_shapes() {
        for url in [
            "https://youtu.be/meFcPRAMVzw?si=jGGAJ",
            "https://www.youtube.com/watch?v=X4OW-LJW7jk&t=12",
            "https://m.youtube.com/shorts/dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=meFcPRAMVzw",
            "https://www.youtube-nocookie.com/embed/X4OW-LJW7jk",
        ] {
            let id = extract_youtube_video_id(url).expect(url);
            assert_eq!(id.len(), 11);
        }
        assert_eq!(
            extract_youtube_video_id("https://www.youtube.com/playlist?list=PL123"),
            None
        );
        assert_eq!(
            extract_youtube_video_id("https://www.threads.com/@zuck/post/Dgps-VkkfXs"),
            None
        );
    }

    #[test]
    fn parse_innertube_player_info_maps_formats_and_rejects_errors() {
        let ok_payload = json!({
            "playabilityStatus": { "status": "OK" },
            "videoDetails": {
                "title": "Demo Video",
                "author": "Channel Name",
                "lengthSeconds": "125",
                "thumbnail": {
                    "thumbnails": [
                        { "url": "https://i.ytimg.com/small.jpg" },
                        { "url": "https://i.ytimg.com/hq.jpg" }
                    ]
                }
            },
            "streamingData": {
                "adaptiveFormats": [
                    { "mimeType": "video/mp4; codecs=\"avc1.640028\"", "height": 1080, "contentLength": "2048000" },
                    { "mimeType": "video/webm; codecs=\"vp9\"", "height": 720, "contentLength": "1024000" },
                    { "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "contentLength": "256000" }
                ]
            }
        });
        let info = parse_innertube_player_info(&ok_payload).unwrap();
        assert_eq!(info["status"], "ok");
        assert_eq!(info["title"], "Demo Video");
        assert_eq!(info["uploader"], "Channel Name");
        assert_eq!(info["duration"], 125);
        assert_eq!(info["thumbnail"], "https://i.ytimg.com/hq.jpg");
        assert_eq!(info["formats"][0]["quality"], "1080p");
        assert_eq!(info["formats"][0]["filesize"], 2048000);
        assert_eq!(info["audio"]["extension"], ".mp3");

        let bot_payload = json!({
            "playabilityStatus": {
                "status": "LOGIN_REQUIRED",
                "reason": "Sign in to confirm you're not a bot"
            }
        });
        let err = parse_innertube_player_info(&bot_payload).unwrap_err();
        assert!(err.contains("not a bot"));

        let live_payload = json!({
            "playabilityStatus": { "status": "OK" },
            "videoDetails": { "isLive": true, "title": "Live" }
        });
        assert!(parse_innertube_player_info(&live_payload).is_err());
    }

    #[test]
    fn read_youtube_cookie_auth_extracts_sapisid_and_skips_expired() {
        let tmp = TempDir::new().unwrap();
        let future_exp = 4_102_444_800u64;
        std::fs::write(
            tmp.path().join("youtube.txt"),
            format!(
                ".youtube.com\tTRUE\t/\tTRUE\t{future_exp}\tSAPISID\tsap_val\n\
                 .youtube.com\tTRUE\t/\tTRUE\t1000\tOLD_COOKIE\tstale\n\
                 .youtube.com\tTRUE\t/\tTRUE\t{future_exp}\tLOGIN_INFO\tli_val\n"
            ),
        )
        .unwrap();

        let (header, sapisid) = read_youtube_cookie_auth(tmp.path()).unwrap();
        assert!(header.contains("SAPISID=sap_val"));
        assert!(header.contains("LOGIN_INFO=li_val"));
        assert!(!header.contains("OLD_COOKIE"));
        assert_eq!(sapisid.as_deref(), Some("sap_val"));
    }
}
