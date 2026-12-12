use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde_json::Value;

/// Short-lived in-memory cache for /info metadata so repeated format inspections
/// do not spawn duplicate yt-dlp or Threads fetches. Errors are never cached.
#[derive(Debug)]
pub struct InfoCache {
    ttl: Duration,
    max_entries: usize,
    entries: Mutex<HashMap<String, (Instant, Value)>>,
}

impl InfoCache {
    pub fn new(ttl: Duration, max_entries: usize) -> Self {
        Self {
            ttl,
            max_entries,
            entries: Mutex::new(HashMap::new()),
        }
    }

    pub fn get(&self, key: &str) -> Option<Value> {
        if self.ttl.is_zero() || self.max_entries == 0 {
            return None;
        }
        let now = Instant::now();
        let mut map = self.entries.lock().expect("info cache mutex poisoned");
        if let Some((created_at, val)) = map.get(key) {
            if now.saturating_duration_since(*created_at) < self.ttl {
                return Some(val.clone());
            }
        }
        map.remove(key);
        None
    }

    pub fn insert(&self, key: String, value: Value) {
        if self.ttl.is_zero() || self.max_entries == 0 {
            return;
        }
        let now = Instant::now();
        let mut map = self.entries.lock().expect("info cache mutex poisoned");
        map.retain(|_, (created_at, _)| now.saturating_duration_since(*created_at) < self.ttl);
        if !map.contains_key(&key) && map.len() >= self.max_entries {
            if let Some(oldest_key) = map
                .iter()
                .min_by_key(|(_, (created_at, _))| *created_at)
                .map(|(k, _)| k.clone())
            {
                map.remove(&oldest_key);
            }
        }
        map.insert(key, (now, value));
    }

    pub fn remove(&self, key: &str) {
        let mut map = self.entries.lock().expect("info cache mutex poisoned");
        map.remove(key);
    }
}
