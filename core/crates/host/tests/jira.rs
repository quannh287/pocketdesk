//! Preview-then-apply import from Jira, with no socket anywhere: one scripted transport stands
//! in for both Jira and Azure DevOps (ADR 0024 — they share the one `Http` seam).

use pocketdesk_ado::{Http, Request, Response, Transport};
use pocketdesk_host::{AdoSettings, HostConfig, HostEngine, JiraSettings, KeyStore};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};

#[derive(Default)]
struct Fake {
    routes: Mutex<Vec<Route>>,
    seen: Mutex<Vec<Request>>,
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

    fn bodies(&self, method: &str, needle: &str) -> Vec<Value> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.method == method && r.url.contains(needle))
            .map(|r| serde_json::from_slice(r.body.as_deref().unwrap_or(b"null")).unwrap())
            .collect()
    }

    fn posts(&self, needle: &str) -> usize {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.method == "POST" && r.url.contains(needle))
            .count()
    }
}

impl Http for Fake {
    fn send(&self, req: &Request, _auth: &str) -> Result<Response, Transport> {
        self.seen.lock().unwrap().push(req.clone());
        let mut routes = self.routes.lock().unwrap();
        // A needle may start with a method ("PATCH workitems/10?") where the URL alone is shared.
        let r = routes
            .iter_mut()
            .find(|r| match r.needle.split_once(' ') {
                Some((m, rest)) if m.chars().all(|c| c.is_ascii_uppercase()) => {
                    req.method == m && req.url.contains(rest)
                }
                _ => req.url.contains(r.needle.as_str()),
            })
            .unwrap_or_else(|| panic!("no route for {} {}", req.method, req.url));
        let (status, body) = r.replies[r.calls.min(r.replies.len() - 1)].clone();
        r.calls += 1;
        Ok(Response {
            status,
            body: body.into_bytes(),
        })
    }
}

/// Nanosecond timestamps alone collide often enough under heavy parallel test threads to make
/// two tests share a dir; a per-process counter on top guarantees uniqueness.
static DIR_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

async fn host(http: Arc<dyn Http>) -> (HostEngine, std::path::PathBuf) {
    let dir = std::env::temp_dir().join(format!(
        "pocketdesk-jira-{}-{:?}-{}",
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
        ado_http: Some(http),
        icloud: None,
    })
    .await
    .unwrap();
    (h, dir)
}

fn ado_configured() -> AdoSettings {
    AdoSettings {
        host: "https://ado.test".into(),
        org: "kai".into(),
        project: "Catalyst".into(),
        team: String::new(),
        has_pat: false,
    }
}

fn jira_configured() -> JiraSettings {
    JiraSettings {
        site: "https://jira.test/".into(),
        email: "me@x.com".into(),
        extra_jql: String::new(),
        key_field: "Custom.JiraID".into(),
        area_path: "KAI".into(),
        sprint_root: "KAI".into(),
        anchor_sprint: 1,
        anchor_date: "2020-01-01".into(),
        sync_comments: false,
        has_token: false,
    }
}

fn whoami() -> &'static str {
    r#"{"authenticatedUser":{"id":"u1"}}"#
}

fn jira_issue(
    id: u64,
    key: &str,
    summary: &str,
    status: &str,
    kind: &str,
    parent: Option<(u64, &str)>,
) -> Value {
    let mut fields = json!({"summary": summary, "description": null, "priority": {"name": "High"},
        "status": {"name": status}, "issuetype": {"name": kind, "subtask": kind == "Sub-task"}});
    if let Some((pid, pkey)) = parent {
        fields["parent"] = json!({"id": pid.to_string(), "key": pkey});
    }
    json!({"id": id.to_string(), "key": key, "fields": fields})
}

fn jira_search(id: u64, key: &str, summary: &str, status: &str, _priority: &str) -> String {
    json!({"issues": [jira_issue(id, key, summary, status, "Task", None)], "isLast": true})
        .to_string()
}

/// The calls every preview makes before it reads a single issue: who am I, do the paths exist,
/// which field is Jira's Sprint.
fn base() -> Fake {
    Fake::default()
        .route("connectionData", &[(200, whoami())])
        .route("classificationnodes", &[(200, "{}")])
        .route("api/3/field", &[(200, "[]")])
}

fn wiql(ids: &[u64]) -> String {
    let rows: Vec<Value> = ids.iter().map(|i| json!({"id": i})).collect();
    json!({ "workItems": rows }).to_string()
}

fn ado_item(id: u64, state: &str, priority: u32, rev: u64) -> String {
    json!({"id": id, "rev": rev, "fields": {
        "System.Title": format!("t{id}"),
        "System.WorkItemType": "Task",
        "System.AreaPath": "KAI",
        "System.State": state,
        "System.IterationPath": "KAI\\Sprint 90",
        "Microsoft.VSTS.Common.Priority": priority,
        "Microsoft.VSTS.Scheduling.CompletedWork": 0.0,
    }})
    .to_string()
}

fn ado_items(ids: &[u64]) -> String {
    let v: Vec<Value> = ids
        .iter()
        .map(|id| serde_json::from_str::<Value>(&ado_item(*id, "New", 2, 1)).unwrap())
        .collect();
    json!({ "value": v }).to_string()
}

async fn setup(fake: Arc<dyn Http>) -> HostEngine {
    setup_with(fake, jira_configured()).await
}

async fn setup_with(fake: Arc<dyn Http>, jira: JiraSettings) -> HostEngine {
    let (h, _d) = host(fake).await;
    h.set_ado_config(&ado_configured(), "pat").unwrap();
    h.set_jira_config(&jira, "tok").unwrap();
    h
}

fn names(row: &Value) -> Vec<String> {
    row["fields"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["name"].as_str().unwrap().to_string())
        .collect()
}

#[tokio::test]
async fn preview_lists_a_new_issue_as_a_create_row() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(6002, "XYZ-9", "created issue", "To Do", "Medium"),
            )],
        )
        .route("wiql", &[(200, &wiql(&[]))])
        .arc();
    let h = setup(fake.clone()).await;

    let rows = h.jira_preview().await.unwrap();
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0]["action"], json!("create"));
    assert_eq!(rows[0]["key"], json!("XYZ-9 - 6002"));
    assert_eq!(rows[0]["kind"], json!("Product Backlog Item"));
    assert_eq!(
        names(&rows[0]),
        ["type", "title", "state", "priority", "iteration"]
    );
    assert_eq!(
        rows[0]["fields"][1]["to"],
        json!("XYZ-9 - 6002 - created issue"),
        "the preview shows the title ADO gets"
    );
    assert!(
        fake.seen
            .lock()
            .unwrap()
            .iter()
            .all(|r| !r.url.contains("jira.test//")),
        "a trailing slash on the site is dropped"
    );
}

#[tokio::test]
async fn a_missing_area_path_stops_the_preview_and_the_apply_before_anything_is_written() {
    let fake = Fake::default()
        .route("api/3/field", &[(200, "[]")])
        .route("connectionData", &[(200, whoami())])
        .route("classificationnodes/Areas", &[(404, "nope")])
        .arc();
    let h = setup_with(
        fake.clone(),
        JiraSettings {
            area_path: "KAI\\Gone".into(),
            ..jira_configured()
        },
    )
    .await;

    let err = h.jira_preview().await.unwrap_err();
    assert_eq!(err.code(), "areaMissing");
    assert_eq!(err.detail(), "KAI\\Gone");

    let (run_id, out) = h.jira_apply(vec!["XYZ-9 - 6002".into()], false).await;
    assert_eq!(out[0]["code"], json!("areaMissing"));
    let run = &h.jira_runs()[0];
    assert_eq!(
        run.id, run_id,
        "a run that never reached a ticket is still kept"
    );
    assert_eq!(run.error_code.as_deref(), Some("areaMissing"));
    assert_eq!(fake.posts("workitems/$"), 0);
}

#[tokio::test]
async fn apply_creates_a_new_item_and_pulls_it_into_focus() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(6002, "XYZ-9", "created issue", "To Do", "Medium"),
            )],
        )
        // Not found once (`apply`'s own lookup), found once the auto-pull's `my_items` runs.
        .route("wiql", &[(200, &wiql(&[])), (200, &wiql(&[100]))])
        // The created item already comes back in its target state ("New"), so no follow-up patch.
        .route(
            "workitems/$Product%20Backlog%20Item",
            &[(200, &ado_item(100, "New", 3, 1))],
        )
        .route("ids=100", &[(200, &ado_items(&[100]))])
        .arc();
    let h = setup(fake.clone()).await;

    let (_, out) = h.jira_apply(vec!["XYZ-9 - 6002".into()], false).await;
    assert_eq!(out[0]["ok"], json!(true));
    assert_eq!(out[0]["id"], json!(100));
    let body = &fake.bodies("POST", "workitems/$")[0];
    let paths: Vec<&str> = body
        .as_array()
        .unwrap()
        .iter()
        .map(|o| o["path"].as_str().unwrap())
        .collect();
    assert!(
        paths.contains(&"/fields/System.IterationPath") && paths.contains(&"/fields/Custom.JiraID")
    );
    assert!(
        fake.patches().is_empty(),
        "the item already landed in its target state"
    );

    let tasks = h.snapshot("focus").await.unwrap().1["tasks"]
        .as_array()
        .cloned()
        .unwrap();
    assert!(
        tasks.iter().any(|t| t["id"] == json!(100)),
        "the created item reached Focus through the auto-pull"
    );
}

#[tokio::test]
async fn a_failed_state_patch_after_a_create_fails_the_row_instead_of_leaving_it_new() {
    let fake = base()
        .route(
            "search/jql",
            &[(200, &jira_search(6002, "XYZ-9", "s", "In Progress", "High"))],
        )
        .route("wiql", &[(200, &wiql(&[]))])
        .route("workitems/$", &[(200, &ado_item(100, "New", 2, 1))])
        .route("PATCH workitems/100?", &[(400, "bad state")])
        .route("ids=", &[(200, &json!({"value": []}).to_string())])
        .arc();
    let h = setup(fake.clone()).await;

    let (run_id, out) = h.jira_apply(vec!["XYZ-9 - 6002".into()], false).await;
    assert_eq!(out[0]["ok"], json!(false));
    assert_eq!(out[0]["code"], json!("adoHttp"));
    let t = &h
        .jira_runs()
        .into_iter()
        .find(|r| r.id == run_id)
        .unwrap()
        .tickets[0];
    assert!(matches!(t.outcome, pocketdesk_host::JiraOutcome::Failed));
    assert_eq!(
        t.ado_id,
        Some(100),
        "the item exists; the person can open it"
    );
}

#[tokio::test]
async fn apply_patches_an_existing_item_with_the_rev_guard_and_only_the_changed_fields() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(5001, "ABC-1", "new summary", "In Progress", "High"),
            )],
        )
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("GET workitems/10?", &[(200, &ado_item(10, "To Do", 1, 1))])
        .route(
            "PATCH workitems/10?",
            &[(200, &json!({"rev": 2}).to_string())],
        )
        .route("ids=10", &[(200, &ado_items(&[10]))])
        .arc();
    let h = setup(fake.clone()).await;

    let rows = h.jira_preview().await.unwrap();
    assert_eq!(rows[0]["action"], json!("update"));
    assert_eq!(rows[0]["adoId"], json!(10));
    assert_eq!(
        names(&rows[0]),
        ["title", "state"],
        "priority is Focus's to push (ADR 0023), never Jira's"
    );

    let (_, out) = h.jira_apply(vec!["ABC-1 - 5001".into()], false).await;
    assert_eq!(out[0]["ok"], json!(true));
    let body = &fake.patches()[0].1;
    assert_eq!(body[0], json!({"op": "test", "path": "/rev", "value": 1}));
    assert_eq!(body[1]["path"], json!("/fields/System.Title"));
    assert_eq!(
        body[2],
        json!({"op": "add", "path": "/fields/System.State", "value": "In Progress"})
    );
}

#[tokio::test]
async fn an_item_done_on_ado_is_shown_as_held_and_never_written() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(5001, "ABC-1", "reopened", "In Progress", "High"),
            )],
        )
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("GET workitems/10?", &[(200, &ado_item(10, "Done", 2, 4))])
        .route("ids=10", &[(200, &json!({"value": []}).to_string())])
        .arc();
    let h = setup(fake.clone()).await;

    let rows = h.jira_preview().await.unwrap();
    assert_eq!(rows[0]["action"], json!("held"));
    assert_eq!(rows[0]["notes"][0]["code"], json!("doneOnAdo"));

    let (run_id, out) = h.jira_apply(vec!["ABC-1 - 5001".into()], false).await;
    assert_eq!(out[0]["ok"], json!(true));
    assert!(fake.patches().is_empty());
    let t = &h
        .jira_runs()
        .into_iter()
        .find(|r| r.id == run_id)
        .unwrap()
        .tickets[0];
    assert!(matches!(t.outcome, pocketdesk_host::JiraOutcome::Skipped));
}

#[tokio::test]
async fn a_sub_task_is_created_under_a_parent_created_earlier_in_the_same_run() {
    let search = json!({"issues": [
        jira_issue(7, "ABC-7", "child", "To Do", "Sub-task", Some((6, "ABC-6"))),
        jira_issue(6, "ABC-6", "parent", "To Do", "Story", None),
    ], "isLast": true});
    let fake = base()
        .route("search/jql", &[(200, &search.to_string())])
        .route("wiql", &[(200, &wiql(&[]))])
        .route("workitems/$Product", &[(200, &ado_item(50, "New", 2, 1))])
        .route("workitems/$Task", &[(200, &ado_item(51, "To Do", 2, 1))])
        .route(
            "PATCH workitems/51?",
            &[(200, &json!({"rev": 2}).to_string())],
        )
        .route("ids=", &[(200, &json!({"value": []}).to_string())])
        .arc();
    let h = setup(fake.clone()).await;

    let rows = h.jira_preview().await.unwrap();
    assert!(
        rows[0]["notes"].as_array().unwrap().is_empty(),
        "the parent is in the batch, not missing"
    );

    let (_, out) = h
        .jira_apply(vec!["ABC-7 - 7".into(), "ABC-6 - 6".into()], false)
        .await;
    assert_eq!(out[0]["key"], json!("ABC-6 - 6"), "the parent went first");
    let child = &fake.bodies("POST", "workitems/$Task")[0];
    let link = child
        .as_array()
        .unwrap()
        .iter()
        .find(|o| o["path"] == "/relations/-")
        .unwrap();
    assert_eq!(
        link["value"]["url"],
        json!("https://ado.test/kai/_apis/wit/workItems/50")
    );
}

#[tokio::test]
async fn synced_comments_carry_their_jira_author() {
    let fake = base()
        .route("search/jql", &[(200, &jira_search(5001, "ABC-1", "new summary", "In Progress", "High"))])
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("GET workitems/10?", &[(200, &ado_item(10, "To Do", 1, 1))])
        .route("PATCH workitems/10?", &[(200, &json!({"rev": 2}).to_string())])
        .route("issue/ABC-1/comment", &[(200, &json!({"total": 1, "comments": [{"id": "c1",
            "author": {"displayName": "An <QA>"},
            "body": {"type": "doc", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "looks good"}]}]}}]}).to_string())])
        .route("10/comments", &[(200, r#"{"id": 900}"#)])
        .route("ids=10", &[(200, &ado_items(&[10]))])
        .arc();
    let h = setup_with(
        fake.clone(),
        JiraSettings {
            sync_comments: true,
            ..jira_configured()
        },
    )
    .await;

    let (_, out) = h.jira_apply(vec!["ABC-1 - 5001".into()], false).await;
    assert_eq!(out[0]["ok"], json!(true));
    let body = &fake.bodies("POST", "10/comments")[0];
    assert_eq!(
        body["text"],
        json!("<p><strong>An &lt;QA&gt;:</strong></p><p>looks good</p>")
    );
}

#[tokio::test]
async fn a_rev_that_moves_between_the_read_and_the_patch_is_reported_as_changed() {
    let fake = base()
        .route("search/jql", &[(200, &jira_search(5001, "ABC-1", "new summary", "In Progress", "High"))])
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("GET workitems/10?", &[(200, &ado_item(10, "To Do", 2, 1))])
        .route("PATCH workitems/10?", &[(400, "rev test failed")])
        .route("ids=10", &[(200, &json!({"value": [serde_json::from_str::<Value>(&ado_item(10, "New", 2, 2)).unwrap()]}).to_string())])
        .arc();
    let h = setup(fake.clone()).await;

    let (_, out) = h.jira_apply(vec!["ABC-1 - 5001".into()], false).await;
    assert_eq!(out[0]["ok"], json!(false));
    assert_eq!(out[0]["code"], json!("changed"));
    assert!(out[0]["error"].as_str().unwrap().contains("1 -> 2"));
}

#[tokio::test]
async fn dry_run_reads_the_real_state_but_sends_no_create_or_patch() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(6002, "XYZ-9", "created issue", "To Do", "Medium"),
            )],
        )
        .route("wiql", &[(200, &wiql(&[]))])
        .arc();
    let h = setup(fake.clone()).await;

    let (run_id, out) = h.jira_apply(vec!["XYZ-9 - 6002".into()], true).await;
    assert_eq!(out[0]["ok"], json!(true));
    assert_eq!(fake.posts("workitems/$"), 0, "a dry run never creates");
    assert!(fake.patches().is_empty(), "a dry run never patches");

    let runs = h.jira_runs();
    assert_eq!(runs[0].id, run_id);
    assert!(runs[0].dry_run);
    assert!(matches!(runs[0].kind, pocketdesk_host::JiraRunKind::DryRun));
    assert!(matches!(
        runs[0].tickets[0].outcome,
        pocketdesk_host::JiraOutcome::Created
    ));
    assert!(
        runs[0].tickets[0]
            .calls
            .iter()
            .any(|c| c.status.is_none() && c.response.is_none() && c.method == "POST"),
        "the would-be create is reported as a synthetic, never-sent call"
    );
}

/// A server slow enough to look at a scan, and stop it, while it is under way.
struct Slow(Arc<Fake>);

impl Http for Slow {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        std::thread::sleep(std::time::Duration::from_millis(20));
        self.0.send(req, auth)
    }
}

fn many_issues(n: u64) -> String {
    let all: Vec<Value> = (1..=n)
        .map(|i| jira_issue(i, &format!("XYZ-{i}"), "s", "To Do", "Task", None))
        .collect();
    json!({"issues": all, "isLast": true}).to_string()
}

#[tokio::test]
async fn a_dry_run_scans_once_shows_each_issue_as_it_goes_and_can_be_stopped() {
    let fake = base()
        .route("search/jql", &[(200, &many_issues(40))])
        .route("wiql", &[(200, &wiql(&[]))])
        .arc();
    let h = Arc::new(setup(Arc::new(Slow(fake.clone()))).await);

    let h2 = h.clone();
    let run = tokio::spawn(async move { h2.jira_dry_run().await });
    let live = loop {
        let live = h.jira_progress();
        if live.done >= 2 {
            break live;
        }
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    };
    assert!(live.running && live.phase == pocketdesk_host::JiraPhase::Comparing);
    assert_eq!(live.total, 40);
    assert_eq!(live.lines[0].jira_key, "XYZ-1");
    h.jira_cancel();
    let (id, _) = run.await.unwrap();

    let kept = h.jira_runs().into_iter().find(|r| r.id == id).unwrap();
    assert!(kept.cancelled);
    assert!(
        (2..40).contains(&kept.tickets.len()),
        "stopped mid-scan, and what was compared is reported"
    );
    assert_eq!(kept.matched, 0);
    assert_eq!(fake.posts("search/jql"), 1, "no separate preview scan");
    assert!(!h.jira_progress().running);
}

#[tokio::test]
async fn a_dry_run_that_cannot_start_is_still_in_the_history() {
    let fake = Fake::default().route("api/3/field", &[(401, "")]).arc();
    let h = setup(fake).await;
    let (id, _) = h.jira_dry_run().await;
    let runs = h.jira_runs();
    assert_eq!(runs[0].id, id);
    assert_eq!(runs[0].error_code.as_deref(), Some("unauthorized"));
}

#[tokio::test]
async fn retrying_a_dry_run_stays_a_dry_run() {
    let fake = base()
        .route(
            "search/jql",
            &[(
                200,
                &jira_search(6002, "XYZ-9", "created issue", "To Do", "Medium"),
            )],
        )
        .route("wiql", &[(200, &wiql(&[]))])
        .arc();
    let h = setup(fake.clone()).await;

    let (dry, out) = h
        .jira_apply(vec!["XYZ-9 - 6002".into(), "GONE-1 - 1".into()], true)
        .await;
    assert_eq!(out[1]["code"], json!("missing"));
    let (retry, _) = h.jira_retry_failed(dry).await;
    let run = h.jira_runs().into_iter().find(|r| r.id == retry).unwrap();
    assert!(run.dry_run && matches!(run.kind, pocketdesk_host::JiraRunKind::Retry));
    assert_eq!(
        fake.posts("workitems/$"),
        0,
        "nothing was written by retrying a dry run"
    );
}

#[tokio::test]
async fn retry_failed_resends_only_the_failed_ticket_and_item_history_labels_the_new_rev_as_sync() {
    let fake = base()
        .route("search/jql", &[(200, &jira_search(5001, "ABC-1", "new summary", "In Progress", "High"))])
        .route("wiql", &[(200, &wiql(&[10]))])
        .route("GET workitems/10?", &[(200, &ado_item(10, "To Do", 2, 1))])
        .route("PATCH workitems/10?", &[(400, "boom"), (200, &json!({"rev": 2}).to_string())])
        .route("ids=10", &[(200, &ado_items(&[10]))])
        .route("revisions", &[(200, &json!({"value": [
            {"rev": 1, "fields": {"System.ChangedDate": "2026-01-01", "System.ChangedBy": {"displayName": "Someone"}}},
            {"rev": 2, "fields": {"System.ChangedDate": "2026-01-02", "System.ChangedBy": {"displayName": "Jira Sync"}}},
        ]}).to_string())])
        .arc();
    let h = setup(fake.clone()).await;

    let (first_run, out) = h.jira_apply(vec!["ABC-1 - 5001".into()], false).await;
    assert_eq!(out[0]["ok"], json!(false));
    assert_eq!(
        out[0]["code"],
        json!("adoHttp"),
        "an ADO failure is never worded as a Jira one"
    );

    let (retry_run, retried) = h.jira_retry_failed(first_run).await;
    assert_ne!(retry_run, first_run);
    assert_eq!(retried[0]["ok"], json!(true));

    let runs = h.jira_runs();
    let original = runs.iter().find(|r| r.id == first_run).unwrap();
    assert!(matches!(
        original.tickets[0].outcome,
        pocketdesk_host::JiraOutcome::Failed
    ));
    assert_eq!(original.tickets[0].code.as_deref(), Some("adoHttp"));
    let retry = runs.iter().find(|r| r.id == retry_run).unwrap();
    assert!(!retry.dry_run);
    assert!(matches!(
        retry.tickets[0].outcome,
        pocketdesk_host::JiraOutcome::Updated
    ));

    let history = h.jira_item_history(10).await.unwrap();
    assert_eq!(history[0]["source"], json!("manual"));
    assert_eq!(
        history[1]["source"],
        json!("sync"),
        "the rev the retried patch produced is in the write ledger"
    );
}

#[tokio::test]
async fn check_proves_both_tokens_and_the_paths() {
    let fake = base()
        .route("api/3/myself", &[(200, r#"{"displayName":"Quan"}"#)])
        .arc();
    let h = setup(fake.clone()).await;
    assert_eq!(h.jira_check().await.unwrap(), "Quan");
    assert!(!h.jira_progress().running);
}

#[tokio::test]
async fn an_unconfirmed_key_apply_with_no_state_to_write_does_nothing() {
    let fake = Fake::default().arc();
    let h = setup(fake).await;
    assert_eq!(h.jira_apply(vec![], false).await, (0, Vec::<Value>::new()));
}

#[tokio::test]
async fn the_jira_module_exists_only_for_the_apply_gate() {
    let fake = Fake::default().arc();
    let h = setup(fake).await;
    // A registered action runs (the module is a no-op gate); an unknown one is `Unknown`.
    h.local_command("jira", "apply", json!({})).await.unwrap();
    assert!(h.local_command("jira", "bogus", json!({})).await.is_err());
}

#[tokio::test]
async fn the_mappings_catalog_is_fetched_once_and_reused_until_refreshed() {
    let fake = base()
        .route("issuetype", &[(200, r#"[{"name":"Story"}]"#)])
        .route("rest/api/3/status", &[(200, r#"[{"name":"Done"}]"#)])
        .route("priority", &[(200, r#"[{"name":"High"}]"#)])
        .route("workitemtypes/", &[(200, r#"{"value":[{"name":"Task"}]}"#)])
        .route("workitemtypes?", &[(200, r#"{"value":[{"name":"Task"}]}"#)])
        .arc();
    let h = setup(fake.clone()).await;
    let first = h.jira_catalog(false).await.unwrap();
    let seen = fake.seen.lock().unwrap().len();

    assert_eq!(h.jira_catalog(false).await.unwrap(), first);
    assert_eq!(
        fake.seen.lock().unwrap().len(),
        seen,
        "second open hits no network"
    );

    h.jira_catalog(true).await.unwrap();
    assert!(
        fake.seen.lock().unwrap().len() > seen,
        "refresh goes to the network"
    );
}
