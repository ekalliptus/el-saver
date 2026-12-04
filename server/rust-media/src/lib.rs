pub mod cache;
pub mod config;
pub mod errors;
pub mod handlers;
pub mod media;
pub mod security;
pub mod threads;
pub mod ytdlp;

use std::sync::Arc;

use axum::extract::DefaultBodyLimit;
use axum::routing::{get, post};
use axum::Router;
use tower_http::cors::CorsLayer;
use tower_http::trace::TraceLayer;

use crate::handlers::{get_download, get_info, health, serve_file, AppState};

/// Build the Axum router matching the legacy FastAPI endpoints and middleware.
pub fn build_router(state: Arc<AppState>) -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/info", post(get_info))
        .route("/download", post(get_download))
        .route("/files/{filename}", get(serve_file))
        .with_state(state)
        .layer(DefaultBodyLimit::max(64 * 1024))
        .layer(CorsLayer::very_permissive())
        .layer(TraceLayer::new_for_http())
}
