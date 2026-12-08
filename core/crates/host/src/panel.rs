//! Kindle panel surface (ADR 0016): HTTPS on the LAN with the host's pinned certificate and a
//! bearer token per panel. Two routes, both through `App`, so grants and the audit log apply.

use crate::{now_ms, store, HostEvent, Inner};
use pocketdesk_app::{AuditEntry, Grant, Outcome, Principal, Tier};
use pocketdesk_session::tls;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::io;
use std::net::{SocketAddr, UdpSocket};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::Semaphore;
use tokio::time::{sleep, timeout, Instant};

pub const DEFAULT_PORT: u16 = 47731;
const FILE: &str = "panels.json";
/// Below the 60 s idle cutoff of most home routers' NAT/conntrack, above the e-ink refresh beat.
const LONG_POLL: Duration = Duration::from_secs(50);
/// Header + body of the largest request we accept; a command is a few hundred bytes.
const MAX_REQUEST: usize = 64 * 1024;
const READ_TIMEOUT: Duration = Duration::from_secs(10);
/// A Kindle holds one long-poll and sends the odd command; anything past this is not a panel.
const MAX_CONNS: usize = 8;
/// Retries after a dropped reply reuse the command id; remembering a few is enough.
const SEEN_CMDS: usize = 32;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Panel {
    pub id: String,
    pub name: String,
    pub token: String,
    pub created_at: i64,
    /// The device's USB serial; re-pairing the same Kindle replaces its panel instead of adding one.
    #[serde(default)]
    pub serial: Option<String>,
}

impl Panel {
    pub fn principal(&self) -> Principal {
        principal(&self.id)
    }
}

fn principal(id: &str) -> Principal {
    Principal::Device(format!("panel:{id}"))
}

/// Read and Low only: a panel has no way to show a confirmation, so nothing above Low reaches it.
pub fn grant() -> Grant {
    Grant::tiers([Tier::Read, Tier::Low])
}

pub fn load(dir: &std::path::Path) -> Vec<Panel> {
    store::read_json(&dir.join(FILE))
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default()
}

/// The file holds live tokens, so it is created owner-only (like `agent-token`) before any byte lands.
pub fn save(dir: &std::path::Path, list: &[Panel]) -> io::Result<()> {
    use std::io::Write;
    let path = dir.join(FILE);
    let tmp = path.with_extension("tmp");
    let _ = std::fs::remove_file(&tmp);
    let mut o = std::fs::OpenOptions::new();
    o.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut o, 0o600);
    o.open(&tmp)?
        .write_all(serde_json::to_string(list)?.as_bytes())?;
    std::fs::rename(tmp, path)
}

pub fn new_panel(name: &str, serial: Option<String>) -> Panel {
    let name: String = name.trim().chars().take(40).collect();
    Panel {
        id: format!("{:08x}", rand::random::<u32>()),
        name: if name.is_empty() {
            "Kindle".into()
        } else {
            name
        },
        token: format!(
            "{:032x}{:032x}",
            rand::random::<u128>(),
            rand::random::<u128>()
        ),
        created_at: now_ms(),
        serial,
    }
}

/// The file the person copies to the Kindle: where to call, which certificate to pin, the token.
pub fn setup_json(panel: &Panel, addr: SocketAddr, cert_der: &[u8]) -> String {
    json!({
        "name": panel.name,
        "url": format!("https://{addr}"),
        "cert": pem(cert_der),
        "token": panel.token,
        "tzMs": local_offset_ms(),
    })
    .to_string()
}

/// The Kindle has no timezone of its own, so it draws "today" in the Mac's.
// ponytail: fixed at creation time; a DST change or travel means making the setup file again.
#[cfg(unix)]
#[allow(clippy::useless_conversion)] // tm_gmtoff is i32 on 32-bit Android
fn local_offset_ms() -> i64 {
    // SAFETY: localtime_r only writes into the zeroed `tm` we hand it.
    unsafe {
        let t = libc::time(std::ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        if libc::localtime_r(&t, &mut tm).is_null() {
            return 0;
        }
        i64::from(tm.tm_gmtoff) * 1000
    }
}

#[cfg(not(unix))]
fn local_offset_ms() -> i64 {
    0
}

/// The address other machines on the LAN reach this Mac at. Connecting a UDP socket only picks a
/// route; nothing is sent (192.0.2.1 is a documentation address).
// ponytail: one address at creation time; a DHCP change means making the setup file again.
pub fn lan_ip() -> io::Result<std::net::IpAddr> {
    let s = UdpSocket::bind("0.0.0.0:0")?;
    s.connect("192.0.2.1:9")?;
    Ok(s.local_addr()?.ip())
}

pub fn pem(der: &[u8]) -> String {
    let b64 = base64(der);
    let mut out = String::from("-----BEGIN CERTIFICATE-----\n");
    for line in b64.as_bytes().chunks(64) {
        out.push_str(std::str::from_utf8(line).expect("base64 is ascii"));
        out.push('\n');
    }
    out.push_str("-----END CERTIFICATE-----\n");
    out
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

/// Equal-time compare so a LAN peer cannot learn the token byte by byte from response timing.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len()
        && a.bytes()
            .zip(b.bytes())
            .fold(0, |acc, (x, y)| acc | (x ^ y))
            == 0
}

impl Inner {
    fn panel_by_token(&self, token: &str) -> Option<Panel> {
        self.panels
            .lock()
            .unwrap()
            .iter()
            .find(|p| same(&p.token, token))
            .cloned()
    }

    pub(crate) fn audit_local(&self, action: &str) {
        self.audit.record(AuditEntry {
            ts: now_ms(),
            principal: Principal::LocalUser,
            module: "panel".into(),
            action: action.into(),
            outcome: Outcome::Ok,
            detail: None,
        });
    }
}

/// Binds only once a panel exists, so a Mac without a Kindle opens no port.
pub(crate) async fn serve(inner: Arc<Inner>, port: u16) {
    while inner.panels.lock().unwrap().is_empty() {
        inner.panel_added.notified().await;
    }
    let listener = match TcpListener::bind(("0.0.0.0", port)).await {
        Ok(l) => l,
        Err(e) => {
            inner.emit(HostEvent::Error(format!(
                "Không mở được cổng {port} cho Kindle: {e}"
            )));
            return;
        }
    };
    *inner.panel_addr.lock().unwrap() = listener.local_addr().ok();
    let slots = Arc::new(Semaphore::new(MAX_CONNS));
    loop {
        let Ok((tcp, _)) = listener.accept().await else {
            continue;
        };
        let Ok(permit) = slots.clone().try_acquire_owned() else {
            continue;
        };
        let inner = inner.clone();
        tokio::spawn(async move {
            let _permit = permit;
            let _ = tcp.set_nodelay(true);
            let me = inner.identity.lock().unwrap().clone();
            let Ok(Ok(mut stream)) =
                timeout(pocketdesk_session::HANDSHAKE, tls::accept_open(tcp, &me)).await
            else {
                return;
            };
            let resp = match timeout(READ_TIMEOUT, read_request(&mut stream)).await {
                Ok(Ok(req)) => route(&inner, req).await,
                Ok(Err(status)) => reply(status, json!({"error": "badRequest"})),
                Err(_) => return,
            };
            let _ = stream.write_all(&resp).await;
            let _ = stream.shutdown().await;
        });
    }
}

#[derive(Debug)]
struct Request {
    method: String,
    path: String,
    query: String,
    token: String,
    body: Vec<u8>,
}

async fn read_request<S: AsyncRead + Unpin>(s: &mut S) -> Result<Request, u16> {
    let mut buf = Vec::with_capacity(2048);
    let mut chunk = [0u8; 4096];
    loop {
        let n = s.read(&mut chunk).await.map_err(|_| 400u16)?;
        if n == 0 {
            return Err(400);
        }
        buf.extend_from_slice(&chunk[..n]);
        if buf.len() > MAX_REQUEST {
            return Err(413);
        }
        if let Some(req) = parse(&buf)? {
            return Ok(req);
        }
    }
}

/// `Ok(None)` = need more bytes.
fn parse(buf: &[u8]) -> Result<Option<Request>, u16> {
    let mut headers = [httparse::EMPTY_HEADER; 32];
    let mut req = httparse::Request::new(&mut headers);
    let head = match req.parse(buf).map_err(|_| 400u16)? {
        httparse::Status::Partial => return Ok(None),
        httparse::Status::Complete(n) => n,
    };
    let header = |name: &str| {
        req.headers
            .iter()
            .find(|h| h.name.eq_ignore_ascii_case(name))
            .and_then(|h| std::str::from_utf8(h.value).ok())
            .unwrap_or_default()
    };
    let len: usize = match header("content-length") {
        "" => 0,
        v => v.trim().parse().map_err(|_| 400u16)?,
    };
    if head + len > MAX_REQUEST {
        return Err(413);
    }
    if buf.len() < head + len {
        return Ok(None);
    }
    let target = req.path.unwrap_or("/");
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    Ok(Some(Request {
        method: req.method.unwrap_or("").to_string(),
        path: path.to_string(),
        query: query.to_string(),
        token: header("authorization")
            .strip_prefix("Bearer ")
            .unwrap_or_default()
            .trim()
            .to_string(),
        body: buf[head..head + len].to_vec(),
    }))
}

fn param(query: &str, key: &str) -> Option<i64> {
    query
        .split('&')
        .filter_map(|kv| kv.split_once('='))
        .find(|(k, _)| *k == key)
        .and_then(|(_, v)| v.parse().ok())
}

fn reply(status: u16, body: Value) -> Vec<u8> {
    let reason = match status {
        200 => "OK",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        413 => "Payload Too Large",
        _ => "Error",
    };
    let body = body.to_string();
    format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{body}",
        body.len()
    )
    .into_bytes()
}

async fn route(inner: &Arc<Inner>, req: Request) -> Vec<u8> {
    let Some(panel) = inner.panel_by_token(&req.token) else {
        return reply(401, json!({"error": "badToken"}));
    };
    inner
        .panel_seen
        .lock()
        .unwrap()
        .insert(panel.id.clone(), now_ms());
    match (req.method.as_str(), req.path.as_str()) {
        ("GET", "/v1/focus") => {
            let after = param(&req.query, "after").map(|r| r as u64);
            let tz = param(&req.query, "tzMs").unwrap_or(0);
            reply(200, focus(inner, after, tz).await)
        }
        ("POST", "/v1/cmd") => match serde_json::from_slice::<Value>(&req.body) {
            Ok(cmd) => {
                let mut ack = command(inner, &panel, &cmd).await;
                // Piggy-backing the snapshot saves the client a second TLS handshake.
                if let Some(tz) = param(&req.query, "tzMs") {
                    if let (Some(a), Some(snap)) = (ack.as_object_mut(), snapshot(inner, tz).await)
                    {
                        a.extend(snap.as_object().cloned().unwrap_or_default());
                    }
                }
                reply(200, ack)
            }
            Err(_) => reply(400, json!({"error": "badJson"})),
        },
        _ => reply(404, json!({"error": "notFound"})),
    }
}

/// Answers at once when the client's `rev` is stale, otherwise when focus changes or `LONG_POLL` ends.
async fn focus(inner: &Arc<Inner>, after: Option<u64>, tz: i64) -> Value {
    let mut changed = inner.state_rev.subscribe();
    let deadline = Instant::now() + LONG_POLL;
    loop {
        let Some(snap) = snapshot(inner, tz).await else {
            return json!({"error": "unknownModule"});
        };
        if after != snap["rev"].as_u64() || Instant::now() >= deadline {
            return snap;
        }
        tokio::select! {
            r = changed.changed() => if r.is_err() { return json!({"error": "closed"}) },
            _ = sleep(deadline.saturating_duration_since(Instant::now())) => {}
        }
    }
}

async fn snapshot(inner: &Arc<Inner>, tz: i64) -> Option<Value> {
    let app = inner.app.lock().await;
    let (rev, state) = app.snapshot("focus")?;
    let today = app.query("focus", "today", &json!({"tzMs": tz}));
    Some(json!({"rev": rev, "hostNow": now_ms(), "state": state, "today": today}))
}

async fn command(inner: &Arc<Inner>, panel: &Panel, cmd: &Value) -> Value {
    let id = cmd["id"].as_str().unwrap_or_default().to_string();
    let key = format!("{}:{id}", panel.id);
    if !id.is_empty() {
        if let Some((_, ack)) = inner
            .panel_cmds
            .lock()
            .unwrap()
            .iter()
            .find(|(k, _)| *k == key)
        {
            return ack.clone();
        }
    }
    let module = cmd["module"].as_str().unwrap_or("focus");
    let action = cmd["action"].as_str().unwrap_or_default();
    let mut res = Ok(());
    // `pre` lets one request carry the setup step (e.g. selectMode) before the action.
    for step in cmd["pre"].as_array().into_iter().flatten() {
        let a = step["action"].as_str().unwrap_or_default();
        res = inner
            .app
            .lock()
            .await
            .dispatch(&panel.principal(), module, a, &step["args"])
            .await;
        if res.is_err() {
            break;
        }
    }
    if res.is_ok() {
        res = inner
            .app
            .lock()
            .await
            .dispatch(&panel.principal(), module, action, &cmd["args"])
            .await;
    }
    let ack = match res {
        Ok(()) => json!({"cmdId": id, "ok": true}),
        Err(e) => json!({"cmdId": id, "ok": false, "error": e}),
    };
    if !id.is_empty() {
        let mut seen = inner.panel_cmds.lock().unwrap();
        seen.push_back((key, ack.clone()));
        while seen.len() > SEEN_CMDS {
            seen.pop_front();
        }
    }
    ack
}

pub(crate) type SeenCmds = VecDeque<(String, Value)>;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_rfc4648_vectors() {
        for (i, o) in [
            ("", ""),
            ("f", "Zg=="),
            ("fo", "Zm8="),
            ("foo", "Zm9v"),
            ("foobar", "Zm9vYmFy"),
        ] {
            assert_eq!(base64(i.as_bytes()), o);
        }
    }

    #[test]
    fn pem_wraps_at_64_columns() {
        let p = pem(&[0u8; 100]);
        let lines: Vec<_> = p.lines().collect();
        assert_eq!(lines[0], "-----BEGIN CERTIFICATE-----");
        assert_eq!(lines[1].len(), 64);
        assert_eq!(*lines.last().unwrap(), "-----END CERTIFICATE-----");
    }

    #[test]
    fn parse_waits_for_the_whole_body_and_reads_the_token() {
        let full = b"POST /v1/cmd?x=1 HTTP/1.1\r\nAuthorization: Bearer abc\r\nContent-Length: 2\r\n\r\n{}";
        assert!(parse(&full[..full.len() - 1]).unwrap().is_none());
        let r = parse(full).unwrap().unwrap();
        assert_eq!(
            (r.method.as_str(), r.path.as_str(), r.query.as_str()),
            ("POST", "/v1/cmd", "x=1")
        );
        assert_eq!(r.token, "abc");
        assert_eq!(r.body, b"{}");
    }

    #[test]
    fn oversized_body_is_refused_before_it_is_read() {
        let req = format!("POST / HTTP/1.1\r\nContent-Length: {}\r\n\r\n", MAX_REQUEST);
        assert_eq!(parse(req.as_bytes()).unwrap_err(), 413);
    }

    #[test]
    fn query_params_parse_as_numbers() {
        assert_eq!(param("after=12&tzMs=-25200000", "tzMs"), Some(-25_200_000));
        assert_eq!(param("after=x", "after"), None);
    }

    #[test]
    fn token_compare_needs_equal_length_and_bytes() {
        assert!(same("abcd", "abcd"));
        assert!(!same("abcd", "abce"));
        assert!(!same("abc", "abcd"));
    }
}
