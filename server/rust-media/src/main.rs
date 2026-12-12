use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use tokio::net::TcpListener;
use tokio::sync::{RwLock, Semaphore};
use tracing::{error, info};

use el_saver_media::bilibili::HttpBilibiliResolver;
use el_saver_media::build_router;
use el_saver_media::cache::InfoCache;
use el_saver_media::config::AppConfig;
use el_saver_media::handlers::AppState;
use el_saver_media::instagram::HttpInstagramFetcher;
use el_saver_media::jobs::DownloadJobStore;
use el_saver_media::security::{sweep_expired_downloads, CachedDnsResolver, RateLimiter, SystemDnsResolver};
use el_saver_media::threads::HttpThreadsFetcher;
use el_saver_media::youtube::HttpYoutubeInfoFetcher;
use el_saver_media::ytdlp::SubprocessYtdlpRunner;

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "el_saver_media=info,tower_http=info".into()),
        )
        .init();

    let config = match AppConfig::from_env() {
        Ok(cfg) => cfg,
        Err(err) => {
            error!("Configuration error: {err}");
            std::process::exit(1);
        }
    };

    if let Err(err) = std::fs::create_dir_all(&config.download_dir) {
        error!("Failed to create DOWNLOAD_DIR {:?}: {err}", config.download_dir);
        std::process::exit(1);
    }

    let bind_addr = config.bind_addr.clone();
    let ytdlp_bin = config.ytdlp_bin.clone();
    let sweep_dir = config.download_dir.clone();
    let download_ttl = Duration::from_secs(config.download_ttl_secs);

    let state = Arc::new(AppState {
        info_semaphore: Arc::new(Semaphore::new(config.max_concurrent_info)),
        download_semaphore: Arc::new(Semaphore::new(config.max_concurrent_downloads)),
        info_cache: InfoCache::new(
            Duration::from_secs(config.info_cache_ttl_secs),
            config.info_cache_max_entries,
        ),
        download_cache: InfoCache::new(download_ttl, 64),
        jobs: DownloadJobStore::new(),
        health_cache: RwLock::new(None),
        config,
        rate_limiter: RateLimiter::default(),
        dns: Arc::new(CachedDnsResolver::new(
            SystemDnsResolver,
            Duration::from_secs(60),
        )),
        ytdlp: Arc::new(SubprocessYtdlpRunner::new(ytdlp_bin)),
        youtube_info: Arc::new(HttpYoutubeInfoFetcher::default()),
        threads: Arc::new(HttpThreadsFetcher::default()),
        instagram: Arc::new(HttpInstagramFetcher::default()),
        bilibili: Arc::new(HttpBilibiliResolver::default()),
    });

    if !download_ttl.is_zero() {
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(300));
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            loop {
                interval.tick().await;
                let removed = sweep_expired_downloads(&sweep_dir, download_ttl).await;
                if removed > 0 {
                    info!("Swept {removed} expired download file(s)");
                }
            }
        });
    }

    let app = build_router(state);
    let listener = match TcpListener::bind(&bind_addr).await {
        Ok(l) => l,
        Err(err) => {
            error!("Failed to bind {bind_addr}: {err}");
            std::process::exit(1);
        }
    };

    info!("el-saver-media listening on {bind_addr}");

    if let Err(err) = axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown_signal())
    .await
    {
        error!("Server error: {err}");
        std::process::exit(1);
    }
}

async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };

    #[cfg(unix)]
    let terminate = async {
        use tokio::signal::unix::{signal, SignalKind};
        if let Ok(mut sig) = signal(SignalKind::terminate()) {
            sig.recv().await;
        } else {
            std::future::pending::<()>().await;
        }
    };

    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        _ = ctrl_c => {},
        _ = terminate => {},
    }
}
