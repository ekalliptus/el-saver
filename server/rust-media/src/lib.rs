pub mod bilibili;
pub mod cache;
pub mod config;
pub mod errors;
pub mod handlers;
pub mod instagram;
pub mod jobs;
pub mod media;
pub mod security;
pub mod threads;
pub mod youtube;
pub mod ytdlp;

use std::sync::Arc;

use axum::extract::DefaultBodyLimit;
use axum::http::{header, HeaderName, HeaderValue, Method};
use axum::routing::{get, post};
use axum::Router;
use tower_http::cors::CorsLayer;
use tower_http::trace::TraceLayer;

use crate::handlers::{
    create_download_job, get_download, get_download_job, get_info, health, serve_file, AppState,
};

/// Build the Axum router matching the legacy FastAPI endpoints and middleware.
pub fn build_router(state: Arc<AppState>) -> Router {
    let cors = CorsLayer::new()
        .allow_origin(HeaderValue::from_static("https://saver.ekalliptus.com"))
        .allow_methods([Method::GET, Method::POST, Method::OPTIONS])
        .allow_headers([
            header::CONTENT_TYPE,
            HeaderName::from_static("x-api-key"),
            header::RANGE,
        ]);

    Router::new()
        .route("/health", get(health))
        .route("/info", post(get_info))
        .route("/download", post(get_download))
        .route("/jobs/download", post(create_download_job))
        .route("/jobs/{job_id}", get(get_download_job))
        .route("/files/{filename}", get(serve_file))
        .with_state(state)
        .layer(DefaultBodyLimit::max(64 * 1024))
        .layer(cors)
        .layer(TraceLayer::new_for_http())
}
