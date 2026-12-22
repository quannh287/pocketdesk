//! An agent's round trip: MCP JSON-RPC in, host agent socket out, real Focus state back.

#![cfg(unix)]

use pocketdesk_host::{HostConfig, HostEngine};
use pocketdesk_mcp::{serve, Agent};
use serde_json::Value;

#[tokio::test(flavor = "multi_thread")]
async fn tools_list_and_call_reach_the_host() {
    let dir = std::env::temp_dir().join(format!("pocketdesk-mcp-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let (host, _events) = HostEngine::start(HostConfig {
        dir: dir.clone(),
        keys: pocketdesk_host::KeyStore::File,
        interactive: false,
        android_usb_port: None,
        panel_port: None,
        ado_http: None,
        icloud: None,
    })
    .await
    .unwrap();
    for _ in 0..50 {
        if dir.join("agent.sock").exists() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    host.set_agent_lease(10);

    let script = concat!(
        r#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#,
        "\n",
        r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        "\n",
        r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        "\n",
        r#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"focus_command","arguments":{"action":"addTask","args":{"title":"from the agent"}}}}"#,
        "\n",
        r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"focus_command","arguments":{"action":"batch","args":{"ops":[{"action":"addTask","args":{"title":"planned Monday","priority":1}},{"action":"addTask","args":{"title":"planned Thursday","priority":4}}]}}}}"#,
        "\n",
        r#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"focus_state","arguments":{}}}"#,
        "\n",
    );
    let agent = Agent::open(&dir, "test").unwrap();
    let mut out = Vec::new();
    tokio::task::block_in_place(|| serve(&agent, script.as_bytes(), &mut out)).unwrap();

    let replies: Vec<Value> = String::from_utf8(out)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    // The notification gets no reply, so five requests leave five lines.
    assert_eq!(replies.len(), 5, "{replies:?}");
    assert_eq!(replies[0]["result"]["serverInfo"]["name"], "pocketdesk");
    assert_eq!(replies[1]["result"]["tools"][0]["name"], "focus_state");
    assert_ne!(replies[2]["result"]["isError"], true);
    assert_ne!(replies[3]["result"]["isError"], true, "{:?}", replies[3]);
    let text = replies[4]["result"]["content"][0]["text"].as_str().unwrap();
    assert!(text.contains("from the agent"), "{text}");
    assert!(
        text.contains("planned Monday") && text.contains("planned Thursday"),
        "{text}"
    );
    std::fs::remove_dir_all(&dir).ok();
}
