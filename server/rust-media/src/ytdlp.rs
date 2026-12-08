use std::process::Stdio;
use std::time::Duration;

use async_trait::async_trait;
use tokio::io::{AsyncRead, AsyncReadExt};
use tokio::process::Command;

use crate::config::YTDLP_VERSION_TIMEOUT_SECS;

const MAX_STDOUT_BYTES: usize = 4 * 1024 * 1024;
const MAX_STDERR_BYTES: usize = 1024 * 1024;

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

/// Kills the child process group on Unix when dropped before `disarm()`, so a
/// timed-out or client-aborted request cannot leave orphan ffmpeg children running.
struct ProcessGroupGuard {
    pgid: Option<u32>,
}

impl ProcessGroupGuard {
    fn new(pid: Option<u32>) -> Self {
        Self { pgid: pid }
    }

    fn kill_now(&mut self) {
        if let Some(pid) = self.pgid.take() {
            #[cfg(unix)]
            {
                let _ = std::process::Command::new("kill")
                    .args(["-9", &format!("-{pid}")])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status();
            }
            #[cfg(not(unix))]
            {
                let _ = pid;
            }
        }
    }

    fn disarm(&mut self) {
        self.pgid = None;
    }
}

impl Drop for ProcessGroupGuard {
    fn drop(&mut self) {
        self.kill_now();
    }
}

async fn read_capped<R: AsyncRead + Unpin>(mut reader: R, max_bytes: usize) -> std::io::Result<Vec<u8>> {
    let mut out = Vec::new();
    let mut buf = [0u8; 8192];
    loop {
        let n = reader.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        let remaining = max_bytes.saturating_sub(out.len());
        if remaining > 0 {
            let take = n.min(remaining);
            out.extend_from_slice(&buf[..take]);
        }
    }
    Ok(out)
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
            .args([
                "--ies",
                "default,-generic",
                "--proto",
                "http,https",
                "--max-filesize",
                "500M",
                "--match-filter",
                "!is_live",
                "--socket-timeout",
                "15",
                "--retries",
                "2",
            ])
            .args(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);

        #[cfg(unix)]
        {
            cmd.process_group(0);
        }

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Failed to launch yt-dlp: {e}"))?;

        let mut guard = ProcessGroupGuard::new(child.id());
        let stdout_pipe = child
            .stdout
            .take()
            .ok_or_else(|| "Missing stdout pipe".to_string())?;
        let stderr_pipe = child
            .stderr
            .take()
            .ok_or_else(|| "Missing stderr pipe".to_string())?;

        let run_future = async {
            let (stdout_res, stderr_res, status_res) = tokio::join!(
                read_capped(stdout_pipe, MAX_STDOUT_BYTES),
                read_capped(stderr_pipe, MAX_STDERR_BYTES),
                child.wait(),
            );
            let status = status_res.map_err(|e| format!("Failed to wait yt-dlp: {e}"))?;
            let stdout_bytes = stdout_res.unwrap_or_default();
            let stderr_bytes = stderr_res.unwrap_or_default();
            Ok::<_, String>((status, stdout_bytes, stderr_bytes))
        };

        let (status, stdout_bytes, stderr_bytes) =
            match tokio::time::timeout(Duration::from_secs(timeout_secs), run_future).await {
                Ok(res) => res?,
                Err(_) => {
                    guard.kill_now();
                    let _ = child.kill().await;
                    let _ = child.wait().await;
                    return Err("Request timed out".to_string());
                }
            };

        guard.disarm();

        let stdout = String::from_utf8_lossy(&stdout_bytes).into_owned();
        let stderr = String::from_utf8_lossy(&stderr_bytes).into_owned();

        if !status.success() {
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
