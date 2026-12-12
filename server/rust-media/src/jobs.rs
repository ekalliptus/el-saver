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
    dedup_key: Option<String>,
}

#[derive(Debug, Default)]
struct DownloadJobState {
    records: HashMap<String, DownloadJobRecord>,
    active_by_key: HashMap<String, String>,
}

#[derive(Debug, Default)]
pub struct DownloadJobStore {
    state: Mutex<DownloadJobState>,
}

impl DownloadJobStore {
    pub fn new() -> Self {
        Self {
            state: Mutex::new(DownloadJobState::default()),
        }
    }

    fn clear_active_key(state: &mut DownloadJobState, job_id: &str) {
        if let Some(dedup_key) = state
            .records
            .get(job_id)
            .and_then(|record| record.dedup_key.clone())
        {
            if state.active_by_key.get(&dedup_key).map(String::as_str) == Some(job_id) {
                state.active_by_key.remove(&dedup_key);
            }
        }
    }

    fn prune_expired(state: &mut DownloadJobState, now: Instant) {
        let expired: Vec<String> = state
            .records
            .iter()
            .filter(|(_, record)| now.saturating_duration_since(record.updated_at) >= JOB_TTL)
            .map(|(job_id, _)| job_id.clone())
            .collect();
        for job_id in expired {
            Self::clear_active_key(state, &job_id);
            state.records.remove(&job_id);
        }
    }

    fn is_valid_job_id(job_id: &str) -> bool {
        job_id.len() == 32 && job_id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    }

    fn allocate_job_locked(
        state: &mut DownloadJobState,
        now: Instant,
        dedup_key: Option<&str>,
    ) -> Result<String, ()> {
        let active_count = state
            .records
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

        if state.records.len() >= MAX_STORED_JOBS {
            if let Some(oldest_done) = state
                .records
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
                Self::clear_active_key(state, &oldest_done);
                state.records.remove(&oldest_done);
            } else {
                return Err(());
            }
        }

        let job_id = Uuid::new_v4().simple().to_string();
        let stored_key = dedup_key.map(str::to_string);
        if let Some(key) = &stored_key {
            state.active_by_key.insert(key.clone(), job_id.clone());
        }
        state.records.insert(
            job_id.clone(),
            DownloadJobRecord {
                status: DownloadJobStatus::Queued,
                updated_at: now,
                dedup_key: stored_key,
            },
        );
        Ok(job_id)
    }

    /// Allocate a new queued download job unless active capacity is saturated.
    pub fn create_job(&self) -> Result<String, ()> {
        let now = Instant::now();
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        Self::prune_expired(&mut state, now);
        Self::allocate_job_locked(&mut state, now, None)
    }

    /// Return an existing queued/processing `jobId` for `dedup_key` (with `is_new = false`)
    /// or allocate a fresh job (with `is_new = true`).
    pub fn get_or_create_job(&self, dedup_key: &str) -> Result<(String, bool), ()> {
        let now = Instant::now();
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        Self::prune_expired(&mut state, now);

        if let Some(existing_id) = state.active_by_key.get(dedup_key).cloned() {
            if let Some(record) = state.records.get(&existing_id) {
                if matches!(
                    record.status,
                    DownloadJobStatus::Queued | DownloadJobStatus::Processing
                ) {
                    return Ok((existing_id, false));
                }
            }
            state.active_by_key.remove(dedup_key);
        }

        let job_id = Self::allocate_job_locked(&mut state, now, Some(dedup_key))?;
        Ok((job_id, true))
    }

    pub fn set_processing(&self, job_id: &str) {
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        if let Some(record) = state.records.get_mut(job_id) {
            record.status = DownloadJobStatus::Processing;
            record.updated_at = Instant::now();
        }
    }

    pub fn set_done(&self, job_id: &str, result: Value) {
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        Self::clear_active_key(&mut state, job_id);
        if let Some(record) = state.records.get_mut(job_id) {
            record.status = DownloadJobStatus::Done { result };
            record.updated_at = Instant::now();
        }
    }

    pub fn set_error(&self, job_id: &str, detail: String, error_type: String) {
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        Self::clear_active_key(&mut state, job_id);
        if let Some(record) = state.records.get_mut(job_id) {
            record.status = DownloadJobStatus::Error { detail, error_type };
            record.updated_at = Instant::now();
        }
    }

    pub fn get_json(&self, job_id: &str) -> Option<Value> {
        if !Self::is_valid_job_id(job_id) {
            return None;
        }
        let now = Instant::now();
        let mut state = self.state.lock().expect("download jobs mutex poisoned");
        let record = state.records.get(job_id)?;
        if now.saturating_duration_since(record.updated_at) >= JOB_TTL {
            Self::clear_active_key(&mut state, job_id);
            state.records.remove(job_id);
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