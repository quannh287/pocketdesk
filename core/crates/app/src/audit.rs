use crate::Principal;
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
