//! Drives the client with no socket. The two sorting/parent cases are ported from
//! `apps/macos/Tests/FocusDeskTests/SyncTests.swift`, the behaviour spec named in
//! `docs/architecture.md`.

use pocketdesk_ado::*;
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Default)]
struct Seen {
    method: String,
    url: String,
    body: String,
    auth: String,
}

/// Answers the first route whose substring matches the url, like the Swift `Stub`.
#[derive(Default)]
struct FakeHttp {
    routes: Vec<(&'static str, u16, String)>,
    /// Statuses handed out in order, for the retry tests; `0` means a dropped connection.
    script: Mutex<Vec<u16>>,
    seen: Mutex<Vec<Seen>>,
}

impl FakeHttp {
    fn route(mut self, m: &'static str, status: u16, body: &str) -> Self {
        self.routes.push((m, status, body.to_string()));
        self
    }

    fn script(self, codes: &[u16]) -> Self {
        *self.script.lock().unwrap() = codes.to_vec();
        self
    }

    fn urls(&self) -> Vec<String> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .map(|s| s.url.clone())
            .collect()
    }

    fn reads(&self) -> usize {
        self.urls().iter().filter(|u| u.contains("ids=")).count()
    }
}

impl Http for FakeHttp {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        self.seen.lock().unwrap().push(Seen {
            method: req.method.into(),
            url: req.url.clone(),
            body: req
                .body
                .clone()
                .map(|b| String::from_utf8_lossy(&b).into_owned())
                .unwrap_or_default(),
            auth: auth.into(),
        });
        let scripted = {
            let mut s = self.script.lock().unwrap();
            (!s.is_empty()).then(|| s.remove(0))
        };
        if let Some(code) = scripted {
            if code == 0 {
                return Err(Transport::Network("mất kết nối".into()));
            }
            if code >= 300 || code == 203 {
                return Ok(Response {
                    status: code,
                    body: b"nope".to_vec(),
                });
            }
        }
        let body = self
            .routes
            .iter()
            .find(|(m, _, _)| req.url.contains(m))
            .map(|(_, s, b)| (*s, b.clone()))
            .unwrap_or((200, "{}".into()));
        Ok(Response {
            status: body.0,
            body: body.1.into_bytes(),
        })
    }
}

fn typed(id: u64, kind: &str, parent: Option<u64>) -> String {
    let p = parent
        .map(|p| format!(r#","System.Parent":{p}"#))
        .unwrap_or_default();
    format!(
        r#"{{"id":{id},"fields":{{"System.Title":"t{id}","System.WorkItemType":"{kind}",
        "System.State":"New","System.IterationPath":"KAI\\Sprint 42",
        "Microsoft.VSTS.Common.Priority":2,
        "Microsoft.VSTS.Scheduling.CompletedWork":0{p}}}}}"#
    )
}

fn item(id: u64, title: &str, state: &str, priority: u32, parent: Option<u64>) -> String {
    let p = parent
        .map(|p| format!(r#","System.Parent":{p}"#))
        .unwrap_or_default();
    format!(
        r#"{{"id":{id},"fields":{{"System.Title":"{title}","System.WorkItemType":"Task",
        "System.State":"{state}","System.IterationPath":"KAI\\Sprint 42",
        "Microsoft.VSTS.Common.Priority":{priority},
        "Microsoft.VSTS.Scheduling.CompletedWork":1.5{p}}}}}"#
    )
}

fn client(http: Arc<FakeHttp>) -> Client {
    Client::new(
        http,
        Config {
            host: "https://ado.test".into(),
            org: "my org".into(),
            project: "kai".into(),
            pat: Secret::new("pat"),
            ..Config::default()
        },
    )
    .with_retry_delay(Duration::ZERO)
}

#[test]
fn fetches_missing_parents_and_sorts_active_first() {
    let http = Arc::new(
        FakeHttp::default()
            .route("wiql", 200, r#"{"workItems":[{"id":10},{"id":11}]}"#)
            .route(
                "ids=10,11",
                200,
                &format!(
                    r#"{{"value":[{},{}]}}"#,
                    item(10, "new one", "New", 2, Some(99)),
                    item(11, "active", "Active", 3, Some(99))
                ),
            )
            .route(
                "ids=99",
                200,
                &format!(
                    r#"{{"value":[{}]}}"#,
                    item(99, "parent PBI", "New", 2, None)
                ),
            ),
    );
    let tasks = client(http.clone()).my_items().unwrap();

    assert_eq!(
        tasks.iter().map(|t| t.id).collect::<Vec<_>>(),
        [11, 10, 99],
        "active, then priority, then id"
    );
    assert_eq!(
        tasks.iter().find(|t| t.id == 99).unwrap().title,
        "parent PBI",
        "a parent outside @Me is pulled in"
    );
    assert_eq!(
        tasks.iter().find(|t| t.id == 10).unwrap().parent_id,
        Some(99)
    );
    assert_eq!(http.reads(), 2);
}

#[test]
fn skips_the_parent_call_when_every_parent_is_loaded() {
    let http = Arc::new(
        FakeHttp::default()
            .route("wiql", 200, r#"{"workItems":[{"id":10},{"id":99}]}"#)
            .route(
                "ids=10,99",
                200,
                &format!(
                    r#"{{"value":[{},{}]}}"#,
                    item(10, "child", "New", 2, Some(99)),
                    item(99, "parent", "New", 2, None)
                ),
            ),
    );
    let tasks = client(http.clone()).my_items().unwrap();

    assert_eq!(tasks.len(), 2);
    assert_eq!(http.reads(), 1);
}

#[test]
fn the_wiql_call_is_team_scoped_and_carries_the_pat() {
    let http = Arc::new(FakeHttp::default().route("wiql", 200, r#"{"workItems":[]}"#));
    let c = Client::new(
        http.clone(),
        Config {
            host: "https://ado.test".into(),
            org: "my org".into(),
            project: "kai".into(),
            team: "KAI Team".into(),
            pat: Secret::new("pat"),
        },
    );
    c.my_items().unwrap();

    let seen = http.seen.lock().unwrap();
    assert_eq!(seen[0].method, "POST");
    assert_eq!(
        seen[0].url,
        "https://ado.test/my%20org/kai/KAI%20Team/_apis/wit/wiql?api-version=7.1"
    );
    assert!(
        seen[0].body.contains("@CurrentIteration"),
        "the sprint comes from ADO, not from us"
    );
    assert_eq!(
        seen[0].auth, "Basic OnBhdA==",
        "empty username, PAT as password"
    );
}

#[test]
fn a_read_chunks_at_two_hundred_ids_and_omits_what_it_cannot_see() {
    let http = Arc::new(FakeHttp::default());
    let ids: Vec<u64> = (1..=250).collect();
    client(http.clone()).read(&ids).unwrap();

    let urls = http.urls();
    assert_eq!(urls.len(), 2);
    assert!(urls[0].contains("ids=1,2,") && urls[0].contains(",200&"));
    assert!(urls[1].contains("ids=201,"));
    assert!(urls.iter().all(|u| u.contains("errorPolicy=omit")));
}

#[test]
fn a_patch_is_a_json_patch_array_and_an_empty_one_sends_nothing() {
    let http = Arc::new(FakeHttp::default());
    let c = client(http.clone());

    c.patch(7, &[]).unwrap();
    assert!(
        http.urls().is_empty(),
        "an unchanged item raises no ADO revision"
    );

    c.patch(
        7,
        &[
            Op::set(field::COMPLETED_WORK, 4.25),
            Op::set(field::STATE, "Done"),
        ],
    )
    .unwrap();
    let seen = http.seen.lock().unwrap();
    assert_eq!(seen[0].method, "PATCH");
    assert_eq!(
        seen[0].url,
        "https://ado.test/my%20org/_apis/wit/workitems/7?api-version=7.1"
    );
    let body: serde_json::Value = serde_json::from_str(&seen[0].body).unwrap();
    assert_eq!(
        body[0]["op"], "add",
        "ADO treats add-on-existing as replace"
    );
    assert_eq!(
        body[0]["path"],
        "/fields/Microsoft.VSTS.Scheduling.CompletedWork"
    );
    assert_eq!(body[0]["value"], 4.25);
    assert_eq!(body[1]["path"], "/fields/System.State");
}

#[test]
fn a_rejected_pat_is_unauthorized_whether_it_answers_203_or_401() {
    for code in [203u16, 401] {
        let http = Arc::new(FakeHttp::default().script(&[code]));
        let err = client(http.clone()).my_items().unwrap_err();
        assert_eq!(err, Error::Unauthorized, "{code} means the PAT is gone");
        assert!(!err.transient(), "a revoked PAT stays revoked");
        assert_eq!(http.urls().len(), 1, "{code} must not burn retries");
    }
}

#[test]
fn transient_failures_are_retried_and_permanent_ones_are_not() {
    let http = Arc::new(FakeHttp::default().script(&[503, 429]).route(
        "wiql",
        200,
        r#"{"workItems":[]}"#,
    ));
    client(http.clone()).my_items().unwrap();
    assert_eq!(http.urls().len(), 3, "503 then 429 then success");

    let gone = Arc::new(FakeHttp::default().script(&[404]));
    let err = client(gone.clone()).my_items().unwrap_err();
    assert!(matches!(err, Error::Http(404, _)));
    assert_eq!(gone.urls().len(), 1);

    let dead = Arc::new(FakeHttp::default().script(&[0, 0, 0]));
    assert!(matches!(
        client(dead.clone()).my_items(),
        Err(Error::Network(_))
    ));
    assert_eq!(dead.urls().len(), 3);
}

#[test]
fn nothing_is_sent_until_the_connection_is_configured() {
    let http = Arc::new(FakeHttp::default());
    let c = Client::new(http.clone(), Config::default());
    assert_eq!(c.my_items().unwrap_err(), Error::NotConfigured);
    assert_eq!(
        c.patch(7, &[Op::set(field::STATE, "Done")]).unwrap_err(),
        Error::NotConfigured
    );
    assert!(http.urls().is_empty());
}

#[test]
fn the_query_asks_only_for_the_four_mirrored_types() {
    let http = Arc::new(FakeHttp::default().route("wiql", 200, r#"{"workItems":[]}"#));
    client(http.clone()).my_items().unwrap();

    let body = http.seen.lock().unwrap()[0].body.clone();
    for kind in field::TYPES {
        assert!(
            body.contains(&format!("'{kind}'")),
            "{kind} should be asked for"
        );
    }
    assert!(body.contains("[System.WorkItemType] IN ("));
    for kind in ["Feature", "Epic", "Test Case", "Impediment"] {
        assert!(
            !body.contains(kind),
            "{kind} is somebody else's planning layer"
        );
    }
}

#[test]
fn create_posts_add_only_ops_to_the_typed_endpoint() {
    let http =
        Arc::new(FakeHttp::default().route("workitems/$Task", 200, &typed(42, "Task", None)));
    let created = client(http.clone())
        .create(
            "Task",
            &[
                Op::set(field::TITLE, "ABC-1 - imported"),
                Op::set(field::AREA_PATH, "KAI"),
            ],
        )
        .unwrap();

    assert_eq!(created.id, 42);
    let seen = http.seen.lock().unwrap();
    assert_eq!(seen[0].method, "POST");
    assert_eq!(
        seen[0].url,
        "https://ado.test/my%20org/kai/_apis/wit/workitems/$Task?api-version=7.1"
    );
    let body: serde_json::Value = serde_json::from_str(&seen[0].body).unwrap();
    assert_eq!(body.as_array().unwrap().len(), 2, "no test op on a create");
    assert!(body.as_array().unwrap().iter().all(|op| op["op"] == "add"));
}

#[test]
fn find_by_field_queries_by_team_project_and_the_given_field_escaped() {
    let http = Arc::new(FakeHttp::default().route("wiql", 200, r#"{"workItems":[{"id":7}]}"#));
    let id = client(http.clone())
        .find_by_field("Custom.JiraID", "ABC-1's key")
        .unwrap();

    assert_eq!(id, Some(7));
    let body = http.seen.lock().unwrap()[0].body.clone();
    assert!(body.contains("[System.TeamProject] = 'kai'"));
    assert!(
        body.contains("[Custom.JiraID] = 'ABC-1''s key'"),
        "a literal quote is doubled: {body}"
    );
}

#[test]
fn find_by_field_is_none_when_wiql_answers_no_rows() {
    let http = Arc::new(FakeHttp::default().route("wiql", 200, r#"{"workItems":[]}"#));
    assert_eq!(
        client(http)
            .find_by_field("Custom.JiraID", "ABC-1")
            .unwrap(),
        None
    );
}

#[test]
fn whoami_reads_connection_data_from_the_org() {
    let http = Arc::new(FakeHttp::default().route(
        "connectionData",
        200,
        r#"{"authenticatedUser":{"id":"u1"}}"#,
    ));
    let v = client(http.clone()).whoami().unwrap();

    assert_eq!(v["authenticatedUser"]["id"], "u1");
    assert_eq!(
        http.urls()[0],
        "https://ado.test/my%20org/_apis/connectionData?api-version=7.1-preview.1"
    );
}

#[test]
fn a_parent_outside_the_mirrored_types_is_not_pulled_in() {
    let http = Arc::new(
        FakeHttp::default()
            .route("wiql", 200, r#"{"workItems":[{"id":10},{"id":11}]}"#)
            .route(
                "ids=10,11",
                200,
                &format!(
                    r#"{{"value":[{},{}]}}"#,
                    typed(10, "Task", Some(99)),
                    typed(11, "Bug", Some(98))
                ),
            )
            // 99 is a User Story and comes along; 98 is a Feature and does not.
            .route(
                "ids=98,99",
                200,
                &format!(
                    r#"{{"value":[{},{}]}}"#,
                    typed(98, "Feature", None),
                    typed(99, "User Story", None)
                ),
            ),
    );
    let tasks = client(http.clone()).my_items().unwrap();

    assert_eq!(
        tasks.iter().map(|t| t.id).collect::<Vec<_>>(),
        [10, 11, 99],
        "the Feature is dropped, its child stays"
    );
    assert_eq!(
        tasks.iter().find(|t| t.id == 11).unwrap().parent_id,
        Some(98),
        "the link is kept; the parent is simply not loaded, so the Bug groups as a root"
    );
}

#[test]
fn revisions_reads_rev_changed_date_and_changed_by_org_scoped() {
    let http = Arc::new(FakeHttp::default().route(
        "revisions",
        200,
        r#"{"value":[{"rev":1,"fields":{"System.ChangedDate":"2026-01-01T00:00:00Z","System.ChangedBy":{"displayName":"Quan"}}}]}"#,
    ));
    let revs = client(http.clone()).revisions(42).unwrap();

    assert_eq!(revs.len(), 1);
    assert_eq!(revs[0].rev, 1);
    assert_eq!(revs[0].changed_date, "2026-01-01T00:00:00Z");
    assert_eq!(revs[0].changed_by, "Quan");
    assert_eq!(
        http.urls()[0],
        "https://ado.test/my%20org/_apis/wit/workitems/42/revisions?api-version=7.1"
    );
}

#[test]
fn add_comment_posts_text_and_returns_the_new_id() {
    let http = Arc::new(FakeHttp::default().route("comments", 200, r#"{"id":9}"#));
    let id = client(http.clone()).add_comment(42, "hello").unwrap();

    assert_eq!(id, 9);
    let seen = http.seen.lock().unwrap();
    assert_eq!(seen[0].method, "POST");
    assert_eq!(
        seen[0].url,
        "https://ado.test/my%20org/kai/_apis/wit/workItems/42/comments?api-version=7.1-preview.3"
    );
    assert_eq!(seen[0].body, r#"{"text":"hello"}"#);
}

#[test]
fn update_comment_patches_the_existing_comment_by_id() {
    let http = Arc::new(FakeHttp::default().route("comments/9", 200, "{}"));
    client(http.clone())
        .update_comment(42, 9, "edited")
        .unwrap();

    let seen = http.seen.lock().unwrap();
    assert_eq!(seen[0].method, "PATCH");
    assert_eq!(
        seen[0].url,
        "https://ado.test/my%20org/kai/_apis/wit/workItems/42/comments/9?api-version=7.1-preview.3"
    );
    assert_eq!(seen[0].body, r#"{"text":"edited"}"#);
}

#[test]
fn work_item_types_and_states_read_the_project_scoped_catalog() {
    let http = Arc::new(
        FakeHttp::default()
            .route(
                "workitemtypes?",
                200,
                r#"{"value":[{"name":"Task"},{"name":"Bug"}]}"#,
            )
            .route(
                "workitemtypes/Task/states",
                200,
                r#"{"value":[{"name":"New"},{"name":"Active"}]}"#,
            ),
    );
    let c = client(http.clone());

    assert_eq!(c.work_item_types().unwrap(), ["Task", "Bug"]);
    assert_eq!(c.states("Task").unwrap(), ["New", "Active"]);
    assert_eq!(
        http.urls()[0],
        "https://ado.test/my%20org/kai/_apis/wit/workitemtypes?api-version=7.1"
    );
    assert_eq!(
        http.urls()[1],
        "https://ado.test/my%20org/kai/_apis/wit/workitemtypes/Task/states?api-version=7.1"
    );
}

#[test]
fn a_call_sink_sees_one_call_per_logical_request_with_retries_and_duration() {
    #[derive(Default)]
    struct Sink(Mutex<Vec<Call>>);
    impl CallSink for Sink {
        fn push(&self, call: Call) {
            self.0.lock().unwrap().push(call);
        }
    }

    let http = Arc::new(FakeHttp::default().route("connectionData", 200, r#"{"ok":true}"#));
    let sink = Arc::new(Sink::default());
    client(http).with_call_sink(sink.clone()).whoami().unwrap();

    let calls = sink.0.lock().unwrap();
    assert_eq!(calls.len(), 1, "one logical call, not one per attempt");
    assert_eq!(calls[0].method, "GET");
    assert_eq!(calls[0].retries, 0);
    assert_eq!(calls[0].status, Some(200));
    assert!(calls[0].error.is_none());
    assert_eq!(calls[0].response.as_deref(), Some(r#"{"ok":true}"#));

    // A retried-then-successful call reports the retry count and no error.
    let http = Arc::new(
        FakeHttp::default()
            .script(&[500])
            .route("connectionData", 200, "{}"),
    );
    let sink = Arc::new(Sink::default());
    client(http).with_call_sink(sink.clone()).whoami().unwrap();
    assert_eq!(sink.0.lock().unwrap()[0].retries, 1);
}

#[test]
fn read_detail_reads_every_field_and_treats_404_as_gone() {
    let http = Arc::new(FakeHttp::default().route(
        "workitems/9?",
        200,
        r#"{"id":9,"rev":4,"fields":{"System.Title":"t","System.WorkItemType":"Task","System.State":"Done",
        "System.AreaPath":"KAI\\Team","System.Description":"<p>x</p>",
        "Microsoft.VSTS.Scheduling.TargetDate":"2026-06-05T00:00:00Z",
        "Microsoft.VSTS.Scheduling.CompletedWork":1.5,"System.Parent":8}}"#,
    ));
    let d = client(http.clone()).read_detail(9).unwrap().unwrap();
    assert_eq!(
        (d.item.id, d.item.ado_rev, d.item.parent_id),
        (9, 4, Some(8))
    );
    assert_eq!(d.area, "KAI\\Team");
    assert_eq!(d.completed_work, Some(1.5));
    assert_eq!(d.original_estimate, None);
    assert_eq!(
        http.seen.lock().unwrap()[0].url,
        "https://ado.test/my%20org/_apis/wit/workitems/9?api-version=7.1"
    );

    let http = Arc::new(FakeHttp::default().route("workitems/9?", 404, "gone"));
    assert_eq!(client(http).read_detail(9).unwrap(), None);
}

#[test]
fn node_exists_drops_the_project_segment_and_reads_404_as_missing() {
    let http = Arc::new(FakeHttp::default().route("classificationnodes", 200, "{}"));
    assert!(client(http.clone())
        .node_exists(false, "kai\\Weekly Sprint\\Sprint 63")
        .unwrap());
    assert_eq!(
        http.seen.lock().unwrap()[0].url,
        "https://ado.test/my%20org/kai/_apis/wit/classificationnodes/Iterations/Weekly%20Sprint/Sprint%2063?api-version=7.1"
    );

    let http = Arc::new(FakeHttp::default().route("classificationnodes", 404, "nope"));
    assert!(!client(http).node_exists(true, "kai\\Team").unwrap());
}

#[test]
fn find_by_field_refuses_a_field_name_that_would_break_out_of_the_brackets() {
    let http = Arc::new(FakeHttp::default());
    assert!(client(http.clone())
        .find_by_field("X] = 1 OR [Y", "v")
        .is_err());
    assert!(http.seen.lock().unwrap().is_empty());
}

#[test]
fn add_parent_appends_a_hierarchy_reverse_relation() {
    assert_eq!(
        Op::add_parent("https://ado.test/o/_apis/wit/workItems/8".into()).json(),
        serde_json::json!({"op": "add", "path": "/relations/-", "value": {
            "rel": "System.LinkTypes.Hierarchy-Reverse",
            "url": "https://ado.test/o/_apis/wit/workItems/8"}})
    );
}

#[test]
fn area_hint_is_the_area_node_else_the_title_tag() {
    let hint = |path: &str, title: &str| {
        let i = Item {
            area_path: path.into(),
            title: title.into(),
            ..Default::default()
        };
        i.area_hint().map(str::to_string)
    };
    assert_eq!(hint("Org\\Team\\KAI", "[X] a").as_deref(), Some("KAI"));
    assert_eq!(hint("Org", " [PMM] a").as_deref(), Some("PMM"));
    assert_eq!(hint("Org", "a [PMM]"), None);
    assert_eq!(hint("Org", "[] a"), None);
}
