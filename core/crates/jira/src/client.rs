//! Jira Cloud REST v3. The send+retry loop mirrors `pocketdesk_ado::Client`'s;
//! ponytail: two call sites, copied rather than pulled into a shared transport crate for one reuse.

use crate::{adf, Error};
use pocketdesk_ado::{Call, CallSink, Http, Request, Response, Transport};
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::{Duration, Instant};

const API: &str = "3";
const PAGE: u32 = 100;
const ATTEMPTS: u32 = 3;
const BODY_MAX: usize = 300;

/// An API token. No `Display`, and `Debug` hides it, so it cannot reach a log by accident.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn new(s: impl Into<String>) -> Self {
        Secret(s.into())
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    fn header(&self, email: &str) -> String {
        format!("Basic {}", base64(format!("{email}:{}", self.0).as_bytes()))
    }
}

impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Secret(***)")
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Config {
    /// e.g. `https://my-team.atlassian.net`.
    pub host: String,
    pub email: String,
    pub token: Secret,
}

impl Config {
    pub fn is_complete(&self) -> bool {
        !self.host.is_empty() && !self.email.is_empty() && !self.token.is_empty()
    }
}

/// One issue, with only the fields ADR 0024/0028 map onward. Deliberately not
/// `pocketdesk_ado::Item`: Jira and ADO have no shared shape, just a key both sides agree to write.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Issue {
    pub id: u64,
    pub key: String,
    pub summary: String,
    /// HTML rendered from the Atlassian Document Format body.
    pub description: String,
    pub priority: String,
    pub status: String,
    pub issue_type: String,
    pub subtask: bool,
    /// `(key, numeric id)` of the parent issue (sub-task parent, or the epic on newer projects).
    pub parent: Option<(String, u64)>,
    /// ISO-8601 as Jira sends it, e.g. `2026-06-01T10:00:00.000+0700`.
    pub created: String,
    /// `YYYY-MM-DD`.
    pub due_date: Option<String>,
    pub original_estimate_s: Option<u64>,
    pub remaining_s: Option<u64>,
    pub time_spent_s: Option<u64>,
    /// `None` when no Sprint field came back at all: unknown, not "out of sprint" — an account
    /// that cannot read the field would otherwise send every issue to the backlog.
    pub in_active_sprint: Option<bool>,
}

/// One comment on an issue, its body rendered to HTML like `Issue.description`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Comment {
    pub id: String,
    pub author: String,
    pub body: String,
}

/// `Clone` so a caller can attach a call-scoped `CallSink` (ADR 0027) without rebuilding it.
#[derive(Clone)]
pub struct Client {
    http: Arc<dyn Http>,
    cfg: Config,
    retry_delay: Duration,
    sink: Option<Arc<dyn CallSink>>,
}

impl Client {
    pub fn new(http: Arc<dyn Http>, cfg: Config) -> Self {
        Client {
            http,
            cfg,
            retry_delay: Duration::from_secs(1),
            sink: None,
        }
    }

    pub fn with_retry_delay(mut self, d: Duration) -> Self {
        self.retry_delay = d;
        self
    }

    /// Every call this client makes from here on is also reported to `sink` (ADR 0027's run log).
    pub fn with_call_sink(mut self, sink: Arc<dyn CallSink>) -> Self {
        self.sink = Some(sink);
        self
    }

    pub fn config(&self) -> &Config {
        &self.cfg
    }

    /// Every issue matching `jql`, paging token followed until Jira reports the last page.
    /// `sprint_fields` come from [`Client::sprint_fields`]; empty leaves `in_active_sprint` unknown.
    pub fn search(&self, jql: &str, sprint_fields: &[String]) -> Result<Vec<Issue>, Error> {
        let mut fields: Vec<&str> = vec![
            "summary",
            "description",
            "priority",
            "status",
            "issuetype",
            "parent",
            "created",
            "duedate",
            "timeoriginalestimate",
            "timeestimate",
            "timespent",
        ];
        fields.extend(sprint_fields.iter().map(String::as_str));
        let mut out = Vec::new();
        let mut token: Option<String> = None;
        loop {
            let mut body = json!({
                "jql": jql,
                "maxResults": PAGE,
                "fields": fields,
            });
            if let Some(t) = &token {
                body["nextPageToken"] = json!(t);
            }
            let v = self.send(Request {
                method: "POST",
                url: format!("{}/rest/api/{API}/search/jql", self.cfg.host),
                body: Some(body.to_string().into_bytes()),
                content_type: "application/json",
            })?;
            out.extend(
                v["issues"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|raw| issue(raw, sprint_fields)),
            );
            match v["nextPageToken"].as_str() {
                Some(t) if !v["isLast"].as_bool().unwrap_or(false) => token = Some(t.to_string()),
                _ => break,
            }
        }
        Ok(out)
    }

    /// Every comment on an issue, oldest first; paginated via `startAt` (the comment endpoint
    /// predates the search endpoint's `nextPageToken`).
    pub fn comments(&self, issue_key: &str) -> Result<Vec<Comment>, Error> {
        const PAGE: u32 = 100;
        let mut out = Vec::new();
        let mut start = 0u32;
        loop {
            let v = self.send(Request {
                method: "GET",
                url: format!(
                    "{}/rest/api/{API}/issue/{issue_key}/comment?startAt={start}&maxResults={PAGE}",
                    self.cfg.host
                ),
                body: None,
                content_type: "",
            })?;
            let page = v["comments"].as_array().cloned().unwrap_or_default();
            let got = page.len() as u32;
            out.extend(page.iter().map(|c| {
                Comment {
                    id: c["id"].as_str().unwrap_or_default().into(),
                    author: c["author"]["displayName"]
                        .as_str()
                        .unwrap_or_default()
                        .into(),
                    body: adf::to_html(&c["body"]),
                }
            }));
            start += got;
            if got < PAGE || start >= v["total"].as_u64().unwrap_or(0) as u32 {
                break;
            }
        }
        Ok(out)
    }

    /// Ids of every Jira Software Sprint field (e.g. `customfield_10020`); a migrated site can
    /// have more than one, and the id differs per site.
    pub fn sprint_fields(&self) -> Result<Vec<String>, Error> {
        let v = self.send(Request {
            method: "GET",
            url: format!("{}/rest/api/{API}/field", self.cfg.host),
            body: None,
            content_type: "",
        })?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .filter(|f| f["schema"]["custom"] == "com.pyxis.greenhopper.jira:gh-sprint")
            .filter_map(|f| f["id"].as_str().map(str::to_string))
            .collect())
    }

    /// The token owner's display name — the connection check's proof the token works.
    pub fn myself(&self) -> Result<String, Error> {
        let v = self.send(Request {
            method: "GET",
            url: format!("{}/rest/api/{API}/myself", self.cfg.host),
            body: None,
            content_type: "",
        })?;
        Ok(v["displayName"]
            .as_str()
            .or_else(|| v["emailAddress"].as_str())
            .unwrap_or_default()
            .to_string())
    }

    /// Every issue type name this site has — real options for a Mappings picker (ADR 0027)
    /// instead of free text; site-wide, not scoped to the configured project.
    pub fn issue_types(&self) -> Result<Vec<String>, Error> {
        self.names(&format!("{}/rest/api/{API}/issuetype", self.cfg.host))
    }

    /// Every status name this site has, site-wide (ADR 0027, same scoping note as `issue_types`).
    pub fn statuses(&self) -> Result<Vec<String>, Error> {
        self.names(&format!("{}/rest/api/{API}/status", self.cfg.host))
    }

    /// Every priority name this site has (ADR 0027).
    pub fn priorities(&self) -> Result<Vec<String>, Error> {
        self.names(&format!("{}/rest/api/{API}/priority", self.cfg.host))
    }

    fn names(&self, url: &str) -> Result<Vec<String>, Error> {
        let v = self.send(Request {
            method: "GET",
            url: url.to_string(),
            body: None,
            content_type: "",
        })?;
        Ok(v.as_array()
            .into_iter()
            .flatten()
            .filter_map(|t| t["name"].as_str().map(str::to_string))
            .collect())
    }

    fn send(&self, req: Request) -> Result<Value, Error> {
        if !self.cfg.is_complete() {
            return Err(Error::NotConfigured);
        }
        let start = Instant::now();
        let auth = self.cfg.token.header(&self.cfg.email);
        let mut last = Error::NotConfigured;
        let mut retries = 0;
        let mut final_status = None;
        let mut final_body: Option<Vec<u8>> = None;
        let mut result = Err(last.clone());
        for attempt in 0..ATTEMPTS {
            retries = attempt;
            if attempt > 0 {
                std::thread::sleep(self.retry_delay * (1 << (attempt - 1)));
            }
            match self.http.send(&req, &auth) {
                Ok(r) => {
                    final_status = Some(r.status);
                    final_body = Some(r.body.clone());
                    match status(&r) {
                        None => {
                            result = Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null));
                            break;
                        }
                        Some(e) if !e.transient() => {
                            result = Err(e);
                            break;
                        }
                        Some(e) => last = e,
                    }
                }
                Err(Transport::Timeout) => last = Error::Network("request timed out".into()),
                Err(Transport::Network(e)) => last = Error::Network(e),
            }
            result = Err(last.clone());
        }
        if let Some(sink) = &self.sink {
            sink.push(Call {
                method: req.method.to_string(),
                url: req.url.clone(),
                status: final_status,
                request: req
                    .body
                    .as_ref()
                    .map(|b| String::from_utf8_lossy(b).into_owned()),
                response: final_body.map(|b| String::from_utf8_lossy(&b).into_owned()),
                retries,
                duration_ms: start.elapsed().as_millis() as u64,
                error: result.as_ref().err().map(ToString::to_string),
            });
        }
        result
    }
}

fn status(r: &Response) -> Option<Error> {
    match r.status {
        401 | 403 => Some(Error::Unauthorized),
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

fn issue(raw: &Value, sprint_fields: &[String]) -> Issue {
    let f = &raw["fields"];
    let id = |v: &Value| v.as_str().and_then(|s| s.parse().ok()).unwrap_or(0);
    let secs = |k: &str| f[k].as_u64().filter(|s| *s > 0);
    Issue {
        id: id(&raw["id"]),
        key: raw["key"].as_str().unwrap_or_default().into(),
        summary: f["summary"].as_str().unwrap_or_default().into(),
        description: adf::to_html(&f["description"]),
        priority: f["priority"]["name"].as_str().unwrap_or_default().into(),
        status: f["status"]["name"].as_str().unwrap_or_default().into(),
        issue_type: f["issuetype"]["name"].as_str().unwrap_or_default().into(),
        subtask: f["issuetype"]["subtask"].as_bool().unwrap_or(false),
        parent: f["parent"]["key"]
            .as_str()
            .map(|k| (k.to_string(), id(&f["parent"]["id"]))),
        created: f["created"].as_str().unwrap_or_default().into(),
        due_date: f["duedate"].as_str().map(str::to_string),
        original_estimate_s: secs("timeoriginalestimate"),
        remaining_s: secs("timeestimate"),
        time_spent_s: secs("timespent"),
        in_active_sprint: in_active_sprint(f, sprint_fields),
    }
}

/// Whether any Sprint field holds a sprint Jira has started and not closed.
fn in_active_sprint(f: &Value, sprint_fields: &[String]) -> Option<bool> {
    let present: Vec<&Value> = sprint_fields
        .iter()
        .filter_map(|k| f.as_object()?.get(k))
        .collect();
    if present.is_empty() {
        return None;
    }
    Some(present.iter().any(|v| {
        v.as_array()
            .into_iter()
            .flatten()
            .any(|s| s["state"] == "active")
    }))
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
    fn the_token_never_reaches_a_log() {
        let s = Secret::new("hunter2");
        assert_eq!(format!("{s:?}"), "Secret(***)");
        assert_eq!(s.header("me@x.com"), "Basic bWVAeC5jb206aHVudGVyMg==");
    }

    #[test]
    fn sprint_state_is_unknown_without_the_field_and_active_only_for_a_started_sprint() {
        let fields = vec!["customfield_10020".to_string()];
        assert_eq!(in_active_sprint(&json!({}), &fields), None);
        assert_eq!(
            in_active_sprint(&json!({"customfield_10020": null}), &fields),
            Some(false)
        );
        assert_eq!(
            in_active_sprint(
                &json!({"customfield_10020": [{"state": "closed"}, {"state": "active"}]}),
                &fields
            ),
            Some(true)
        );
        assert_eq!(
            in_active_sprint(
                &json!({"customfield_10020": [{"state": "future"}]}),
                &fields
            ),
            Some(false)
        );
    }
}
