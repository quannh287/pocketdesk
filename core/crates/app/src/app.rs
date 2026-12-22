use crate::{AuditEntry, AuditSink, BoxFuture, Grant, Grants, Module, Outcome, Principal, Tier};
use pocketdesk_protocol::AckError;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{mpsc, Mutex};
use tokio::time::timeout;

pub const APPROVAL_TIMEOUT: Duration = Duration::from_secs(30);
/// Monotonic clocks stop while a phone or Mac sleeps, so a long wait would fire late by the sleep's length.
pub const MAX_NAP: Duration = Duration::from_secs(30);

pub struct ApprovalRequest {
    pub principal: Principal,
    pub module: String,
    pub action: String,
    pub tier: Tier,
    /// What the action touches, when the module can say; data for the dialog, never a prompt.
    pub detail: Option<String>,
}

type Refusal = (Outcome, AckError);

/// Whether `grant` covers the action: `Ok(true)` means a person must still agree.
fn check(
    grant: &Grant,
    who: &Principal,
    module: &str,
    action: &str,
    tier: Tier,
) -> Result<bool, Refusal> {
    // The local user is already at the host; remote principals need a human for High and Top.
    if *who == Principal::LocalUser {
        return Ok(false);
    }
    if !grant.allows(module, action, tier) {
        return Err((Outcome::Denied("no grant"), AckError::Denied));
    }
    // An unattended grant covers High only, so Top still reaches a person.
    Ok(tier == Tier::Top || (tier == Tier::High && !grant.unattended))
}

async fn ask(approver: &dyn Approver, req: &ApprovalRequest) -> Result<(), Refusal> {
    match timeout(APPROVAL_TIMEOUT, approver.approve(req)).await {
        Err(_) => Err((Outcome::Expired, AckError::Expired)),
        Ok(false) => Err((Outcome::Rejected, AckError::Denied)),
        Ok(true) => Ok(()),
    }
}

/// `App::dispatch` for an `App` with several callers: the lock is free while a person decides,
/// so an open dialog never stalls the timers or the other principals. `grant` is read again
/// after the answer, because it may have been revoked meanwhile. Returns the ids it created.
pub async fn dispatch_shared(
    app: &Mutex<App>,
    who: &Principal,
    module: &str,
    action: &str,
    args: &Value,
    grant: &(dyn Fn(&App) -> Grant + Sync),
) -> Result<Vec<u64>, AckError> {
    let mut asked = false;
    loop {
        let (req, approver) = {
            let mut a = app.lock().await;
            let g = grant(&a);
            match a.review(&g, who, module, action, args) {
                Ok(Some(req)) if !asked => (req, a.approver.clone()),
                Ok(_) => {
                    let res = a.execute(module, action, args).await;
                    let made = a.modules[module].created().to_vec();
                    return a.finish(who, module, action, res).map(|()| made);
                }
                Err(e) => return a.finish(who, module, action, Err(e)).map(|()| vec![]),
            }
        };
        if let Err(e) = ask(&*approver, &req).await {
            let a = app.lock().await;
            return a.finish(who, module, action, Err(e)).map(|()| vec![]);
        }
        asked = true;
    }
}

/// The same gate for work that lives outside a module (ADO, Jira, devices, the app itself).
/// The caller runs the work and audits it.
pub async fn permit(
    app: &Mutex<App>,
    req: &ApprovalRequest,
    grant: &(dyn Fn() -> Grant + Sync),
) -> Result<(), (Outcome, AckError)> {
    let covered = || check(&grant(), &req.principal, &req.module, &req.action, req.tier);
    if covered()? {
        let approver = app.lock().await.approver.clone();
        ask(&*approver, req).await?;
        covered()?;
    }
    Ok(())
}

/// Asks a human on the host (native dialog). `true` = approved.
pub trait Approver: Send + Sync {
    fn approve<'a>(&'a self, req: &'a ApprovalRequest) -> BoxFuture<'a, bool>;
}

pub struct App {
    modules: HashMap<String, Box<dyn Module>>,
    pub grants: Grants,
    approver: Arc<dyn Approver>,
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
                approver: approver.into(),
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
        let grant = self.grants.of(who);
        let res = match self.review(&grant, who, module, action, args) {
            Ok(None) => self.execute(module, action, args).await,
            Ok(Some(req)) => match ask(&*self.approver, &req).await {
                Ok(()) => self.execute(module, action, args).await,
                Err(e) => Err(e),
            },
            Err(e) => Err(e),
        };
        self.finish(who, module, action, res)
    }

    /// Lookup and authorize; `Some` is the question a person has to answer first.
    fn review(
        &self,
        grant: &Grant,
        who: &Principal,
        module: &str,
        action: &str,
        args: &Value,
    ) -> Result<Option<ApprovalRequest>, Refusal> {
        let unknown = (Outcome::Unknown, AckError::Unknown);
        let m = self.modules.get(module).ok_or(unknown.clone())?;
        let tier = m.tier(action, args).ok_or(unknown)?;
        let asks = check(grant, who, module, action, tier)?;
        Ok(asks.then(|| ApprovalRequest {
            principal: who.clone(),
            module: module.into(),
            action: action.into(),
            tier,
            detail: m.describe(action, args),
        }))
    }

    async fn execute(&mut self, module: &str, action: &str, args: &Value) -> Result<(), Refusal> {
        let Some(m) = self.modules.get_mut(module) else {
            return Err((Outcome::Unknown, AckError::Unknown));
        };
        m.command(action, args)
            .await
            .map_err(|e| (Outcome::Failed, e))
    }

    fn finish(
        &self,
        who: &Principal,
        module: &str,
        action: &str,
        res: Result<(), Refusal>,
    ) -> Result<(), AckError> {
        let (outcome, res) = match res {
            Ok(()) => (Outcome::Ok, Ok(())),
            Err((o, e)) => (o, Err(e)),
        };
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
}
