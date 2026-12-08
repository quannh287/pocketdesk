use pocketdesk_protocol::*;
use pocketdesk_session::*;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{duplex, AsyncWriteExt};
use tokio::sync::mpsc::{unbounded_channel as chan, UnboundedReceiver, UnboundedSender};
use tokio::task::JoinHandle;
use tokio::time::sleep;

struct Counter {
    rev: u64,
    applied: u32,
    /// Stands in for the app lock the Mac's own UI holds while it notifies.
    busy: Arc<AtomicBool>,
}

impl HostApp for Counter {
    fn snapshot(&self, m: &str) -> Option<(u64, Value)> {
        if self.busy.swap(false, Ordering::SeqCst) {
            return None;
        }
        (m == "focus").then(|| (self.rev, json!({ "n": self.applied })))
    }
    async fn command(&mut self, _: &str, m: &str, a: &str, _: &Value) -> Result<(), AckError> {
        match (m, a) {
            ("focus", "inc") => {
                self.rev += 1;
                self.applied += 1;
                Ok(())
            }
            ("focus", _) => Err(AckError::Unknown),
            _ => Err(AckError::Denied),
        }
    }
}

type HostRun = (Result<(), Error>, Host<Counter>, UnboundedReceiver<String>);

fn info() -> ClientInfo {
    ClientInfo {
        id: "p1".into(),
        name: "Pixel".into(),
        panel: Panel {
            w: 1,
            h: 1,
            scale: 1.0,
        },
        features: vec!["focus".into()],
    }
}

fn host() -> Host<Counter> {
    host_busy(Arc::new(AtomicBool::new(false)))
}

fn host_busy(busy: Arc<AtomicBool>) -> Host<Counter> {
    Host::new(
        Counter {
            rev: 1,
            applied: 0,
            busy,
        },
        "h1",
        "Mac",
    )
}

struct Pair {
    host: JoinHandle<HostRun>,
    client: JoinHandle<Result<(), Error>>,
    out: UnboundedSender<Message>,
    ev: UnboundedReceiver<Message>,
    updates: UnboundedSender<String>,
}

fn connect(
    mut h: Host<Counter>,
    mut updates_rx: UnboundedReceiver<String>,
    updates_tx: UnboundedSender<String>,
) -> Pair {
    let (a, b) = duplex(8192);
    let host = tokio::spawn(async move {
        let r = h.serve(a, "peer", &mut updates_rx).await;
        (r, h, updates_rx)
    });
    let (out, mut out_rx) = chan();
    let (ev_tx, ev) = chan();
    let client = tokio::spawn(async move { run_client(b, &info(), &mut out_rx, &ev_tx).await });
    Pair {
        host,
        client,
        out,
        ev,
        updates: updates_tx,
    }
}

fn pair() -> Pair {
    let (tx, rx) = chan();
    connect(host(), rx, tx)
}

fn cmd(id: &str, action: &str) -> Message {
    Message::Cmd {
        id: id.into(),
        module: "focus".into(),
        action: action.into(),
        args: Value::Null,
    }
}

#[tokio::test(start_paused = true)]
async fn handshake_then_full_snapshot() {
    let mut p = pair();
    assert!(matches!(
        p.ev.recv().await,
        Some(Message::Welcome { min: 1, .. })
    ));
    assert!(matches!(
        p.ev.recv().await,
        Some(Message::Snapshot { rev: 1, .. })
    ));
}

#[tokio::test(start_paused = true)]
async fn command_acks_then_new_snapshot() {
    let mut p = pair();
    p.ev.recv().await;
    p.ev.recv().await;
    p.out.send(cmd("c1", "inc")).unwrap();
    assert!(matches!(
        p.ev.recv().await,
        Some(Message::Ack { ok: true, .. })
    ));
    assert!(matches!(
        p.ev.recv().await,
        Some(Message::Snapshot { rev: 2, .. })
    ));
    p.out.send(cmd("c2", "nope")).unwrap();
    assert!(matches!(
        p.ev.recv().await,
        Some(Message::Ack {
            ok: false,
            error: Some(AckError::Unknown),
            ..
        })
    ));
}

#[tokio::test(start_paused = true)]
async fn resent_command_after_reconnect_applies_once() {
    let mut p = pair();
    p.ev.recv().await;
    p.ev.recv().await;
    p.out.send(cmd("c1", "inc")).unwrap();
    p.ev.recv().await; // ack
    drop(p.out); // client closes
    p.client.await.unwrap().unwrap();
    let (res, h, rx) = p.host.await.unwrap();
    assert!(res.is_ok());

    let (tx, _) = chan();
    let mut p2 = connect(h, rx, tx);
    p2.ev.recv().await;
    p2.ev.recv().await;
    p2.out.send(cmd("c1", "inc")).unwrap();
    assert!(matches!(
        p2.ev.recv().await,
        Some(Message::Ack { ok: true, .. })
    ));
    drop(p2.out);
    p2.client.await.unwrap().unwrap();
    let (_, h, _) = p2.host.await.unwrap();
    assert_eq!(h.app.applied, 1);
}

struct Shared(std::sync::Arc<std::sync::atomic::AtomicU64>);

impl HostApp for Shared {
    fn snapshot(&self, _: &str) -> Option<(u64, Value)> {
        Some((self.0.load(std::sync::atomic::Ordering::SeqCst), json!({})))
    }
    async fn command(&mut self, _: &str, _: &str, _: &str, _: &Value) -> Result<(), AckError> {
        Err(AckError::Unknown)
    }
}

#[tokio::test(start_paused = true)]
async fn host_updates_push_snapshots_only_when_rev_changed() {
    let rev = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(1));
    let (a, b) = duplex(8192);
    let (tx, mut rx) = chan();
    let mut h = Host::new(Shared(rev.clone()), "h", "n");
    tokio::spawn(async move { h.serve(a, "peer", &mut rx).await });
    let (_out, mut out_rx) = chan();
    let (ev_tx, mut ev) = chan();
    tokio::spawn(async move { run_client(b, &info(), &mut out_rx, &ev_tx).await });
    ev.recv().await; // welcome
    ev.recv().await; // snapshot rev 1
    tx.send("focus".into()).unwrap(); // unchanged rev: skipped
    rev.store(2, std::sync::atomic::Ordering::SeqCst);
    tx.send("focus".into()).unwrap();
    assert!(matches!(
        ev.recv().await,
        Some(Message::Snapshot { rev: 2, .. })
    ));
}

#[tokio::test(start_paused = true)]
async fn keepalive_holds_connection_open() {
    let p = pair();
    sleep(Duration::from_secs(60)).await;
    assert!(!p.host.is_finished() && !p.client.is_finished());
}

#[tokio::test(start_paused = true)]
async fn silent_client_is_dropped_after_5s() {
    let (a, b) = duplex(1024);
    let (_tx, mut rx) = chan();
    let mut h = host();
    let t = tokio::spawn(async move { h.serve(a, "peer", &mut rx).await });
    let _keep = b;
    assert!(matches!(t.await.unwrap(), Err(Error::Timeout)));
}

#[tokio::test(start_paused = true)]
async fn silent_host_is_dropped_after_5s() {
    let (a, mut b) = duplex(1024);
    let (_out, mut out_rx) = chan();
    let (ev_tx, _ev) = chan();
    let t = tokio::spawn(async move { run_client(a, &info(), &mut out_rx, &ev_tx).await });
    let w = encode_frame(&encode_message(&Message::Welcome {
        pv: 1,
        min: 1,
        host_id: "h".into(),
        name: "n".into(),
    }))
    .unwrap();
    b.write_all(&w).await.unwrap();
    assert!(matches!(t.await.unwrap(), Err(Error::Timeout)));
}

#[tokio::test(start_paused = true)]
async fn old_client_gets_update_required() {
    let (a, mut b) = duplex(1024);
    let (_tx, mut rx) = chan();
    let mut h = Host::new(
        Counter {
            rev: 1,
            applied: 0,
            busy: Arc::new(AtomicBool::new(false)),
        },
        "h",
        "n",
    );
    h.set_min(2);
    let t = tokio::spawn(async move { h.serve(a, "peer", &mut rx).await });
    let hello = br#"{"type":"hello","pv":1,"id":"a","name":"n","panel":{"w":1,"h":1,"scale":1.0},"features":[]}"#;
    b.write_all(&encode_frame(hello).unwrap()).await.unwrap();
    assert!(matches!(t.await.unwrap(), Err(Error::UpdateRequired)));
}

#[tokio::test(start_paused = true)]
async fn unknown_message_types_are_ignored() {
    let (a, mut b) = duplex(4096);
    let (_tx, mut rx) = chan();
    let mut h = host();
    let t = tokio::spawn(async move { h.serve(a, "peer", &mut rx).await });
    let hello =
        br#"{"type":"hello","id":"a","name":"n","panel":{"w":1,"h":1,"scale":1.0},"features":[]}"#;
    for payload in [
        &hello[..],
        br#"{"type":"future"}"#,
        b"garbage",
        br#"{"type":"closing"}"#,
    ] {
        b.write_all(&encode_frame(payload).unwrap()).await.unwrap();
    }
    assert!(t.await.unwrap().is_ok());
}

struct Slow;

impl HostApp for Slow {
    fn snapshot(&self, _: &str) -> Option<(u64, Value)> {
        None
    }
    async fn command(&mut self, _: &str, _: &str, _: &str, _: &Value) -> Result<(), AckError> {
        sleep(Duration::from_secs(20)).await; // e.g. waiting for a human to approve
        Ok(())
    }
}

#[tokio::test(start_paused = true)]
async fn slow_command_does_not_starve_keepalive() {
    let (a, b) = duplex(8192);
    let (_tx, mut rx) = chan();
    let mut h = Host::new(Slow, "h", "n");
    let host = tokio::spawn(async move { h.serve(a, "peer", &mut rx).await });
    let (out, mut out_rx) = chan();
    let (ev_tx, mut ev) = chan();
    let client = tokio::spawn(async move { run_client(b, &info(), &mut out_rx, &ev_tx).await });
    ev.recv().await; // welcome
    out.send(cmd("c1", "inc")).unwrap();
    assert!(matches!(
        ev.recv().await,
        Some(Message::Ack { ok: true, .. })
    ));
    assert!(!host.is_finished() && !client.is_finished());
}

/// A change made on the Mac notifies while its own UI still holds the app lock, so the first read
/// comes back empty; without a retry the phone never hears that focus started.
#[tokio::test(start_paused = true)]
async fn a_snapshot_the_app_was_busy_for_is_retried() {
    let busy = Arc::new(AtomicBool::new(false));
    let (tx, rx) = chan();
    let mut p = connect(host_busy(busy.clone()), rx, tx);
    p.ev.recv().await; // welcome
    p.ev.recv().await; // first snapshot
    busy.store(true, Ordering::SeqCst);
    p.updates.send("focus".into()).unwrap();
    assert!(matches!(p.ev.recv().await, Some(Message::Snapshot { .. })));
}
