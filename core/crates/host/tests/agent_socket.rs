//! The local agent socket: reads are free to the token holder, commands need a lease.

#![cfg(unix)]

use pocketdesk_host::{HostConfig, HostEngine};
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::UnixStream;

async fn ask(sock: &std::path::Path, token: &str, mut req: Value) -> Value {
    req["token"] = json!(token);
    let stream = UnixStream::connect(sock).await.unwrap();
    let (read, mut write) = stream.into_split();
    write
        .write_all(format!("{req}\n").as_bytes())
        .await
        .unwrap();
    let mut line = String::new();
    BufReader::new(read).read_line(&mut line).await.unwrap();
    serde_json::from_str(&line).unwrap()
}

#[tokio::test(flavor = "multi_thread")]
async fn agent_reads_always_commands_only_under_a_lease() {
    let dir = std::env::temp_dir().join(format!("pocketdesk-agent-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let (host, _events) = HostEngine::start(HostConfig {
        dir: dir.clone(),
        keys: pocketdesk_host::KeyStore::File,
        interactive: false,
        android_usb_port: None,
        panel_port: None,
        ado_http: None,
    })
    .await
    .unwrap();
    let sock = dir.join("agent.sock");
    let token = host.agent_token().to_string();
    for _ in 0..50 {
        if sock.exists() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }

    let bad = ask(&sock, "wrong", json!({"op": "hello"})).await;
    assert_eq!(bad["error"], "badToken");

    let hello = ask(&sock, &token, json!({"op": "hello"})).await;
    assert_eq!(hello["ok"], true);

    let state = ask(&sock, &token, json!({"op": "state", "module": "focus"})).await;
    assert_eq!(state["ok"], true);

    let add = json!({"op": "cmd", "module": "focus", "action": "addTask", "args": {"title": "x"}});
    let denied = ask(&sock, &token, add.clone()).await;
    assert_eq!(denied["ok"], false, "no lease, so no commands");

    host.set_agent_lease(10);
    let allowed = ask(&sock, &token, add).await;
    assert_eq!(allowed["ok"], true, "{allowed}");

    // deleteTask is High: the lease is not consent, a person at the Mac is, and this host has no UI.
    let id = ask(&sock, &token, json!({"op": "state", "module": "focus"})).await["result"]["state"]
        ["tasks"][0]["id"]
        .clone();
    let del =
        json!({"op": "cmd", "module": "focus", "action": "deleteTask", "args": {"taskId": id}});
    assert_eq!(ask(&sock, &token, del.clone()).await["ok"], false);

    // The switch in Settings drops the dialog, so the same delete goes through.
    host.set_agent_delete(true);
    assert_eq!(ask(&sock, &token, del).await["ok"], true);

    host.set_agent_lease(0);
    let after =
        json!({"op": "cmd", "module": "focus", "action": "addTask", "args": {"title": "y"}});
    assert_eq!(ask(&sock, &token, after).await["ok"], false);
    std::fs::remove_dir_all(&dir).ok();
}
