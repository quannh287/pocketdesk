//! `/rest/api/3/search/jql`, paginated. The send+retry loop mirrors `pocketdesk_ado::Client`'s;
//! ponytail: two call sites, copied rather than pulled into a shared transport crate for one reuse.

use crate::Error;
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

/// One issue, with only the fields ADR 0024 maps onward. Deliberately not `pocketdesk_ado::Item`:
/// Jira and ADO have no shared shape, just a key both sides agree to write.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Issue {
    pub id: u64,
    pub key: String,
    pub summary: String,
    /// Plain text pulled out of the Atlassian Document Format body; formatting is dropped.
    pub description: String,
    pub priority: String,
    pub status: String,
    pub issue_type: String,
    pub parent_key: Option<String>,
}

/// One comment on an issue, plain text (ADF already flattened like `Issue.description`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Comment {
    pub id: String,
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

    /// Every issue matching `jql`, newest paging token followed until Jira reports the last page.
    pub fn search(&self, jql: &str) -> Result<Vec<Issue>, Error> {
        let mut out = Vec::new();
        let mut token: Option<String> = None;
        loop {
            let mut body = json!({
                "jql": jql,
                "maxResults": PAGE,
                "fields": ["summary", "description", "priority", "status", "issuetype", "parent"],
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
            out.extend(v["issues"].as_array().into_iter().flatten().map(issue));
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
            out.extend(page.iter().map(|c| Comment {
                id: c["id"].as_str().unwrap_or_default().into(),
                body: adf_text(&c["body"]),
            }));
            start += got;
            if got < PAGE || start >= v["total"].as_u64().unwrap_or(0) as u32 {
                break;
            }
        }
        Ok(out)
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

fn issue(raw: &Value) -> Issue {
    let f = &raw["fields"];
    Issue {
        id: raw["id"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
        key: raw["key"].as_str().unwrap_or_default().into(),
        summary: f["summary"].as_str().unwrap_or_default().into(),
        description: adf_text(&f["description"]),
        priority: f["priority"]["name"].as_str().unwrap_or_default().into(),
        status: f["status"]["name"].as_str().unwrap_or_default().into(),
        issue_type: f["issuetype"]["name"].as_str().unwrap_or_default().into(),
        parent_key: f["parent"]["key"].as_str().map(str::to_string),
    }
}

/// Concatenates every `text` node in an Atlassian Document Format body, depth-first.
fn adf_text(v: &Value) -> String {
    let mut out = String::new();
    collect_adf_text(v, &mut out);
    out
}

fn collect_adf_text(v: &Value, out: &mut String) {
    if let Some(t) = v["text"].as_str() {
        out.push_str(t);
    }
    if let Some(content) = v["content"].as_array() {
        for c in content {
            collect_adf_text(c, out);
            if !out.is_empty() && !out.ends_with('\n') {
                out.push('\n');
            }
        }
    }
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
    fn adf_text_concatenates_paragraphs_depth_first() {
        let doc = json!({
            "type": "doc",
            "content": [
                {"type": "paragraph", "content": [{"type": "text", "text": "line one"}]},
                {"type": "paragraph", "content": [{"type": "text", "text": "line two"}]},
            ]
        });
        assert_eq!(adf_text(&doc), "line one\nline two\n");
    }
}
