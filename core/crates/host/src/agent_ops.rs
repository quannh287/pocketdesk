//! What an agent can do beyond the modules (ADR 0033): ADO, Jira, paired devices and the host
//! app itself. Same rules as `App::dispatch`: a lease, a person for anything that leaves this
//! Mac or cannot be undone, and an audit row. Tokens and the lease have no route in or out here.

use crate::{ado_sync, jira_sync, HostEvent, Inner};
use pocketdesk_app::{
    permit, ApprovalRequest, AuditEntry, BoxFuture, Grant, Outcome, Principal, Tier,
};
use pocketdesk_protocol::AckError;
use pocketdesk_session::pair::hex;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::oneshot;
use tokio::time::timeout;

/// How long one call may hold the agent before it gets a job id instead (ADR 0006).
const INLINE_WAIT: Duration = Duration::from_secs(20);
const APP_WAIT: Duration = Duration::from_secs(10);
const JOBS_KEPT: usize = 20;

/// Asked every single time: it leaves this Mac or cannot be undone.
const TOP: [(&str, &str); 11] = [
    ("ado", "push"),
    ("ado", "setConfig"),
    ("ado", "clearConfig"),
    ("jira", "apply"),
    ("jira", "retryFailed"),
    ("jira", "setRules"),
    ("jira", "setConfig"),
    ("jira", "clearConfig"),
    ("devices", "forget"),
    ("devices", "forgetPanel"),
    ("devices", "newKey"),
];

type Reply = Result<Value, String>;
type Work = BoxFuture<'static, Reply>;

#[derive(Default)]
pub(crate) struct Ops {
    next: AtomicU64,
    waiting: Mutex<HashMap<u64, oneshot::Sender<Value>>>,
    /// `None` while running; oldest first.
    jobs: Mutex<Vec<(u64, Option<Reply>)>>,
}

impl Ops {
    fn id(&self) -> u64 {
        self.next.fetch_add(1, Ordering::Relaxed) + 1
    }

    pub fn answer(&self, id: u64, reply: Value) {
        if let Some(tx) = self.waiting.lock().unwrap().remove(&id) {
            let _ = tx.send(reply);
        }
    }

    fn open_job(&self) -> u64 {
        let id = self.id();
        let mut jobs = self.jobs.lock().unwrap();
        if jobs.len() >= JOBS_KEPT {
            if let Some(i) = jobs.iter().position(|(_, r)| r.is_some()) {
                jobs.remove(i);
            }
        }
        jobs.push((id, None));
        id
    }

    fn close_job(&self, id: u64, reply: &Reply) {
        if let Some(j) = self.jobs.lock().unwrap().iter_mut().find(|j| j.0 == id) {
            j.1 = Some(reply.clone());
        }
    }
}

fn tier(module: &str, action: &str, args: &Value) -> Option<Tier> {
    match (module, action) {
        // A dry run reads and reports; nothing is sent.
        ("jira", "apply") if args["dryRun"] == true => Some(Tier::Low),
        (m, a) if TOP.contains(&(m, a)) => Some(Tier::Top),
        ("ado", "sync")
        | ("jira", "preview" | "check" | "catalog" | "itemHistory" | "cancel")
        | (
            "app",
            "open" | "showPairing" | "windows" | "pin" | "unpin" | "peek" | "set" | "sound"
            | "applyPreset" | "savePreset" | "renamePreset" | "shuffle" | "stopSounds"
            | "dismissError",
        ) => Some(Tier::Low),
        ("app", "deletePreset") => Some(Tier::High),
        // Writes a file that lets a new device in, so a person sees each one.
        ("app", "addKindle") => Some(Tier::Top),
        _ => None,
    }
}

/// Adds the ops a lease may ask for; being Top, each still opens a dialog.
pub(crate) fn with_top(g: Grant) -> Grant {
    TOP.iter()
        .fold(g.command("app", "addKindle"), |g, (m, a)| g.command(m, a))
}

/// Free to the token holder, like the Focus state. Nothing here goes to the network.
pub(crate) async fn read(inner: &Arc<Inner>, what: &str, args: &Value) -> Reply {
    let (dir, keys) = (&inner.dir, inner.keys);
    let query = |name: &'static str| async move {
        inner
            .app
            .lock()
            .await
            .query("focus", name, args)
            .ok_or_else(|| "unknown".to_string())
    };
    match what {
        "agent.status" => Ok(json!({
            "now": crate::now_ms(),
            "leaseUntil": inner.lease_until(),
            "canCommand": inner.lease_until() > crate::now_ms(),
        })),
        "agent.job" => {
            let id = need_id(args, "id")?;
            match inner.ops.jobs.lock().unwrap().iter().find(|j| j.0 == id) {
                None => Err("unknownJob".into()),
                Some((_, None)) => Ok(json!({"job": id, "running": true})),
                Some((_, Some(r))) => Ok(match r {
                    Ok(v) => json!({"job": id, "running": false, "result": v}),
                    Err(e) => json!({"job": id, "running": false, "error": e}),
                }),
            }
        }
        "focus.stats" => query("stats").await,
        "focus.today" => query("today").await,
        "focus.view" => {
            let state = inner.app.lock().await.snapshot("focus").map(|s| s.1);
            let now = args["now"].as_str().unwrap_or_default();
            let filter = args["filter"].as_str().unwrap_or("auto");
            state
                .and_then(|s| pocketdesk_focus::today_view(&s, now, filter))
                .ok_or_else(|| {
                    "badArgs: now is local yyyy-MM-ddTHH:mm, filter auto|all|office|home".into()
                })
        }
        "sound.state" => Ok(inner
            .app
            .lock()
            .await
            .snapshot("sound")
            .map_or(Value::Null, |s| s.1)),
        "ado.config" => Ok(to_json(&ado_sync::settings(dir, keys))),
        "ado.pending" => query("adoPending").await,
        "jira.config" => Ok(to_json(&jira_sync::settings(dir, keys))),
        "jira.rules" => Ok(to_json(&jira_sync::rules(dir))),
        "jira.defaultRules" => Ok(to_json(&jira_sync::default_rules())),
        "jira.progress" => {
            let (done, total, running) = jira_sync::progress(inner);
            Ok(json!({"done": done, "total": total, "running": running}))
        }
        "jira.runs" => {
            let mut runs = to_json(&jira_sync::runs(dir));
            for t in runs.as_array_mut().into_iter().flatten() {
                for t in t["tickets"].as_array_mut().into_iter().flatten() {
                    // Request bodies are long; `jira.run` has them.
                    t.as_object_mut().map(|o| o.remove("calls"));
                }
            }
            Ok(runs)
        }
        "jira.run" => {
            let id = need_id(args, "id")?;
            jira_sync::runs(dir)
                .iter()
                .find(|r| r.id == id)
                .map(to_json)
                .ok_or_else(|| "unknownRun".into())
        }
        "devices.list" => {
            let phones: Vec<Value> = inner
                .devices
                .lock()
                .unwrap()
                .iter()
                .map(|d| json!({"fp": hex(&d.fp), "name": d.name}))
                .collect();
            let panels: Vec<Value> = inner
                .panels()
                .into_iter()
                .map(|(id, name, created, seen)| {
                    json!({"id": id, "name": name, "createdAt": created, "lastSeen": seen})
                })
                .collect();
            Ok(json!({"phones": phones, "panels": panels}))
        }
        "app.state" => ask_app(inner, "state", &Value::Null).await,
        _ => Err("unknown".into()),
    }
}

/// Runs one op. Slow ones keep going and answer with a job id to read later.
pub(crate) async fn run(
    inner: &Arc<Inner>,
    who: &Principal,
    module: &str,
    action: &str,
    args: &Value,
) -> Reply {
    let audit = {
        let (inner, who) = (inner.clone(), who.clone());
        let (module, action) = (module.to_string(), action.to_string());
        move |outcome: Outcome, detail: Option<String>| {
            inner.audit.record(AuditEntry {
                ts: crate::now_ms(),
                principal: who.clone(),
                module: module.clone(),
                action: action.clone(),
                outcome,
                detail,
            })
        }
    };
    let Some(tier) = tier(module, action, args) else {
        audit(Outcome::Unknown, None);
        return Err(format!("{:?}", AckError::Unknown));
    };
    // Before `prepare`, so nothing is looked up for an agent without a lease.
    if !inner.agent_grant().allows(module, action, tier) {
        audit(Outcome::Denied("no grant"), None);
        return Err(format!("{:?}", AckError::Denied));
    }
    let (detail, work) = match prepare(inner, module, action, args).await {
        Ok(p) => p,
        Err(e) => {
            audit(Outcome::Failed, None);
            return Err(e);
        }
    };
    let req = ApprovalRequest {
        principal: who.clone(),
        module: module.into(),
        action: action.into(),
        tier,
        detail: (!detail.is_empty()).then(|| one_per_line(&detail)),
    };
    if let Err((outcome, e)) = permit(&inner.app, &req, &|| inner.agent_grant()).await {
        audit(outcome, None);
        return Err(format!("{e:?}"));
    }
    let job = inner.ops.open_job();
    let owner = inner.clone();
    let task = tokio::spawn(async move {
        let reply = work.await;
        match &reply {
            Ok(_) => audit(Outcome::Ok, None),
            Err(e) => audit(Outcome::Failed, Some(e.clone())),
        }
        owner.ops.close_job(job, &reply);
        reply
    });
    match timeout(INLINE_WAIT, task).await {
        Ok(Ok(reply)) => reply,
        Ok(Err(e)) => {
            let reply = Err(format!("failed: {e}"));
            inner.ops.close_job(job, &reply);
            reply
        }
        Err(_) => Ok(json!({"job": job, "running": true})),
    }
}

/// Checks the arguments and fixes what will run, so the dialog describes exactly that.
async fn prepare(
    inner: &Arc<Inner>,
    module: &str,
    action: &str,
    args: &Value,
) -> Result<(Vec<String>, Work), String> {
    let i = inner.clone();
    let done = || Ok(json!({}));
    Ok(match (module, action) {
        ("ado", "sync") => (
            vec![],
            Box::pin(async move {
                let n = ado_sync::sync(&i).await.map_err(|e| e.to_string())?;
                Ok(json!({"items": n}))
            }),
        ),
        ("ado", "push") => {
            let (rows, lines) = push_rows(&ado_sync::pending(inner).await, args)?;
            (
                lines,
                Box::pin(async move { Ok(json!({"results": ado_sync::push(&i, rows).await})) }),
            )
        }
        ("ado", "setConfig") => {
            let now = to_json(&ado_sync::settings(&i.dir, i.keys));
            let (next, lines) = merged(now, args, &["host", "hasPat"])?;
            let next = serde_json::from_value(next).map_err(bad)?;
            (
                lines,
                Box::pin(async move {
                    ado_sync::save(&i.dir, i.keys, &next, "").map_err(|e| e.to_string())?;
                    done()
                }),
            )
        }
        ("ado", "clearConfig") => (
            vec![],
            Box::pin(async move {
                ado_sync::clear(&i.dir, i.keys);
                done()
            }),
        ),
        ("jira", "preview") => (
            vec![],
            Box::pin(async move { Ok(json!(jira_sync::preview(&i).await.map_err(jira)?)) }),
        ),
        ("jira", "check") => (
            vec![],
            Box::pin(
                async move { Ok(json!({"account": jira_sync::check(&i).await.map_err(jira)?})) },
            ),
        ),
        ("jira", "catalog") => {
            let refresh = args["refresh"] == true;
            (
                vec![],
                Box::pin(async move { jira_sync::catalog(&i, refresh).await.map_err(jira) }),
            )
        }
        ("jira", "itemHistory") => {
            let id = need_id(args, "id")?;
            (
                vec![],
                Box::pin(async move {
                    Ok(json!(jira_sync::item_history(&i, id)
                        .await
                        .map_err(jira)?))
                }),
            )
        }
        ("jira", "cancel") => (
            vec![],
            Box::pin(async move {
                jira_sync::cancel(&i);
                done()
            }),
        ),
        ("jira", "apply") => {
            let keys: Vec<String> =
                serde_json::from_value(args["keys"].clone()).map_err(|_| "badArgs: keys")?;
            if keys.is_empty() {
                return Err("badArgs: keys is empty; take them from jira.preview".into());
            }
            let dry = args["dryRun"] == true;
            (
                keys.clone(),
                Box::pin(async move {
                    let (run, results) = jira_sync::apply(&i, &keys, dry).await;
                    Ok(json!({"runId": run, "results": results}))
                }),
            )
        }
        ("jira", "retryFailed") => {
            let id = need_id(args, "runId")?;
            let run = jira_sync::runs(&i.dir)
                .into_iter()
                .find(|r| r.id == id)
                .ok_or("unknownRun")?;
            let failed = run
                .tickets
                .iter()
                .filter(|t| t.outcome == jira_sync::Outcome::Failed);
            (
                failed.map(|t| format!("{} {}", t.key, t.title)).collect(),
                Box::pin(async move {
                    let (run, results) = jira_sync::retry_failed(&i, id).await;
                    Ok(json!({"runId": run, "results": results}))
                }),
            )
        }
        ("jira", "setRules") => {
            let (next, lines) = merged(to_json(&jira_sync::rules(&i.dir)), args, &[])?;
            let next = serde_json::from_value(next).map_err(bad)?;
            (
                lines,
                Box::pin(async move {
                    jira_sync::save_rules(&i.dir, &next).map_err(|e| e.to_string())?;
                    done()
                }),
            )
        }
        ("jira", "setConfig") => {
            let now = to_json(&jira_sync::settings(&i.dir, i.keys));
            let (next, lines) = merged(now, args, &["site", "hasToken"])?;
            let next = serde_json::from_value(next).map_err(bad)?;
            (
                lines,
                Box::pin(async move {
                    jira_sync::save(&i.dir, i.keys, &next, "").map_err(|e| e.to_string())?;
                    done()
                }),
            )
        }
        ("jira", "clearConfig") => (
            vec![],
            Box::pin(async move {
                jira_sync::clear(&i.dir, i.keys);
                done()
            }),
        ),
        ("devices", "forget") => {
            let fp = args["fp"].as_str().unwrap_or_default();
            let device = i
                .devices
                .lock()
                .unwrap()
                .iter()
                .find(|d| hex(&d.fp) == fp)
                .cloned();
            let d = device.ok_or("unknownDevice")?;
            (
                vec![d.name],
                Box::pin(async move {
                    i.forget_device(&d.fp).await;
                    app_changed(&i);
                    done()
                }),
            )
        }
        ("devices", "forgetPanel") => {
            let id = args["id"].as_str().unwrap_or_default().to_string();
            let panel = i.panels().into_iter().find(|p| p.0 == id);
            (
                vec![panel.ok_or("unknownPanel")?.1],
                Box::pin(async move {
                    i.forget_panel(&id).await.map_err(|e| e.to_string())?;
                    app_changed(&i);
                    done()
                }),
            )
        }
        ("devices", "newKey") => (
            vec![],
            Box::pin(async move {
                i.new_key().await.map_err(|e| e.to_string())?;
                done()
            }),
        ),
        ("app", _) => {
            let (action, args) = (action.to_string(), args.clone());
            let lines = args["name"].as_str().map(str::to_string);
            (
                lines.into_iter().collect(),
                Box::pin(async move { ask_app(&i, &action, &args).await }),
            )
        }
        _ => return Err(format!("{:?}", AckError::Unknown)),
    })
}

/// The app keeps its own copy of the device lists and re-reads them on this.
fn app_changed(inner: &Inner) {
    inner.emit(HostEvent::StateChanged("devices".into()));
}

async fn ask_app(inner: &Arc<Inner>, action: &str, args: &Value) -> Reply {
    let id = inner.ops.id();
    let (tx, rx) = oneshot::channel();
    inner.ops.waiting.lock().unwrap().insert(id, tx);
    inner.emit(HostEvent::AppRequested {
        id,
        action: action.into(),
        args: args.to_string(),
    });
    let reply = timeout(APP_WAIT, rx).await;
    inner.ops.waiting.lock().unwrap().remove(&id);
    match reply {
        Ok(Ok(v)) => match v.get("error").and_then(Value::as_str) {
            Some(e) => Err(e.to_string()),
            None => Ok(v["ok"].clone()),
        },
        _ => Err("appNotAnswering".into()),
    }
}

/// Rows are named by id and default to what the end-of-day sheet would offer; the `rev` check and
/// the measured hours come from the host, never from the agent.
fn push_rows(
    pending: &[Value],
    args: &Value,
) -> Result<(Vec<crate::PushRow>, Vec<String>), String> {
    let asked = args["rows"].as_array().filter(|r| !r.is_empty());
    let (mut rows, mut lines) = (Vec::new(), Vec::new());
    for r in asked.ok_or("badArgs: rows [{id, targetWork?, targetState?, targetPriority?}]")? {
        known(r, &["id", "targetWork", "targetState", "targetPriority"])?;
        let id = need_id(r, "id")?;
        if rows.iter().any(|x: &crate::PushRow| x.id == id) {
            return Err(format!("badArgs: {id} is listed twice"));
        }
        let p = pending
            .iter()
            .find(|p| p["id"] == id)
            .ok_or_else(|| format!("nothingPending: {id}"))?;
        // `null` leaves the field alone; leaving it out proposes what Focus shows.
        let pick = |key: &str, mine: &str, theirs: &str| match r.get(key) {
            Some(v) => v.clone(),
            None if p[mine] == p[theirs] => Value::Null,
            None => p[mine].clone(),
        };
        let state = pick("targetState", "state", "remoteState");
        let priority = pick("targetPriority", "priority", "remotePriority");
        let work = r.get("targetWork").unwrap_or(&p["targetWork"]).as_f64();
        let work = work
            .filter(|h| h.is_finite() && *h >= 0.0)
            .ok_or("badArgs: targetWork")?;
        let mut line = format!(
            "#{id} {}: {:.2}h → {work:.2}h",
            p["title"].as_str().unwrap_or_default(),
            p["remoteWork"].as_f64().unwrap_or_default()
        );
        if !state.is_null() {
            line += &format!(", {} → {}", plain(&p["remoteState"]), plain(&state));
        }
        if !priority.is_null() {
            line += &format!(", P{} → P{}", plain(&p["remotePriority"]), plain(&priority));
        }
        lines.push(line);
        rows.push(
            serde_json::from_value(json!({
                "id": id,
                "targetWork": work,
                "targetState": state,
                "targetPriority": priority,
                "expectRev": p["remoteRev"],
                "commitPushedWork": p["measured"],
            }))
            .map_err(bad)?,
        );
    }
    Ok((rows, lines))
}

/// `args` laid over `now`, with one line per change. `fixed` keys belong to the person: where a
/// stored token is sent, above all, or an agent could point it at a server of its own.
fn merged(now: Value, args: &Value, fixed: &[&str]) -> Result<(Value, Vec<String>), String> {
    let mut next: Map<String, Value> = serde_json::from_value(now).map_err(bad)?;
    let mut lines = Vec::new();
    for (k, v) in args.as_object().ok_or("badArgs")? {
        if fixed.contains(&k.as_str()) {
            return Err(format!("onlyOnTheMac: {k}"));
        }
        let old = next.get_mut(k).ok_or_else(|| format!("badArgs: {k}"))?;
        match (old, v) {
            (Value::Object(old), Value::Object(new)) => {
                for (name, to) in new {
                    let from = old.insert(name.clone(), to.clone()).unwrap_or(Value::Null);
                    if from != *to {
                        lines.push(format!("{k} {name}: {} → {}", plain(&from), plain(to)));
                    }
                }
            }
            (old, new) => {
                if old != new {
                    lines.push(format!("{k}: {} → {}", plain(old), plain(new)));
                    *old = new.clone();
                }
            }
        }
    }
    if lines.is_empty() {
        return Err("nothingToChange".into());
    }
    Ok((Value::Object(next), lines))
}

fn known(v: &Value, keys: &[&str]) -> Result<(), String> {
    let o = v.as_object().ok_or("badArgs")?;
    match o.keys().find(|k| !keys.contains(&k.as_str())) {
        Some(k) => Err(format!("badArgs: {k}")),
        None => Ok(()),
    }
}

fn need_id(args: &Value, key: &str) -> Result<u64, String> {
    args[key].as_u64().ok_or_else(|| format!("badArgs: {key}"))
}

fn plain(v: &Value) -> String {
    v.as_str().map_or_else(|| v.to_string(), str::to_string)
}

/// A newline inside a title must not pass for another row of the dialog.
fn one_per_line(rows: &[String]) -> String {
    let flat: Vec<String> = rows.iter().map(|r| r.replace(['\n', '\r'], " ")).collect();
    flat.join("\n")
}

fn to_json(v: &impl serde::Serialize) -> Value {
    serde_json::to_value(v).unwrap_or(Value::Null)
}

fn bad(e: impl std::fmt::Display) -> String {
    format!("badArgs: {e}")
}

fn jira(e: jira_sync::Error) -> String {
    format!("{}: {}", e.code(), e.detail())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_push_row_takes_its_rev_and_hours_from_the_host() {
        let pending = [json!({
            "id": 7, "title": "Fix login", "state": "Done", "remoteState": "In Progress",
            "priority": 2, "remotePriority": 2, "measured": 1.5, "remoteWork": 1.0,
            "targetWork": 2.5, "remoteRev": 9,
        })];
        let (rows, lines) = push_rows(&pending, &json!({"rows": [{"id": 7}]})).unwrap();
        assert_eq!((rows[0].expect_rev, rows[0].commit_pushed_work), (9, 1.5));
        assert_eq!(rows[0].target_state.as_deref(), Some("Done"));
        assert_eq!(rows[0].target_priority, None);
        assert_eq!(lines, ["#7 Fix login: 1.00h → 2.50h, In Progress → Done"]);

        let keep = json!({"rows": [{"id": 7, "targetState": null, "targetWork": 1.0}]});
        assert_eq!(push_rows(&pending, &keep).unwrap().0[0].target_state, None);
        for bad in [
            json!({"rows": []}),
            json!({"rows": [{"id": 8}]}),
            json!({"rows": [{"id": 7}, {"id": 7}]}),
            json!({"rows": [{"id": 7, "expectRev": 1}]}),
            json!({"rows": [{"id": 7, "targetWork": -1}]}),
        ] {
            assert!(push_rows(&pending, &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn settings_merge_but_never_where_the_token_goes() {
        let now = json!({"host": "https://dev.azure.com", "org": "a", "project": "p"});
        let (next, lines) = merged(now.clone(), &json!({"org": "b"}), &["host"]).unwrap();
        assert_eq!(next["org"], "b");
        assert_eq!(next["project"], "p");
        assert_eq!(lines, ["org: a → b"]);
        assert!(merged(
            now.clone(),
            &json!({"host": "https://evil.test"}),
            &["host"]
        )
        .is_err());
        assert!(merged(now, &json!({"pat": "x"}), &["host"]).is_err());
    }
}
