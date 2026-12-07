use pocketdesk_app::{AuditEntry, AuditSink, Principal};
use serde_json::json;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::Path;
use std::sync::Mutex;

/// Appends one JSON line per entry. `args` are never part of an entry.
pub struct FileAudit(Mutex<File>);

impl FileAudit {
    pub fn open(path: &Path) -> std::io::Result<Self> {
        Ok(FileAudit(Mutex::new(
            OpenOptions::new().create(true).append(true).open(path)?,
        )))
    }
}

impl AuditSink for FileAudit {
    fn record(&self, e: AuditEntry) {
        let who = match &e.principal {
            Principal::LocalUser => "local".to_string(),
            Principal::Device(d) => format!("device:{d}"),
            Principal::Agent(a) => format!("agent:{a}"),
        };
        let line = json!({"ts": e.ts, "principal": who, "module": e.module, "action": e.action, "outcome": format!("{:?}", e.outcome)});
        if let Ok(mut f) = self.0.lock() {
            // A failed audit write must never block a command; the log is best effort here.
            let _ = writeln!(f, "{line}");
        }
    }
}

/// Reads the last `limit` lines of the log, newest first; unreadable lines are skipped.
pub fn tail(path: &Path, limit: usize) -> Vec<serde_json::Value> {
    let text = std::fs::read_to_string(path).unwrap_or_default();
    // ponytail: reads the whole file; rotate or seek from the end if the log grows past a few MB.
    text.lines()
        .rev()
        .filter_map(|l| serde_json::from_str(l).ok())
        .take(limit)
        .collect()
}
