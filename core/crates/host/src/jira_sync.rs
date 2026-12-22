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
use pocketdesk_ado::{field, Call, CallSink, Client as AdoClient, Detail, Error as AdoError, Op};
use pocketdesk_app::{BoxFuture, Module, Principal, Tier};
use pocketdesk_focus::{civil_from_days, days_from_civil};
use pocketdesk_jira::{
    escape_html, Client as JiraClient, Config as JiraConfig, Error as JiraError, Issue,
    Secret as JiraSecret,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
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
    let (old, kept) = load(dir, keys).unwrap_or_default();
    // Dropping the catalog costs the Mappings a slow refetch; only another site or account needs it.
    if old.site != s.site.trim().trim_end_matches('/') || old.email != s.email {
        let _ = std::fs::remove_file(catalog_path(dir));
    }
    let token = if token.is_empty() {
        kept.as_str()
    } else {
        token
    };
    let in_keystore =
        !token.is_empty() && store::write_secret(keys, store::JIRA_TOKEN_ACCOUNT, token)?;
    let stored = Stored {
        site: s.site.trim().trim_end_matches('/').to_string(),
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
    let _ = std::fs::remove_file(catalog_path(dir));
    store::delete_secret(keys, store::JIRA_TOKEN_ACCOUNT);
    let _ = std::fs::remove_file(config_path(dir));
}

/// Issue-type -> ADO type, status -> ADO state (Task and backlog items kept apart, ADO's own states
/// differ), priority name -> `"1"`..`"4"`. Compiled-in defaults (the Scrum-with-Verify-Test process
/// `jira-ado` shipped with), overridden by `jira-rules.json`, which the Mappings screen writes.
/// Keys match case-insensitively.
#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Rules {
    /// Unmapped types fall back to `Task` for a Jira sub-task, `Product Backlog Item` otherwise.
    pub types: HashMap<String, String>,
    pub task_states: HashMap<String, String>,
    pub states: HashMap<String, String>,
    pub priorities: HashMap<String, String>,
}

const TASK: &str = "Task";
const BACKLOG_ITEM: &str = "Product Backlog Item";

fn is_task(kind: &str) -> bool {
    kind.eq_ignore_ascii_case(TASK)
}

/// A state the work is over in; an item there on ADO is never written again.
fn is_finished(state: &str) -> bool {
    ["Done", "Closed", "Removed"]
        .iter()
        .any(|s| s.eq_ignore_ascii_case(state))
}

fn is_done(state: &str) -> bool {
    ["Done", "Closed"]
        .iter()
        .any(|s| s.eq_ignore_ascii_case(state))
}

fn lookup(map: &HashMap<String, String>, key: &str) -> Option<String> {
    let key = key.trim();
    map.get(key)
        .or_else(|| {
            map.iter()
                .find(|(k, _)| k.trim().eq_ignore_ascii_case(key))
                .map(|(_, v)| v)
        })
        .filter(|v| !v.is_empty())
        .cloned()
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
            types: HashMap::new(),
            task_states: map(&[
                ("To Do", "To Do"),
                ("In Progress", "In Progress"),
                ("In Review", "Verify Test"),
                ("Done", "Done"),
            ]),
            states: map(&[
                ("To Do", "New"),
                ("In Progress", "In Progress"),
                ("In Review", "Verify Test"),
                ("Done", "Done"),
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

    fn kind(&self, issue_type: &str, subtask: bool) -> String {
        lookup(&self.types, issue_type)
            .unwrap_or_else(|| if subtask { TASK } else { BACKLOG_ITEM }.into())
    }

    /// `None` for a status nobody mapped: the caller leaves ADO's state alone rather than guess,
    /// since a guess like "New" would reopen finished work.
    fn state(&self, kind: &str, status: &str) -> Option<String> {
        lookup(
            if is_task(kind) {
                &self.task_states
            } else {
                &self.states
            },
            status,
        )
    }

    fn priority(&self, name: &str) -> u32 {
        lookup(&self.priorities, name)
            .and_then(|s| s.parse().ok())
            .filter(|p| (1..=4).contains(p))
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

/// The compiled-in mappings, for the Mappings screen's "back to defaults".
pub fn default_rules() -> Rules {
    Rules::defaults()
}

/// Overwrites `jira-rules.json` outright. Unmapping saves an empty value: a missing key would come
/// back as its default on the next load.
pub fn save_rules(dir: &Path, r: &Rules) -> io::Result<()> {
    store::write_atomic(
        &rules_path(dir),
        serde_json::to_vec(r).map_err(io::Error::other)?.as_slice(),
    )?;
    // The cache only holds states for the ADO types mapped when it was fetched.
    if let Some(c) = cached_catalog(dir) {
        let known = &c["adoStates"];
        if r.types.values().any(|t| {
            known.get(t).is_none()
                && c["adoWorkItemTypes"]
                    .as_array()
                    .is_some_and(|a| a.iter().any(|x| x == t))
        }) {
            let _ = std::fs::remove_file(catalog_path(dir));
        }
    }
    Ok(())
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

/// One field a row writes (or would): `name` is a stable id the app words, never shown raw.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Change {
    pub name: String,
    pub from: String,
    pub to: String,
}

/// Something the person should know about a row that is not a field write — a code plus its
/// arguments, worded by the app (ADR 0025). Codes: `doneOnAdo [state]`, `unmappedStatus
/// [status]`, `outsideSprint [iteration]`, `keptAdo [field, ado, jira]`, `completedFromEstimate
/// [hours]`, `doneHeld`, `parentMissing [key]`, `commentsFailed [count]`, `upToDate`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Note {
    pub code: String,
    #[serde(default)]
    pub args: Vec<String>,
}

fn note(code: &str, args: &[&str]) -> Note {
    Note {
        code: code.into(),
        args: args.iter().map(|s| s.to_string()).collect(),
    }
}

/// One issue's result within a [`Run`]: what it wrote, what the person should know, and every
/// HTTP call it took.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Ticket {
    pub key: String,
    pub jira_key: String,
    pub title: String,
    pub outcome: Outcome,
    pub work_item_type: String,
    pub ado_id: Option<u64>,
    /// The Jira key of the parent issue, so a report can group sub-tasks under it.
    #[serde(default)]
    pub parent_key: Option<String>,
    /// The `JiraErrorKind` code when `outcome` is `Failed`.
    #[serde(default)]
    pub code: Option<String>,
    /// Technical detail behind `code`, for the call log; never the sentence the person reads.
    pub error: Option<String>,
    #[serde(default)]
    pub changes: Vec<Change>,
    #[serde(default)]
    pub notes: Vec<Note>,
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
    /// A retry of a dry run is itself a dry run, so this is not implied by `kind`.
    #[serde(default)]
    pub dry_run: bool,
    #[serde(default)]
    pub cancelled: bool,
    /// The whole-run failure code (pre-flight, auth, ...), when the run never reached a ticket.
    #[serde(default)]
    pub error_code: Option<String>,
    pub error: Option<String>,
    /// Issues left out of `tickets` because ADO already matches; 0 in older runs.
    #[serde(default)]
    pub matched: u32,
    pub tickets: Vec<Ticket>,
}

fn runs_path(dir: &Path) -> PathBuf {
    dir.join("jira-runs.json")
}

/// Oldest runs are dropped past this; a simple cap, not a size budget — small at this scale.
const MAX_RUNS: usize = 50;
/// Request/response bodies kept per call; a run log is for reading, not replaying.
const BODY_KEEP: usize = 4000;

fn load_runs(dir: &Path) -> Vec<Run> {
    store::read_json(&runs_path(dir))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

fn clip(s: Option<String>) -> Option<String> {
    s.map(|s| match s.char_indices().nth(BODY_KEEP) {
        Some((i, _)) => format!("{}…", &s[..i]),
        None => s,
    })
}

/// Inserts `run` as the newest, assigns it the next id, prunes past `MAX_RUNS`, and returns the
/// id it was given.
fn save_run(dir: &Path, mut run: Run) -> u64 {
    let mut runs = load_runs(dir);
    run.id = runs.first().map_or(1, |r| r.id + 1);
    for t in &mut run.tickets {
        for c in &mut t.calls {
            c.request = clip(c.request.take());
            c.response = clip(c.response.take());
        }
    }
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

/// A `Call` for an op a dry run did not send: `status` and `response` both absent.
fn dry_call(method: &str, what: &str, body: &Value) -> Call {
    Call {
        method: method.to_string(),
        url: what.to_string(),
        status: None,
        request: Some(body.to_string()),
        response: None,
        retries: 0,
        duration_ms: 0,
        error: None,
    }
}

/// What a run is busy with. Comparing is where the minutes go: one or more ADO round trips per
/// issue, whether or not it has changes.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Phase {
    #[default]
    Connecting,
    Comparing,
    Writing,
}

/// One issue as it goes by: while comparing, `outcome` is what would happen to it.
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LiveLine {
    pub jira_key: String,
    pub title: String,
    pub outcome: Outcome,
}

/// The run (or preview) in flight; `done`/`total` count issues within `phase`.
#[derive(Clone, Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Live {
    pub running: bool,
    pub kind: Option<RunKind>,
    pub started_ms: i64,
    pub phase: Phase,
    pub done: u32,
    pub total: u32,
    /// The Jira key being worked on.
    pub current: String,
    /// Issues that already match ADO; counted, not listed.
    pub matched: u32,
    pub lines: Vec<LiveLine>,
}

/// Polled by the app while it waits.
#[derive(Default)]
pub(crate) struct Progress {
    running: AtomicBool,
    cancel: AtomicBool,
    live: Mutex<Live>,
}

impl Progress {
    fn begin(&self, kind: Option<RunKind>) {
        self.cancel.store(false, Ordering::Relaxed);
        *self.live.lock().unwrap() = Live {
            kind,
            started_ms: crate::now_ms(),
            ..Default::default()
        };
        self.running.store(true, Ordering::Relaxed);
    }

    fn update(&self, f: impl FnOnce(&mut Live)) {
        f(&mut self.live.lock().unwrap());
    }

    fn enter(&self, phase: Phase, total: usize) {
        self.update(|l| {
            l.phase = phase;
            l.done = 0;
            l.total = total as u32;
            l.current.clear();
            l.lines.clear();
        });
    }

    fn cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    fn live(&self) -> Live {
        Live {
            running: self.running.load(Ordering::Relaxed),
            ..self.live.lock().unwrap().clone()
        }
    }
}

pub fn progress(inner: &Inner) -> Live {
    inner.jira.live()
}

/// The import sheet's scan, apart from the runs so a preview never blocks one.
pub fn preview_progress(inner: &Inner) -> Live {
    inner.jira_preview.live()
}

/// Stops the run after the issue in flight; the rest are left as they were.
pub fn cancel(inner: &Inner) {
    inner.jira.cancel.store(true, Ordering::Relaxed);
}

/// Clears `running` however the run ends.
struct RunGuard<'a>(&'a Progress);

impl Drop for RunGuard<'_> {
    fn drop(&mut self) {
        self.0.running.store(false, Ordering::Relaxed);
    }
}

fn parse_date(s: &str) -> Option<i64> {
    let mut p = s.get(..10)?.splitn(3, '-');
    let y: i64 = p.next()?.parse().ok()?;
    let m: u32 = p.next()?.parse().ok()?;
    let d: u32 = p.next()?.parse().ok()?;
    ((1..=12).contains(&m) && (1..=31).contains(&d)).then(|| days_from_civil(y, m, d))
}

/// Epoch ms of an ISO-8601 instant in either Jira's (`+0700`) or ADO's (`Z`, `+07:00`) form;
/// a bare date is midnight UTC.
fn parse_instant(s: &str) -> Option<i64> {
    let days = parse_date(s)?;
    let Some(t) = s.get(11..) else {
        return Some(days * 86_400_000);
    };
    let num = |r: std::ops::Range<usize>| -> Option<i64> { t.get(r)?.parse().ok() };
    let secs = num(0..2)? * 3600 + num(3..5)? * 60 + num(6..8)?;
    let mut rest = &t[8..];
    let mut ms = 0;
    if let Some(frac) = rest.strip_prefix('.') {
        let n = frac.chars().take_while(char::is_ascii_digit).count();
        ms = frac[..n.min(3)].parse::<i64>().unwrap_or(0) * 10i64.pow(3 - n.min(3) as u32);
        rest = &frac[n..];
    }
    let offset = match rest.chars().next() {
        Some(sign @ ('+' | '-')) => {
            let digits: String = rest[1..].chars().filter(char::is_ascii_digit).collect();
            let h: i64 = digits.get(0..2)?.parse().ok()?;
            let m: i64 = digits.get(2..4).and_then(|m| m.parse().ok()).unwrap_or(0);
            let off = (h * 60 + m) * 60;
            if sign == '+' {
                off
            } else {
                -off
            }
        }
        _ => 0,
    };
    Some((days * 86_400 + secs - offset) * 1000 + ms)
}

/// `2026-06-01T03:00:00Z`: the one form ADO stores back unchanged.
fn iso_utc(ms: i64) -> String {
    let (y, m, d) = civil_from_days(ms.div_euclid(86_400_000));
    let s = ms.rem_euclid(86_400_000) / 1000;
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        s / 3600,
        s / 60 % 60,
        s % 60
    )
}

/// 1970-01-01 is a Thursday (index 3 of Mon=0..Sun=6); the snap below needs that offset.
fn monday_snap(days: i64) -> i64 {
    days - (days + 3).rem_euclid(7)
}

/// The weekly sprint `today` falls in, purely from whole weeks since `anchor_date` — independent
/// of ADO's real `@CurrentIteration`, so it can drift (ADR 0024, Chưa kiểm chứng).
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

fn hours(secs: u64) -> f64 {
    (secs as f64 / 36.0).round() / 100.0
}

fn same_hours(a: f64, b: f64) -> bool {
    (a - b).abs() < 0.005
}

fn fmt_hours(h: f64) -> String {
    let s = format!("{h:.2}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

/// Whitespace and `<br>` spellings ADO rewrites on save, so a description it echoes back in its
/// own form does not read as changed forever.
fn normalize_html(s: &str) -> String {
    s.replace("<br/>", "<br>")
        .replace("<br />", "<br>")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn jira_client(inner: &Arc<Inner>) -> Result<JiraClient, JiraError> {
    let http = inner.ado_http.clone().ok_or(JiraError::NotConfigured)?;
    let (s, token) = load(&inner.dir, inner.keys).map_err(|e| JiraError::Network(e.to_string()))?;
    let cfg = JiraConfig {
        host: s.site.trim_end_matches('/').to_string(),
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
    /// An area or iteration path the import would write does not exist on ADO; nothing was
    /// written. `path` is empty when none is configured.
    Missing {
        area: bool,
        path: String,
    },
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::Jira(e) => write!(f, "{e}"),
            Error::Ado(e) => write!(f, "{e}"),
            Error::Missing { area, path } => write!(
                f,
                "{} path {path:?} does not exist on ADO",
                if *area { "area" } else { "iteration" }
            ),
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

fn ado_code(e: &AdoError) -> &'static str {
    match e {
        AdoError::NotConfigured => "adoNotConfigured",
        AdoError::Unauthorized => "adoUnauthorized",
        AdoError::Http(..) => "adoHttp",
        AdoError::Network(_) => "adoNetwork",
    }
}

impl Error {
    /// The vocabulary `JiraErrorKind` maps: Jira and ADO failures stay apart, so an expired PAT
    /// is never worded as an expired Jira token.
    pub fn code(&self) -> &'static str {
        match self {
            Error::Jira(JiraError::NotConfigured) => "notConfigured",
            Error::Jira(JiraError::Unauthorized) => "unauthorized",
            Error::Jira(JiraError::Http(..)) => "http",
            Error::Jira(JiraError::Network(_)) => "network",
            Error::Ado(e) => ado_code(e),
            Error::Missing { area: true, .. } => "areaMissing",
            Error::Missing { area: false, .. } => "iterationMissing",
        }
    }

    pub fn detail(&self) -> String {
        match self {
            Error::Missing { path, .. } => path.clone(),
            e => e.to_string(),
        }
    }
}

enum Action {
    Create {
        ops: Vec<Op>,
        post_state: Option<String>,
    },
    Update {
        id: u64,
        rev: u64,
        ops: Vec<Op>,
    },
    /// Finished on ADO: Jira changed it, but nothing is written over finished work.
    Held {
        id: u64,
    },
}

struct Row {
    /// `"<jira key> - <jira numeric id>"`, written to `key_field` and the one thing `apply`
    /// is handed back to say which rows to write.
    key: String,
    jira_key: String,
    title: String,
    kind: String,
    parent_key: Option<String>,
    changes: Vec<Change>,
    notes: Vec<Note>,
    action: Action,
    /// The parent's `key_field` value when it is not on ADO yet: `apply` links it if the parent
    /// gets created earlier in the same run.
    pending_parent: Option<(String, String)>,
    /// Calls made while deciding create-vs-update for this issue (`find_by_field`, maybe `read`)
    /// — attached to this row so `apply` can prepend them to the ticket's own write calls.
    calls: Vec<Call>,
}

impl Row {
    fn ado_id(&self) -> Option<u64> {
        match self.action {
            Action::Create { .. } => None,
            Action::Update { id, .. } | Action::Held { id } => Some(id),
        }
    }

    /// Worth offering: something to write, or a finished item the person should hear about.
    fn offered(&self, batch: &[String]) -> bool {
        match &self.action {
            Action::Create { .. } | Action::Held { .. } => true,
            Action::Update { ops, .. } => {
                !ops.is_empty()
                    || self
                        .pending_parent
                        .as_ref()
                        .is_some_and(|(k, _)| batch.contains(k))
            }
        }
    }

    /// What a run will make of this row; `None` when ADO already matches.
    fn expected(&self) -> Option<Outcome> {
        match &self.action {
            Action::Create { .. } => Some(Outcome::Created),
            Action::Held { .. } => Some(Outcome::Skipped),
            Action::Update { ops, .. } => (!ops.is_empty()).then_some(Outcome::Updated),
        }
    }

    fn to_json(&self) -> Value {
        json!({
            "key": self.key,
            "jiraKey": self.jira_key,
            "title": self.title,
            "kind": self.kind,
            "adoId": self.ado_id(),
            "action": match self.action {
                Action::Create { .. } => "create",
                Action::Update { .. } => "update",
                Action::Held { .. } => "held",
            },
            "fields": self.changes,
            "notes": self.notes,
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

/// Everything a row is planned from that is the same for every issue in one preview.
struct Plan {
    settings: Settings,
    rules: Rules,
    assignee: Option<String>,
    current: String,
    backlog: String,
}

impl Plan {
    fn new(settings: Settings, rules: Rules, assignee: Option<String>, now_ms: i64) -> Plan {
        let n = sprint_number(settings.anchor_sprint, &settings.anchor_date, now_ms);
        Plan {
            current: iteration_path(&settings.sprint_root, n),
            backlog: settings.sprint_root.clone(),
            settings,
            rules,
            assignee,
        }
    }

    /// Where Jira's sprint says the item belongs; `None` when Jira sent no sprint data.
    fn iteration(&self, issue: &Issue) -> Option<&str> {
        issue.in_active_sprint.map(|on| {
            if on {
                self.current.as_str()
            } else {
                self.backlog.as_str()
            }
        })
    }
}

/// The title `jira-ado` wrote, so taking over its items does not rename every one of them.
fn title_of(issue: &Issue) -> String {
    format!("{} - {} - {}", issue.key, issue.id, issue.summary)
}

fn change(name: &str, from: impl Into<String>, to: impl Into<String>) -> Change {
    Change {
        name: name.into(),
        from: from.into(),
        to: to.into(),
    }
}

/// A Task headed to Done needs Completed Work on ADO: Jira's time spent, else the original
/// estimate. With neither the state is held back, so a closed Task never reports zero hours.
enum DoneGate {
    Ok,
    Fill(f64, bool),
    Hold,
}

fn done_gate(
    kind: &str,
    state: &str,
    issue: &Issue,
    ado_completed: Option<f64>,
    ado_estimate: Option<f64>,
) -> DoneGate {
    if !is_task(kind) || !is_done(state) || ado_completed.is_some_and(|h| h > 0.0) {
        return DoneGate::Ok;
    }
    if let Some(s) = issue.time_spent_s {
        return DoneGate::Fill(hours(s), false);
    }
    match issue
        .original_estimate_s
        .map(hours)
        .or(ado_estimate.filter(|h| *h > 0.0))
    {
        Some(h) => DoneGate::Fill(h, true),
        None => DoneGate::Hold,
    }
}

fn plan_create(
    issue: &Issue,
    key: &str,
    plan: &Plan,
    parent: Option<(u64, String)>,
    parent_url: impl Fn(u64) -> String,
) -> Row {
    let rules = &plan.rules;
    let kind = rules.kind(&issue.issue_type, issue.subtask);
    let priority = rules.priority(&issue.priority);
    let iteration = plan.iteration(issue).unwrap_or(&plan.current).to_string();
    let title = title_of(issue);
    let mut notes = Vec::new();

    let mut ops = vec![
        Op::set(field::TITLE, title.clone()),
        Op::set(field::AREA_PATH, plan.settings.area_path.clone()),
        Op::set(field::ITERATION, iteration.clone()),
        Op::set(plan.settings.key_field.as_str(), key.to_string()),
        Op::set(field::PRIORITY, priority),
    ];
    let mut changes = vec![
        change("type", "", kind.clone()),
        change("title", "", title),
        change("priority", "", priority.to_string()),
        change("iteration", "", iteration.clone()),
    ];
    if iteration != plan.current {
        notes.push(note("outsideSprint", &[&iteration]));
    }
    if !issue.description.is_empty() {
        ops.push(Op::set(field::DESCRIPTION, issue.description.clone()));
        changes.push(change("description", "", issue.description.clone()));
    }
    if let Some(a) = &plan.assignee {
        ops.push(Op::set(field::ASSIGNED_TO, a.clone()));
    }
    if let Some(ms) = parse_instant(&issue.created) {
        ops.push(Op::set(field::START_DATE, iso_utc(ms)));
        changes.push(change("startDate", "", &issue.created[..10]));
    }
    if !is_task(&kind) {
        if let Some(due) = &issue.due_date {
            ops.push(Op::set(field::TARGET_DATE, due.clone()));
            changes.push(change("targetDate", "", due.clone()));
        }
    }
    let mut completed = None;
    if is_task(&kind) {
        let mut est = |f: &str, name: &str, s: Option<u64>| {
            if let Some(h) = s.map(hours) {
                ops.push(Op::set(f, h));
                changes.push(change(name, "", fmt_hours(h)));
            }
        };
        est(
            field::ORIGINAL_ESTIMATE,
            "originalEstimate",
            issue.original_estimate_s,
        );
        est(field::REMAINING_WORK, "remainingWork", issue.remaining_s);
        completed = issue.time_spent_s.map(hours);
    }

    let mut post_state = rules.state(&kind, &issue.status);
    match &post_state {
        None => notes.push(note("unmappedStatus", &[&issue.status])),
        Some(state) => match done_gate(&kind, state, issue, None, None) {
            DoneGate::Ok => {}
            DoneGate::Fill(h, from_estimate) => {
                completed = Some(h);
                if from_estimate {
                    notes.push(note("completedFromEstimate", &[&fmt_hours(h)]));
                }
            }
            DoneGate::Hold => {
                notes.push(note("doneHeld", &[]));
                post_state = None;
            }
        },
    }
    if let Some(state) = &post_state {
        changes.insert(2, change("state", "", state.clone()));
    }
    if let Some(h) = completed {
        ops.push(Op::set(field::COMPLETED_WORK, h));
        changes.push(change("completedWork", "", fmt_hours(h)));
    }

    let mut pending_parent = None;
    match parent {
        Some((id, pkey)) => {
            ops.push(Op::add_parent(parent_url(id)));
            changes.push(change("parent", "", pkey));
        }
        None => {
            if let Some((pkey, pid)) = &issue.parent {
                pending_parent = Some((format!("{pkey} - {pid}"), pkey.clone()));
            }
        }
    }

    Row {
        key: key.to_string(),
        jira_key: issue.key.clone(),
        title: issue.summary.clone(),
        kind,
        parent_key: issue.parent.as_ref().map(|(k, _)| k.clone()),
        changes,
        notes,
        action: Action::Create { ops, post_state },
        pending_parent,
        calls: Vec::new(),
    }
}

fn plan_update(
    issue: &Issue,
    key: &str,
    d: &Detail,
    plan: &Plan,
    parent: Option<(u64, String)>,
    parent_url: impl Fn(u64) -> String,
) -> Row {
    let item = &d.item;
    // The type already on ADO decides which state map and which fields apply: ADO does not
    // change a work item's type through a field write.
    let kind = item.kind.clone();
    let mut ops = Vec::new();
    let mut changes = Vec::new();
    let mut notes = Vec::new();

    let title = title_of(issue);
    if item.title != title {
        ops.push(Op::set(field::TITLE, title.clone()));
        changes.push(change("title", item.title.clone(), title));
    }

    let mut completed_written = false;
    match plan.rules.state(&kind, &issue.status) {
        None => notes.push(note("unmappedStatus", &[&issue.status])),
        Some(state) if !state.eq_ignore_ascii_case(&item.state) => {
            let write = match done_gate(&kind, &state, issue, d.completed_work, d.original_estimate)
            {
                DoneGate::Ok => true,
                DoneGate::Fill(h, from_estimate) => {
                    ops.push(Op::set(field::COMPLETED_WORK, h));
                    changes.push(change(
                        "completedWork",
                        d.completed_work.map(fmt_hours).unwrap_or_default(),
                        fmt_hours(h),
                    ));
                    if from_estimate {
                        notes.push(note("completedFromEstimate", &[&fmt_hours(h)]));
                    }
                    completed_written = true;
                    true
                }
                DoneGate::Hold => {
                    notes.push(note("doneHeld", &[]));
                    false
                }
            };
            if write {
                ops.push(Op::set(field::STATE, state.clone()));
                changes.push(change("state", item.state.clone(), state));
            }
        }
        Some(_) => {}
    }

    if !issue.description.is_empty()
        && normalize_html(&issue.description) != normalize_html(&d.description)
    {
        ops.push(Op::set(field::DESCRIPTION, issue.description.clone()));
        changes.push(change(
            "description",
            d.description.clone(),
            issue.description.clone(),
        ));
    }

    if let Some(target) = plan.iteration(issue) {
        // ADO owns where an existing item sits (ADR 0036); a difference is only reported, and not
        // for finished work whose Jira sprint has simply closed.
        let finished = is_done(&item.state)
            || plan
                .rules
                .state(&kind, &issue.status)
                .is_some_and(|s| is_done(&s));
        let to_backlog = target.eq_ignore_ascii_case(&plan.backlog);
        if !(target.eq_ignore_ascii_case(&item.iteration) || to_backlog && finished) {
            notes.push(note("keptAdo", &["iteration", &item.iteration, target]));
        }
    }

    if let Some(ms) = parse_instant(&issue.created) {
        if d.start_date.as_deref().and_then(parse_instant) != Some(ms) {
            ops.push(Op::set(field::START_DATE, iso_utc(ms)));
            changes.push(change(
                "startDate",
                d.start_date
                    .as_deref()
                    .and_then(|s| s.get(..10))
                    .unwrap_or_default(),
                &issue.created[..10],
            ));
        }
    }

    // Target date, original estimate and completed work belong to whoever already filled them on
    // ADO; Jira only fills a blank, and a difference is shown instead of written.
    if !is_task(&kind) {
        if let Some(due) = &issue.due_date {
            match d.target_date.as_deref() {
                None => {
                    ops.push(Op::set(field::TARGET_DATE, due.clone()));
                    changes.push(change("targetDate", "", due.clone()));
                }
                Some(ado) if ado.get(..10) != Some(due.as_str()) => notes.push(note(
                    "keptAdo",
                    &["targetDate", ado.get(..10).unwrap_or(ado), due],
                )),
                Some(_) => {}
            }
        }
    } else {
        let mut kept = |f: &str, name: &str, ado: Option<f64>, jira: Option<u64>| {
            let Some(j) = jira.map(hours) else { return };
            match ado.filter(|h| *h > 0.0) {
                None => {
                    ops.push(Op::set(f, j));
                    changes.push(change(name, "", fmt_hours(j)));
                }
                Some(a) if !same_hours(a, j) => {
                    notes.push(note("keptAdo", &[name, &fmt_hours(a), &fmt_hours(j)]))
                }
                Some(_) => {}
            }
        };
        kept(
            field::ORIGINAL_ESTIMATE,
            "originalEstimate",
            d.original_estimate,
            issue.original_estimate_s,
        );
        if !completed_written {
            kept(
                field::COMPLETED_WORK,
                "completedWork",
                d.completed_work,
                issue.time_spent_s,
            );
        }
        if let Some(j) = issue.remaining_s.map(hours) {
            if !d.remaining_work.is_some_and(|a| same_hours(a, j)) {
                ops.push(Op::set(field::REMAINING_WORK, j));
                changes.push(change(
                    "remainingWork",
                    d.remaining_work.map(fmt_hours).unwrap_or_default(),
                    fmt_hours(j),
                ));
            }
        }
    }

    let mut pending_parent = None;
    if item.parent_id.is_none() {
        match parent {
            Some((id, pkey)) => {
                ops.push(Op::add_parent(parent_url(id)));
                changes.push(change("parent", "", pkey));
            }
            None => {
                if let Some((pkey, pid)) = &issue.parent {
                    pending_parent = Some((format!("{pkey} - {pid}"), pkey.clone()));
                }
            }
        }
    }

    let action = if is_finished(&item.state) && !ops.is_empty() {
        notes.insert(0, note("doneOnAdo", &[&item.state]));
        Action::Held { id: item.id }
    } else {
        Action::Update {
            id: item.id,
            rev: item.ado_rev,
            ops,
        }
    };
    Row {
        key: key.to_string(),
        jira_key: issue.key.clone(),
        title: issue.summary.clone(),
        kind,
        parent_key: issue.parent.as_ref().map(|(k, _)| k.clone()),
        changes,
        notes,
        action,
        pending_parent,
        calls: Vec::new(),
    }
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

/// The paths an import writes must exist, or ADO fails every create with a bare 400 after
/// half the batch went through; checked before anything is read or written.
async fn preflight(ac: &Arc<AdoClient>, plan: &Plan) -> Result<(), Error> {
    let checks = [
        (true, plan.settings.area_path.clone()),
        (false, plan.backlog.clone()),
        (false, plan.current.clone()),
    ];
    for (area, path) in checks {
        if path.is_empty() || path.starts_with('\\') {
            return Err(Error::Missing { area, path });
        }
        let (c, p) = (ac.clone(), path.clone());
        if !spawn_ado(move || c.node_exists(area, &p)).await? {
            return Err(Error::Missing { area, path });
        }
    }
    Ok(())
}

async fn plan_for(inner: &Arc<Inner>, ac: &Arc<AdoClient>) -> Result<Plan, Error> {
    let ac2 = ac.clone();
    let who = spawn_ado(move || ac2.whoami()).await?;
    let plan = Plan::new(
        settings(&inner.dir, inner.keys),
        load_rules(&inner.dir),
        assigned_to(&who),
        crate::now_ms(),
    );
    preflight(ac, &plan).await?;
    Ok(plan)
}

/// Every issue compared with ADO; a cancel returns the ones compared so far.
async fn build_rows(inner: &Arc<Inner>, p: &Progress) -> Result<Vec<Row>, Error> {
    // Jira first: its token is the one this screen introduced, so its failure is the likelier one.
    let jc = Arc::new(jira_client(inner)?);
    let j1 = jc.clone();
    let sprint_fields = spawn_jira(move || j1.sprint_fields()).await?;
    let ac = Arc::new(ado_sync::client(inner)?);
    let plan = plan_for(inner, &ac).await?;

    let jql = if plan.settings.extra_jql.is_empty() {
        "assignee = currentUser()".to_string()
    } else {
        format!("assignee = currentUser() AND ({})", plan.settings.extra_jql)
    };
    let j2 = jc.clone();
    let issues = spawn_jira(move || j2.search(&jql, &sprint_fields)).await?;

    let mut found: HashMap<String, Option<u64>> = HashMap::new();
    let mut rows = Vec::new();
    p.enter(Phase::Comparing, issues.len());
    for issue in &issues {
        if p.cancelled() {
            break;
        }
        p.update(|l| l.current = issue.key.clone());
        let key = format!("{} - {}", issue.key, issue.id);
        // A fresh sink per issue, so only this issue's lookups land on its own row (ADR 0027).
        let buf = Arc::new(CallBuffer::default());
        let scoped = Arc::new((*ac).clone().with_call_sink(buf.clone()));
        let id = find(&scoped, &plan.settings.key_field, &key, &mut found).await?;
        let parent = match &issue.parent {
            Some((pkey, pid)) => {
                let pvalue = format!("{pkey} - {pid}");
                find(&scoped, &plan.settings.key_field, &pvalue, &mut found)
                    .await?
                    .map(|id| (id, pkey.clone()))
            }
            None => None,
        };
        let detail = match id {
            Some(id) => {
                let c = scoped.clone();
                spawn_ado(move || c.read_detail(id)).await?
            }
            None => None,
        };
        let url = |id| ac.item_url(id);
        let mut row = match &detail {
            Some(d) => plan_update(issue, &key, d, &plan, parent, url),
            // Not found, or gone between the WIQL and the read: create it.
            None => plan_create(issue, &key, &plan, parent, url),
        };
        row.calls = buf.take();
        p.update(|l| {
            l.done += 1;
            match row.expected() {
                Some(outcome) => l.lines.push(LiveLine {
                    jira_key: row.jira_key.clone(),
                    title: row.title.clone(),
                    outcome,
                }),
                None => l.matched += 1,
            }
        });
        rows.push(row);
    }
    let keys: Vec<String> = rows.iter().map(|r| r.key.clone()).collect();
    for r in &mut rows {
        if let Some((pvalue, pkey)) = &r.pending_parent {
            if !keys.contains(pvalue) {
                r.notes.push(note("parentMissing", &[pkey]));
            }
        }
    }
    Ok(rows)
}

/// `find_by_field`, remembered for the rest of the preview: a parent is looked up once however
/// many sub-tasks point at it.
async fn find(
    c: &Arc<AdoClient>,
    key_field: &str,
    value: &str,
    seen: &mut HashMap<String, Option<u64>>,
) -> Result<Option<u64>, Error> {
    if let Some(hit) = seen.get(value) {
        return Ok(*hit);
    }
    let (c2, f, v) = (c.clone(), key_field.to_string(), value.to_string());
    let id = spawn_ado(move || c2.find_by_field(&f, &v)).await?;
    seen.insert(value.to_string(), id);
    Ok(id)
}

/// The rows the import sheet should offer: creates, updates with something to write, and
/// finished items Jira changed (shown, never written).
pub async fn preview(inner: &Arc<Inner>) -> Result<Vec<Value>, Error> {
    let p = &inner.jira_preview;
    p.begin(None);
    let _guard = RunGuard(p);
    let rows = build_rows(inner, p).await?;
    let keys: Vec<String> = rows.iter().map(|r| r.key.clone()).collect();
    Ok(rows
        .iter()
        .filter(|r| r.offered(&keys))
        .map(Row::to_json)
        .collect())
}

/// Proves both tokens and every path an import writes, without reading a single issue — the
/// settings screen's "Kiểm tra" button. Returns the Jira account name.
pub async fn check(inner: &Arc<Inner>) -> Result<String, Error> {
    let jc = Arc::new(jira_client(inner)?);
    let ac = Arc::new(ado_sync::client(inner)?);
    let name = spawn_jira(move || jc.myself()).await?;
    plan_for(inner, &ac).await?;
    Ok(name)
}

/// The real option lists for the Mappings screen's pickers (ADR 0027): Jira's own issue
/// types/statuses/priorities (site-wide, not scoped to the one project configured — a wrong
/// option here is merely an unused picker row) plus ADO's work item types and each one's states.
pub async fn catalog(inner: &Arc<Inner>, refresh: bool) -> Result<Value, Error> {
    if !refresh {
        if let Some(v) = cached_catalog(&inner.dir) {
            return Ok(v);
        }
    }
    let v = fetch_catalog(inner).await?;
    if let Ok(bytes) = serde_json::to_vec(&v) {
        let _ = store::write_atomic(&catalog_path(&inner.dir), &bytes);
    }
    Ok(v)
}

fn catalog_path(dir: &Path) -> PathBuf {
    dir.join("jira-catalog.json")
}

fn cached_catalog(dir: &Path) -> Option<Value> {
    serde_json::from_slice(&std::fs::read(catalog_path(dir)).ok()?).ok()
}

async fn fetch_catalog(inner: &Arc<Inner>) -> Result<Value, Error> {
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
    kinds.extend([TASK.to_string(), BACKLOG_ITEM.to_string()]);
    kinds.retain(|k| ado_work_item_types.contains(k));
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
        "jiraIssueTypes": dedup(jira_issue_types),
        "jiraStatuses": dedup(jira_statuses),
        "jiraPriorities": dedup(jira_priorities),
        "adoWorkItemTypes": ado_work_item_types,
        "adoStates": ado_states,
    }))
}

/// Jira's site-wide lists repeat a name once per project that defines it.
fn dedup(mut v: Vec<String>) -> Vec<String> {
    v.sort();
    v.dedup();
    v
}

/// Every revision of `id`, tagged `"sync"` when this host's own write ledger (`ado-writes.json`,
/// shared with `ado_sync::push`) has that exact rev, `"manual"` otherwise (ADR 0027).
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
    failed_key(key, ado_code(e), &e.to_string())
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
            _ => failed_key(key, "adoHttp", detail),
        },
        _ => failed_key(key, "adoHttp", detail),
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

/// Mirrors every Jira comment on `jira_key` into `ado_id`'s discussion (ADR 0027), prefixed with
/// its Jira author since ADO posts it as the PAT owner. Returns how many could not be written.
/// Ponytail: re-sends an already-mapped comment's text rather than comparing it first.
async fn sync_comments(
    c: &Arc<AdoClient>,
    jc: &Arc<JiraClient>,
    jira_key: &str,
    ado_id: u64,
    dir: &Path,
) -> usize {
    let (jc2, key2) = (jc.clone(), jira_key.to_string());
    let Ok(comments) = spawn_jira(move || jc2.comments(&key2)).await else {
        return 1;
    };
    let mut map = load_comment_map(dir);
    let mut failed = 0;
    for cm in comments {
        let map_key = format!("{ado_id}:{}", cm.id);
        let body = format!(
            "<p><strong>{}:</strong></p>{}",
            escape_html(&cm.author),
            cm.body
        );
        let c2 = c.clone();
        match map.get(&map_key).copied() {
            Some(ado_comment_id) => {
                if spawn_ado(move || c2.update_comment(ado_id, ado_comment_id, &body))
                    .await
                    .is_err()
                {
                    failed += 1;
                }
            }
            None => match spawn_ado(move || c2.add_comment(ado_id, &body)).await {
                Ok(new_id) => {
                    map.insert(map_key, new_id);
                    save_comment_map(dir, &map);
                }
                Err(_) => failed += 1,
            },
        }
    }
    failed
}

/// What `apply_row` reports back: the per-row result plus the run-log entry.
struct Applied {
    value: Value,
    outcome: Outcome,
    ado_id: Option<u64>,
    notes: Vec<Note>,
    calls: Vec<Call>,
}

async fn apply_row(
    c: &Arc<AdoClient>,
    jc: Option<&Arc<JiraClient>>,
    row: &Row,
    created: &HashMap<String, u64>,
    dry_run: bool,
    dir: &Path,
) -> Applied {
    let buf = Arc::new(CallBuffer::default());
    let c = Arc::new((**c).clone().with_call_sink(buf.clone()));
    let jc = jc.map(|j| {
        Arc::new(
            (**j)
                .clone()
                .with_call_sink(buf.clone() as Arc<dyn CallSink>),
        )
    });
    let mut notes = row.notes.clone();
    let ok = |id: Option<u64>| json!({"key": row.key, "ok": true, "id": id});
    // A parent created earlier in this same run is linked now; one still missing is noted.
    let parent_op = row.pending_parent.as_ref().and_then(|(pvalue, pkey)| {
        let id = created.get(pvalue).copied();
        if id.is_none() && !notes.iter().any(|n| n.code == "parentMissing") {
            notes.push(note("parentMissing", &[pkey]));
        }
        id.map(|id| Op::add_parent(c.item_url(id)))
    });

    let (value, outcome, ado_id) = match &row.action {
        Action::Held { id } => (ok(Some(*id)), Outcome::Skipped, Some(*id)),
        Action::Update { id, ops, .. } if ops.is_empty() && parent_op.is_none() => {
            notes.push(note("upToDate", &[]));
            (ok(Some(*id)), Outcome::Skipped, Some(*id))
        }
        Action::Create { ops, post_state } => {
            let mut ops = ops.clone();
            ops.extend(parent_op);
            if dry_run {
                let body = Value::Array(ops.iter().map(Op::json).collect());
                buf.push(dry_call("POST", &format!("$ {}", row.kind), &body));
                (ok(None), Outcome::Created, None)
            } else {
                let (c2, kind, ops2) = (c.clone(), row.kind.clone(), ops);
                match spawn_ado(move || c2.create(&kind, &ops2)).await {
                    Ok(made) => {
                        ado_sync::record_write(dir, made.id, made.ado_rev);
                        // ADO creates in the type's first state; the target state is a second
                        // write, and its failure is the row's failure — not a silent "New".
                        let mut value = ok(Some(made.id));
                        if let Some(state) = post_state.clone().filter(|s| *s != made.state) {
                            let (c3, id, rev) = (c.clone(), made.id, made.ado_rev);
                            let ops = vec![Op::test_rev(rev), Op::set(field::STATE, state)];
                            match spawn_ado(move || c3.patch(id, &ops)).await {
                                Ok(new_rev) => {
                                    ado_sync::record_write(dir, made.id, new_rev.unwrap_or(rev))
                                }
                                Err(e) => {
                                    value = failed_key(&row.key, e.code(), &e.detail());
                                    value["id"] = json!(made.id);
                                }
                            }
                        }
                        let outcome = if value["ok"] == true {
                            Outcome::Created
                        } else {
                            Outcome::Failed
                        };
                        (value, outcome, Some(made.id))
                    }
                    Err(e) => (
                        failed_key(&row.key, e.code(), &e.detail()),
                        Outcome::Failed,
                        None,
                    ),
                }
            }
        }
        Action::Update { id, rev, ops } => {
            let mut all = vec![Op::test_rev(*rev)];
            all.extend(ops.clone());
            all.extend(parent_op);
            if dry_run {
                let body = Value::Array(all.iter().map(Op::json).collect());
                buf.push(dry_call("PATCH", &format!("#{id}"), &body));
                (ok(Some(*id)), Outcome::Updated, Some(*id))
            } else {
                let (c2, id2) = (c.clone(), *id);
                match tokio::task::spawn_blocking(move || c2.patch(id2, &all)).await {
                    Ok(Ok(new_rev)) => {
                        ado_sync::record_write(dir, *id, new_rev.unwrap_or(*rev));
                        (ok(Some(*id)), Outcome::Updated, Some(*id))
                    }
                    Ok(Err(AdoError::Http(400, detail))) => (
                        rev_conflict(&c, &row.key, *id, *rev, &detail).await,
                        Outcome::Failed,
                        Some(*id),
                    ),
                    Ok(Err(e)) => (ado_failed_key(&row.key, &e), Outcome::Failed, Some(*id)),
                    Err(e) => (
                        failed_key(&row.key, "adoNetwork", &e.to_string()),
                        Outcome::Failed,
                        Some(*id),
                    ),
                }
            }
        }
    };

    if !dry_run && matches!(outcome, Outcome::Created | Outcome::Updated) {
        if let (Some(jc), Some(id)) = (&jc, ado_id) {
            let failed = sync_comments(&c, jc, &row.jira_key, id, dir).await;
            if failed > 0 {
                notes.push(note("commentsFailed", &[&failed.to_string()]));
            }
        }
    }
    Applied {
        value,
        outcome,
        ado_id,
        notes,
        calls: buf.take(),
    }
}

/// Parents before the children that link to them, so a parent created in this run is on ADO by
/// the time its sub-task's create or update needs its id. Stable otherwise.
fn parents_first(rows: Vec<&Row>) -> Vec<&Row> {
    let mut pending = rows;
    let mut out: Vec<&Row> = Vec::with_capacity(pending.len());
    while !pending.is_empty() {
        let keys: Vec<&str> = pending.iter().map(|r| r.key.as_str()).collect();
        let (ready, wait): (Vec<&Row>, Vec<&Row>) = pending.iter().partition(|r| {
            r.pending_parent
                .as_ref()
                .is_none_or(|(p, _)| !keys.contains(&p.as_str()))
        });
        // A cycle cannot happen in Jira's hierarchy; if it did, take the rest as they are.
        if ready.is_empty() {
            out.extend(wait);
            break;
        }
        out.extend(ready);
        pending = wait;
    }
    out
}

fn ticket(row: &Row, a: Applied) -> Ticket {
    Ticket {
        key: row.key.clone(),
        jira_key: row.jira_key.clone(),
        title: row.title.clone(),
        outcome: a.outcome,
        work_item_type: row.kind.clone(),
        ado_id: a.ado_id,
        parent_key: row.parent_key.clone(),
        code: a.value["code"].as_str().map(str::to_string),
        error: a.value["error"].as_str().map(str::to_string),
        changes: row.changes.clone(),
        notes: a.notes,
        calls: {
            let mut calls = row.calls.clone();
            calls.extend(a.calls);
            calls
        },
    }
}

/// `confirmed` is the rows to write; `None` takes everything a preview would offer, off the one
/// scan this run makes anyway.
async fn run_apply(
    inner: &Arc<Inner>,
    confirmed: Option<&[String]>,
    dry_run: bool,
    kind: RunKind,
) -> (u64, Vec<Value>) {
    if confirmed.is_some_and(<[String]>::is_empty) {
        return (0, vec![]);
    }
    let everything = confirmed.is_none();
    let confirmed = confirmed.unwrap_or_default();
    let fail_all = |code: &str, detail: &str| -> Vec<Value> {
        confirmed
            .iter()
            .map(|k| failed_key(k, code, detail))
            .collect()
    };
    if inner
        .app
        .lock()
        .await
        .dispatch(&Principal::LocalUser, "jira", "apply", &Value::Null)
        .await
        .is_err()
    {
        return (0, fail_all("denied", "jira import is not allowed"));
    }
    let p = &inner.jira;
    if p.running.swap(true, Ordering::Relaxed) {
        return (0, fail_all("busy", "another import is running"));
    }
    let _guard = RunGuard(p);
    p.begin(Some(kind));

    let started_ms = crate::now_ms();
    let started = std::time::Instant::now();
    let mut run = Run {
        id: 0,
        started_ms,
        duration_ms: 0,
        kind,
        dry_run,
        cancelled: false,
        error_code: None,
        error: None,
        matched: 0,
        tickets: Vec::new(),
    };
    let built = match build_rows(inner, p).await {
        Ok(rows) => ado_sync::client(inner)
            .map(|c| (rows, Arc::new(c)))
            .map_err(Error::Ado),
        Err(e) => Err(e),
    };
    let (rows, ac) = match built {
        Ok(v) => v,
        Err(e) => {
            run.error_code = Some(e.code().into());
            run.error = Some(e.detail());
            run.duration_ms = started.elapsed().as_millis() as u64;
            let id = save_run(&inner.dir, run);
            return (id, fail_all(e.code(), &e.detail()));
        }
    };
    let jc = (settings(&inner.dir, inner.keys).sync_comments && !dry_run)
        .then(|| jira_client(inner).ok())
        .flatten()
        .map(Arc::new);

    run.cancelled = p.cancelled();
    let keys: Vec<String> = rows.iter().map(|r| r.key.clone()).collect();
    run.matched = rows.iter().filter(|r| !r.offered(&keys)).count() as u32;
    let chosen: Vec<&Row> = rows
        .iter()
        .filter(|r| {
            if everything {
                r.offered(&keys)
            } else {
                confirmed.contains(&r.key)
            }
        })
        .collect();
    // A dry run sends nothing here, so the comparing list stays up as its result.
    if !dry_run {
        p.enter(Phase::Writing, chosen.len());
    }
    let mut out = Vec::new();
    let mut created: HashMap<String, u64> = HashMap::new();
    for row in parents_first(chosen) {
        // Stopping a dry run still reports what it had compared.
        if p.cancelled() && !dry_run {
            run.cancelled = true;
            break;
        }
        if !dry_run {
            p.update(|l| l.current = row.jira_key.clone());
        }
        let a = apply_row(&ac, jc.as_ref(), row, &created, dry_run, &inner.dir).await;
        if let (Action::Create { .. }, Some(id)) = (&row.action, a.ado_id) {
            created.insert(row.key.clone(), id);
        }
        if !dry_run {
            p.update(|l| {
                l.done += 1;
                l.lines.push(LiveLine {
                    jira_key: row.jira_key.clone(),
                    title: row.title.clone(),
                    outcome: a.outcome,
                });
            });
        }
        out.push(a.value.clone());
        run.tickets.push(ticket(row, a));
    }
    for key in confirmed {
        if !run.cancelled && !rows.iter().any(|r| &r.key == key) {
            let value = failed_key(key, "missing", "no longer matches a Jira issue");
            run.tickets.push(Ticket {
                key: key.clone(),
                jira_key: key.split(" - ").next().unwrap_or(key).to_string(),
                title: String::new(),
                outcome: Outcome::Failed,
                work_item_type: String::new(),
                ado_id: None,
                parent_key: None,
                code: Some("missing".into()),
                error: value["error"].as_str().map(str::to_string),
                changes: Vec::new(),
                notes: Vec::new(),
                calls: Vec::new(),
            });
            out.push(value);
        }
    }
    run.duration_ms = started.elapsed().as_millis() as u64;
    let run_id = save_run(&inner.dir, run);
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
    let kind = if dry_run {
        RunKind::DryRun
    } else {
        RunKind::Sync
    };
    run_apply(inner, Some(confirmed), dry_run, kind).await
}

/// A dry run over everything a preview would offer, in one scan. Unlike preview-then-apply, a
/// scan that fails or finds nothing is still kept as a run.
pub async fn dry_run(inner: &Arc<Inner>) -> (u64, Vec<Value>) {
    run_apply(inner, None, true, RunKind::DryRun).await
}

/// Re-applies only the tickets an earlier run marked `Failed`, as its own new run — the original
/// run is left exactly as it was, and a dry run's retry stays a dry run (ADR 0027).
pub async fn retry_failed(inner: &Arc<Inner>, run_id: u64) -> (u64, Vec<Value>) {
    let Some(run) = load_runs(&inner.dir).into_iter().find(|r| r.id == run_id) else {
        return (0, vec![]);
    };
    let keys: Vec<String> = run
        .tickets
        .iter()
        .filter(|t| t.outcome == Outcome::Failed)
        .map(|t| t.key.clone())
        .collect();
    let dry_run = run.dry_run || run.kind == RunKind::DryRun;
    run_apply(inner, Some(&keys), dry_run, RunKind::Retry).await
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
        for d in [-1000, -1, 0, 1, 11017, 20605] {
            let (y, m, dd) = civil_from_days(d);
            assert_eq!(days_from_civil(y, m, dd), d);
        }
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
        assert_eq!(
            sprint_number(63, "2026-06-01", anchor_ms + 7 * 86_400_000),
            64
        );
        assert_eq!(
            sprint_number(63, "2026-06-01", anchor_ms + 3 * 86_400_000),
            63
        );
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
    fn instants_compare_across_jira_and_ado_offsets() {
        let jira = parse_instant("2026-06-01T10:00:00.000+0700").unwrap();
        assert_eq!(parse_instant("2026-06-01T03:00:00Z"), Some(jira));
        assert_eq!(parse_instant("2026-06-01T03:00:00.000+00:00"), Some(jira));
        assert_eq!(iso_utc(jira), "2026-06-01T03:00:00Z");
        assert_eq!(
            parse_instant("2026-06-01"),
            Some(days_from_civil(2026, 6, 1) * 86_400_000)
        );
        assert_eq!(parse_instant("garbage"), None);
    }

    #[test]
    fn rules_default_to_scrum_match_any_case_and_leave_unmapped_status_alone() {
        let over = Rules {
            states: [("Blocked".to_string(), "On Hold".to_string())].into(),
            ..Default::default()
        };
        let r = Rules::defaults().merge(over);
        assert_eq!(r.kind("Story", false), BACKLOG_ITEM);
        assert_eq!(r.kind("Sub-task", true), TASK);
        assert_eq!(r.state(TASK, "to do"), Some("To Do".into()));
        assert_eq!(r.state(BACKLOG_ITEM, "To Do"), Some("New".into()));
        assert_eq!(r.state("Bug", "Blocked"), Some("On Hold".into()));
        assert_eq!(r.state(TASK, "Waiting for QA"), None);
        assert_eq!(r.priority("Highest"), 1);
        assert_eq!(r.priority("unmapped"), 4);
    }

    #[test]
    fn unmapping_a_default_survives_a_reload_and_only_a_new_site_drops_the_catalog() {
        let dir = std::env::temp_dir().join(format!("pd-jira-settings-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mut r = Rules::defaults();
        r.states.insert("In Review".into(), String::new());
        save_rules(&dir, &r).unwrap();
        assert_eq!(rules(&dir).state(BACKLOG_ITEM, "In Review"), None);

        let mut s = Settings {
            site: "https://a.atlassian.net".into(),
            email: "me@a.com".into(),
            ..Default::default()
        };
        save(&dir, KeyStore::File, &s, "t").unwrap();
        std::fs::write(catalog_path(&dir), "{}").unwrap();
        s.extra_jql = "project = CAT".into();
        save(&dir, KeyStore::File, &s, "").unwrap();
        assert!(cached_catalog(&dir).is_some());
        s.site = "https://b.atlassian.net".into();
        save(&dir, KeyStore::File, &s, "").unwrap();
        assert!(cached_catalog(&dir).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn plan() -> Plan {
        Plan::new(
            Settings {
                area_path: "KAI\\Team".into(),
                sprint_root: "KAI\\Weekly".into(),
                anchor_sprint: 10,
                anchor_date: "2026-06-01".into(),
                key_field: "Custom.JiraID".into(),
                ..Default::default()
            },
            Rules::defaults(),
            None,
            days_from_civil(2026, 6, 1) * 86_400_000,
        )
    }

    fn issue(status: &str) -> Issue {
        Issue {
            id: 7,
            key: "ABC-7".into(),
            summary: "s".into(),
            status: status.into(),
            issue_type: "Sub-task".into(),
            subtask: true,
            created: "2026-06-01T10:00:00.000+0700".into(),
            ..Default::default()
        }
    }

    fn detail(state: &str) -> Detail {
        Detail {
            item: pocketdesk_ado::Item {
                id: 9,
                title: "ABC-7 - 7 - s".into(),
                kind: TASK.into(),
                state: state.into(),
                iteration: "KAI\\Weekly\\Sprint 10".into(),
                ado_rev: 3,
                ..Default::default()
            },
            start_date: Some("2026-06-01T03:00:00Z".into()),
            ..Default::default()
        }
    }

    fn url(id: u64) -> String {
        format!("u/{id}")
    }

    fn names(r: &Row) -> Vec<&str> {
        r.changes.iter().map(|c| c.name.as_str()).collect()
    }

    fn codes(r: &Row) -> Vec<&str> {
        r.notes.iter().map(|n| n.code.as_str()).collect()
    }

    #[test]
    fn an_item_done_on_ado_is_held_not_reopened() {
        let r = plan_update(
            &issue("In Progress"),
            "k",
            &detail("Done"),
            &plan(),
            None,
            url,
        );
        assert!(matches!(r.action, Action::Held { id: 9 }));
        assert_eq!(codes(&r), ["doneOnAdo"]);
    }

    #[test]
    fn an_unmapped_status_leaves_the_ado_state_alone() {
        let r = plan_update(
            &issue("Waiting"),
            "k",
            &detail("In Progress"),
            &plan(),
            None,
            url,
        );
        let Action::Update { ops, .. } = &r.action else {
            panic!()
        };
        assert!(ops.is_empty(), "nothing else differs either");
        assert_eq!(codes(&r), ["unmappedStatus"]);
    }

    #[test]
    fn a_task_closes_only_with_completed_work_filled_from_the_estimate_when_missing() {
        let mut i = issue("Done");
        let r = plan_update(&i, "k", &detail("In Progress"), &plan(), None, url);
        assert!(!names(&r).contains(&"state"));
        assert_eq!(codes(&r), ["doneHeld"]);

        i.original_estimate_s = Some(5400);
        let r = plan_update(&i, "k", &detail("In Progress"), &plan(), None, url);
        assert_eq!(names(&r), ["completedWork", "state", "originalEstimate"]);
        assert_eq!(r.notes[0].args, ["1.5"]);
    }

    #[test]
    fn ado_owned_estimates_and_dates_are_kept_and_reported() {
        let mut i = issue("In Progress");
        i.original_estimate_s = Some(7200);
        i.time_spent_s = Some(3600);
        let mut d = detail("In Progress");
        d.original_estimate = Some(3.0);
        d.completed_work = Some(1.0);
        let r = plan_update(&i, "k", &d, &plan(), None, url);
        assert!(names(&r).is_empty());
        assert_eq!(codes(&r), ["keptAdo"]);
        assert_eq!(r.notes[0].args, ["originalEstimate", "3", "2"]);
    }

    #[test]
    fn an_update_keeps_the_ado_sprint_and_a_create_takes_the_current_one() {
        let mut i = issue("In Progress");
        i.in_active_sprint = Some(false);
        let r = plan_update(&i, "k", &detail("In Progress"), &plan(), None, url);
        assert!(!names(&r).contains(&"iteration"));
        assert!(matches!(&r.action, Action::Update { ops, .. } if ops.is_empty()));
        assert_eq!(codes(&r), ["keptAdo"]);

        let mut i = issue("Done");
        i.in_active_sprint = Some(false);
        i.time_spent_s = Some(3600);
        let r = plan_update(&i, "k", &detail("In Progress"), &plan(), None, url);
        assert!(!codes(&r).contains(&"keptAdo"));

        i.in_active_sprint = None;
        let r = plan_create(&i, "k", &plan(), None, url);
        assert_eq!(r.changes[4].to, "KAI\\Weekly\\Sprint 10");
    }

    #[test]
    fn a_create_links_its_parent_or_waits_for_it() {
        let mut i = issue("To Do");
        i.parent = Some(("ABC-6".into(), 6));
        let r = plan_create(&i, "k", &plan(), Some((8, "ABC-6".into())), url);
        let Action::Create { ops, post_state } = &r.action else {
            panic!()
        };
        assert!(ops.iter().any(|o| o.json()["path"] == "/relations/-"));
        assert_eq!(post_state.as_deref(), Some("To Do"));

        let r = plan_create(&i, "k", &plan(), None, url);
        assert_eq!(
            r.pending_parent,
            Some(("ABC-6 - 6".to_string(), "ABC-6".to_string()))
        );
    }

    #[test]
    fn parents_are_applied_before_their_children() {
        let mut child = plan_create(&issue("To Do"), "c", &plan(), None, url);
        child.pending_parent = Some(("p".into(), "P".into()));
        let parent = plan_create(&issue("To Do"), "p", &plan(), None, url);
        let order: Vec<&str> = parents_first(vec![&child, &parent])
            .iter()
            .map(|r| r.key.as_str())
            .collect();
        assert_eq!(order, ["p", "c"]);
    }

    #[test]
    fn a_description_ado_rewrote_in_its_own_spelling_is_not_a_change() {
        assert_eq!(
            normalize_html("<p>a<br/>b</p>\n"),
            normalize_html("<p>a<br>b</p>")
        );
    }
}
