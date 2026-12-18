//! URL building, WIQL, the JSON-patch body, and the retry policy. No I/O of its own.

use crate::http::{Http, Request, Response, Transport};
use crate::Error;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::Duration;

pub const API: &str = "7.1";
/// The `ids=` read caps at 200 per call.
const BATCH: usize = 200;
const ATTEMPTS: u32 = 3;
/// Error bodies reach the UI; ADO answers failures with whole HTML pages.
const BODY_MAX: usize = 300;

/// ADO reference names. Writing uses `state`, `priority` and `completed_work`; the rest are read-only here.
pub mod field {
    pub const TITLE: &str = "System.Title";
    pub const KIND: &str = "System.WorkItemType";
    pub const STATE: &str = "System.State";
    pub const ITERATION: &str = "System.IterationPath";
    pub const PARENT: &str = "System.Parent";
    pub const PRIORITY: &str = "Microsoft.VSTS.Common.Priority";
    pub const COMPLETED_WORK: &str = "Microsoft.VSTS.Scheduling.CompletedWork";
    /// Write-only: set when creating a work item from Jira (ADR 0024), never read back here.
    pub const AREA_PATH: &str = "System.AreaPath";
    pub const DESCRIPTION: &str = "System.Description";
    pub const ASSIGNED_TO: &str = "System.AssignedTo";

    /// The only types Focus mirrors. A sprint also carries Features, Epics and test artefacts;
    /// those are somebody else's planning layer, not a thing you sit down and work on.
    pub const TYPES: [&str; 4] = ["Product Backlog Item", "User Story", "Bug", "Task"];

    pub const READ: [&str; 7] = [
        TITLE,
        KIND,
        STATE,
        ITERATION,
        PARENT,
        PRIORITY,
        COMPLETED_WORK,
    ];
}

/// A PAT. No `Display`, and `Debug` hides it, so it cannot reach a log by accident.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn new(s: impl Into<String>) -> Self {
        Secret(s.into())
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// Only the transport may see it.
    fn header(&self) -> String {
        format!("Basic {}", base64(format!(":{}", self.0).as_bytes()))
    }
}

impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Secret(***)")
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Config {
    pub host: String,
    pub org: String,
    pub project: String,
    /// `@CurrentIteration` resolves against a team; empty means the project's default team.
    pub team: String,
    pub pat: Secret,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            host: "https://dev.azure.com".into(),
            org: String::new(),
            project: String::new(),
            team: String::new(),
            pat: Secret::default(),
        }
    }
}

impl Config {
    pub fn is_complete(&self) -> bool {
        !self.org.is_empty() && !self.project.is_empty() && !self.pat.is_empty()
    }
}

/// One work item, with only the fields Focus mirrors. Deliberately not `focus::WorkItem`:
/// infrastructure does not depend on a module.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub id: u64,
    pub title: String,
    pub kind: String,
    pub state: String,
    pub priority: u32,
    pub completed_work: f64,
    pub iteration: String,
    pub parent_id: Option<u64>,
    /// ADO's own revision counter. Named apart from `focus::WorkItem.rev` (that one counts local
    /// edits) — a write's `test /rev` op rejects the whole patch if this moved since it was read.
    pub ado_rev: u64,
}

impl Item {
    pub fn is_active(&self) -> bool {
        ["Active", "In Progress", "Doing", "Committed"].contains(&self.state.as_str())
    }
}

/// One JSON-patch operation.
#[derive(Clone, Debug, PartialEq)]
pub struct Op {
    kind: OpKind,
    path: String,
    value: Value,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum OpKind {
    /// ADO treats add-on-existing as replace.
    Add,
    Test,
}

impl Op {
    pub fn set(field: &str, value: impl Into<Value>) -> Self {
        Op {
            kind: OpKind::Add,
            path: format!("/fields/{field}"),
            value: value.into(),
        }
    }

    /// Fails the whole patch (HTTP 400) if ADO's `rev` has moved since it was read, so a stale
    /// write can never land silently on top of someone else's edit.
    pub fn test_rev(rev: u64) -> Self {
        Op {
            kind: OpKind::Test,
            path: "/rev".into(),
            value: json!(rev),
        }
    }

    fn json(&self) -> Value {
        let op = match self.kind {
            OpKind::Add => "add",
            OpKind::Test => "test",
        };
        json!({"op": op, "path": self.path, "value": self.value})
    }
}

pub struct Client {
    http: Arc<dyn Http>,
    cfg: Config,
    /// Backoff base; tests set it to zero.
    retry_delay: Duration,
}

impl Client {
    pub fn new(http: Arc<dyn Http>, cfg: Config) -> Self {
        Client {
            http,
            cfg,
            retry_delay: Duration::from_secs(1),
        }
    }

    pub fn with_retry_delay(mut self, d: Duration) -> Self {
        self.retry_delay = d;
        self
    }

    pub fn config(&self) -> &Config {
        &self.cfg
    }

    fn base(&self) -> String {
        format!("{}/{}", self.cfg.host, esc(&self.cfg.org))
    }

    /// WIQL is team-scoped so `@CurrentIteration` resolves to that team's sprint.
    fn wiql_url(&self) -> String {
        let mut s = format!("{}/{}", self.base(), esc(&self.cfg.project));
        if !self.cfg.team.is_empty() {
            s.push('/');
            s.push_str(&esc(&self.cfg.team));
        }
        format!("{s}/_apis/wit/wiql?api-version={API}")
    }

    /// The tasks assigned to me in the current sprint, with any parent they group under.
    pub fn my_items(&self) -> Result<Vec<Item>, Error> {
        let ids = self.query_ids()?;
        let mine = self.read(&ids)?;
        // WIQL only returns items assigned to @Me, so a parent owned by someone else is missing.
        let known: Vec<u64> = mine.iter().map(|t| t.id).collect();
        let mut missing: Vec<u64> = mine
            .iter()
            .filter_map(|t| t.parent_id)
            .filter(|p| !known.contains(p))
            .collect();
        missing.sort_unstable();
        missing.dedup();
        let mut all = mine;
        if !missing.is_empty() {
            // A parent outside the mirrored types (a Feature, an Epic) is not pulled in just to
            // group under: its children simply show up as roots, the way an unloaded parent does.
            all.extend(
                self.read(&missing)?
                    .into_iter()
                    .filter(|p| field::TYPES.contains(&p.kind.as_str())),
            );
        }
        all.sort_by_key(|t| (!t.is_active(), t.priority, t.id));
        Ok(all)
    }

    /// Creates a work item of `kind`, write-only (ADO rejects creating directly in a non-initial
    /// state: a caller that needs a different one must `patch` it right after). ADR 0024.
    pub fn create(&self, kind: &str, ops: &[Op]) -> Result<Item, Error> {
        let body: Vec<Value> = ops.iter().map(Op::json).collect();
        let v = self.send(Request {
            method: "POST",
            url: format!(
                "{}/{}/_apis/wit/workitems/${}?api-version={API}",
                self.base(),
                esc(&self.cfg.project),
                esc(kind)
            ),
            body: Some(Value::Array(body).to_string().into_bytes()),
            content_type: "application/json-patch+json",
        })?;
        Ok(item(&v))
    }

    /// The id of the one item with `value` in `field`, if any — ADR 0024's create-vs-update check.
    pub fn find_by_field(&self, field: &str, value: &str) -> Result<Option<u64>, Error> {
        let wiql = format!(
            "SELECT [System.Id] FROM WorkItems \
             WHERE [System.TeamProject] = '{}' AND [{field}] = '{}'",
            wiql_escape(&self.cfg.project),
            wiql_escape(value),
        );
        let v = self.send(Request {
            method: "POST",
            url: self.wiql_url(),
            body: Some(json!({ "query": wiql }).to_string().into_bytes()),
            content_type: "application/json",
        })?;
        Ok(v["workItems"]
            .as_array()
            .and_then(|a| a.first())
            .and_then(|w| w["id"].as_u64()))
    }

    /// Raw `connectionData`; a caller picks the field it needs for `AssignedTo` (ADR 0024,
    /// unverified which one ADO accepts back as a valid identity).
    pub fn whoami(&self) -> Result<Value, Error> {
        self.send(Request {
            method: "GET",
            url: format!("{}/_apis/connectionData?api-version={API}", self.cfg.host),
            body: None,
            content_type: "",
        })
    }

    fn query_ids(&self) -> Result<Vec<u64>, Error> {
        let types = field::TYPES.map(|t| format!("'{t}'")).join(", ");
        let wiql = format!(
            "SELECT [System.Id] FROM WorkItems \
             WHERE [System.AssignedTo] = @Me AND [System.IterationPath] = @CurrentIteration \
             AND [System.State] NOT IN ('Closed', 'Removed') \
             AND [System.WorkItemType] IN ({types})"
        );
        let v = self.send(Request {
            method: "POST",
            url: self.wiql_url(),
            body: Some(json!({ "query": wiql }).to_string().into_bytes()),
            content_type: "application/json",
        })?;
        Ok(v["workItems"]
            .as_array()
            .map(|a| a.iter().filter_map(|w| w["id"].as_u64()).collect())
            .unwrap_or_default())
    }

    /// Reads in chunks of 200. `errorPolicy=omit` drops ids we cannot see instead of failing
    /// the whole call, so a caller must treat a missing id as "unknown", never as "deleted".
    pub fn read(&self, ids: &[u64]) -> Result<Vec<Item>, Error> {
        let mut out = Vec::with_capacity(ids.len());
        for chunk in ids.chunks(BATCH) {
            let list: Vec<String> = chunk.iter().map(|i| i.to_string()).collect();
            let v = self.send(Request {
                method: "GET",
                url: format!(
                    "{}/_apis/wit/workitems?ids={}&fields={}&errorPolicy=omit&api-version={API}",
                    self.base(),
                    list.join(","),
                    field::READ.join(","),
                ),
                body: None,
                content_type: "",
            })?;
            for raw in v["value"].as_array().into_iter().flatten() {
                out.push(item(raw));
            }
        }
        Ok(out)
    }

    /// No ops means no request: an unchanged item must not raise an ADO revision or notification.
    /// Returns the new `rev` so a caller can commit it without a second read.
    pub fn patch(&self, id: u64, ops: &[Op]) -> Result<Option<u64>, Error> {
        if ops.is_empty() {
            return Ok(None);
        }
        let body: Vec<Value> = ops.iter().map(Op::json).collect();
        let v = self.send(Request {
            method: "PATCH",
            url: format!("{}/_apis/wit/workitems/{id}?api-version={API}", self.base()),
            body: Some(Value::Array(body).to_string().into_bytes()),
            content_type: "application/json-patch+json",
        })?;
        Ok(v["rev"].as_u64())
    }

    fn send(&self, req: Request) -> Result<Value, Error> {
        if !self.cfg.is_complete() {
            return Err(Error::NotConfigured);
        }
        let auth = self.cfg.pat.header();
        let mut last = Error::NotConfigured;
        for attempt in 0..ATTEMPTS {
            if attempt > 0 {
                std::thread::sleep(self.retry_delay * (1 << (attempt - 1)));
            }
            match self.http.send(&req, &auth) {
                Ok(r) => match status(&r) {
                    None => {
                        return Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null));
                    }
                    Some(e) if !e.transient() => return Err(e),
                    Some(e) => last = e,
                },
                Err(Transport::Timeout) => last = Error::Network("hết thời gian chờ".into()),
                Err(Transport::Network(e)) => last = Error::Network(e),
            }
        }
        Err(last)
    }
}

/// ADO answers a rejected PAT with 203 and an HTML sign-in page, so 203 is not success.
fn status(r: &Response) -> Option<Error> {
    match r.status {
        401 | 203 => Some(Error::Unauthorized),
        s if s < 300 => None,
        s => Some(Error::Http(s, clip(&r.body))),
    }
}

fn clip(body: &[u8]) -> String {
    let text = String::from_utf8_lossy(body);
    match text.char_indices().nth(BODY_MAX) {
        Some((i, _)) => format!("{}…", &text[..i]),
        None => text.into_owned(),
    }
}

fn item(raw: &Value) -> Item {
    let f = &raw["fields"];
    Item {
        id: raw["id"].as_u64().unwrap_or(0),
        title: f[field::TITLE].as_str().unwrap_or_default().into(),
        kind: f[field::KIND].as_str().unwrap_or("Task").into(),
        state: f[field::STATE].as_str().unwrap_or_default().into(),
        priority: f[field::PRIORITY].as_u64().unwrap_or(4) as u32,
        completed_work: f[field::COMPLETED_WORK].as_f64().unwrap_or(0.0),
        iteration: f[field::ITERATION].as_str().unwrap_or_default().into(),
        parent_id: f[field::PARENT].as_u64(),
        ado_rev: raw["rev"].as_u64().unwrap_or(0),
    }
}

/// WIQL quotes a literal's embedded `'` by doubling it; `value` is a Jira key, user-typed JQL
/// leaks nowhere near it.
fn wiql_escape(value: &str) -> String {
    value.replace('\'', "''")
}

/// Percent-escapes one path segment; org, project and team are user-typed.
fn esc(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect()
}

fn base64(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for c in data.chunks(3) {
        let n = (c[0] as u32) << 16
            | (*c.get(1).unwrap_or(&0) as u32) << 8
            | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            if i <= c.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_rfc4648_vectors() {
        for (i, o) in [
            ("", ""),
            ("f", "Zg=="),
            ("fo", "Zm8="),
            ("foobar", "Zm9vYmFy"),
        ] {
            assert_eq!(base64(i.as_bytes()), o);
        }
    }

    #[test]
    fn the_pat_never_reaches_a_log() {
        let cfg = Config {
            org: "o".into(),
            project: "p".into(),
            pat: Secret::new("hunter2"),
            ..Config::default()
        };
        assert!(!format!("{cfg:?}").contains("hunter2"));
        assert_eq!(format!("{:?}", cfg.pat), "Secret(***)");
        // The header is what the transport gets, and it is only built on the way out.
        assert_eq!(cfg.pat.header(), "Basic Omh1bnRlcjI=");
    }

    #[test]
    fn user_typed_path_segments_are_escaped() {
        assert_eq!(esc("my org"), "my%20org");
        assert_eq!(esc("a/b"), "a%2Fb");
        assert_eq!(esc("KAI-go_1.0~x"), "KAI-go_1.0~x");
    }

    #[test]
    fn an_overlong_error_body_is_clipped() {
        assert_eq!(clip(b"short"), "short");
        assert_eq!(clip(&vec![b'x'; 400]).chars().count(), BODY_MAX + 1);
    }

    #[test]
    fn test_rev_serializes_as_a_test_op_on_rev() {
        assert_eq!(
            Op::test_rev(7).json(),
            json!({"op": "test", "path": "/rev", "value": 7})
        );
    }
}
