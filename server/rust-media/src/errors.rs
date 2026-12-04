use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;

/// Return a stable machine-readable error type matching ytdlp_api._classify_error
/// plus Instagram rate-limit variants before auth patterns.
pub fn classify_error(message: &str) -> &'static str {
    let text = message.to_lowercase();

    if [
        "confirm you\u{2019}re not a bot",
        "confirm you're not a bot",
        "confirm you are not a bot",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "bot-challenge";
    }

    if [
        "http error 429",
        "too many requests",
        "please wait a few minutes",
        "rate limit",
        "rate-limit",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "temporarily-unavailable";
    }

    if [
        "not available in your country",
        "available in your country",
        "blocked in your country",
        "geo restricted",
        "geo-restricted",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "geo-restricted";
    }

    if text.contains("drm") {
        return "drm-protected";
    }

    if [
        "private video",
        "video is private",
        "private account",
        "login required",
        "login to",
        "login page",
        "log in to",
        "sign in to confirm",
        "registered users only",
        "age-restricted",
        "channel members",
        "members-only",
        "members only",
        "authentication required",
        "requires authentication",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "auth-required";
    }

    if [
        "video unavailable",
        "content unavailable",
        "no longer available",
        "has been removed",
        "not found",
        "unsupported url",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "unavailable";
    }

    if [
        "timed out",
        "timeout",
        "temporarily unavailable",
        "connection reset",
        "service unavailable",
    ]
    .iter()
    .any(|pat| text.contains(pat))
    {
        return "temporarily-unavailable";
    }

    "extractor-error"
}

/// Build an HTTP 500 JSON response with a 500-char truncated detail and errorType.
pub fn error_response(message: impl AsRef<str>, error_type: Option<&'static str>) -> Response {
    // Truncate: yt-dlp stderr can be huge and may contain internal paths.
    let truncated: String = message.as_ref().chars().take(500).collect();
    let kind = error_type.unwrap_or_else(|| classify_error(&truncated));
    (
        StatusCode::INTERNAL_SERVER_ERROR,
        Json(json!({
            "detail": truncated,
            "errorType": kind,
        })),
    )
        .into_response()
}

/// Build an HTTP 503 backpressure response when concurrency slots are saturated.
pub fn busy_response() -> Response {
    (
        StatusCode::SERVICE_UNAVAILABLE,
        Json(json!({
            "detail": "Server sedang sibuk memproses unduhan lain, coba lagi sebentar",
            "errorType": "temporarily-unavailable",
        })),
    )
        .into_response()
}

/// Build a JSON error response for auth, rate-limit, and not-found statuses.
pub fn simple_error(status: StatusCode, detail: impl Into<String>) -> Response {
    (status, Json(json!({ "detail": detail.into() }))).into_response()
}
