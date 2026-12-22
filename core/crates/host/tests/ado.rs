//! The sync orchestrator, with no socket anywhere: a scripted transport stands in for ADO.

use pocketdesk_ado::{Http, Request, Response, Transport};
use pocketdesk_host::{AdoSettings, HostConfig, HostEngine, KeyStore, PushRow};
use serde_json::{json, Value};
use std::sync::{mpsc, Arc, Mutex};
use std::time::Duration;

/// Answers by URL substring, one scripted reply per call to that route. `block` parks the next
/// request until the test lets it go, which is how the lock test catches a call in flight.
#[derive(Default)]
struct Fake {
    routes: Mutex<Vec<Route>>,
    seen: Mutex<Vec<Request>>,
    block: Mutex<Option<mpsc::Receiver<()>>>,
    entered: Mutex<Option<mpsc::Sender<()>>>,
}

struct Route {
    needle: String,
    replies: Vec<(u16, String)>,
    calls: usize,
}

impl Fake {
    fn route(self, needle: &str, replies: &[(u16, &str)]) -> Self {
        self.routes.lock().unwrap().push(Route {
            needle: needle.into(),
            replies: replies.iter().map(|(s, b)| (*s, b.to_string())).collect(),
            calls: 0,
        });
        self
    }

    fn arc(self) -> Arc<Fake> {
        Arc::new(self)
    }

    fn urls(&self) -> Vec<String> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .map(|r| r.url.clone())
            .collect()
    }

    fn patches(&self) -> Vec<(String, Value)> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.method == "PATCH")
            .map(|r| {
                (
                    r.url.clone(),
                    serde_json::from_slice(r.body.as_deref().unwrap_or(b"null")).unwrap(),
                )
            })
            .collect()
    }
}

impl Http for Fake {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        assert!(auth.starts_with("Basic "), "the PAT travels as Basic auth");
        if let Some(tx) = self.entered.lock().unwrap().take() {
            let _ = tx.send(());
        }
        if let Some(rx) = self.block.lock().unwrap().take() {
            let _ = rx.recv();
        }
        self.seen.lock().unwrap().push(req.clone());
        let mut routes = self.routes.lock().unwrap();
        let r = routes
            .iter_mut()
            .find(|r| req.url.contains(r.needle.as_str()))
            .unwrap_or_else(|| panic!("no route for {} {}", req.method, req.url));
        let (status, body) = r.replies[r.calls.min(r.replies.len() - 1)].clone();
        r.calls += 1;
        Ok(Response {
            status,
            body: body.into_bytes(),
        })
    }
}

fn wiql(ids: &[u64]) -> String {
    let rows: Vec<Value> = ids.iter().map(|i| json!({"id": i})).collect();
    json!({ "workItems": rows }).to_string()
}

/// `rev` is ADO's own revision counter; `test /rev` on a push is rejected whole if it moved.
fn items(rows: &[(u64, &str, f64, u64)]) -> String {
    let v: Vec<Value> = rows
        .iter()
        .map(|(id, state, work, rev)| {
            json!({"id": id, "rev": rev, "fields": {
                "System.Title": format!("t{id}"),
                "System.WorkItemType": "Task",
                "System.State": state,
                "System.IterationPath": "KAI\\Sprint 90",
                "Microsoft.VSTS.Common.Priority": 2,
                "Microsoft.VSTS.Scheduling.CompletedWork": work,
            }})
        })
        .collect();
    json!({ "value": v }).to_string()
}

/// Like `items`, but each row may name a parent: what the tree in the sync log is built from.
fn nested(rows: &[(u64, Option<u64>)]) -> String {
    let v: Vec<Value> = rows
        .iter()
        .map(|(id, parent)| {
            let mut f = json!({
                "System.Title": format!("t{id}"),
                "System.WorkItemType": "Task",
                "System.State": "New",
                "System.IterationPath": "KAI\\Sprint 90",
                "Microsoft.VSTS.Common.Priority": 2,
                "Microsoft.VSTS.Scheduling.CompletedWork": 0.0,
            });
            if let Some(p) = parent {
                f["System.Parent"] = json!(p);
            }
            json!({"id": id, "fields": f})
        })
        .collect();
    json!({ "value": v }).to_string()
}

/// Nanosecond timestamps alone collide often enough under heavy parallel test threads to make
/// two tests share a dir; a per-process counter on top guarantees uniqueness.
static DIR_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

async fn host(http: Option<Arc<Fake>>) -> (HostEngine, std::path::PathBuf) {
    let dir = std::env::temp_dir().join(format!(
        "pocketdesk-ado-{}-{:?}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos(),
        DIR_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let (h, _rx) = HostEngine::start(HostConfig {
        dir: dir.clone(),
        keys: KeyStore::File,
        interactive: false,
        android_usb_port: None,
        panel_port: None,
        ado_http: http.map(|f| f as Arc<dyn Http>),
        icloud: None,
    })
    .await
    .unwrap();
    (h, dir)
}

fn configured() -> AdoSettings {
    AdoSettings {
        host: "https://ado.test".into(),
        org: "kai".into(),
        project: "Catalyst".into(),
        team: String::new(),
        has_pat: false,
    }
}

async fn tasks(h: &HostEngine) -> Vec<Value> {
    h.snapshot("focus").await.unwrap().1["tasks"]
        .as_array()
        .cloned()
        .unwrap()
}

#[tokio::test]
async fn a_pull_lands_in_focus_and_a_token_without_a_project_never_leaves_the_mac() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10, 11]))])
        .route(
            "ids=10,11",
            &[(200, &items(&[(10, "Active", 1.0, 1), (11, "New", 0.0, 1)]))],
        )
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;

    assert!(h.ado_sync().await.is_err(), "nothing is configured yet");
    assert!(fake.urls().is_empty(), "and so nothing was sent");
    assert_eq!(
        h.snapshot("focus").await.unwrap().1["error"],
        json!("Azure DevOps is not configured")
    );

    h.set_ado_config(&configured(), "pat").unwrap();
    assert_eq!(h.ado_sync().await.unwrap(), 2);
    let t = tasks(&h).await;
    assert_eq!(t.len(), 2);
    assert_eq!(t[0]["ado"]["remoteWork"], json!(1.0));
    assert_eq!(h.snapshot("focus").await.unwrap().1["error"], Value::Null);
}

#[tokio::test]
async fn a_pull_asks_for_the_area_path_and_files_the_task_under_its_area() {
    let mut reply: Value = serde_json::from_str(&items(&[(10, "Active", 0.0, 1)])).unwrap();
    reply["value"][0]["fields"]["System.AreaPath"] = json!("Org\\Team\\KAI");
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("ids=10", &[(200, &reply.to_string())])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();
    assert!(fake.urls().iter().any(|u| u.contains("System.AreaPath")));
    assert_eq!(tasks(&h).await[0]["ado"]["areaHint"], json!("KAI"));

    let area = json!({"name": "KAI", "place": "office", "match": "KAI"});
    h.local_command("focus", "addArea", area).await.unwrap();
    let state = h.snapshot("focus").await.unwrap().1;
    assert_eq!(state["taskAreas"], json!({"10": 1}));
}

#[tokio::test]
async fn the_saved_settings_never_carry_the_token_back_out() {
    let (h, dir) = host(None).await;
    h.set_ado_config(&configured(), "super-secret").unwrap();
    let s = h.ado_settings();
    assert!(s.has_pat, "it knows one is stored");
    assert!(!format!("{s:?}").contains("super-secret"));

    // Editing the project must not make the person retype the token.
    h.set_ado_config(
        &AdoSettings {
            project: "Other".into(),
            ..configured()
        },
        "",
    )
    .unwrap();
    assert!(h.ado_settings().has_pat);
    assert_eq!(h.ado_settings().project, "Other");

    h.clear_ado_config();
    assert!(!h.ado_settings().has_pat);
    assert!(!dir.join("ado.json").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn the_app_lock_is_free_while_a_request_is_in_flight() {
    let (entered_tx, entered_rx) = mpsc::channel();
    let (release_tx, release_rx) = mpsc::channel();
    let fake = Fake::default().route("wiql", &[(200, &wiql(&[]))]).arc();
    *fake.block.lock().unwrap() = Some(release_rx);
    *fake.entered.lock().unwrap() = Some(entered_tx);

    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    let h = Arc::new(h);
    let runner = h.clone();
    let sync = tokio::spawn(async move { runner.ado_sync().await });

    // The transport is now parked inside the request and stays there until we let it go.
    tokio::task::spawn_blocking(move || entered_rx.recv_timeout(Duration::from_secs(5)))
        .await
        .unwrap()
        .expect("the request should have started");

    // This is why `ado` is not a Module: run it on the command bus and these would hang for as
    // long as ADO takes to answer, dropping every phone snapshot on the way.
    for probe in 0..3 {
        let state = tokio::time::timeout(Duration::from_millis(500), h.snapshot("focus"))
            .await
            .unwrap_or_else(|_| panic!("probe {probe}: the App lock was held across the request"));
        assert!(state.is_some());
        tokio::time::timeout(
            Duration::from_millis(500),
            h.local_command("focus", "addTask", json!({"title": "still alive"})),
        )
        .await
        .unwrap_or_else(|_| panic!("probe {probe}: commands blocked behind the request"))
        .unwrap();
    }

    release_tx.send(()).unwrap();
    sync.await.unwrap().unwrap();
    assert_eq!(
        tasks(&h).await.len(),
        3,
        "the work done meanwhile survived the sync"
    );
}

#[tokio::test]
async fn a_rejected_token_shows_up_as_itself_and_is_not_retried() {
    // ADO answers a dead PAT with 203 and an HTML sign-in page, not 401.
    let fake = Fake::default()
        .route("wiql", &[(203, "<html>sign in</html>")])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();

    assert!(h.ado_sync().await.is_err());
    assert_eq!(fake.urls().len(), 1, "a revoked token stays revoked");
    assert_eq!(
        h.snapshot("focus").await.unwrap().1["error"],
        json!("Azure DevOps rejected the token")
    );
}

fn row(id: u64, target: f64, expect_rev: u64) -> PushRow {
    PushRow {
        id,
        target_work: target,
        target_state: Some("Done".into()),
        target_priority: None,
        expect_rev,
        commit_pushed_work: target,
    }
}

#[tokio::test]
async fn a_push_commits_row_by_row_and_a_failure_in_the_middle_stops_only_itself() {
    let three = items(&[
        (10, "Active", 0.0, 1),
        (20, "Active", 0.0, 1),
        (30, "Active", 0.0, 1),
    ]);
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10, 20, 30]))])
        .route("ids=10,20,30", &[(200, &three)])
        // Each row is read fresh at confirm time, then patched. ADO rejects row 20's write.
        .route("ids=10&", &[(200, &items(&[(10, "Active", 0.0, 1)]))])
        .route("ids=20&", &[(200, &items(&[(20, "Active", 0.0, 1)]))])
        .route("ids=30&", &[(200, &items(&[(30, "Active", 0.0, 1)]))])
        .route("workitems/10?", &[(200, "{}")])
        .route("workitems/20?", &[(500, "boom")])
        .route("workitems/30?", &[(200, "{}")])
        .arc();
    let (h, dir) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();
    for id in [10u64, 20, 30] {
        h.local_command(
            "focus",
            "setCompletedWork",
            json!({"taskId": id, "hours": 2.0}),
        )
        .await
        .unwrap();
    }
    assert_eq!(h.ado_pending().await.len(), 3);

    let out = h
        .ado_push(vec![row(10, 2.0, 1), row(20, 2.0, 1), row(30, 2.0, 1)])
        .await;
    assert_eq!(
        out.iter()
            .map(|r| r["ok"].as_bool().unwrap())
            .collect::<Vec<_>>(),
        [true, false, true],
        "row 20 fails alone"
    );
    let patched: Vec<u64> = h
        .ado_pending()
        .await
        .iter()
        .map(|r| r["id"].as_u64().unwrap())
        .collect();
    assert_eq!(patched, [20], "only the failed row is still owed");
    assert_eq!(
        fake.patches().len(),
        5,
        "two writes, plus the three tries row 20 was given"
    );
    assert_eq!(
        fake.patches()[0].1[0]["op"],
        json!("test"),
        "ADO's patch body is a bare array, opening with the rev guard"
    );
    assert_eq!(fake.patches()[0].1[1]["op"], json!("add"));
    assert!(
        !dir.join("ado-pending.json").exists(),
        "the journal is cleared"
    );
}

#[tokio::test]
async fn a_row_ado_already_matches_sends_no_request_but_still_settles() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10]))])
        // One URL, two moments: the sync read, then the fresh read at confirm time.
        .route("ids=10&", &[(200, &items(&[(10, "Done", 2.0, 1)]))])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();

    let out = h.ado_push(vec![row(10, 2.0, 1)]).await;
    assert_eq!(out[0]["ok"], json!(true));
    assert_eq!(out[0]["skipped"], json!(true));
    assert!(
        fake.patches().is_empty(),
        "no ADO notification for a change nobody made"
    );
}

#[tokio::test]
async fn a_pushed_priority_patches_ado_and_settles_locally() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("ids=10&", &[(200, &items(&[(10, "Active", 0.0, 1)]))])
        .route("workitems/10?", &[(200, &json!({"rev": 2}).to_string())])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();

    let out = h
        .ado_push(vec![PushRow {
            id: 10,
            target_work: 0.0,
            target_state: None,
            target_priority: Some(1),
            expect_rev: 1,
            commit_pushed_work: 0.0,
        }])
        .await;
    assert_eq!(out[0]["ok"], json!(true));
    let body = &fake.patches()[0].1;
    assert_eq!(body[0], json!({"op": "test", "path": "/rev", "value": 1}));
    assert_eq!(
        body[1],
        json!({"op": "add", "path": "/fields/Microsoft.VSTS.Common.Priority", "value": 1})
    );
    let t = tasks(&h).await;
    let task = t.iter().find(|t| t["id"] == json!(10)).unwrap();
    assert_eq!(task["priority"], json!(1));
    assert_eq!(h.ado_pending().await.len(), 0, "the push settled it");
}

#[tokio::test]
async fn a_row_someone_else_moved_is_left_for_the_next_round() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10]))])
        // A colleague logged 4.5h and bumped the rev between the sync read and the confirm
        // read; the third reply is the re-read `test /rev` triggers once ADO rejects the patch.
        .route(
            "ids=10&",
            &[
                (200, &items(&[(10, "Active", 0.0, 1)])),
                (200, &items(&[(10, "Active", 4.5, 2)])),
                (200, &items(&[(10, "Active", 4.5, 2)])),
            ],
        )
        // `test /rev` failing is HTTP 400, same as any other rejected patch.
        .route("workitems/10?", &[(400, "rev test failed")])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();
    h.local_command(
        "focus",
        "setCompletedWork",
        json!({"taskId": 10, "hours": 2.0}),
    )
    .await
    .unwrap();

    let out = h.ado_push(vec![row(10, 2.0, 1)]).await;
    assert_eq!(out[0]["ok"], json!(false));
    assert_eq!(out[0]["code"], json!("changed"));
    assert!(out[0]["error"].as_str().unwrap().contains("1 -> 2"));
    assert_eq!(
        fake.patches().len(),
        1,
        "the whole patch is sent and rejected, not skipped ahead of time"
    );
    assert_eq!(h.ado_pending().await.len(), 1);
}

#[tokio::test]
async fn a_400_with_an_unmoved_rev_is_not_mistaken_for_a_conflict() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10]))])
        // The rev never moves: ADO's 400 is for some other reason (a bad field value, say).
        .route("ids=10&", &[(200, &items(&[(10, "Active", 0.0, 1)]))])
        .route("workitems/10?", &[(400, "bad value")])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();

    let out = h.ado_push(vec![row(10, 2.0, 1)]).await;
    assert_eq!(out[0]["ok"], json!(false));
    assert_eq!(out[0]["code"], json!("http"));
    assert!(out[0]["error"].as_str().unwrap().contains("bad value"));
}

#[tokio::test]
async fn a_crash_between_the_write_and_the_commit_is_settled_from_the_journal() {
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10, 20]))])
        .route(
            "ids=10,20",
            &[(
                200,
                &items(&[(10, "Active", 0.0, 1), (20, "Active", 0.0, 1)]),
            )],
        )
        // 10 shows the hours, so its PATCH landed; 20 still shows what the row expected.
        .route("ids=10&", &[(200, &items(&[(10, "Done", 2.0, 2)]))])
        .route("ids=20&", &[(200, &items(&[(20, "Active", 0.0, 1)]))])
        .arc();
    let (h, dir) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();
    for id in [10u64, 20] {
        h.local_command(
            "focus",
            "setCompletedWork",
            json!({"taskId": id, "hours": 2.0}),
        )
        .await
        .unwrap();
    }
    // What a crash would have left behind, written the way `push` writes it: 0600, or the
    // host refuses to trust it.
    let journal = dir.join("ado-pending.json");
    std::fs::write(
        &journal,
        serde_json::to_vec(&vec![row(10, 2.0, 1), row(20, 2.0, 1)]).unwrap(),
    )
    .unwrap();
    std::fs::set_permissions(
        &journal,
        std::os::unix::fs::PermissionsExt::from_mode(0o600),
    )
    .unwrap();

    let owed: Vec<u64> = h
        .ado_pending()
        .await
        .iter()
        .map(|r| r["id"].as_u64().unwrap())
        .collect();
    assert_eq!(owed, [20], "10 was already written, 20 never was");
    assert!(
        fake.patches().is_empty(),
        "reconciling reads, it does not write"
    );
    assert!(!dir.join("ado-pending.json").exists());
}

#[tokio::test]
async fn the_sync_log_says_which_items_came_back_and_how_they_nest() {
    // 10 hangs under 99; 50 stands alone; 99 is not assigned to @Me so it arrives as a parent.
    let sprint = nested(&[(99, None), (10, Some(99)), (50, None)]);
    let fake = Fake::default()
        .route("wiql", &[(200, &wiql(&[10, 50]))])
        .route("ids=10,50", &[(200, &sprint)])
        .arc();
    let (h, _d) = host(Some(fake.clone())).await;
    h.set_ado_config(&configured(), "pat").unwrap();
    h.ado_sync().await.unwrap();

    let detail = h
        .audit(50)
        .into_iter()
        .find(|v| v["module"] == json!("ado"))
        .unwrap()["detail"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(detail.starts_with("kai/Catalyst: 3 work item"), "{detail}");
    let lines: Vec<&str> = detail.lines().skip(1).collect();
    assert!(
        lines.iter().any(|l| l.starts_with("#99 ")),
        "a parent is a root: {detail}"
    );
    assert!(
        lines.iter().any(|l| l.starts_with("   ↳ #10 ")),
        "its child is indented under it: {detail}"
    );
    assert!(
        lines.iter().any(|l| l.starts_with("#50 ")),
        "a parentless item is a root too"
    );
    assert_eq!(lines.len(), 3, "every item appears exactly once: {detail}");

    // Nothing moved, so the second pull must not reprint the whole sprint every Pomodoro round.
    h.ado_sync().await.unwrap();
    let newest = h
        .audit(50)
        .into_iter()
        .find(|v| v["module"] == json!("ado"))
        .unwrap()["detail"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(newest.ends_with("không đổi"), "{newest}");
}
