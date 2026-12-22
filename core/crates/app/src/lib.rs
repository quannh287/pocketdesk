//! Command bus: every side effect goes through `App::dispatch` with a `Principal`.
//! Authorizes, optionally asks a human, audits. See docs/adr/0006-agent-control-surface.md.

mod app;
mod audit;
mod bridge;
mod grants;
mod module;

pub use app::{dispatch_shared, permit, App, ApprovalRequest, Approver, APPROVAL_TIMEOUT, MAX_NAP};
pub use audit::{AuditEntry, AuditSink, FileAudit, MemoryAudit, Outcome};
pub use grants::{Grant, Grants, Principal, Tier};
pub use module::{BoxFuture, Module};

pub(crate) fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}
