use crate::{AuditEntry, AuditSink, BoxFuture, Grants, Module, Outcome, Principal, Tier};
use pocketdesk_protocol::AckError;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::timeout;

pub const APPROVAL_TIMEOUT: Duration = Duration::from_secs(30);
/// Monotonic clocks stop while a phone or Mac sleeps, so a long wait would fire late by the sleep's length.
pub const MAX_NAP: Duration = Duration::from_secs(30);

pub struct ApprovalRequest {
    pub principal: Principal,
    pub module: String,
    pub action: String,
    pub tier: Tier,
}

/// Asks a human on the host (native dialog). `true` = approved.
pub trait Approver: Send + Sync {
    fn approve<'a>(&'a self, req: &'a ApprovalRequest) -> BoxFuture<'a, bool>;
}

pub struct App {
    modules: HashMap<String, Box<dyn Module>>,
    pub grants: Grants,
    approver: Box<dyn Approver>,
    audit: Arc<dyn AuditSink>,
    changed: mpsc::UnboundedSender<String>,
}

impl App {
    /// The receiver yields module names whose state changed; feed it to `Host::serve`.
    pub fn new(
        approver: Box<dyn Approver>,
        audit: Arc<dyn AuditSink>,
    ) -> (App, mpsc::UnboundedReceiver<String>) {
        let (changed, rx) = mpsc::unbounded_channel();
        (
            App {
                modules: HashMap::new(),
                grants: Grants::default(),
                approver,
                audit,
                changed,
            },
            rx,
        )
    }

    pub fn register(&mut self, m: Box<dyn Module>) {
        self.modules.insert(m.name().to_string(), m);
    }

    pub fn snapshot(&self, module: &str) -> Option<(u64, Value)> {
        self.modules.get(module).map(|m| m.snapshot())
    }

    /// Local read-only extras; see `Module::query`.
    pub fn query(&self, module: &str, name: &str, args: &Value) -> Option<Value> {
        self.modules.get(module)?.query(name, args)
    }

    /// For changes that do not come from a command (timer ended, ADO sync finished).
    pub fn notify(&self, module: &str) {
        let _ = self.changed.send(module.to_string());
    }

    /// `(module, rev, saved state)` for every module that has something to save.
    pub fn persisted(&self) -> Vec<(String, u64, Value)> {
        self.modules
            .iter()
            .filter_map(|(n, m)| m.persisted().map(|v| (n.clone(), m.snapshot().0, v)))
            .collect()
    }

    /// Lets time-driven modules advance; every module that changed is announced.
    pub fn tick(&mut self, now_ms: i64) {
        for (name, m) in &mut self.modules {
            if m.tick(now_ms) {
                let _ = self.changed.send(name.clone());
            }
        }
    }

    /// How long the ticker may sleep: until the earliest module deadline (capped by `MAX_NAP`), or `None` for until woken.
    pub fn next_wake(&self, now_ms: i64) -> Option<Duration> {
        let due = self.modules.values().filter_map(|m| m.next_tick()).min()?;
        Some(Duration::from_millis(due.saturating_sub(now_ms).max(0) as u64).min(MAX_NAP))
    }

    /// The single entry point for side effects: lookup, authorize, approve, run, audit.
    pub async fn dispatch(
        &mut self,
        who: &Principal,
        module: &str,
        action: &str,
        args: &Value,
    ) -> Result<(), AckError> {
        let (outcome, res) = self.run(who, module, action, args).await;
        self.audit.record(AuditEntry {
            ts: crate::now_ms(),
            principal: who.clone(),
            module: module.into(),
            action: action.into(),
            outcome,
            detail: None,
        });
        if res.is_ok() {
            self.notify(module);
        }
        res
    }

    async fn run(
        &mut self,
        who: &Principal,
        module: &str,
        action: &str,
        args: &Value,
    ) -> (Outcome, Result<(), AckError>) {
        let Some(m) = self.modules.get_mut(module) else {
            return (Outcome::Unknown, Err(AckError::Unknown));
        };
        let Some(tier) = m.tier(action, args) else {
            return (Outcome::Unknown, Err(AckError::Unknown));
        };
        if !self.grants.allows(who, module, action, tier) {
            return (Outcome::Denied("no grant"), Err(AckError::Denied));
        }
        // The local user is already at the host; remote principals need a human for High and Top.
        // An unattended grant covers High only, so Top still reaches a person.
        let asks = tier == Tier::Top || (tier == Tier::High && !self.grants.unattended(who));
        if asks && *who != Principal::LocalUser {
            let req = ApprovalRequest {
                principal: who.clone(),
                module: module.into(),
                action: action.into(),
                tier,
            };
            match timeout(APPROVAL_TIMEOUT, self.approver.approve(&req)).await {
                Err(_) => return (Outcome::Expired, Err(AckError::Expired)),
                Ok(false) => return (Outcome::Rejected, Err(AckError::Denied)),
                Ok(true) => {}
            }
        }
        match m.command(action, args).await {
            Ok(()) => (Outcome::Ok, Ok(())),
            Err(e) => (Outcome::Failed, Err(e)),
        }
    }
}
