//! Two Macs, one folder standing in for iCloud Drive (ADR 0038).

use pocketdesk_host::{
    HostConfig, HostEngine, IcloudConfig, IcloudKeep, IcloudStatus as S, KeyStore,
};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

struct Tmp(PathBuf);

impl Tmp {
    fn new(name: &str) -> Tmp {
        let n = std::process::id();
        let d = std::env::temp_dir().join(format!("pd-ic-{name}-{n}"));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(d.join("drive")).unwrap();
        Tmp(d)
    }

    fn shared(&self) -> PathBuf {
        self.0.join("drive/Pocketdesk/focus.json")
    }

    async fn mac(&self, name: &str) -> HostEngine {
        let cfg = HostConfig {
            dir: self.0.join(name),
            keys: KeyStore::File,
            interactive: false,
            android_usb_port: None,
            panel_port: None,
            ado_http: None,
            icloud: Some(IcloudConfig {
                dir: self.0.join("drive/Pocketdesk"),
                device: name.into(),
            }),
        };
        HostEngine::start(cfg).await.unwrap().0
    }
}

impl Drop for Tmp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

async fn run(m: &HostEngine, action: &str, args: Value) {
    m.local_command("focus", action, args).await.unwrap();
}

async fn add(m: &HostEngine, title: &str) {
    run(m, "addTask", json!({ "title": title })).await;
}

async fn titles(m: &HostEngine) -> Vec<String> {
    let (_, v) = m.snapshot("focus").await.unwrap();
    v["tasks"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["title"].as_str().unwrap().to_string())
        .collect()
}

/// A pass on demand; `ado_pending` runs one before it reads.
async fn pass(m: &HostEngine) -> S {
    m.ado_pending().await;
    m.icloud_status()
}

fn backups(t: &Tmp, mac: &str) -> Vec<Value> {
    std::fs::read_dir(t.0.join(mac).join("backups"))
        .map(|d| d.map(|f| read(&f.unwrap().path())).collect())
        .unwrap_or_default()
}

fn read(p: &Path) -> Value {
    serde_json::from_slice(&std::fs::read(p).unwrap()).unwrap()
}

#[tokio::test(flavor = "multi_thread")]
async fn work_moves_back_and_forth() {
    let t = Tmp::new("handoff");
    let (a, b) = (t.mac("a").await, t.mac("b").await);
    add(&a, "one").await;
    assert_eq!(pass(&a).await, S::Off);
    assert!(!t.shared().exists(), "off means nothing is written");

    a.set_icloud(true).await.unwrap();
    b.set_icloud(true).await.unwrap();
    assert_eq!(
        titles(&b).await,
        ["one"],
        "an empty Mac joins without asking"
    );

    add(&b, "two").await;
    run(&b, "deleteTask", json!({"taskId": 1})).await;
    pass(&b).await;
    assert!(matches!(pass(&a).await, S::Synced { .. }));
    assert_eq!(titles(&a).await, ["two"], "a delete travels too");

    add(&a, "three").await;
    pass(&a).await;
    pass(&b).await;
    assert_eq!(titles(&b).await, ["two", "three"]);
    assert!(backups(&t, "a").is_empty() && backups(&t, "b").is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn both_edited_asks_and_keeps_the_loser() {
    for keep in [IcloudKeep::Mine, IcloudKeep::Theirs] {
        let t = Tmp::new(&format!("conflict-{keep:?}"));
        let (a, b) = (t.mac("a").await, t.mac("b").await);
        add(&a, "from a").await;
        add(&b, "from b").await;
        a.set_icloud(true).await.unwrap();
        b.set_icloud(true).await.unwrap();
        let S::Conflict { mine, theirs } = b.icloud_status() else {
            panic!("{:?}", b.icloud_status());
        };
        assert_eq!((mine.device.as_str(), theirs.device.as_str()), ("b", "a"));
        assert_eq!(
            titles(&b).await,
            ["from b"],
            "nothing moves before the answer"
        );

        b.resolve_icloud(keep).await;
        let (won, lost) = match keep {
            IcloudKeep::Mine => ("from b", "from a"),
            IcloudKeep::Theirs => ("from a", "from b"),
        };
        assert_eq!(titles(&b).await, [won]);
        assert!(matches!(pass(&b).await, S::Synced { .. }));
        assert!(matches!(pass(&a).await, S::Synced { .. }));
        assert_eq!(titles(&a).await, [won]);
        let kept = backups(&t, "b");
        assert_eq!(kept.len(), 1);
        assert_eq!(kept[0]["tasks"][0]["title"], lost);
    }
}

/// iCloud keeps one of two simultaneous uploads and tells nobody.
#[tokio::test(flavor = "multi_thread")]
async fn a_dropped_upload_is_noticed() {
    let t = Tmp::new("dropped");
    let (a, b) = (t.mac("a").await, t.mac("b").await);
    add(&a, "base").await;
    a.set_icloud(true).await.unwrap();
    b.set_icloud(true).await.unwrap();
    let base = std::fs::read(t.shared()).unwrap();

    add(&a, "from a").await;
    pass(&a).await;
    std::fs::write(t.shared(), base).unwrap();
    add(&b, "from b").await;
    pass(&b).await;

    assert!(matches!(pass(&a).await, S::Conflict { .. }));
    assert_eq!(titles(&a).await, ["base", "from a"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn an_answer_about_an_older_copy_asks_again() {
    let t = Tmp::new("moved");
    let (a, b) = (t.mac("a").await, t.mac("b").await);
    add(&a, "one").await;
    add(&b, "mine").await;
    a.set_icloud(true).await.unwrap();
    b.set_icloud(true).await.unwrap();
    add(&a, "two").await;
    pass(&a).await;
    b.resolve_icloud(IcloudKeep::Mine).await;
    assert!(matches!(b.icloud_status(), S::Conflict { theirs, .. } if theirs.tasks == 2));
    b.resolve_icloud(IcloudKeep::Mine).await;
    assert!(matches!(b.icloud_status(), S::Synced { .. }));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_running_session_is_not_interrupted() {
    let t = Tmp::new("busy");
    let (a, b) = (t.mac("a").await, t.mac("b").await);
    add(&a, "one").await;
    run(&a, "toggleSelected", json!({"taskId": 1})).await;
    a.set_icloud(true).await.unwrap();
    b.set_icloud(true).await.unwrap();

    run(&b, "startFocus", json!({})).await;
    pass(&b).await;
    pass(&a).await;
    add(&a, "two").await;
    pass(&a).await;
    let s = pass(&b).await;
    assert!(matches!(s, S::Waiting | S::Conflict { .. }), "{s:?}");
    assert_eq!(titles(&b).await, ["one"]);
    assert!(b.snapshot("focus").await.unwrap().1["isFocusing"] == true);
}

/// The upload went out but the app died before noting it: that is this Mac's own work, not news.
#[tokio::test(flavor = "multi_thread")]
async fn a_crash_after_the_upload_is_not_a_conflict() {
    let t = Tmp::new("crash");
    let a = t.mac("a").await;
    add(&a, "one").await;
    a.set_icloud(true).await.unwrap();
    let note = t.0.join("a/icloud.json");
    let before = std::fs::read(&note).unwrap();
    add(&a, "two").await;
    pass(&a).await;
    drop(a);
    tokio::time::sleep(Duration::from_millis(100)).await;
    std::fs::write(&note, before).unwrap();

    let a = t.mac("a").await;
    add(&a, "three").await;
    assert!(matches!(pass(&a).await, S::Synced { .. }));
    assert_eq!(
        read(&t.shared())["focus"]["tasks"]
            .as_array()
            .unwrap()
            .len(),
        3
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn unreadable_or_newer_copies_are_left_alone() {
    let t = Tmp::new("bad");
    let a = t.mac("a").await;
    add(&a, "one").await;
    std::fs::create_dir_all(t.shared().parent().unwrap()).unwrap();
    std::fs::write(t.shared(), "{").unwrap();
    a.set_icloud(true).await.unwrap();
    assert!(matches!(a.icloud_status(), S::Failed(_)));
    assert_eq!(std::fs::read(t.shared()).unwrap(), b"{");

    std::fs::write(t.shared(), r#"{"format":99}"#).unwrap();
    assert_eq!(pass(&a).await, S::NeedsUpdate);

    std::fs::rename(t.0.join("drive"), t.0.join("gone")).unwrap();
    assert_eq!(pass(&a).await, S::Unavailable);
    assert!(
        !t.0.join("drive").exists(),
        "never invents an iCloud folder"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_quiet_mac_does_not_rewrite_the_file() {
    let t = Tmp::new("quiet");
    let a = t.mac("a").await;
    add(&a, "one").await;
    a.set_icloud(true).await.unwrap();
    let at = |p: &Path| -> SystemTime { std::fs::metadata(p).unwrap().modified().unwrap() };
    let before = at(&t.shared());
    // An ADO pull is not an edit: every Mac does its own.
    run(&a, "applySync", json!({"tasks": []})).await;
    pass(&a).await;
    assert_eq!(at(&t.shared()), before);
}
