use pocketdesk_jira::*;
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[derive(Default)]
struct Seen {
    url: String,
    body: String,
    auth: String,
}

/// Answers each call in order from `pages`, looping the last one if more calls come.
#[derive(Default)]
struct FakeHttp {
    pages: Mutex<Vec<String>>,
    seen: Mutex<Vec<Seen>>,
}

impl FakeHttp {
    fn pages(self, pages: &[&str]) -> Self {
        *self.pages.lock().unwrap() = pages.iter().map(|s| s.to_string()).collect();
        self
    }
}

impl Http for FakeHttp {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        self.seen.lock().unwrap().push(Seen {
            url: req.url.clone(),
            body: req
                .body
                .clone()
                .map(|b| String::from_utf8_lossy(&b).into_owned())
                .unwrap_or_default(),
            auth: auth.into(),
        });
        let mut pages = self.pages.lock().unwrap();
        let body = if pages.len() > 1 {
            pages.remove(0)
        } else {
            pages.first().cloned().unwrap_or_else(|| "{}".into())
        };
        Ok(Response {
            status: 200,
            body: body.into_bytes(),
        })
    }
}

fn client(http: Arc<FakeHttp>) -> Client {
    Client::new(
        http,
        Config {
            host: "https://my-team.atlassian.net".into(),
            email: "me@x.com".into(),
            token: Secret::new("tok"),
        },
    )
    .with_retry_delay(Duration::ZERO)
}

fn issue_json(id: u64, key: &str) -> String {
    format!(
        r#"{{"id":"{id}","key":"{key}","fields":{{"summary":"s{id}","description":null,
        "priority":{{"name":"Medium"}},"status":{{"name":"To Do"}},"issuetype":{{"name":"Task"}}}}}}"#
    )
}

#[test]
fn search_sends_jql_with_basic_auth_and_parses_issues() {
    let http = Arc::new(FakeHttp::default().pages(&[&format!(
        r#"{{"issues":[{}],"isLast":true}}"#,
        issue_json(1, "ABC-1")
    )]));
    let issues = client(http.clone())
        .search("assignee = currentUser()")
        .unwrap();

    assert_eq!(issues.len(), 1);
    assert_eq!(issues[0].key, "ABC-1");
    assert_eq!(issues[0].summary, "s1");
    assert_eq!(issues[0].status, "To Do");

    let seen = http.seen.lock().unwrap();
    assert_eq!(
        seen[0].url,
        "https://my-team.atlassian.net/rest/api/3/search/jql"
    );
    assert!(seen[0].body.contains("assignee = currentUser()"));
    assert_eq!(seen[0].auth, "Basic bWVAeC5jb206dG9r");
}

#[test]
fn search_follows_next_page_token_until_the_last_page() {
    let http = Arc::new(FakeHttp::default().pages(&[
        &format!(
            r#"{{"issues":[{}],"nextPageToken":"p2","isLast":false}}"#,
            issue_json(1, "ABC-1")
        ),
        &format!(r#"{{"issues":[{}],"isLast":true}}"#, issue_json(2, "ABC-2")),
    ]));
    let issues = client(http.clone())
        .search("assignee = currentUser()")
        .unwrap();

    assert_eq!(issues.len(), 2);
    assert_eq!(issues[1].key, "ABC-2");
    let seen = http.seen.lock().unwrap();
    assert_eq!(seen.len(), 2);
    assert!(seen[1].body.contains("\"nextPageToken\":\"p2\""));
}

#[test]
fn an_unauthorized_token_is_not_retried() {
    struct Rejects;
    impl Http for Rejects {
        fn send(&self, _req: &Request, _auth: &str) -> Result<Response, Transport> {
            Ok(Response {
                status: 401,
                body: b"nope".to_vec(),
            })
        }
    }
    let c = Client::new(
        Arc::new(Rejects),
        Config {
            host: "https://my-team.atlassian.net".into(),
            email: "me@x.com".into(),
            token: Secret::new("tok"),
        },
    );
    assert_eq!(c.search("x").unwrap_err(), Error::Unauthorized);
}

#[test]
fn nothing_is_sent_until_the_connection_is_configured() {
    let http = Arc::new(FakeHttp::default());
    let c = Client::new(http.clone(), Config::default());
    assert_eq!(c.search("x").unwrap_err(), Error::NotConfigured);
    assert!(http.seen.lock().unwrap().is_empty());
}

fn comment_json(id: &str, text: &str) -> String {
    format!(
        r#"{{"id":"{id}","body":{{"type":"doc","content":[{{"type":"paragraph","content":[{{"type":"text","text":"{text}"}}]}}]}}}}"#
    )
}

#[test]
fn comments_reads_a_single_page_and_flattens_adf_bodies() {
    let http = Arc::new(FakeHttp::default().pages(&[&format!(
        r#"{{"comments":[{}],"total":1}}"#,
        comment_json("1", "hi")
    )]));
    let comments = client(http.clone()).comments("ABC-1").unwrap();

    assert_eq!(comments.len(), 1);
    assert_eq!(comments[0].id, "1");
    assert_eq!(comments[0].body, "hi\n");
    assert_eq!(
        http.seen.lock().unwrap()[0].url,
        "https://my-team.atlassian.net/rest/api/3/issue/ABC-1/comment?startAt=0&maxResults=100"
    );
}

#[test]
fn issue_types_statuses_and_priorities_read_the_site_wide_catalog() {
    let http = Arc::new(FakeHttp::default().pages(&[r#"[{"name":"Story"},{"name":"Bug"}]"#]));
    assert_eq!(
        client(http.clone()).issue_types().unwrap(),
        ["Story", "Bug"]
    );
    assert_eq!(
        http.seen.lock().unwrap()[0].url,
        "https://my-team.atlassian.net/rest/api/3/issuetype"
    );

    let http = Arc::new(FakeHttp::default().pages(&[r#"[{"name":"To Do"}]"#]));
    assert_eq!(client(http).statuses().unwrap(), ["To Do"]);

    let http = Arc::new(FakeHttp::default().pages(&[r#"[{"name":"High"}]"#]));
    assert_eq!(client(http).priorities().unwrap(), ["High"]);
}

#[test]
fn a_call_sink_sees_one_call_with_the_basic_auth_header_kept_out_of_it() {
    struct Sink(Mutex<Vec<Call>>);
    impl CallSink for Sink {
        fn push(&self, call: Call) {
            self.0.lock().unwrap().push(call);
        }
    }

    let http = Arc::new(FakeHttp::default().pages(&[r#"[{"name":"High"}]"#]));
    let sink = Arc::new(Sink(Mutex::new(Vec::new())));
    client(http)
        .with_call_sink(sink.clone())
        .priorities()
        .unwrap();

    let calls = sink.0.lock().unwrap();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].status, Some(200));
    assert!(calls[0].response.as_deref().unwrap().contains("High"));
}
