//! Real host engine + real client engine over TCP loopback and TLS (mDNS is not needed:
//! the host is handed the phone's address directly).

use pocketdesk_client::{
    ClientConfig, ClientEngine, ConnState, ErrorKind as ClientErrorKind, Event, PairedHost,
};
use pocketdesk_host::{Device, ErrorKind, HostConfig, HostEngine, HostEvent};
use pocketdesk_protocol::{AckError, Panel};
use pocketdesk_session::tls::Identity;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::time::Duration;
use tokio::sync::mpsc::UnboundedReceiver;
use tokio::time::timeout;

fn temp_dir() -> PathBuf {
    // Tests share a process and macOS clocks tick in microseconds, so the counter keeps parallel dirs apart.
    static N: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let n = N.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let d = std::env::temp_dir().join(format!("pocketdesk-test-{:016x}-{n}", rand_u64()));
    std::fs::create_dir_all(&d).unwrap();
    d
}

fn rand_u64() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos() as u64
        ^ (std::process::id() as u64) << 32
}

async fn host(dir: &std::path::Path) -> (HostEngine, UnboundedReceiver<HostEvent>) {
    HostEngine::start(HostConfig {
        dir: dir.to_path_buf(),
        keys: pocketdesk_host::KeyStore::File,
        interactive: false,
        android_usb_port: None,
        panel_port: None,
        ado_http: None,
        icloud: None,
    })
    .await
    .unwrap()
}

async fn interactive_host(dir: &std::path::Path) -> (HostEngine, UnboundedReceiver<HostEvent>) {
    HostEngine::start(HostConfig {
        dir: dir.to_path_buf(),
        keys: pocketdesk_host::KeyStore::File,
        interactive: true,
        android_usb_port: None,
        panel_port: None,
        ado_http: None,
        icloud: None,
    })
    .await
    .unwrap()
}

async fn phone(
    identity: Identity,
    host: Option<PairedHost>,
    invite: Option<pocketdesk_session::pair::Invite>,
) -> (ClientEngine, UnboundedReceiver<Event>) {
    ClientEngine::start(ClientConfig {
        id: "pixel".into(),
        name: "Pixel".into(),
        panel: Panel {
            w: 1,
            h: 1,
            scale: 1.0,
        },
        features: vec!["focus".into()],
        identity,
        port: 0,
        host,
        invite,
    })
    .await
    .unwrap()
}

async fn until<T>(rx: &mut UnboundedReceiver<T>, mut pick: impl FnMut(&T) -> bool) -> T {
    timeout(Duration::from_secs(15), async {
        loop {
            let e = rx.recv().await.expect("channel closed");
            if pick(&e) {
                return e;
            }
        }
    })
    .await
    .expect("expected event did not arrive")
}

fn addr(port: u16) -> std::net::SocketAddr {
    ([127, 0, 0, 1], port).into()
}

#[tokio::test]
async fn pair_then_command_deny_persist_reconnect_and_revoke() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    let identity = Identity::generate().unwrap();
    let invite = h.create_invite();
    let (p, mut pev) = phone(identity, None, Some(invite)).await;
    h.add_candidate(addr(p.port()), true);

    // Pairing, then a normal session.
    let HostEvent::Paired(device) = until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await
    else {
        unreachable!()
    };
    until(&mut pev, |e| matches!(e, Event::Paired(_))).await;
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;
    until(&mut pev, |e| matches!(e, Event::Snapshot { .. })).await;
    assert_eq!(p.snapshot("focus").unwrap().state["tasks"], json!([]));

    // A low-tier command from the phone goes through; the High one is refused (DenyAll approver).
    let add = p.send("focus", "addTask", json!({"title": "write plan"}));
    let Event::Ack { cmd_id, ok, .. } = until(&mut pev, |e| matches!(e, Event::Ack { .. })).await
    else {
        unreachable!()
    };
    assert_eq!((cmd_id, ok), (add, true));
    until(&mut pev, |e| matches!(e, Event::Snapshot { .. })).await;
    assert_eq!(
        p.snapshot("focus").unwrap().state["tasks"][0]["title"],
        "write plan"
    );

    p.send("focus", "deleteTask", json!({"taskId": 1}));
    let Event::Ack { ok, error, .. } = until(&mut pev, |e| matches!(e, Event::Ack { .. })).await
    else {
        unreachable!()
    };
    assert_eq!((ok, error), (false, Some(AckError::Denied)));
    assert_eq!(
        h.snapshot("focus").await.unwrap().1["tasks"]
            .as_array()
            .unwrap()
            .len(),
        1,
        "a denied command changes nothing"
    );

    // The audit log saw both attempts and no arguments.
    let audit = std::fs::read_to_string(dir.join("audit.jsonl")).unwrap();
    assert!(
        audit.contains("\"outcome\":\"Ok\"") && audit.contains("\"outcome\":\"Rejected\""),
        "{audit}"
    );
    assert!(!audit.contains("write plan"));

    // State is saved to disk (the saver runs every couple of seconds).
    timeout(Duration::from_secs(8), async {
        while !dir.join("focus.json").exists() {
            tokio::time::sleep(Duration::from_millis(200)).await;
        }
    })
    .await
    .expect("focus.json was not written");

    // Restart the host: devices and tasks survive and the phone is dialed again without re-pairing.
    drop(h);
    until(&mut pev, |e| *e == Event::Connection(ConnState::Waiting)).await;
    let (h2, mut hev2) = host(&dir).await;
    // The phone's `hello` name replaced the pairing id, and it survived the restart.
    assert_eq!(
        h2.devices(),
        vec![Device {
            name: "Pixel".into(),
            ..device.clone()
        }]
    );
    assert_eq!(
        h2.snapshot("focus").await.unwrap().1["tasks"][0]["title"],
        "write plan"
    );
    h2.add_candidate(addr(p.port()), false);
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;

    // Revoking the device ends its live session.
    h2.forget_device(&device.fp).await;
    until(&mut pev, |e| *e == Event::Connection(ConnState::Waiting)).await;
    until(&mut hev2, |e| matches!(e, HostEvent::Disconnected(_))).await;
    assert!(h2.devices().is_empty());
    std::fs::remove_dir_all(dir).ok();
}

#[tokio::test]
async fn an_unpaired_phone_is_never_served() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    let (p, mut pev) = phone(
        Identity::generate().unwrap(),
        Some(PairedHost {
            host_id: "x".into(),
            fp: [9; 32],
        }),
        None,
    )
    .await;
    h.add_candidate(addr(p.port()), false);
    tokio::time::sleep(Duration::from_secs(3)).await;
    assert!(h.devices().is_empty());
    while let Ok(e) = pev.try_recv() {
        assert_ne!(e, Event::Connection(ConnState::Connected));
    }
    while let Ok(e) = hev.try_recv() {
        assert!(!matches!(e, HostEvent::Connected(_)));
    }
    std::fs::remove_dir_all(dir).ok();
}

#[tokio::test]
async fn invite_survives_an_endpoint_that_is_not_ready() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    let invite = h.create_invite();

    // Like a USB forward that is up before the phone has the invite: accepts, then hangs up.
    let dead = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let dead_port = dead.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((s, _)) = dead.accept().await {
            drop(s);
        }
    });
    h.add_candidate(addr(dead_port), true);
    tokio::time::sleep(Duration::from_secs(2)).await;

    let (p, _pev) = phone(Identity::generate().unwrap(), None, Some(invite)).await;
    h.add_candidate(addr(p.port()), true);
    until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await;
}

#[tokio::test]
async fn pairing_and_high_tier_commands_wait_for_the_person_at_the_mac() {
    let dir = temp_dir();
    let (h, mut hev) = interactive_host(&dir).await;
    let (p, mut pev) = phone(Identity::generate().unwrap(), None, Some(h.create_invite())).await;
    h.add_candidate(addr(p.port()), true);

    // Declining the pairing request pairs nothing and ends the invite.
    let HostEvent::PairRequested { id, .. } =
        until(&mut hev, |e| matches!(e, HostEvent::PairRequested { .. })).await
    else {
        unreachable!()
    };
    h.resolve(id, false);
    until(&mut hev, |e| {
        matches!(
            e,
            HostEvent::Error {
                kind: ErrorKind::PairRejected,
                ..
            }
        )
    })
    .await;
    assert!(h.devices().is_empty());

    // A fresh invite, accepted this time.
    p.begin_pairing(h.create_invite());
    let HostEvent::PairRequested { id, .. } =
        until(&mut hev, |e| matches!(e, HostEvent::PairRequested { .. })).await
    else {
        unreachable!()
    };
    h.resolve(id, true);
    until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await;
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;

    let send_delete = |p: &ClientEngine| {
        p.send("focus", "addTask", json!({"title": "temp"}));
        p.send("focus", "deleteTask", json!({"taskId": 1}))
    };

    // Approved: the task is deleted.
    let del = send_delete(&p);
    let HostEvent::ApprovalRequested {
        id, action, detail, ..
    } = until(&mut hev, |e| {
        matches!(e, HostEvent::ApprovalRequested { .. })
    })
    .await
    else {
        unreachable!()
    };
    assert_eq!(action, "deleteTask");
    assert_eq!(detail.as_deref(), Some("temp"));
    h.resolve(id, true);
    let Event::Ack { ok, .. } = until(
        &mut pev,
        |e| matches!(e, Event::Ack { cmd_id, .. } if *cmd_id == del),
    )
    .await
    else {
        unreachable!()
    };
    assert!(ok);
    assert_eq!(
        h.snapshot("focus").await.unwrap().1["tasks"]
            .as_array()
            .unwrap()
            .len(),
        0
    );

    // Refused: the task stays and the phone is told "denied".
    let del = send_delete(&p);
    let HostEvent::ApprovalRequested { id, .. } = until(&mut hev, |e| {
        matches!(e, HostEvent::ApprovalRequested { .. })
    })
    .await
    else {
        unreachable!()
    };
    h.resolve(id, false);
    let Event::Ack { ok, error, .. } = until(
        &mut pev,
        |e| matches!(e, Event::Ack { cmd_id, .. } if *cmd_id == del),
    )
    .await
    else {
        unreachable!()
    };
    assert_eq!((ok, error), (false, Some(AckError::Denied)));
    assert_eq!(
        h.snapshot("focus").await.unwrap().1["tasks"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    std::fs::remove_dir_all(dir).ok();
}

#[tokio::test]
async fn local_commands_announce_state_and_reach_the_audit_tail() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    h.local_command("focus", "addTask", json!({"title": "write plan"}))
        .await
        .unwrap();
    until(
        &mut hev,
        |e| matches!(e, HostEvent::StateChanged(m) if m == "focus"),
    )
    .await;
    let tail = h.audit(10);
    assert_eq!(tail[0]["action"], "addTask");
    assert_eq!(tail[0]["principal"], "local");
    std::fs::remove_dir_all(dir).ok();
}

#[tokio::test]
async fn new_key_unpairs_every_phone_and_a_new_qr_pairs_again() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    let (p, mut pev) = phone(Identity::generate().unwrap(), None, Some(h.create_invite())).await;
    h.add_candidate(addr(p.port()), true);
    until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await;
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;

    h.new_key().await.unwrap();
    assert!(h.devices().is_empty(), "new key forgets every device");
    until(&mut hev, |e| *e == HostEvent::NewKey).await;
    // The live session ends, and the phone's pinned host fingerprint no longer matches.
    until(&mut pev, |e| *e == Event::Connection(ConnState::Waiting)).await;
    assert!(
        h.audit(10).iter().any(|e| e["action"] == "newKey"),
        "the rotation is in the audit log"
    );

    // Scanning the new QR pairs the same phone again, now on the new key.
    p.begin_pairing(h.create_invite());
    until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await;
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;
    assert_eq!(h.devices().len(), 1);

    // Pairing the same phone again replaces its row instead of listing it twice.
    p.begin_pairing(h.create_invite());
    until(&mut hev, |e| matches!(e, HostEvent::Paired(_))).await;
    assert_eq!(h.devices().len(), 1, "one row per fingerprint");
}

#[tokio::test]
async fn a_phone_drops_an_invite_that_has_already_expired() {
    let mut stale = pocketdesk_session::pair::Invite::new("h1", [3; 32]);
    stale.expires_at = pocketdesk_session::now_ms() - 1;
    let (p, mut pev) = phone(Identity::generate().unwrap(), None, Some(stale)).await;
    let Event::Error { kind, .. } = until(&mut pev, |e| matches!(e, Event::Error { .. })).await
    else {
        unreachable!()
    };
    assert_eq!(kind, ClientErrorKind::InviteExpired);
    assert!(
        p.paired_host().is_none(),
        "an expired window never pairs anything"
    );
}

/// uniffi calls sync methods straight from the caller's thread, with no tokio runtime,
/// so `begin_pairing` must not spawn. It did once, and only the phone showed it.
#[tokio::test]
async fn begin_pairing_works_off_the_runtime() {
    let (p, _pev) = phone(Identity::generate().unwrap(), None, None).await;
    let invite = pocketdesk_session::pair::Invite::new("h1", [4; 32]);
    std::thread::spawn(move || p.begin_pairing(invite))
        .join()
        .expect("begin_pairing must not panic without a runtime");
}

/// The real macOS Keychain, so it is opt-in: CI runs Linux, and a keychain prompt would
/// hang the run. `cargo test -p pocketdesk-host -- --ignored keychain` on a Mac.
/// Its own account name, so it never touches the identity the installed app uses.
#[cfg(target_os = "macos")]
#[tokio::test]
#[ignore = "touches the login keychain"]
async fn keychain_holds_the_identity_and_the_file_keeps_only_the_host_id() {
    use pocketdesk_host::store::{load_or_create_identity, KeyStore};

    let kc = KeyStore::Keychain("test-host-identity");
    let dir = temp_dir();
    let read = || std::fs::read_to_string(dir.join("identity.json")).unwrap();

    // An install from an older build: the whole identity sits in identity.json.
    let (id, identity) = load_or_create_identity(&dir, KeyStore::File).unwrap();
    assert!(read().contains("\"key\""), "the file build writes the key");

    // Opening it with the Keychain store moves the identity out of the file.
    let (id2, identity2) = load_or_create_identity(&dir, kc).unwrap();
    assert_eq!((id2, identity2.fp()), (id, identity.fp()), "same identity");
    let migrated = read();
    assert!(!migrated.contains("\"key\""), "key no longer in the file");
    assert!(!migrated.contains("\"cert\""), "cert travels with the key");
    assert!(migrated.contains("\"hostId\""));

    // And it loads again from the Keychain alone.
    let (_, again) = load_or_create_identity(&dir, kc).unwrap();
    assert_eq!(again.fp(), identity.fp());

    std::process::Command::new("security")
        .args([
            "delete-generic-password",
            "-s",
            "dev.pocketdesk.mac",
            "-a",
            "test-host-identity",
        ])
        .output()
        .ok();
}

#[tokio::test]
async fn a_phone_drives_the_sound_player_but_cannot_report_for_it() {
    let dir = temp_dir();
    let (h, mut hev) = host(&dir).await;
    let (p, mut pev) = phone(Identity::generate().unwrap(), None, Some(h.create_invite())).await;
    h.add_candidate(addr(p.port()), true);
    until(&mut pev, |e| *e == Event::Connection(ConnState::Connected)).await;

    let play = p.send("sound", "play", json!({"preset": "Power Nap"}));
    let HostEvent::SoundCommand { action, args } =
        until(&mut hev, |e| matches!(e, HostEvent::SoundCommand { .. })).await
    else {
        unreachable!()
    };
    assert_eq!(action, "play");
    assert_eq!(
        serde_json::from_str::<Value>(&args).unwrap()["preset"],
        "Power Nap"
    );
    until(
        &mut pev,
        |e| matches!(e, Event::Ack { cmd_id, ok: true, .. } if *cmd_id == play),
    )
    .await;

    // `report` is Top: from a phone it needs the person at the Mac, and this host refuses.
    let fake = p.send("sound", "report", json!({"playing": true}));
    until(
        &mut pev,
        |e| matches!(e, Event::Ack { cmd_id, ok: false, .. } if *cmd_id == fake),
    )
    .await;
    assert_eq!(h.snapshot("sound").await.unwrap().1["available"], false);

    h.local_command(
        "sound",
        "report",
        json!({"playing": true, "preset": "Power Nap"}),
    )
    .await
    .unwrap();
    let (rev, state) = h.snapshot("sound").await.unwrap();
    assert_eq!((rev, &state["preset"]), (1, &json!("Power Nap")));
    std::fs::remove_dir_all(dir).ok();
}
