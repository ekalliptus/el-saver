use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use uuid::Uuid;

const MAX_STORED_JOBS: usize = 128;
const MAX_ACTIVE_JOBS: usize = 16;
const JOB_TTL: Duration = Duration::from_secs(900);

#[derive(Debug, Clone)]
pub enum DownloadJobStatus {
    Queued,
    Processing,
    Done { result: Value },
    Error { detail: String, error_type: String },
}

#[derive(Debug, Clone)]
struct DownloadJobRecord {
    status: DownloadJobStatus,
    updated_at: Instant,
}

#[derive(Debug, Default)]
pub struct DownloadJobStore {
    jobs: Mutex<HashMap<String, DownloadJobRecord>>,
}

impl DownloadJobStore {
    pub fn new() -> Self {
        Self {
            jobs: Mutex::new(HashMap::new()),
        }
    }

    fn prune_expired(map: &mut HashMap<String, DownloadJobRecord>, now: Instant) {
        map.retain(|_, record| now.saturating_duration_since(record.updated_at) < JOB_TTL);
    }

    fn is_valid_job_id(job_id: &str) -> bool {
        job_id.len() == 32 && job_id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    }

    /// Allocate a new queued download job unless active capacity is saturated.
    pub fn create_job(&self) -> Result<String, ()> {
        let now = Instant::now();
        let mut map = self.jobs.lock().expect("download jobs mutex poisoned");
        Self::prune_expired(&mut map, now);

        let active_count = map
            .values()
            .filter(|r| {
                matches!(
                    r.status,
                    DownloadJobStatus::Queued | DownloadJobStatus::Processing
                )
            })
            .count();
        if active_count >= MAX_ACTIVE_JOBS {
            return Err(());
        }

        if map.len() >= MAX_STORED_JOBS {
            if let Some(oldest_done) = map
                .iter()
                .filter(|(_, r)| {
                    matches!(
                        r.status,
                        DownloadJobStatus::Done { .. } | DownloadJobStatus::Error { .. }
                    )
                })
                .min_by_key(|(_, r)| r.updated_at)
                .map(|(k, _)| k.clone())
            {
                map.remove(&oldest_done);
            } else {
                return Err(());
            }
        }

        let job_id = Uuid::new_v4().simple().to_string();
        map.insert(
            job_id.clone(),
            DownloadJobRecord {
                status: DownloadJobStatus::Queued,
                updated_at: now,
            },
        );
        Ok(job_id)
    }

    pub fn set_processing(&self, job_id: &str) {
        let mut map = self.jobs.lock().expect("download jobs mutex poisoned");
        if let Some(record) = map.get_mut(job_id) {
            record.status = DownloadJobStatus::Processing;
            record.updated_at = Instant::now();
        }
    }

    pub fn set_done(&self, job_id: &str, result: Value) {
        let mut map = self.jobs.lock().expect("download jobs mutex poisoned");
        if let Some(record) = map.get_mut(job_id) {
            record.status = DownloadJobStatus::Done { result };
            record.updated_at = Instant::now();
        }
    }

    pub fn set_error(&self, job_id: &str, detail: String, error_type: String) {
        let mut map = self.jobs.lock().expect("download jobs mutex poisoned");
        if let Some(record) = map.get_mut(job_id) {
            record.status = DownloadJobStatus::Error { detail, error_type };
            record.updated_at = Instant::now();
        }
    }

    pub fn get_json(&self, job_id: &str) -> Option<Value> {
        if !Self::is_valid_job_id(job_id) {
            return None;
        }
        let now = Instant::now();
        let mut map = self.jobs.lock().expect("download jobs mutex poisoned");
        let record = map.get(job_id)?;
        if now.saturating_duration_since(record.updated_at) >= JOB_TTL {
            map.remove(job_id);
            return None;
        }

        let payload = match &record.status {
            DownloadJobStatus::Queued => json!({
                "jobId": job_id,
                "status": "queued",
            }),
            DownloadJobStatus::Processing => json!({
                "jobId": job_id,
                "status": "processing",
            }),
            DownloadJobStatus::Done { result } => json!({
                "jobId": job_id,
                "status": "done",
                "result": result,
            }),
            DownloadJobStatus::Error { detail, error_type } => json!({
                "jobId": job_id,
                "status": "error",
                "detail": detail,
                "errorType": error_type,
            }),
        };
        Some(payload)
    }
}
