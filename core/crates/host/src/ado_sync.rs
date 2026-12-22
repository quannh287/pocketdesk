//! Pulls the sprint in and writes the day's hours back, outside the command bus.
//!
//! `App` sits behind an async mutex that `Module::command` holds for its whole await, and
//! `SharedApp::snapshot` uses `try_lock` — so an HTTP call made in there would silently drop
//! every phone snapshot and freeze the timekeeper for as long as ADO takes to answer. Nothing
//! here touches that lock while a request is in flight: it reads, unlocks, talks to ADO on a
//! blocking thread, then locks again just long enough to dispatch the result.

use crate::store::{self, KeyStore};
use crate::Inner;
use pocketdesk_ado::{field, Client, Config, Error, Http, Item, Op, Secret};
use pocketdesk_app::{AuditEntry, Outcome, Principal};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// Hours this close count as equal; 0.001h is 3.6 seconds, under anything ADO stores.
const EPS: f64 = 0.001;

fn default_host() -> String {
    "https://dev.azure.com".into()
}

/// What the Sources page shows and edits. The PAT is never part of it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    #[serde(default = "default_host")]
    pub host: String,
    pub org: String,
    pub project: String,
    #[serde(default)]
    pub team: String,
    /// Whether a token is stored, never which one.
    #[serde(default, skip_deserializing)]
    pub has_pat: bool,
}

/// `ado.json` as written: the PAT field exists only under `KeyStore::File`, where there is no
/// OS keystore to hold it — CI and Linux. The shipped Mac app never writes it.
#[derive(Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Stored {
    #[serde(default = "default_host")]
    host: String,
    org: String,
    project: String,
    #[serde(default)]
    team: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pat: Option<String>,
}

/// One line of the end-of-day sheet, as confirmed.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PushRow {
    pub id: u64,
    /// `CompletedWork` to leave in ADO.
    pub target_work: f64,
    /// `System.State` to leave in ADO; absent leaves it alone.
    #[serde(default)]
    pub target_state: Option<String>,
    /// `Priority` to leave in ADO; absent leaves it alone.
    #[serde(default)]
    pub target_priority: Option<u32>,
    /// ADO's `rev` when the row was built. The patch opens with `test /rev` on this value, so
    /// the whole write is rejected if anyone touched the item since — one check for every field.
    pub expect_rev: u64,
    /// `pushed_work` to commit locally once ADO has taken it. The measured figure, not the one
    /// sent: a deliberate under-report is forgiven, not carried over as a debt to tomorrow.
    pub commit_pushed_work: f64,
}

fn config_path(dir: &Path) -> PathBuf {
    dir.join("ado.json")
}

fn journal_path(dir: &Path) -> PathBuf {
    dir.join("ado-pending.json")
}

fn ledger_path(dir: &Path) -> PathBuf {
    dir.join("ado-writes.json")
}

/// Every rev this host itself wrote to a work item, across every writer (`push` here and
/// `jira_sync::apply`) — Item History's one source of truth for telling a sync write apart from
/// someone editing the item in the ADO web UI (ADR 0027). Exact, not inferred from a time window.
pub(crate) fn record_write(dir: &Path, id: u64, rev: u64) {
    let mut ledger: HashMap<u64, Vec<u64>> = store::read_json(&ledger_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    let revs = ledger.entry(id).or_default();
    if !revs.contains(&rev) {
        revs.push(rev);
    }
    let _ = store::write_atomic(
        &ledger_path(dir),
        &serde_json::to_vec(&ledger).unwrap_or_default(),
    );
}

pub(crate) fn written_revs(dir: &Path, id: u64) -> Vec<u64> {
    let ledger: HashMap<u64, Vec<u64>> = store::read_json(&ledger_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    ledger.get(&id).cloned().unwrap_or_default()
}

/// Reads the saved connection. The PAT comes back separately, so a caller that only shows
/// the settings never holds the token.
fn load(dir: &Path, keys: KeyStore) -> io::Result<(Stored, String)> {
    let Some(raw) = store::read_private(&config_path(dir))? else {
        return Ok((Stored::default(), String::new()));
    };
    let s: Stored = serde_json::from_slice(&raw).map_err(io::Error::other)?;
    // The keystore wins: a file PAT is only the fallback where there is no keystore at all.
    let pat = store::read_secret(keys, store::PAT_ACCOUNT)
        .or_else(|| s.pat.clone())
        .unwrap_or_default();
    Ok((s, pat))
}

impl Stored {
    fn settings(&self, has_pat: bool) -> Settings {
        Settings {
            host: self.host.clone(),
            org: self.org.clone(),
            project: self.project.clone(),
            team: self.team.clone(),
            has_pat,
        }
    }
}

pub fn settings(dir: &Path, keys: KeyStore) -> Settings {
    load(dir, keys)
        .map(|(s, pat)| s.settings(!pat.is_empty()))
        .unwrap_or_default()
}

/// Saves the connection. An empty `pat` keeps the stored one, so the Sources page can edit the
/// project without making the person retype the token.
pub fn save(dir: &Path, keys: KeyStore, s: &Settings, pat: &str) -> io::Result<()> {
    let kept = load(dir, keys).map(|(_, p)| p).unwrap_or_default();
    let pat = if pat.is_empty() { kept.as_str() } else { pat };
    let in_keystore = !pat.is_empty() && store::write_secret(keys, store::PAT_ACCOUNT, pat)?;
    let stored = Stored {
        host: if s.host.is_empty() {
            default_host()
        } else {
            s.host.clone()
        },
        org: s.org.clone(),
        project: s.project.clone(),
        team: s.team.clone(),
        // Only a build with no keystore keeps the token in the file: CI and Linux.
        pat: (!in_keystore && !pat.is_empty()).then(|| pat.to_string()),
    };
    store::write_private(
        &config_path(dir),
        serde_json::to_vec(&stored)
            .map_err(io::Error::other)?
            .as_slice(),
    )
}

/// Whether a sync could run at all; the automatic triggers stay quiet until it can.
pub fn configured(dir: &Path, keys: KeyStore) -> bool {
    load(dir, keys)
        .is_ok_and(|(s, pat)| !s.org.is_empty() && !s.project.is_empty() && !pat.is_empty())
}

pub fn clear(dir: &Path, keys: KeyStore) {
    store::delete_secret(keys, store::PAT_ACCOUNT);
    let _ = std::fs::remove_file(config_path(dir));
    let _ = std::fs::remove_file(journal_path(dir));
}

/// Also the connection `jira_sync` writes through (ADR 0024): one ADO write path, one rev guard.
pub(crate) fn client(inner: &Arc<Inner>) -> Result<Client, Error> {
    let http: Arc<dyn Http> = inner.ado_http.clone().ok_or(Error::NotConfigured)?;
    let (s, pat) = load(&inner.dir, inner.keys).map_err(|e| Error::Network(e.to_string()))?;
    let cfg = Config {
        host: s.host,
        org: s.org,
        project: s.project,
        team: s.team,
        pat: Secret::new(pat),
    };
    if !cfg.is_complete() {
        return Err(Error::NotConfigured);
    }
    Ok(Client::new(http, cfg))
}

/// `Item` to the shape `focus` merges. The hours are ADO's; the merge keeps Focus's own.
fn as_task(i: &Item) -> Value {
    json!({
        "id": i.id,
        "title": i.title,
        "type": i.kind,
        "state": i.state,
        "priority": i.priority,
        "completedWork": i.completed_work,
        "iteration": i.iteration,
        "parentId": i.parent_id,
        "rev": 0,
        "adoRev": i.ado_rev,
        "areaHint": i.area_hint(),
    })
}

/// The sprint as it came back, as the two-level tree a person pictures: parents first, their
/// children indented under them, and anything whose parent is outside the pull as a root of its
/// own. This is the answer to "what did the sync actually bring".
fn tree(items: &[Item]) -> String {
    let known: std::collections::BTreeSet<u64> = items.iter().map(|i| i.id).collect();
    let line = |i: &Item, child: bool| {
        format!(
            "{}#{} {} · {} · {}",
            if child { "   ↳ " } else { "" },
            i.id,
            i.kind,
            i.state,
            i.title
        )
    };
    let mut out = Vec::new();
    let mut shown = std::collections::BTreeSet::new();
    for parent in items {
        if parent.parent_id.is_some_and(|p| known.contains(&p)) {
            continue;
        }
        out.push(line(parent, false));
        shown.insert(parent.id);
        for c in items.iter().filter(|c| c.parent_id == Some(parent.id)) {
            out.push(line(c, true));
            shown.insert(c.id);
        }
    }
    // Deeper than two levels: ADO allows it, the tree here does not, and silently dropping a
    // work item from the one place that says what synced would be the worst kind of tidy.
    for i in items.iter().filter(|i| !shown.contains(&i.id)) {
        out.push(line(i, true));
    }
    out.join("\n")
}

/// Hashes what a reader would notice, so an unchanged sprint logs one line instead of the
/// whole tree on every Pomodoro round.
fn digest(items: &[Item]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    for i in items {
        (i.id, &i.title, &i.kind, &i.state, i.parent_id).hash(&mut h);
    }
    h.finish()
}

/// A round trip to ADO is its own event: it can fail without ever touching state, so the
/// `applySync` command row alone cannot say what happened. This is the row with the reason on it.
fn audit(inner: &Arc<Inner>, action: &str, outcome: Outcome, detail: String) {
    inner.audit.record(AuditEntry {
        ts: crate::now_ms(),
        principal: Principal::LocalUser,
        module: "ado".into(),
        action: action.into(),
        outcome,
        detail: Some(detail),
    });
}

async fn apply(inner: &Arc<Inner>, action: &str, args: Value) {
    let _ = inner
        .app
        .lock()
        .await
        .dispatch(&Principal::LocalUser, "focus", action, &args)
        .await;
}

/// Pulls the sprint in. The error, if any, reaches the person through the module's `error`
/// field rather than a log nobody reads.
pub async fn sync(inner: &Arc<Inner>) -> Result<usize, Error> {
    reconcile(inner).await;
    let started = std::time::Instant::now();
    let c = match client(inner) {
        Ok(c) => c,
        Err(e) => return Err(sync_failed(inner, e).await),
    };
    let org = format!("{}/{}", c.config().org, c.config().project);
    // The App lock is free for this whole await; that is the point of the module.
    let items = tokio::task::spawn_blocking(move || c.my_items())
        .await
        .map_err(|e| Error::Network(e.to_string()))?;
    let items = match items {
        Ok(items) => items,
        Err(e) => return Err(sync_failed(inner, e).await),
    };
    let tasks: Vec<Value> = items.iter().map(as_task).collect();
    apply(inner, "applySync", json!({ "tasks": tasks })).await;
    let head = format!(
        "{org}: {} work item trong {} ms",
        items.len(),
        started.elapsed().as_millis()
    );
    let d = digest(&items);
    let same = inner.ado_seen.lock().unwrap().replace(d) == Some(d);
    audit(
        inner,
        "sync",
        Outcome::Ok,
        if same {
            format!("{head} · không đổi")
        } else {
            format!("{head}\n{}", tree(&items))
        },
    );
    Ok(items.len())
}

/// Puts the reason in front of the person twice: in the module's `error` field, which the
/// Sources page shows now, and in the audit, which still has it tomorrow.
async fn sync_failed(inner: &Arc<Inner>, e: Error) -> Error {
    apply(inner, "applySync", json!({"error": e.to_string()})).await;
    audit(inner, "sync", Outcome::Failed, e.to_string());
    e
}

/// The rows the end-of-day sheet should offer, reconciled against a crash first.
pub async fn pending(inner: &Arc<Inner>) -> Vec<Value> {
    crate::icloud::catch_up(inner).await;
    reconcile(inner).await;
    inner
        .app
        .lock()
        .await
        .query("focus", "adoPending", &Value::Null)
        .and_then(|v| v.as_array().cloned())
        .unwrap_or_default()
}

/// Writes the confirmed rows, one at a time. A row that fails stops only itself; the rows
/// already committed stay committed. Only a rejected token stops the batch.
pub async fn push(inner: &Arc<Inner>, rows: Vec<PushRow>) -> Vec<Value> {
    if rows.is_empty() {
        return vec![];
    }
    let c = match client(inner) {
        Ok(c) => Arc::new(c),
        Err(e) => return rows.iter().map(|r| ado_failed(r.id, &e)).collect(),
    };
    // Written before the first PATCH: a crash between a 2xx and its commit is the one
    // ambiguous state, and only this file tells it apart from a colleague's edit.
    let _ = store::write_private(
        &journal_path(&inner.dir),
        &serde_json::to_vec(&rows).unwrap_or_default(),
    );

    let mut out = Vec::new();
    for (n, r) in rows.iter().enumerate() {
        let (c2, id) = (c.clone(), r.id);
        let fresh = tokio::task::spawn_blocking(move || c2.read(&[id])).await;
        let fresh = match fresh {
            Ok(Ok(items)) => items.into_iter().next(),
            Ok(Err(e)) => {
                out.push(ado_failed(id, &e));
                if e == Error::Unauthorized {
                    out.extend(rows[n + 1..].iter().map(|r| ado_failed(r.id, &e)));
                    break;
                }
                continue;
            }
            Err(e) => {
                out.push(failed(id, "network", &e.to_string()));
                continue;
            }
        };
        let Some(fresh) = fresh else {
            out.push(failed(id, "missing", "not returned by Azure DevOps"));
            continue;
        };
        match write_row(inner, &c, r, &fresh).await {
            Ok(v) => out.push(v),
            Err(e) => {
                out.push(ado_failed(id, &e));
                if e == Error::Unauthorized {
                    out.extend(rows[n + 1..].iter().map(|r| ado_failed(r.id, &e)));
                    break;
                }
            }
        }
    }
    let _ = std::fs::remove_file(journal_path(&inner.dir));
    let ok = out.iter().filter(|r| r["ok"] == json!(true)).count();
    audit(
        inner,
        "push",
        if ok == out.len() {
            Outcome::Ok
        } else {
            Outcome::Failed
        },
        match out.iter().find_map(|r| r["error"].as_str()) {
            Some(why) => format!("{ok}/{} dòng đã ghi; dòng đầu hỏng: {why}", out.len()),
            None => format!("{ok}/{} dòng đã ghi", out.len()),
        },
    );
    out
}

/// `code` is what the UI words; `error` is the technical detail for the log.
fn failed(id: u64, code: &str, detail: &str) -> Value {
    json!({"id": id, "ok": false, "code": code, "error": detail})
}

fn ado_failed(id: u64, e: &Error) -> Value {
    let code = match e {
        Error::NotConfigured => "notConfigured",
        Error::Unauthorized => "unauthorized",
        Error::Http(..) => "http",
        Error::Network(_) => "network",
    };
    failed(id, code, &e.to_string())
}

/// The checks that stand between a confirmed row and someone else's data.
async fn write_row(
    inner: &Arc<Inner>,
    c: &Arc<Client>,
    r: &PushRow,
    fresh: &Item,
) -> Result<Value, Error> {
    if fresh.state == "Removed" {
        return Ok(failed(r.id, "removed", "state is Removed"));
    }
    let mut ops = Vec::new();
    if (fresh.completed_work - r.target_work).abs() > EPS {
        ops.push(Op::set(field::COMPLETED_WORK, r.target_work));
    }
    if let Some(p) = r.target_priority {
        if p != fresh.priority {
            ops.push(Op::set(field::PRIORITY, p));
        }
    }
    // A Done item still takes hours, and somebody is looking at the button; only the state
    // is off limits once ADO already calls it finished.
    match &r.target_state {
        Some(s) if *s != fresh.state && fresh.state != "Done" && fresh.state != "Closed" => {
            ops.push(Op::set(field::STATE, s.clone()))
        }
        _ => {}
    }
    let nothing_to_do = ops.is_empty();
    let committed_rev = if nothing_to_do {
        fresh.ado_rev
    } else {
        // `test /rev` opens the patch: ADO rejects the whole write if anyone touched the item
        // since the row was built, one check instead of one `expect_*` per field.
        ops.insert(0, Op::test_rev(r.expect_rev));
        let (c2, id) = (c.clone(), r.id);
        match tokio::task::spawn_blocking(move || c2.patch(id, &ops)).await {
            Ok(Ok(rev)) => rev.unwrap_or(fresh.ado_rev),
            Ok(Err(Error::Http(400, detail))) => return Ok(rev_conflict(c, r, &detail).await),
            Ok(Err(e)) => return Err(e),
            Err(e) => return Err(Error::Network(e.to_string())),
        }
    };
    if !nothing_to_do {
        record_write(&inner.dir, r.id, committed_rev);
    }
    commit(inner, r, r.target_work, committed_rev).await;
    // A row whose values ADO already holds still counts as settled; it just sends no request,
    // and so raises no ADO notification for a change nobody made.
    Ok(json!({"id": r.id, "ok": true, "skipped": nothing_to_do}))
}

/// `test /rev` failing is HTTP 400 for any reason, not only a real conflict; a fresh read tells
/// "someone else's rev" apart from a 400 ADO would have raised anyway (so retrying never helps).
async fn rev_conflict(c: &Arc<Client>, r: &PushRow, detail: &str) -> Value {
    let (c2, id) = (c.clone(), r.id);
    let fresh = tokio::task::spawn_blocking(move || c2.read(&[id])).await;
    match fresh {
        Ok(Ok(items)) => match items.into_iter().next() {
            Some(item) if item.ado_rev != r.expect_rev => failed(
                r.id,
                "changed",
                &format!(
                    "rev {} -> {} since the sheet opened",
                    r.expect_rev, item.ado_rev
                ),
            ),
            _ => failed(r.id, "http", detail),
        },
        _ => failed(r.id, "http", detail),
    }
}

async fn commit(inner: &Arc<Inner>, r: &PushRow, remote_work: f64, remote_rev: u64) {
    let mut args = json!({
        "taskId": r.id,
        "pushedWork": r.commit_pushed_work,
        "remoteWork": remote_work,
        "remoteRev": remote_rev,
    });
    if let Some(s) = &r.target_state {
        args["state"] = json!(s);
    }
    if let Some(p) = r.target_priority {
        args["priority"] = json!(p);
    }
    apply(inner, "applyPush", args).await;
}

/// Settles a batch that a crash cut between a PATCH and its commit. A fresh read tells the
/// three cases apart: ADO holds every target (the write landed, commit it), ADO's `rev` still
/// matches what the row expected (nothing happened, drop it), or neither (somebody else wrote;
/// say so). One PATCH carries `test /rev` plus every field op, so there is no partial write to
/// reconcile field by field.
pub async fn reconcile(inner: &Arc<Inner>) {
    let path = journal_path(&inner.dir);
    let Ok(Some(raw)) = store::read_private(&path) else {
        return;
    };
    let rows: Vec<PushRow> = serde_json::from_slice(&raw).unwrap_or_default();
    let _ = std::fs::remove_file(&path);
    let Ok(c) = client(inner) else { return };
    let c = Arc::new(c);
    for r in rows {
        let (c2, id) = (c.clone(), r.id);
        let Ok(Ok(items)) = tokio::task::spawn_blocking(move || c2.read(&[id])).await else {
            continue;
        };
        let Some(fresh) = items.into_iter().next() else {
            continue;
        };
        let work_matches = (fresh.completed_work - r.target_work).abs() <= EPS;
        let priority_matches = r.target_priority.is_none_or(|p| p == fresh.priority);
        if work_matches && priority_matches {
            commit(inner, &r, fresh.completed_work, fresh.ado_rev).await;
        } else if fresh.ado_rev != r.expect_rev {
            apply(
                inner,
                "applySync",
                json!({"error": format!("work item {} changed by someone else mid-push; sync before settling", r.id)}),
            )
            .await;
        }
    }
}

/// Runs a sync in the background, and only when one could succeed: an automatic trigger must
/// never put a not-configured error in front of somebody who never asked for ADO.
pub fn spawn(inner: &Arc<Inner>) {
    if !configured(&inner.dir, inner.keys) {
        return;
    }
    let inner = inner.clone();
    tokio::spawn(async move {
        let _ = sync(&inner).await;
    });
}
