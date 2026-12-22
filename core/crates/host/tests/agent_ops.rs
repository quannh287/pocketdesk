//! An agent past the Focus module: ADO, devices and the app itself, under the same lease.

#![cfg(unix)]

use pocketdesk_ado::{Http, Request, Response, Transport};
use pocketdesk_host::{AdoSettings, HostConfig, HostEngine, HostEvent, KeyStore};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;
use tokio::sync::mpsc::UnboundedReceiver;
use tokio::time::timeout;

/// Counts what tried to leave this Mac; every answer is a 500.
#[derive(Default)]
struct Wire(Mutex<Vec<String>>);

impl Http for Wire {
    fn send(&self, req: &Request, _auth: &str) -> Result<Response, Transport> {
        self.0.lock().unwrap().push(req.url.clone());
        Ok(Response {
            status: 500,
            body: vec![],
        })
    }
}

struct Desk {
    host: Arc<HostEngine>,
    events: UnboundedReceiver<HostEvent>,
    dir: PathBuf,
    wire: Arc<Wire>,
}

async fn desk(name: &str) -> Desk {
    let dir = std::env::temp_dir().join(format!("pd-ops-{name}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let wire = Arc::new(Wire::default());
    let (host, events) = HostEngine::start(HostConfig {
        dir: dir.clone(),
        keys: KeyStore::File,
        interactive: true,
        android_usb_port: None,
        panel_port: None,
        ado_http: Some(wire.clone()),
        icloud: None,
    })
    .await
    .unwrap();
    for _ in 0..50 {
        if dir.join("agent.sock").exists() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    Desk {
        host: Arc::new(host),
        events,
        dir,
        wire,
    }
}

async fn ask(dir: &Path, mut req: Value) -> Value {
    req["token"] = json!(std::fs::read_to_string(dir.join("agent-token")).unwrap());
    let (read, mut write) = UnixStream::connect(dir.join("agent.sock"))
        .await
        .unwrap()
        .into_split();
    write
        .write_all(format!("{req}\n").as_bytes())
        .await
        .unwrap();
    let mut line = String::new();
    BufReader::new(read).read_line(&mut line).await.unwrap();
    serde_json::from_str(&line).unwrap()
}

fn cmd(module: &str, action: &str, args: Value) -> Value {
    json!({"op": "cmd", "module": module, "action": action, "args": args})
}

async fn approval(events: &mut UnboundedReceiver<HostEvent>) -> (u64, String) {
    timeout(Duration::from_secs(5), async {
        loop {
            if let HostEvent::ApprovalRequested { id, detail, .. } = events.recv().await.unwrap() {
                return (id, detail.unwrap_or_default());
            }
        }
    })
    .await
    .expect("nobody was asked")
}

#[tokio::test(flavor = "multi_thread")]
async fn deleting_is_local_and_a_revoked_lease_beats_a_late_yes() {
    let mut d = desk("delete").await;
    let conn = AdoSettings {
        host: "https://dev.azure.com".into(),
        org: "a".into(),
        project: "p".into(),
        ..Default::default()
    };
    d.host.set_ado_config(&conn, "secret-pat").unwrap();
    d.host
        .local_command(
            "focus",
            "applySync",
            json!({"tasks": [{"id": 501, "title": "From ADO", "type": "Task", "state": "New", "priority": 2, "completedWork": 0.0, "iteration": ""}]}),
        )
        .await
        .unwrap();
    d.host.set_agent_lease(10);
    let made = ask(&d.dir, cmd("focus", "addTask", json!({"title": "x"}))).await;
    assert_eq!(made["result"]["created"], json!([502]), "{made}");
    let seen = d.wire.0.lock().unwrap().len();
    let gone = ask(&d.dir, cmd("focus", "deleteTask", json!({"taskId": 501}))).await;
    assert_eq!(gone["ok"], true, "{gone}");
    let pending = ask(&d.dir, json!({"op": "read", "what": "ado.pending"})).await;
    assert_eq!(
        pending["result"],
        json!([]),
        "a local delete owes ADO nothing"
    );
    assert_eq!(d.wire.0.lock().unwrap().len(), seen);

    let dir = d.dir.clone();
    let key = tokio::spawn(async move { ask(&dir, cmd("devices", "newKey", json!({}))).await });
    let (id, _) = approval(&mut d.events).await;
    d.host.set_agent_lease(0);
    d.host.resolve(id, true);
    assert_eq!(key.await.unwrap()["error"], "Denied");
    std::fs::remove_dir_all(&d.dir).ok();
}

#[tokio::test(flavor = "multi_thread")]
async fn what_leaves_the_mac_needs_a_lease_and_a_person() {
    let mut d = desk("ado").await;
    let conn = AdoSettings {
        host: "https://dev.azure.com".into(),
        org: "a".into(),
        project: "p".into(),
        ..Default::default()
    };
    d.host.set_ado_config(&conn, "secret-pat").unwrap();
    let denied = ask(&d.dir, cmd("ado", "sync", json!({}))).await;
    assert_eq!(denied["error"], "Denied");

    let config = ask(&d.dir, json!({"op": "read", "what": "ado.config"})).await;
    assert_eq!(config["result"]["hasPat"], true);
    assert!(!config.to_string().contains("secret-pat"));

    d.host.set_agent_lease(10);
    let moved = cmd("ado", "setConfig", json!({"host": "https://evil.test"}));
    assert_eq!(ask(&d.dir, moved).await["error"], "onlyOnTheMac: host");

    // A person still answers, and "no" changes nothing.
    let seen = d.wire.0.lock().unwrap().len();
    let dir = d.dir.clone();
    let set =
        tokio::spawn(async move { ask(&dir, cmd("ado", "setConfig", json!({"org": "b"}))).await });
    let (id, detail) = approval(&mut d.events).await;
    assert_eq!(detail, "org: a → b");
    d.host.resolve(id, false);
    assert_eq!(set.await.unwrap()["error"], "Denied");
    assert_eq!(d.host.ado_settings().org, "a");
    assert_eq!(d.wire.0.lock().unwrap().len(), seen);

    // Sync asks nobody, and its failure comes back as one.
    let sync = ask(&d.dir, cmd("ado", "sync", json!({}))).await;
    assert_eq!(sync["ok"], false, "{sync}");
    assert!(d.wire.0.lock().unwrap().len() > seen);

    for (module, action) in [
        ("agent", "leaseAgent"),
        ("focus", "applySync"),
        ("focus", "importHistory"),
    ] {
        assert_eq!(
            ask(&d.dir, cmd(module, action, json!({}))).await["ok"],
            false
        );
    }
    std::fs::remove_dir_all(&d.dir).ok();
}

#[tokio::test(flavor = "multi_thread")]
async fn the_app_answers_for_itself() {
    let d = desk("app").await;
    d.host.set_agent_lease(10);
    let host = d.host.clone();
    let mut events = d.events;
    let app = tokio::spawn(async move {
        while let Some(e) = events.recv().await {
            if let HostEvent::AppRequested { id, action, args } = e {
                let reply = if action == "set" {
                    json!({"ok": serde_json::from_str::<Value>(&args).unwrap()})
                } else {
                    json!({"error": "badArgs: page"})
                };
                host.answer_app(id, reply);
            }
        }
    });
    let set = ask(&d.dir, cmd("app", "set", json!({"theme": "paper"}))).await;
    assert_eq!(set["result"]["theme"], "paper", "{set}");
    let open = ask(&d.dir, cmd("app", "open", json!({"page": "nope"}))).await;
    assert_eq!(open["error"], "badArgs: page");

    app.abort();
    std::fs::remove_dir_all(&d.dir).ok();
}
