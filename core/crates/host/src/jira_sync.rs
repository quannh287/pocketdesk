//! Preview-then-apply import from Jira into Azure DevOps (ADR 0024).
//!
//! No scheduler, no watermark: every "Nhập từ Jira" rescans everything `assignee =
//! currentUser()` returns and decides create-vs-update by looking the item up on ADO through
//! `key_field`, so a crash mid-apply self-heals on the next preview instead of needing its own
//! journal — unlike `ado_sync::push`, which has no such lookup and must reconcile from a file.
//! A created item carries no Focus state of its own; it only reaches Focus through the next
//! `ado_sync::sync` pull, which this module triggers once an apply finishes.

use crate::ado_sync;
use crate::store::{self, KeyStore};
use crate::Inner;
use pocketdesk_ado::{field, Call, CallSink, Client as AdoClient, Error as AdoError, Item, Op};
use pocketdesk_app::{BoxFuture, Module, Principal, Tier};
use pocketdesk_jira::{
    Client as JiraClient, Config as JiraConfig, Error as JiraError, Issue, Secret as JiraSecret,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

fn default_key_field() -> String {
    "Custom.JiraID".into()
}

/// What the Jira settings screen shows and edits. The token is never part of it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Settings {
    /// e.g. `https://my-team.atlassian.net`.
    pub site: String,
    pub email: String,
    #[serde(default)]
    pub extra_jql: String,
    #[serde(default = "default_key_field")]
    pub key_field: String,
    #[serde(default)]
    pub area_path: String,
    #[serde(default)]
    pub sprint_root: String,
    #[serde(default)]
    pub anchor_sprint: u32,
    /// `YYYY-MM-DD`; the sprint anchor's own Monday.
    #[serde(default)]
    pub anchor_date: String,
    /// Mirrors each Jira comment into the ADO discussion, idempotently (ADR 0027).
    #[serde(default)]
    pub sync_comments: bool,
    #[serde(default, skip_deserializing)]
    pub has_token: bool,
}

/// `jira.json` as written; see `ado_sync::Stored` for the keystore-vs-file split this mirrors.
#[derive(Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Stored {
    site: String,
    email: String,
    #[serde(default)]
    extra_jql: String,
    #[serde(default = "default_key_field")]
    key_field: String,
    #[serde(default)]
    area_path: String,
    #[serde(default)]
    sprint_root: String,
    #[serde(default)]
    anchor_sprint: u32,
    #[serde(default)]
    anchor_date: String,
    #[serde(default)]
    sync_comments: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    token: Option<String>,
}

fn config_path(dir: &Path) -> PathBuf {
    dir.join("jira.json")
}

fn rules_path(dir: &Path) -> PathBuf {
    dir.join("jira-rules.json")
}

fn load(dir: &Path, keys: KeyStore) -> io::Result<(Stored, String)> {
    let Some(raw) = store::read_private(&config_path(dir))? else {
        return Ok((Stored::default(), String::new()));
    };
    let s: Stored = serde_json::from_slice(&raw).map_err(io::Error::other)?;
    let token = store::read_secret(keys, store::JIRA_TOKEN_ACCOUNT)
        .or_else(|| s.token.clone())
        .unwrap_or_default();
    Ok((s, token))
}

impl Stored {
    fn settings(&self, has_token: bool) -> Settings {
        Settings {
            site: self.site.clone(),
            email: self.email.clone(),
            extra_jql: self.extra_jql.clone(),
            key_field: self.key_field.clone(),
            area_path: self.area_path.clone(),
            sprint_root: self.sprint_root.clone(),
            anchor_sprint: self.anchor_sprint,
            anchor_date: self.anchor_date.clone(),
            sync_comments: self.sync_comments,
            has_token,
        }
    }
}

pub fn settings(dir: &Path, keys: KeyStore) -> Settings {
    load(dir, keys)
        .map(|(s, t)| s.settings(!t.is_empty()))
        .unwrap_or_default()
}

/// An empty `token` keeps the stored one, so editing a field does not make the person retype it.
pub fn save(dir: &Path, keys: KeyStore, s: &Settings, token: &str) -> io::Result<()> {
    let kept = load(dir, keys).map(|(_, t)| t).unwrap_or_default();
    let token = if token.is_empty() {
        kept.as_str()
    } else {
        token
    };
    let in_keystore =
        !token.is_empty() && store::write_secret(keys, store::JIRA_TOKEN_ACCOUNT, token)?;
    let stored = Stored {
        site: s.site.clone(),
        email: s.email.clone(),
        extra_jql: s.extra_jql.clone(),
        key_field: s.key_field.clone(),
        area_path: s.area_path.clone(),
        sprint_root: s.sprint_root.clone(),
        anchor_sprint: s.anchor_sprint,
        anchor_date: s.anchor_date.clone(),
        sync_comments: s.sync_comments,
        token: (!in_keystore && !token.is_empty()).then(|| token.to_string()),
    };
    store::write_private(
        &config_path(dir),
        serde_json::to_vec(&stored)
            .map_err(io::Error::other)?
            .as_slice(),
    )
}

pub fn clear(dir: &Path, keys: KeyStore) {
    store::delete_secret(keys, store::JIRA_TOKEN_ACCOUNT);
    let _ = std::fs::remove_file(config_path(dir));
}

/// Issue-type -> ADO type, status -> ADO state (Task and non-Task kept apart, ADO's own states
/// usually differ), priority name -> ADO's `"1"`.."4"`. Compiled-in defaults, overridden by
/// `jira-rules.json` where present; no UI, since a state's name changing is an org-config edit,
/// not a feature.
#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Rules {
    pub types: HashMap<String, String>,
    pub task_states: HashMap<String, String>,
    pub states: HashMap<String, String>,
    pub priorities: HashMap<String, String>,
}

impl Rules {
    fn defaults() -> Rules {
        let map = |pairs: &[(&str, &str)]| {
            pairs
                .iter()
                .map(|(k, v)| (k.to_string(), v.to_string()))
                .collect()
        };
        Rules {
            types: map(&[
                ("Story", "User Story"),
                ("Task", "Task"),
                ("Bug", "Bug"),
                ("Sub-task", "Task"),
            ]),
            task_states: map(&[
                ("To Do", "New"),
                ("In Progress", "Active"),
                ("Done", "Closed"),
            ]),
            states: map(&[
                ("To Do", "New"),
                ("In Progress", "Active"),
                ("Done", "Closed"),
            ]),
            priorities: map(&[
                ("Highest", "1"),
                ("High", "2"),
                ("Medium", "3"),
                ("Low", "4"),
                ("Lowest", "4"),
            ]),
        }
    }

    fn merge(mut self, over: Rules) -> Rules {
        self.types.extend(over.types);
        self.task_states.extend(over.task_states);
        self.states.extend(over.states);
        self.priorities.extend(over.priorities);
        self
    }

    fn kind(&self, issue_type: &str) -> String {
        self.types
            .get(issue_type)
            .cloned()
            .unwrap_or_else(|| "Task".into())
    }

    fn state(&self, kind: &str, status: &str) -> String {
        let map = if kind == "Task" {
            &self.task_states
        } else {
            &self.states
        };
        map.get(status).cloned().unwrap_or_else(|| "New".into())
    }

    fn priority(&self, name: &str) -> u32 {
        self.priorities
            .get(name)
            .and_then(|s| s.parse().ok())
            .unwrap_or(4)
    }
}

fn load_rules(dir: &Path) -> Rules {
    let over: Rules = store::read_json(&rules_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    Rules::defaults().merge(over)
}

/// What the Mappings screen shows (ADR 0027): defaults merged with any `jira-rules.json` override.
pub fn rules(dir: &Path) -> Rules {
    load_rules(dir)
}

/// Overwrites `jira-rules.json` outright — the screen always saves the full merged set, not a
/// diff, so a value removed there is a value removed here too.
pub fn save_rules(dir: &Path, r: &Rules) -> io::Result<()> {
    store::write_atomic(
        &rules_path(dir),
        serde_json::to_vec(r).map_err(io::Error::other)?.as_slice(),
    )
}

/// What became of one ticket in a run (ADR 0027).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Outcome {
    Created,
    Updated,
    Skipped,
    Failed,
}

/// One issue's result within a [`Run`] — the field-by-field preview plus every HTTP call it
/// actually took to find, create or patch the ADO side, and (ADR 0027) sync its comments.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Ticket {
    pub key: String,
    pub jira_key: String,
    pub title: String,
    pub outcome: Outcome,
    pub work_item_type: String,
    pub ado_id: Option<u64>,
    pub message: String,
    pub error: Option<String>,
    pub calls: Vec<Call>,
}

/// A run is a plain sync, a dry run (reads real data, writes nothing), or a retry of just the
/// failed tickets from an earlier run.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RunKind {
    Sync,
    DryRun,
    Retry,
}

/// One "Nhập từ Jira" execution, kept in `jira-runs.json` so the person can look back at what a
/// past run did without re-running it (ADR 0027). Not a watermark: nothing here is consulted to
/// decide what a future `preview`/`apply` skips — every run still scans everything live.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Run {
    pub id: u64,
    pub started_ms: i64,
    pub duration_ms: u64,
    pub kind: RunKind,
    pub error: Option<String>,
    pub tickets: Vec<Ticket>,
}

fn runs_path(dir: &Path) -> PathBuf {
    dir.join("jira-runs.json")
}

/// Oldest runs are dropped past this; a simple cap, not a size budget — small at this scale.
const MAX_RUNS: usize = 50;

fn load_runs(dir: &Path) -> Vec<Run> {
    store::read_json(&runs_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

/// Inserts `run` as the newest, assigns it the next id, prunes past `MAX_RUNS`, and returns the
/// id it was given.
fn save_run(dir: &Path, mut run: Run) -> u64 {
    let mut runs = load_runs(dir);
    run.id = runs.first().map_or(1, |r| r.id + 1);
    let id = run.id;
    runs.insert(0, run);
    runs.truncate(MAX_RUNS);
    let _ = store::write_atomic(
        &runs_path(dir),
        &serde_json::to_vec(&runs).unwrap_or_default(),
    );
    id
}

/// Every run kept for this connection, newest first — the Jira page's history list (ADR 0027).
pub fn runs(dir: &Path) -> Vec<Run> {
    load_runs(dir)
}

/// Collects the `Call`s a client (given this as its `CallSink`) makes for one ticket, so they can
/// be attached to that ticket's `Run` entry and nothing else's.
#[derive(Default)]
struct CallBuffer(Mutex<Vec<Call>>);

impl CallSink for CallBuffer {
    fn push(&self, call: Call) {
        self.0.lock().unwrap().push(call);
    }
}

impl CallBuffer {
    fn take(&self) -> Vec<Call> {
        std::mem::take(&mut self.0.lock().unwrap())
    }
}

/// Builds a `Call` for an op a dry run decided not to actually send (ADR 0027) — same shape a
/// real call would have reported, `status`/`error` both absent marking it as never sent.
fn dry_call(method: &str, what: &str, body: &Value) -> Call {
    Call {
        method: method.to_string(),
        url: what.to_string(),
        status: None,
        request: Some(body.to_string()),
        response: Some("(dry run, không gửi)".into()),
        retries: 0,
        duration_ms: 0,
        error: None,
    }
}

/// Days since 1970-01-01 for a proleptic Gregorian `y-m-d`; Howard Hinnant's `days_from_civil`.
fn days_from_civil(y: i64, m: u32, d: u32) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m as i64 + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d as i64 - 1;
    let doe = yoe * 365 + yoe.div_euclid(4) - yoe.div_euclid(100) + doy;
    era * 146_097 + doe - 719_468
}

fn parse_date(s: &str) -> Option<i64> {
    let mut p = s.splitn(3, '-');
    let y: i64 = p.next()?.parse().ok()?;
    let m: u32 = p.next()?.parse().ok()?;
    let d: u32 = p.next()?.parse().ok()?;
    Some(days_from_civil(y, m, d))
}

/// 1970-01-01 is a Thursday (index 3 of Mon=0..Sun=6); the snap below needs that offset.
fn monday_snap(days: i64) -> i64 {
    days - (days + 3).rem_euclid(7)
}

/// The sprint number `today` falls in, purely from whole weeks since `anchor_date` — independent
/// of Jira's own Sprint field and of ADO's real `@CurrentIteration`, so it can drift (ADR 0024,
/// Chưa kiểm chứng).
fn sprint_number(anchor: u32, anchor_date: &str, now_ms: i64) -> u32 {
    let Some(anchor_days) = parse_date(anchor_date) else {
        return anchor;
    };
    let today_days = now_ms.div_euclid(86_400_000);
    let weeks = (monday_snap(today_days) - monday_snap(anchor_days)).div_euclid(7);
    (anchor as i64 + weeks).max(0) as u32
}

fn iteration_path(sprint_root: &str, n: u32) -> String {
    format!("{sprint_root}\\Sprint {n}")
}

fn jira_client(inner: &Arc<Inner>) -> Result<JiraClient, JiraError> {
    let http = inner.ado_http.clone().ok_or(JiraError::NotConfigured)?;
    let (s, token) = load(&inner.dir, inner.keys).map_err(|e| JiraError::Network(e.to_string()))?;
    let cfg = JiraConfig {
        host: s.site,
        email: s.email,
        token: JiraSecret::new(token),
    };
    if !cfg.is_complete() {
        return Err(JiraError::NotConfigured);
    }
    Ok(JiraClient::new(http, cfg))
}

#[derive(Debug)]
pub enum Error {
    Jira(JiraError),
    Ado(AdoError),
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Jira(e) => write!(f, "{e}"),
            Error::Ado(e) => write!(f, "{e}"),
        }
    }
}

impl From<JiraError> for Error {
    fn from(e: JiraError) -> Self {
        Error::Jira(e)
    }
}

impl From<AdoError> for Error {
    fn from(e: AdoError) -> Self {
        Error::Ado(e)
    }
}

impl Error {
    /// The same small vocabulary `jira_sync::apply`'s per-row results use (`JiraErrorKind`),
    /// so host-ffi can map a whole-batch failure without depending on `pocketdesk_jira` itself.
    pub fn code(&self) -> &'static str {
        match self {
            Error::Jira(JiraError::NotConfigured) | Error::Ado(AdoError::NotConfigured) => {
                "notConfigured"
            }
            Error::Jira(JiraError::Unauthorized) | Error::Ado(AdoError::Unauthorized) => {
                "unauthorized"
            }
            Error::Jira(JiraError::Http(..)) | Error::Ado(AdoError::Http(..)) => "http",
            Error::Jira(JiraError::Network(_)) | Error::Ado(AdoError::Network(_)) => "network",
        }
    }
}

enum Action {
    Create {
        kind: String,
        ops: Vec<Op>,
        post_state: Option<String>,
    },
    Update {
        id: u64,
        rev: u64,
        ops: Vec<Op>,
    },
}

struct Row {
    /// `"<jira key> - <jira numeric id>"`, written to `key_field` and the one thing `apply`
    /// is handed back to say which rows to write.
    key: String,
    jira_key: String,
    title: String,
    /// The ADO work item type this row writes as — `Ticket.work_item_type`, not part of the
    /// field-diff preview (the preview already shows it as the `Type` field on a create).
    kind: String,
    fields: Vec<(&'static str, String, String)>,
    action: Action,
    /// Calls made while deciding create-vs-update for this issue (`find_by_field`, maybe `read`)
    /// — attached to this row so `apply` can prepend them to the ticket's own write calls.
    calls: Vec<Call>,
}

impl Row {
    fn to_json(&self) -> Value {
        json!({
            "key": self.key,
            "jiraKey": self.jira_key,
            "title": self.title,
            "action": match self.action { Action::Create { .. } => "create", Action::Update { .. } => "update" },
            "fields": self.fields.iter().map(|(n, from, to)| json!({"name": n, "from": from, "to": to})).collect::<Vec<_>>(),
        })
    }
}

/// `authenticatedUser`'s best field for `System.AssignedTo` — unverified which one ADO accepts
/// back as a real identity (ADR 0024, Chưa kiểm chứng).
fn assigned_to(who: &Value) -> Option<String> {
    who["authenticatedUser"]["properties"]["Account"]["$value"]
        .as_str()
        .or_else(|| who["authenticatedUser"]["id"].as_str())
        .map(str::to_string)
}

fn build_create(
    issue: &Issue,
    key: &str,
    settings: &Settings,
    rules: &Rules,
    assignee: Option<&str>,
) -> Row {
    let kind = rules.kind(&issue.issue_type);
    let state = rules.state(&kind, &issue.status);
    let priority = rules.priority(&issue.priority);
    let n = sprint_number(
        settings.anchor_sprint,
        &settings.anchor_date,
        crate::now_ms(),
    );
    let iteration = iteration_path(&settings.sprint_root, n);

    let mut ops = vec![
        Op::set(field::TITLE, format!("{} {}", issue.key, issue.summary)),
        Op::set(field::AREA_PATH, settings.area_path.clone()),
        Op::set(field::ITERATION, iteration.clone()),
        Op::set(settings.key_field.as_str(), key.to_string()),
        Op::set(field::PRIORITY, priority),
    ];
    if !issue.description.is_empty() {
        ops.push(Op::set(field::DESCRIPTION, issue.description.clone()));
    }
    if let Some(a) = assignee {
        ops.push(Op::set(field::ASSIGNED_TO, a.to_string()));
    }

    Row {
        key: key.to_string(),
        jira_key: issue.key.clone(),
        title: issue.summary.clone(),
        kind: kind.clone(),
        fields: vec![
            ("Type", String::new(), kind.clone()),
            ("Title", String::new(), issue.summary.clone()),
            ("State", String::new(), state.clone()),
            ("Priority", String::new(), priority.to_string()),
            ("Iteration", String::new(), iteration),
        ],
        action: Action::Create {
            kind,
            ops,
            post_state: Some(state),
        },
        calls: Vec::new(),
    }
}

fn build_update(issue: &Issue, key: &str, existing: &Item, rules: &Rules) -> Row {
    let kind = rules.kind(&issue.issue_type);
    let state = rules.state(&kind, &issue.status);
    let priority = rules.priority(&issue.priority);
    let title = format!("{} {}", issue.key, issue.summary);

    let mut ops = Vec::new();
    let mut fields = Vec::new();
    if existing.title != title {
        ops.push(Op::set(field::TITLE, title.clone()));
        fields.push(("Title", existing.title.clone(), title.clone()));
    }
    if existing.state != state {
        ops.push(Op::set(field::STATE, state.clone()));
        fields.push(("State", existing.state.clone(), state.clone()));
    }
    if existing.priority != priority {
        ops.push(Op::set(field::PRIORITY, priority));
        fields.push((
            "Priority",
            existing.priority.to_string(),
            priority.to_string(),
        ));
    }

    Row {
        key: key.to_string(),
        jira_key: issue.key.clone(),
        title: issue.summary.clone(),
        kind,
        fields,
        action: Action::Update {
            id: existing.id,
            rev: existing.ado_rev,
            ops,
        },
        calls: Vec::new(),
    }
}

async fn build_rows(inner: &Arc<Inner>) -> Result<Vec<Row>, Error> {
    let settings = settings(&inner.dir, inner.keys);
    let rules = load_rules(&inner.dir);
    let jc = Arc::new(jira_client(inner)?);
    let jql = if settings.extra_jql.is_empty() {
        "assignee = currentUser()".to_string()
    } else {
        format!("assignee = currentUser() AND ({})", settings.extra_jql)
    };
    let (jc2, jql2) = (jc.clone(), jql);
    let issues = tokio::task::spawn_blocking(move || jc2.search(&jql2))
        .await
        .map_err(|e| JiraError::Network(e.to_string()))??;

    let ac = Arc::new(ado_sync::client(inner)?);
    let ac2 = ac.clone();
    let who = tokio::task::spawn_blocking(move || ac2.whoami())
        .await
        .map_err(|e| AdoError::Network(e.to_string()))??;
    let assignee = assigned_to(&who);

    let mut rows = Vec::new();
    for issue in &issues {
        let key = format!("{} - {}", issue.key, issue.id);
        // A fresh sink per issue, so only this issue's find/read calls land on its own row —
        // not the shared search above, and not another issue's lookup (ADR 0027).
        let buf = Arc::new(CallBuffer::default());
        let scoped = Arc::new((*ac).clone().with_call_sink(buf.clone()));
        let (ac3, field, value) = (scoped.clone(), settings.key_field.clone(), key.clone());
        let found = tokio::task::spawn_blocking(move || ac3.find_by_field(&field, &value))
            .await
            .map_err(|e| AdoError::Network(e.to_string()))??;
        let mut row = match found {
            None => build_create(issue, &key, &settings, &rules, assignee.as_deref()),
            Some(id) => {
                let (ac4, id2) = (scoped.clone(), id);
                let items = tokio::task::spawn_blocking(move || ac4.read(&[id2]))
                    .await
                    .map_err(|e| AdoError::Network(e.to_string()))??;
                match items.into_iter().next() {
                    Some(existing) => build_update(issue, &key, &existing, &rules),
                    // Read right after WIQL found it; a vanished id is `errorPolicy=omit`'s
                    // doing, not a real conflict — treat it as not-yet-created.
                    None => build_create(issue, &key, &settings, &rules, assignee.as_deref()),
                }
            }
        };
        row.calls = buf.take();
        rows.push(row);
    }
    Ok(rows
        .into_iter()
        .filter(|r| !matches!(&r.action, Action::Update { ops, .. } if ops.is_empty()))
        .collect())
}

/// The rows the import sheet should offer: every Jira issue assigned to me that is not already
/// fully mirrored on ADO.
pub async fn preview(inner: &Arc<Inner>) -> Result<Vec<Value>, Error> {
    Ok(build_rows(inner).await?.iter().map(Row::to_json).collect())
}

/// The real option lists for the Mappings screen's pickers (ADR 0027): Jira's own issue
/// types/statuses/priorities (site-wide, not scoped to the one project configured — simpler than
/// repeating the call per issue type, and a wrong option here is merely an unused picker row, not
/// a silent typo like free text would be) plus ADO's work item types and, for each of the types
/// this connection's `Rules` can map onto, that type's states.
pub async fn catalog(inner: &Arc<Inner>) -> Result<Value, Error> {
    let jc = Arc::new(jira_client(inner)?);
    let (j1, j2, j3) = (jc.clone(), jc.clone(), jc.clone());
    let jira_issue_types = spawn_jira(move || j1.issue_types()).await?;
    let jira_statuses = spawn_jira(move || j2.statuses()).await?;
    let jira_priorities = spawn_jira(move || j3.priorities()).await?;

    let ac = Arc::new(ado_sync::client(inner)?);
    let a1 = ac.clone();
    let ado_work_item_types = spawn_ado(move || a1.work_item_types()).await?;
    let rules = load_rules(&inner.dir);
    let mut kinds: Vec<String> = rules.types.values().cloned().collect();
    kinds.extend(ado_work_item_types.iter().cloned());
    kinds.sort();
    kinds.dedup();
    let mut ado_states = serde_json::Map::new();
    for kind in &kinds {
        let (a2, kind2) = (ac.clone(), kind.clone());
        if let Ok(states) = spawn_ado(move || a2.states(&kind2)).await {
            ado_states.insert(kind.clone(), json!(states));
        }
    }

    Ok(json!({
        "jiraIssueTypes": jira_issue_types,
        "jiraStatuses": jira_statuses,
        "jiraPriorities": jira_priorities,
        "adoWorkItemTypes": ado_work_item_types,
        "adoStates": ado_states,
    }))
}

async fn spawn_jira<T: Send + 'static>(
    f: impl FnOnce() -> Result<T, JiraError> + Send + 'static,
) -> Result<T, Error> {
    Ok(tokio::task::spawn_blocking(f)
        .await
        .map_err(|e| JiraError::Network(e.to_string()))??)
}

async fn spawn_ado<T: Send + 'static>(
    f: impl FnOnce() -> Result<T, AdoError> + Send + 'static,
) -> Result<T, Error> {
    Ok(tokio::task::spawn_blocking(f)
        .await
        .map_err(|e| AdoError::Network(e.to_string()))??)
}

/// Every revision of `id`, tagged `"sync"` when this host's own write ledger (`ado-writes.json`,
/// shared with `ado_sync::push`) has that exact rev, `"manual"` otherwise — exact, not inferred
/// from a time window, because every write this host makes records its own resulting rev (ADR
/// 0027, Item History).
pub async fn item_history(inner: &Arc<Inner>, id: u64) -> Result<Vec<Value>, Error> {
    let ac = ado_sync::client(inner)?;
    let revisions = spawn_ado(move || ac.revisions(id)).await?;
    let ours = ado_sync::written_revs(&inner.dir, id);
    Ok(revisions
        .into_iter()
        .map(|r| {
            json!({
                "rev": r.rev,
                "changedDate": r.changed_date,
                "changedBy": r.changed_by,
                "source": if ours.contains(&r.rev) { "sync" } else { "manual" },
            })
        })
        .collect())
}

fn failed_key(key: &str, code: &str, detail: &str) -> Value {
    json!({"key": key, "ok": false, "code": code, "error": detail})
}

fn ado_failed_key(key: &str, e: &AdoError) -> Value {
    let code = match e {
        AdoError::NotConfigured => "notConfigured",
        AdoError::Unauthorized => "unauthorized",
        AdoError::Http(..) => "http",
        AdoError::Network(_) => "network",
    };
    failed_key(key, code, &e.to_string())
}

/// `test /rev` failing is HTTP 400 for any reason; a fresh read tells a real conflict apart from
/// a 400 ADO would have raised anyway (mirrors `ado_sync::rev_conflict`, keyed by `key` not id).
async fn rev_conflict(
    c: &Arc<AdoClient>,
    key: &str,
    id: u64,
    expect_rev: u64,
    detail: &str,
) -> Value {
    let (c2, id2) = (c.clone(), id);
    let fresh = tokio::task::spawn_blocking(move || c2.read(&[id2])).await;
    match fresh {
        Ok(Ok(items)) => match items.into_iter().next() {
            Some(item) if item.ado_rev != expect_rev => failed_key(
                key,
                "changed",
                &format!(
                    "rev {expect_rev} -> {} since the preview was built",
                    item.ado_rev
                ),
            ),
            _ => failed_key(key, "http", detail),
        },
        _ => failed_key(key, "http", detail),
    }
}

fn comments_path(dir: &Path) -> PathBuf {
    dir.join("jira-comments.json")
}

/// `"{ado_id}:{jira_comment_id}" -> ado_comment_id`, so a re-synced comment patches the same ADO
/// comment instead of duplicating it.
fn load_comment_map(dir: &Path) -> HashMap<String, u64> {
    store::read_json(&comments_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

fn save_comment_map(dir: &Path, map: &HashMap<String, u64>) {
    let _ = store::write_atomic(
        &comments_path(dir),
        &serde_json::to_vec(map).unwrap_or_default(),
    );
}

/// Mirrors every Jira comment on `jira_key` into `ado_id`'s discussion (ADR 0027), only when the
/// write just succeeded and never during a dry run. Ponytail: always re-sends an already-mapped
/// comment's current text rather than first comparing it — an unnecessary PATCH when nothing
/// changed is cheap, and Jira comments are rarely edited after the fact.
async fn sync_comments(
    c: &Arc<AdoClient>,
    jc: &Arc<JiraClient>,
    jira_key: &str,
    ado_id: u64,
    dir: &Path,
) {
    let (jc2, key2) = (jc.clone(), jira_key.to_string());
    let Ok(Ok(comments)) = tokio::task::spawn_blocking(move || jc2.comments(&key2)).await else {
        return;
    };
    if comments.is_empty() {
        return;
    }
    let mut map = load_comment_map(dir);
    let mut changed = false;
    for cm in comments {
        let map_key = format!("{ado_id}:{}", cm.id);
        match map.get(&map_key).copied() {
            Some(ado_comment_id) => {
                let (c2, body) = (c.clone(), cm.body.clone());
                let _ = tokio::task::spawn_blocking(move || {
                    c2.update_comment(ado_id, ado_comment_id, &body)
                })
                .await;
            }
            None => {
                let (c2, body) = (c.clone(), cm.body.clone());
                if let Ok(Ok(new_id)) =
                    tokio::task::spawn_blocking(move || c2.add_comment(ado_id, &body)).await
                {
                    map.insert(map_key, new_id);
                    changed = true;
                }
            }
        }
    }
    if changed {
        save_comment_map(dir, &map);
    }
}

#[allow(clippy::too_many_arguments)]
async fn apply_row(
    c: &Arc<AdoClient>,
    jc: Option<&Arc<JiraClient>>,
    row: &Row,
    dry_run: bool,
    dir: &Path,
) -> (Value, Vec<Call>) {
    let buf = Arc::new(CallBuffer::default());
    let c = Arc::new((**c).clone().with_call_sink(buf.clone()));
    let jc = jc.map(|j| {
        Arc::new(
            (**j)
                .clone()
                .with_call_sink(buf.clone() as Arc<dyn CallSink>),
        )
    });

    let (result, ado_id) = match &row.action {
        Action::Create {
            kind,
            ops,
            post_state,
        } => {
            if dry_run {
                let body = Value::Array(ops.iter().map(Op::json).collect());
                buf.push(dry_call("POST", &format!("$ {kind}"), &body));
                (json!({"key": row.key, "ok": true}), None)
            } else {
                let (c2, kind2, ops2) = (c.clone(), kind.clone(), ops.clone());
                match tokio::task::spawn_blocking(move || c2.create(&kind2, &ops2)).await {
                    Ok(Ok(created)) => {
                        ado_sync::record_write(dir, created.id, created.ado_rev);
                        if let Some(state) = post_state {
                            if *state != created.state {
                                let (c3, id, rev, state) =
                                    (c.clone(), created.id, created.ado_rev, state.clone());
                                let ops = vec![Op::test_rev(rev), Op::set(field::STATE, state)];
                                if let Ok(Ok(Some(new_rev))) =
                                    tokio::task::spawn_blocking(move || c3.patch(id, &ops)).await
                                {
                                    ado_sync::record_write(dir, created.id, new_rev);
                                }
                            }
                        }
                        (
                            json!({"key": row.key, "ok": true, "id": created.id}),
                            Some(created.id),
                        )
                    }
                    Ok(Err(e)) => (ado_failed_key(&row.key, &e), None),
                    Err(e) => (failed_key(&row.key, "network", &e.to_string()), None),
                }
            }
        }
        Action::Update { id, rev, ops } => {
            if ops.is_empty() {
                (
                    json!({"key": row.key, "ok": true, "skipped": true}),
                    Some(*id),
                )
            } else if dry_run {
                let mut all = vec![Op::test_rev(*rev)];
                all.extend(ops.clone());
                let body = Value::Array(all.iter().map(Op::json).collect());
                buf.push(dry_call("PATCH", &format!("#{id}"), &body));
                (json!({"key": row.key, "ok": true, "id": id}), None)
            } else {
                let mut ops = ops.clone();
                ops.insert(0, Op::test_rev(*rev));
                let (c2, id2) = (c.clone(), *id);
                match tokio::task::spawn_blocking(move || c2.patch(id2, &ops)).await {
                    Ok(Ok(new_rev)) => {
                        ado_sync::record_write(dir, *id, new_rev.unwrap_or(*rev));
                        (json!({"key": row.key, "ok": true, "id": id}), Some(*id))
                    }
                    Ok(Err(AdoError::Http(400, detail))) => {
                        (rev_conflict(&c, &row.key, *id, *rev, &detail).await, None)
                    }
                    Ok(Err(e)) => (ado_failed_key(&row.key, &e), None),
                    Err(e) => (failed_key(&row.key, "network", &e.to_string()), None),
                }
            }
        }
    };

    if !dry_run && result["ok"] == json!(true) {
        if let (Some(jc), Some(id)) = (&jc, ado_id) {
            sync_comments(&c, jc, &row.jira_key, id, dir).await;
        }
    }
    (result, buf.take())
}

fn outcome_of(action: &Action, value: &Value) -> Outcome {
    if value["ok"] != json!(true) {
        Outcome::Failed
    } else if value["skipped"] == json!(true) {
        Outcome::Skipped
    } else {
        match action {
            Action::Create { .. } => Outcome::Created,
            Action::Update { .. } => Outcome::Updated,
        }
    }
}

async fn run_apply(
    inner: &Arc<Inner>,
    confirmed: &[String],
    dry_run: bool,
    kind: RunKind,
) -> (u64, Vec<Value>) {
    if confirmed.is_empty() {
        return (0, vec![]);
    }
    if inner
        .app
        .lock()
        .await
        .dispatch(&Principal::LocalUser, "jira", "apply", &Value::Null)
        .await
        .is_err()
    {
        let out = confirmed
            .iter()
            .map(|k| failed_key(k, "denied", "jira import is not allowed"))
            .collect();
        return (0, out);
    }
    let started = std::time::Instant::now();
    let rows = match build_rows(inner).await {
        Ok(r) => r,
        Err(e) => {
            let out = confirmed
                .iter()
                .map(|k| failed_key(k, "http", &e.to_string()))
                .collect();
            return (0, out);
        }
    };
    let ac = match ado_sync::client(inner) {
        Ok(c) => Arc::new(c),
        Err(e) => {
            let out = confirmed.iter().map(|k| ado_failed_key(k, &e)).collect();
            return (0, out);
        }
    };
    let s = settings(&inner.dir, inner.keys);
    let jc = (s.sync_comments && !dry_run)
        .then(|| jira_client(inner).ok())
        .flatten()
        .map(Arc::new);

    let mut out = Vec::new();
    let mut tickets = Vec::new();
    for key in confirmed {
        match rows.iter().find(|r| &r.key == key) {
            Some(row) => {
                let (value, write_calls) =
                    apply_row(&ac, jc.as_ref(), row, dry_run, &inner.dir).await;
                let mut calls = row.calls.clone();
                calls.extend(write_calls);
                tickets.push(Ticket {
                    key: row.key.clone(),
                    jira_key: row.jira_key.clone(),
                    title: row.title.clone(),
                    outcome: outcome_of(&row.action, &value),
                    work_item_type: row.kind.clone(),
                    ado_id: value["id"].as_u64(),
                    message: String::new(),
                    error: value["error"].as_str().map(str::to_string),
                    calls,
                });
                out.push(value);
            }
            None => {
                let value = failed_key(key, "missing", "no longer matches a Jira issue");
                tickets.push(Ticket {
                    key: key.clone(),
                    jira_key: String::new(),
                    title: String::new(),
                    outcome: Outcome::Failed,
                    work_item_type: String::new(),
                    ado_id: None,
                    message: String::new(),
                    error: value["error"].as_str().map(str::to_string),
                    calls: Vec::new(),
                });
                out.push(value);
            }
        }
    }
    let run_id = save_run(
        &inner.dir,
        Run {
            id: 0,
            started_ms: crate::now_ms(),
            duration_ms: started.elapsed().as_millis() as u64,
            kind,
            error: None,
            tickets,
        },
    );
    if !dry_run {
        let _ = ado_sync::sync(inner).await;
    }
    (run_id, out)
}

/// Writes the confirmed rows (by `key`, from a fresh `preview`) — or, with `dry_run`, builds the
/// same report without sending anything — and pulls the sprint once afterward so a created item
/// shows up in Focus right away (skipped for a dry run: nothing real to pull in). Either way the
/// result is kept as a new [`Run`] (ADR 0027).
pub async fn apply(inner: &Arc<Inner>, confirmed: &[String], dry_run: bool) -> (u64, Vec<Value>) {
    run_apply(
        inner,
        confirmed,
        dry_run,
        if dry_run {
            RunKind::DryRun
        } else {
            RunKind::Sync
        },
    )
    .await
}

/// Re-applies only the tickets an earlier run marked `Failed`, as its own new run — the original
/// run is left exactly as it was (ADR 0027).
pub async fn retry_failed(inner: &Arc<Inner>, run_id: u64) -> (u64, Vec<Value>) {
    let keys: Vec<String> = load_runs(&inner.dir)
        .into_iter()
        .find(|r| r.id == run_id)
        .map(|r| {
            r.tickets
                .iter()
                .filter(|t| t.outcome == Outcome::Failed)
                .map(|t| t.key.clone())
                .collect()
        })
        .unwrap_or_default();
    run_apply(inner, &keys, false, RunKind::Retry).await
}

/// A gate with no state of its own: `apply` is `Tier::Top` so a non-local principal can never
/// reach it, but there is no Focus-adjacent state for it to carry — the write happens in
/// `jira_sync::apply`, this module only exists so `App::dispatch` has somewhere to answer.
pub struct JiraModule;

impl Module for JiraModule {
    fn name(&self) -> &str {
        "jira"
    }

    fn snapshot(&self) -> (u64, Value) {
        (0, Value::Null)
    }

    fn tier(&self, action: &str, _args: &Value) -> Option<Tier> {
        (action == "apply").then_some(Tier::Top)
    }

    fn command<'a>(
        &'a mut self,
        _action: &'a str,
        _args: &'a Value,
    ) -> BoxFuture<'a, Result<(), pocketdesk_protocol::AckError>> {
        Box::pin(async { Ok(()) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn days_from_civil_matches_the_epoch_and_its_neighbours() {
        assert_eq!(days_from_civil(1970, 1, 1), 0);
        assert_eq!(days_from_civil(1970, 1, 2), 1);
        assert_eq!(days_from_civil(1969, 12, 31), -1);
        assert_eq!(days_from_civil(2000, 3, 1), 11017);
    }

    #[test]
    fn monday_snap_lands_on_the_same_or_an_earlier_monday() {
        // 1970-01-01 is a Thursday; its Monday is three days earlier (1969-12-29).
        assert_eq!(monday_snap(0), -3);
        // 1970-01-05 is a Monday.
        assert_eq!(monday_snap(4), 4);
    }

    #[test]
    fn sprint_number_advances_by_whole_weeks_since_the_anchor() {
        let anchor_ms = days_from_civil(2026, 6, 1) * 86_400_000;
        assert_eq!(sprint_number(63, "2026-06-01", anchor_ms), 63);
        // A week later, same Monday-snapped week boundary.
        assert_eq!(
            sprint_number(63, "2026-06-01", anchor_ms + 7 * 86_400_000),
            64
        );
        // Mid-week still counts as the same sprint as the Monday it falls in.
        assert_eq!(
            sprint_number(63, "2026-06-01", anchor_ms + 3 * 86_400_000),
            63
        );
        // Before the anchor: the number genuinely goes backwards, just never below zero.
        assert_eq!(
            sprint_number(63, "2026-06-01", anchor_ms - 30 * 86_400_000),
            58
        );
        assert_eq!(
            sprint_number(1, "2026-06-01", anchor_ms - 365 * 86_400_000),
            0
        );
    }

    #[test]
    fn iteration_path_matches_ados_iteration_separator() {
        assert_eq!(iteration_path("KAI", 42), "KAI\\Sprint 42");
    }

    #[test]
    fn rules_merge_keeps_defaults_and_lets_overrides_win() {
        let over = Rules {
            states: [("Blocked".to_string(), "On Hold".to_string())].into(),
            ..Default::default()
        };
        let r = Rules::defaults().merge(over);
        assert_eq!(r.kind("Task"), "Task");
        assert_eq!(r.state("Task", "To Do"), "New");
        assert_eq!(r.state("Bug", "Blocked"), "On Hold");
        assert_eq!(r.priority("Highest"), 1);
        assert_eq!(r.priority("unmapped"), 4);
    }
}
