use crate::Principal;
use serde_json::json;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::Path;
use std::sync::Mutex;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    Ok,
    Denied(&'static str),
    Rejected,
    Expired,
    Unknown,
    Failed,
}

/// Deliberately carries no `args`: arguments may hold sensitive values.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AuditEntry {
    pub ts: i64,
    pub principal: Principal,
    pub module: String,
    pub action: String,
    pub outcome: Outcome,
    /// Why it failed, when the outcome alone does not say. Never holds command args.
    pub detail: Option<String>,
}

pub trait AuditSink: Send + Sync {
    fn record(&self, entry: AuditEntry);
}

#[derive(Default)]
pub struct MemoryAudit(Mutex<Vec<AuditEntry>>);

impl MemoryAudit {
    pub fn entries(&self) -> Vec<AuditEntry> {
        self.0.lock().unwrap().clone()
    }
}

impl AuditSink for MemoryAudit {
    fn record(&self, entry: AuditEntry) {
        self.0.lock().unwrap().push(entry);
    }
}

/// Appends one JSON line per entry. `args` are never part of an entry.
/// Also the usage log the macOS Stats page counts; see docs/adr/0012-local-analytics.md.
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
        let line = json!({"ts": e.ts, "principal": who, "module": e.module, "action": e.action, "outcome": format!("{:?}", e.outcome), "detail": e.detail});
        if let Ok(mut f) = self.0.lock() {
            // A failed audit write must never block a command; the log is best effort here.
            let _ = writeln!(f, "{line}");
        }
    }
}
