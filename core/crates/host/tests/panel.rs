//! Kindle panel surface over real TLS on loopback: token check, long-poll wake-up, command
//! dedup, tier ceiling and revocation.

use pocketdesk_host::{HostConfig, HostEngine};
use pocketdesk_session::tls::{self, Identity, Trust};
use serde_json::{json, Value};
use std::net::SocketAddr;
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

async fn engine() -> HostEngine {
    let dir = std::env::temp_dir().join(format!("pocketdesk-panel-{:032x}", rand_id()));
    HostEngine::start(HostConfig {
        dir,
        keys: pocketdesk_host::KeyStore::File,
        interactive: false,
        android_usb_port: None,
        panel_port: Some(0),
        ado_http: None,
        icloud: None,
    })
    .await
    .unwrap()
    .0
}

fn rand_id() -> u128 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos()
        ^ (std::process::id() as u128) << 64
}

async fn addr(host: &HostEngine) -> SocketAddr {
    let t = Instant::now();
    loop {
        if let Some(a) = host.panel_addr() {
            return SocketAddr::from(([127, 0, 0, 1], a.port()));
        }
        assert!(t.elapsed() < Duration::from_secs(5), "panel never bound");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// One request per connection, like the Kindle client. Returns (status, json body).
async fn call(
    at: SocketAddr,
    method: &str,
    path: &str,
    token: &str,
    body: Option<Value>,
) -> (u16, Value) {
    let tcp = TcpStream::connect(at).await.unwrap();
    let me = Identity::generate().unwrap();
    let (mut s, _) = tls::connect(tcp, &me, Trust::Any).await.unwrap();
    let body = body.map(|b| b.to_string()).unwrap_or_default();
    let req = format!(
        "{method} {path} HTTP/1.1\r\nHost: k\r\nAuthorization: Bearer {token}\r\nContent-Length: {}\r\n\r\n{body}",
        body.len()
    );
    s.write_all(req.as_bytes()).await.unwrap();
    let mut out = Vec::new();
    let _ = s.read_to_end(&mut out).await;
    let text = String::from_utf8(out).unwrap();
    let (head, body) = text.split_once("\r\n\r\n").unwrap();
    let status = head[9..12].parse().unwrap();
    (status, serde_json::from_str(body).unwrap())
}

#[tokio::test(flavor = "multi_thread")]
async fn panel_reads_long_polls_and_runs_low_commands_only() {
    let host = engine().await;
    let setup: Value =
        serde_json::from_str(&host.add_panel("Kindle bàn", None).await.unwrap()).unwrap();
    let token = setup["token"].as_str().unwrap().to_string();
    assert!(setup["tzMs"].is_i64());
    assert!(setup["cert"]
        .as_str()
        .unwrap()
        .starts_with("-----BEGIN CERTIFICATE-----"));
    let at = addr(&host).await;

    let (status, _) = call(at, "GET", "/v1/focus", "wrong", None).await;
    assert_eq!(status, 401);

    let (status, first) = call(at, "GET", "/v1/focus", &token, None).await;
    assert_eq!(status, 200);
    let rev = first["rev"].as_u64().unwrap();
    assert!(first["today"]["focusMs"].is_number());

    // A poll at the current rev parks until something changes, then answers with the new state.
    let poll = tokio::spawn({
        let token = token.clone();
        async move {
            call(
                at,
                "GET",
                &format!("/v1/focus?after={rev}&tzMs=0"),
                &token,
                None,
            )
            .await
        }
    });
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!poll.is_finished(), "poll answered without a change");
    host.local_command("focus", "addTask", json!({"title": "từ Mac"}))
        .await
        .unwrap();
    let (_, woke) = tokio::time::timeout(Duration::from_secs(5), poll)
        .await
        .unwrap()
        .unwrap();
    assert!(woke["rev"].as_u64().unwrap() > rev);

    let add =
        json!({"id": "c1", "module": "focus", "action": "addTask", "args": {"title": "từ Kindle"}});
    let (_, ack) = call(at, "POST", "/v1/cmd", &token, Some(add.clone())).await;
    assert_eq!(ack["ok"], json!(true));
    let (_, again) = call(at, "POST", "/v1/cmd", &token, Some(add)).await;
    assert_eq!(again, ack);
    let tasks = host.snapshot("focus").await.unwrap().1["tasks"]
        .as_array()
        .unwrap()
        .len();
    assert_eq!(tasks, 2, "a retried command id ran twice");

    let two = json!({"id": "c3", "module": "focus", "action": "addTask", "args": {"title": "x"},
        "pre": [{"action": "selectMode", "args": {"mode": "timer"}}]});
    let (_, ack) = call(at, "POST", "/v1/cmd?tzMs=0", &token, Some(two)).await;
    assert_eq!(ack["ok"], json!(true));
    assert_eq!(
        ack["state"]["mode"],
        json!("timer"),
        "pre step or snapshot missing"
    );
    assert!(ack["hostNow"].is_number() && ack["today"].is_object());

    let del = json!({"id": "c2", "module": "focus", "action": "deleteTask", "args": {"taskId": 1}});
    let (_, ack) = call(at, "POST", "/v1/cmd", &token, Some(del)).await;
    assert_eq!(ack["error"], json!("denied"));

    let id = host.panels()[0].0.clone();
    host.forget_panel(&id).await.unwrap();
    let (status, _) = call(at, "GET", "/v1/focus", &token, None).await;
    assert_eq!(status, 401);
}

#[tokio::test(flavor = "multi_thread")]
async fn re_pairing_the_same_serial_replaces_its_panel() {
    let host = engine().await;
    let first: Value =
        serde_json::from_str(&host.add_panel("Kindle", Some("G090".into())).await.unwrap())
            .unwrap();
    host.add_panel("Kindle", Some("G090".into())).await.unwrap();
    host.add_panel("Kindle", Some("G091".into())).await.unwrap();
    assert_eq!(host.panels().len(), 2);
    let a = addr(&host).await;
    let (status, _) = call(
        a,
        "GET",
        "/v1/focus",
        first["token"].as_str().unwrap(),
        None,
    )
    .await;
    assert_eq!(status, 401);
}
