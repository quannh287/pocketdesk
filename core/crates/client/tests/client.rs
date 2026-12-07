use pocketdesk_client::*;
use pocketdesk_protocol::{AckError, Panel};
use pocketdesk_session::pair::{host_pair, Invite, PendingInvite};
use pocketdesk_session::tls::{self, Identity, Trust};
use pocketdesk_session::{Host, HostApp};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::mpsc::{unbounded_channel, UnboundedReceiver};
use tokio::time::timeout;

/// Counts applied commands; `hang` makes `inc` wait forever so a test can cut the link mid-command.
struct Counter {
    applied: Arc<AtomicU32>,
    hang: bool,
}

impl HostApp for Counter {
    fn snapshot(&self, m: &str) -> Option<(u64, Value)> {
        (m == "focus").then(|| {
            (
                1 + self.applied.load(Ordering::SeqCst) as u64,
                json!({"n": self.applied.load(Ordering::SeqCst)}),
            )
        })
    }
    async fn command(&mut self, _: &str, _: &str, _: &str, _: &Value) -> Result<(), AckError> {
        if self.hang {
            std::future::pending::<()>().await;
        }
        self.applied.fetch_add(1, Ordering::SeqCst);
        Ok(())
    }
}

struct Rig {
    host: Identity,
    phone: Identity,
    engine: ClientEngine,
    events: UnboundedReceiver<Event>,
    port: u16,
}

fn config(phone: &Identity, host: Option<PairedHost>, invite: Option<Invite>) -> ClientConfig {
    ClientConfig {
        id: "phone-1".into(),
        name: "Pixel".into(),
        panel: Panel {
            w: 1,
            h: 1,
            scale: 1.0,
        },
        features: vec!["focus".into()],
        identity: phone.clone(),
        port: 0,
        host,
        invite,
    }
}

/// A phone already paired with `host`.
async fn paired_rig() -> Rig {
    let (host, phone) = (Identity::generate().unwrap(), Identity::generate().unwrap());
    let paired = PairedHost {
        host_id: "h1".into(),
        fp: host.fp(),
    };
    let (engine, events) = ClientEngine::start(config(&phone, Some(paired), None))
        .await
        .unwrap();
    let port = engine.port();
    Rig {
        host,
        phone,
        engine,
        events,
        port,
    }
}

async fn dial_tls(
    r: &Rig,
    me: &Identity,
) -> Result<tokio_rustls::TlsStream<tokio::net::TcpStream>, pocketdesk_session::Error> {
    let tcp = tokio::net::TcpStream::connect(("127.0.0.1", r.port))
        .await
        .unwrap();
    tls::connect(tcp, me, Trust::Only(vec![r.phone.fp()]))
        .await
        .map(|(s, _)| s)
}

async fn next(r: &mut Rig, want: impl Fn(&Event) -> bool) -> Event {
    timeout(Duration::from_secs(10), async {
        loop {
            let e = r.events.recv().await.expect("engine stopped");
            if want(&e) {
                return e;
            }
        }
    })
    .await
    .expect("expected event did not arrive")
}

fn host_app(applied: &Arc<AtomicU32>, hang: bool) -> Host<Counter> {
    Host::new(
        Counter {
            applied: applied.clone(),
            hang,
        },
        "h1",
        "Mac",
    )
}

#[tokio::test]
async fn pairing_then_a_normal_session_with_commands_and_mirror() {
    let (host, phone) = (Identity::generate().unwrap(), Identity::generate().unwrap());
    let invite = Invite::new("h1", host.fp());
    let (engine, events) = ClientEngine::start(config(&phone, None, Some(invite.clone())))
        .await
        .unwrap();
    let mut r = Rig {
        host: host.clone(),
        phone: phone.clone(),
        port: engine.port(),
        engine,
        events,
    };

    // Host dials in pairing mode: it does not know the phone yet.
    let tcp = tokio::net::TcpStream::connect(("127.0.0.1", r.port))
        .await
        .unwrap();
    let (tls_stream, phone_fp) = tls::connect(tcp, &host, Trust::Any).await.unwrap();
    assert_eq!(phone_fp, phone.fp());
    host_pair(
        tls_stream,
        &mut PendingInvite::new(invite),
        &phone_fp,
        async { true },
    )
    .await
    .unwrap();
    let Event::Paired(p) = next(&mut r, |e| matches!(e, Event::Paired(_))).await else {
        unreachable!()
    };
    assert_eq!(p.fp, host.fp());

    // Normal session now: pinned both ways.
    let applied = Arc::new(AtomicU32::new(0));
    let mut h = host_app(&applied, false);
    let (_tx, mut updates) = unbounded_channel();
    let io = dial_tls(&r, &host).await.unwrap();
    tokio::spawn(async move { h.serve(io, "phone", &mut updates).await });

    next(&mut r, |e| *e == Event::Connection(ConnState::Connected)).await;
    next(&mut r, |e| matches!(e, Event::Snapshot { .. })).await;
    assert_eq!(r.engine.snapshot("focus").unwrap().rev, 1);

    let id = r.engine.send("focus", "inc", Value::Null);
    let Event::Ack { cmd_id, ok, .. } = next(&mut r, |e| matches!(e, Event::Ack { .. })).await
    else {
        unreachable!()
    };
    assert_eq!((cmd_id, ok), (id, true));
    next(&mut r, |e| matches!(e, Event::Snapshot { .. })).await;
    assert_eq!(r.engine.snapshot("focus").unwrap().rev, 2);
    assert_eq!(applied.load(Ordering::SeqCst), 1);
}

#[tokio::test]
async fn an_unacked_command_is_replayed_with_the_same_id_after_a_cut() {
    let mut r = paired_rig().await;
    let applied = Arc::new(AtomicU32::new(0));
    let (_tx, mut updates) = unbounded_channel();

    // First session: the command arrives but never completes; the link is then cut.
    let mut stuck = host_app(&applied, true);
    let io = dial_tls(&r, &r.host.clone()).await.unwrap();
    let first = tokio::spawn(async move { stuck.serve(io, "phone", &mut updates).await });
    next(&mut r, |e| *e == Event::Connection(ConnState::Connected)).await;
    let id = r.engine.send("focus", "inc", Value::Null);
    tokio::time::sleep(Duration::from_millis(200)).await;
    first.abort();
    next(&mut r, |e| *e == Event::Connection(ConnState::Waiting)).await;
    assert_eq!(applied.load(Ordering::SeqCst), 0);

    // Second session: the same id is replayed and applied once.
    let mut h = host_app(&applied, false);
    let (_tx2, mut updates2) = unbounded_channel();
    let io = dial_tls(&r, &r.host.clone()).await.unwrap();
    tokio::spawn(async move { h.serve(io, "phone", &mut updates2).await });
    let Event::Ack { cmd_id, ok, .. } = next(&mut r, |e| matches!(e, Event::Ack { .. })).await
    else {
        unreachable!()
    };
    assert_eq!((cmd_id, ok), (id, true));
    assert_eq!(applied.load(Ordering::SeqCst), 1);
}

#[tokio::test]
async fn a_stranger_is_turned_away_and_a_live_session_survives() {
    let mut r = paired_rig().await;
    let applied = Arc::new(AtomicU32::new(0));
    let (_tx, mut updates) = unbounded_channel();
    let mut h = host_app(&applied, false);
    let io = dial_tls(&r, &r.host.clone()).await.unwrap();
    let session = tokio::spawn(async move { h.serve(io, "phone", &mut updates).await });
    next(&mut r, |e| *e == Event::Connection(ConnState::Connected)).await;

    let stranger = Identity::generate().unwrap();
    if let Ok(mut s) = dial_tls(&r, &stranger).await {
        // TLS 1.3 may let the dialer finish first; the phone must still refuse and close.
        let _ = tokio::io::AsyncReadExt::read(&mut s, &mut [0u8; 1]).await;
    }
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(
        !session.is_finished(),
        "a failed handshake must not kick the live session"
    );
    let id = r.engine.send("focus", "inc", Value::Null);
    let Event::Ack { cmd_id, .. } = next(&mut r, |e| matches!(e, Event::Ack { .. })).await else {
        unreachable!()
    };
    assert_eq!(cmd_id, id);
}

#[tokio::test]
async fn a_new_connection_from_the_host_replaces_the_old_one() {
    let mut r = paired_rig().await;
    let applied = Arc::new(AtomicU32::new(0));
    let (_t1, mut u1) = unbounded_channel();
    let mut h1 = host_app(&applied, false);
    let io = dial_tls(&r, &r.host.clone()).await.unwrap();
    let first = tokio::spawn(async move { h1.serve(io, "phone", &mut u1).await });
    next(&mut r, |e| *e == Event::Connection(ConnState::Connected)).await;

    let (_t2, mut u2) = unbounded_channel();
    let mut h2 = host_app(&applied, false);
    let io = dial_tls(&r, &r.host.clone()).await.unwrap();
    tokio::spawn(async move { h2.serve(io, "phone", &mut u2).await });
    next(&mut r, |e| *e == Event::Connection(ConnState::Connected)).await;
    assert!(
        timeout(Duration::from_secs(5), first).await.is_ok(),
        "the old session must end"
    );
}

#[tokio::test]
async fn forgetting_the_host_stops_new_sessions() {
    let mut r = paired_rig().await;
    r.engine.forget_host();
    assert!(r.engine.paired_host().is_none());
    let (_t, mut u) = unbounded_channel();
    let mut h = host_app(&Arc::new(AtomicU32::new(0)), false);
    if let Ok(io) = dial_tls(&r, &r.host.clone()).await {
        tokio::spawn(async move { h.serve(io, "phone", &mut u).await });
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(r
        .events
        .try_recv()
        .is_ok_and(|e| e == Event::Connection(ConnState::Waiting)));
    while let Ok(e) = r.events.try_recv() {
        assert_ne!(e, Event::Connection(ConnState::Connected));
    }
}
