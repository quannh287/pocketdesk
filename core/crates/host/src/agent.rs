//! Local agent surface (ADR 0006): a Unix socket in the host dir, one JSON request per line.
//! The caller proves it is this user by reading the 0600 token file; everything it asks for
//! still meets the same grants, approval dialogs and audit log as `App::dispatch`.

use crate::{agent_ops, ErrorKind, Inner};
use pocketdesk_app::{dispatch_shared, App, Grant, Principal, Tier};
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};
use std::io;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{UnixListener, UnixStream};

pub const SOCK: &str = "agent.sock";
pub const TOKEN: &str = "agent-token";
/// Phone-to-host plumbing: rounds the clock did not measure would falsify the history.
const HOST_ONLY: [&str; 2] = ["importHistory", "markExported"];

pub fn sock_path(dir: &Path) -> PathBuf {
    dir.join(SOCK)
}

/// Creates the token on first run; the file's 0600 mode is what makes holding it mean something,
/// so a file anybody else could read or plant is refused rather than used.
pub fn load_or_create_token(dir: &Path) -> io::Result<String> {
    let path = dir.join(TOKEN);
    if let Some(raw) = crate::store::read_private(&path)? {
        let t = String::from_utf8_lossy(&raw).trim().to_string();
        if !t.is_empty() {
            return Ok(t);
        }
    }
    let token = format!("{:032x}", rand::random::<u128>());
    crate::store::write_private(&path, token.as_bytes())?;
    Ok(token)
}

/// Agent labels come from the caller and end up in the audit log, so keep them short and plain.
fn label(v: Option<&str>) -> String {
    let l: String = v
        .unwrap_or("agent")
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .take(24)
        .collect();
    if l.is_empty() {
        "agent".into()
    } else {
        l
    }
}

pub(crate) async fn serve(inner: Arc<Inner>) {
    let path = sock_path(&inner.dir);
    // A socket left by a crashed run would make `bind` fail; nothing else owns this name.
    let _ = std::fs::remove_file(&path);
    let listener = match UnixListener::bind(&path) {
        Ok(l) => l,
        Err(e) => {
            inner.fail(
                ErrorKind::AgentFailed,
                format!("bind {}: {e}", path.display()),
            );
            return;
        }
    };
    if let Err(e) = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)) {
        inner.fail(ErrorKind::AgentFailed, format!("chmod 600: {e}"));
        return;
    }
    loop {
        match listener.accept().await {
            Ok((stream, _)) => {
                tokio::spawn(session(inner.clone(), stream));
            }
            Err(e) => {
                inner.fail(ErrorKind::AgentFailed, format!("accept: {e}"));
                return;
            }
        }
    }
}

async fn session(inner: Arc<Inner>, stream: UnixStream) {
    let (read, mut write) = stream.into_split();
    let mut lines = BufReader::new(read).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        let reply = match serde_json::from_str::<Value>(&line) {
            Ok(req) => handle(&inner, &req).await,
            Err(e) => json!({"ok": false, "error": format!("badJson: {e}")}),
        };
        let mut out = reply.to_string();
        out.push('\n');
        if write.write_all(out.as_bytes()).await.is_err() {
            return;
        }
    }
}

fn answer(reply: Result<Value, String>) -> Value {
    match reply {
        Ok(v) => json!({"ok": true, "result": v}),
        Err(e) => json!({"ok": false, "error": e}),
    }
}

async fn handle(inner: &Arc<Inner>, req: &Value) -> Value {
    let token = req["token"].as_str().unwrap_or_default();
    if token.is_empty() || token != inner.agent_token {
        return json!({"ok": false, "error": "badToken"});
    }
    let who = Principal::Agent(label(req["agent"].as_str()));
    match req["op"].as_str().unwrap_or_default() {
        "hello" => json!({"ok": true, "result": {
            "host": inner.host_id,
            "leaseUntil": inner.lease_until(),
            "modules": ["focus", "sound", "ado", "jira", "devices", "app"],
        }}),
        "state" => {
            let module = req["module"].as_str().unwrap_or("focus");
            match inner.app.lock().await.snapshot(module) {
                Some((rev, state)) => json!({"ok": true, "result": {"rev": rev, "state": state}}),
                None => json!({"ok": false, "error": "unknownModule"}),
            }
        }
        "audit" => {
            let limit = req["limit"].as_u64().unwrap_or(20).min(200) as usize;
            json!({"ok": true, "result": crate::audit::tail(&inner.dir.join("audit.jsonl"), limit)})
        }
        "cmd" => {
            let module = req["module"].as_str().unwrap_or_default().to_string();
            let action = req["action"].as_str().unwrap_or_default().to_string();
            let args = req["args"].clone();
            let reply = if HOST_ONLY.contains(&action.as_str()) {
                Err(format!("{:?}", AckError::Denied))
            } else if module == "focus" || module == "sound" {
                // Never stored in the grant table: the label is caller-supplied, so the next
                // request could pick a name that is already allowed.
                let grant = |_: &App| inner.agent_grant();
                dispatch_shared(&inner.app, &who, &module, &action, &args, &grant)
                    .await
                    .map(|made| {
                        if made.is_empty() {
                            json!({})
                        } else {
                            json!({"created": made})
                        }
                    })
                    .map_err(|e| format!("{e:?}"))
            } else {
                agent_ops::run(inner, &who, &module, &action, &args).await
            };
            answer(reply)
        }
        "read" => {
            let what = req["what"].as_str().unwrap_or_default();
            answer(agent_ops::read(inner, what, &req["args"]).await)
        }
        other => json!({"ok": false, "error": format!("unknownOp: {other}")}),
    }
}

impl Inner {
    /// Reads always work for the token holder; commands need a lease the person at the Mac grants.
    /// The lease covers High too: deleting a task only drops the local copy, never ADO's. Top asks.
    pub(crate) fn agent_grant(&self) -> Grant {
        if self.lease_until() <= crate::now_ms() {
            return Grant::default();
        }
        agent_ops::with_top(Grant::tiers([Tier::Read, Tier::Low, Tier::High])).unattended()
    }

    pub(crate) fn lease_until(&self) -> i64 {
        *self.lease.lock().unwrap()
    }
}
