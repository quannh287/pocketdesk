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
use pocketdesk_ado::{field, Client as AdoClient, Error as AdoError, Item, Op};
use pocketdesk_app::{BoxFuture, Module, Principal, Tier};
use pocketdesk_jira::{
    Client as JiraClient, Config as JiraConfig, Error as JiraError, Issue, Secret as JiraSecret,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;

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
    fields: Vec<(&'static str, String, String)>,
    action: Action,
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
        fields,
        action: Action::Update {
            id: existing.id,
            rev: existing.ado_rev,
            ops,
        },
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
        let (ac3, field, value) = (ac.clone(), settings.key_field.clone(), key.clone());
        let found = tokio::task::spawn_blocking(move || ac3.find_by_field(&field, &value))
            .await
            .map_err(|e| AdoError::Network(e.to_string()))??;
        rows.push(match found {
            None => build_create(issue, &key, &settings, &rules, assignee.as_deref()),
            Some(id) => {
                let (ac4, id2) = (ac.clone(), id);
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
        });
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

async fn apply_row(c: &Arc<AdoClient>, row: &Row) -> Value {
    match &row.action {
        Action::Create {
            kind,
            ops,
            post_state,
        } => {
            let (c2, kind, ops) = (c.clone(), kind.clone(), ops.clone());
            match tokio::task::spawn_blocking(move || c2.create(&kind, &ops)).await {
                Ok(Ok(created)) => {
                    if let Some(state) = post_state {
                        if *state != created.state {
                            let (c3, id, rev, state) =
                                (c.clone(), created.id, created.ado_rev, state.clone());
                            let ops = vec![Op::test_rev(rev), Op::set(field::STATE, state)];
                            let _ = tokio::task::spawn_blocking(move || c3.patch(id, &ops)).await;
                        }
                    }
                    json!({"key": row.key, "ok": true, "id": created.id})
                }
                Ok(Err(e)) => ado_failed_key(&row.key, &e),
                Err(e) => failed_key(&row.key, "network", &e.to_string()),
            }
        }
        Action::Update { id, rev, ops } => {
            if ops.is_empty() {
                return json!({"key": row.key, "ok": true, "skipped": true});
            }
            let mut ops = ops.clone();
            ops.insert(0, Op::test_rev(*rev));
            let (c2, id2) = (c.clone(), *id);
            match tokio::task::spawn_blocking(move || c2.patch(id2, &ops)).await {
                Ok(Ok(_)) => json!({"key": row.key, "ok": true, "id": id}),
                Ok(Err(AdoError::Http(400, detail))) => {
                    rev_conflict(c, &row.key, *id, *rev, &detail).await
                }
                Ok(Err(e)) => ado_failed_key(&row.key, &e),
                Err(e) => failed_key(&row.key, "network", &e.to_string()),
            }
        }
    }
}

/// Writes the confirmed rows (by `key`, from a fresh `preview`) and pulls the sprint once
/// afterward, so a created item shows up in Focus right away.
pub async fn apply(inner: &Arc<Inner>, confirmed: &[String]) -> Vec<Value> {
    if confirmed.is_empty() {
        return vec![];
    }
    if inner
        .app
        .lock()
        .await
        .dispatch(&Principal::LocalUser, "jira", "apply", &Value::Null)
        .await
        .is_err()
    {
        return confirmed
            .iter()
            .map(|k| failed_key(k, "denied", "jira import is not allowed"))
            .collect();
    }
    let rows = match build_rows(inner).await {
        Ok(r) => r,
        Err(e) => {
            return confirmed
                .iter()
                .map(|k| failed_key(k, "http", &e.to_string()))
                .collect()
        }
    };
    let ac = match ado_sync::client(inner) {
        Ok(c) => Arc::new(c),
        Err(e) => return confirmed.iter().map(|k| ado_failed_key(k, &e)).collect(),
    };
    let mut out = Vec::new();
    for key in confirmed {
        match rows.iter().find(|r| &r.key == key) {
            Some(row) => out.push(apply_row(&ac, row).await),
            None => out.push(failed_key(key, "missing", "no longer matches a Jira issue")),
        }
    }
    let _ = ado_sync::sync(inner).await;
    out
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
