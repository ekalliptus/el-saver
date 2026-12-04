use std::process::Stdio;
use std::time::Duration;

use async_trait::async_trait;
use tokio::process::Command;

use crate::config::YTDLP_VERSION_TIMEOUT_SECS;

#[derive(Debug, Clone)]
pub struct YtdlpOutput {
    pub stdout: String,
    pub stderr: String,
}

#[async_trait]
pub trait YtdlpRunner: Send + Sync {
    async fn run(&self, args: &[String], timeout_secs: u64) -> Result<YtdlpOutput, String>;
    async fn version(&self) -> String;

    async fn ffmpeg_available(&self) -> bool {
        true
    }

    async fn deno_available(&self) -> bool {
        true
    }
}

#[derive(Debug, Clone)]
pub struct SubprocessYtdlpRunner {
    bin: String,
}

impl SubprocessYtdlpRunner {
    pub fn new(bin: impl Into<String>) -> Self {
        Self { bin: bin.into() }
    }

    async fn check_tool(bin: &str) -> bool {
        let mut cmd = Command::new(bin);
        cmd.arg("--version")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true);

        matches!(
            tokio::time::timeout(Duration::from_secs(3), cmd.status()).await,
            Ok(Ok(status)) if status.success()
        )
    }

    async fn check_ffmpeg() -> bool {
        let mut cmd = Command::new("ffmpeg");
        cmd.arg("-version")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .kill_on_drop(true);

        matches!(
            tokio::time::timeout(Duration::from_secs(3), cmd.status()).await,
            Ok(Ok(status)) if status.success()
        )
    }
}

#[async_trait]
impl YtdlpRunner for SubprocessYtdlpRunner {
    async fn run(&self, args: &[String], timeout_secs: u64) -> Result<YtdlpOutput, String> {
        let mut cmd = Command::new(&self.bin);
        cmd.arg("--no-warnings")
            .args(["--socket-timeout", "15", "--retries", "2"])
            .args(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);

        let output = tokio::time::timeout(Duration::from_secs(timeout_secs), cmd.output())
            .await
            .map_err(|_| "Request timed out".to_string())?
            .map_err(|e| format!("Failed to launch yt-dlp: {e}"))?;

        let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
        let stderr = String::from_utf8_lossy(&output.stderr).into_owned();

        if !output.status.success() {
            let trimmed = stderr.trim();
            return Err(if trimmed.is_empty() {
                "yt-dlp failed".to_string()
            } else {
                trimmed.to_string()
            });
        }

        Ok(YtdlpOutput { stdout, stderr })
    }

    async fn version(&self) -> String {
        let mut cmd = Command::new(&self.bin);
        cmd.arg("--version")
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);

        let result = tokio::time::timeout(
            Duration::from_secs(YTDLP_VERSION_TIMEOUT_SECS),
            cmd.output(),
        )
        .await;

        match result {
            Ok(Ok(out)) if out.status.success() => {
                String::from_utf8_lossy(&out.stdout).trim().to_string()
            }
            _ => "not installed".to_string(),
        }
    }

    async fn ffmpeg_available(&self) -> bool {
        Self::check_ffmpeg().await
    }

    async fn deno_available(&self) -> bool {
        Self::check_tool("deno").await
    }
}
