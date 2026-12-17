//! The one test that reaches the real Azure DevOps. Ignored by default: CI has no token, and
//! nobody should need a network to run the suite.
//!
//! Read-only by construction — `my_items` only ever sends POST /wiql and GET /workitems — and
//! the assertion below is what proves it. Run with:
//!
//! ```text
//! ADO_ORG=… ADO_PROJECT=… AZURE_DEVOPS_PAT=… cargo test -p pocketdesk-host --test ado_live -- --ignored --nocapture
//! ```
//!
//! The PAT is read from the environment and never written anywhere.

#![cfg(feature = "ado")]

use pocketdesk_ado::{Client, Config, Http, Request, Response, Secret, Transport};
use pocketdesk_host::UreqHttp;
use std::sync::{Arc, Mutex};

/// Wraps the real transport and records every method and URL, so the test can prove the pull
/// wrote nothing.
struct Watched {
    inner: Arc<dyn Http>,
    seen: Mutex<Vec<(String, String)>>,
}

impl Http for Watched {
    fn send(&self, req: &Request, auth: &str) -> Result<Response, Transport> {
        self.seen
            .lock()
            .unwrap()
            .push((req.method.to_string(), req.url.clone()));
        self.inner.send(req, auth)
    }
}

#[test]
#[ignore = "needs a real ADO org and PAT"]
fn a_real_pull_reads_the_sprint_and_changes_nothing() {
    let pat = std::env::var("AZURE_DEVOPS_PAT").expect("AZURE_DEVOPS_PAT");
    let watched = Arc::new(Watched {
        inner: UreqHttp::shared(),
        seen: Mutex::new(Vec::new()),
    });
    let c = Client::new(
        watched.clone(),
        Config {
            org: std::env::var("ADO_ORG").expect("ADO_ORG"),
            project: std::env::var("ADO_PROJECT").expect("ADO_PROJECT"),
            team: std::env::var("ADO_TEAM").unwrap_or_default(),
            pat: Secret::new(pat),
            ..Config::default()
        },
    );

    let items = c.my_items().expect("the pull should succeed");
    println!("{} work item(s) in the current sprint", items.len());
    for i in items.iter().take(10) {
        println!(
            "  {} [{}] {} · {}h · {}",
            i.id, i.state, i.title, i.completed_work, i.iteration
        );
    }

    let seen = watched.seen.lock().unwrap();
    assert!(!seen.is_empty(), "something should have been sent");
    for (method, url) in seen.iter() {
        assert!(
            method == "GET" || (method == "POST" && url.contains("/wiql")),
            "a pull must not write: {method} {url}"
        );
    }
    println!("{} request(s), none of them a write", seen.len());
}

/// The Keychain path, on a throwaway account so the host's own identity item is never touched.
#[test]
#[ignore = "touches the login keychain"]
fn a_secret_survives_a_round_trip_through_the_keychain() {
    use pocketdesk_host::{store, KeyStore};
    let keys = KeyStore::Keychain("pocketdesk-test-scratch");
    let account = "pocketdesk-test-scratch";
    assert!(
        store::write_secret(keys, account, "hunter2").unwrap(),
        "the keystore should take it on macOS"
    );
    assert_eq!(
        store::read_secret(keys, account).as_deref(),
        Some("hunter2")
    );
    store::delete_secret(keys, account);
    assert_eq!(
        store::read_secret(keys, account),
        None,
        "clearing removes it"
    );
}

/// Reads the PAT the app stores, to prove the Keychain item the shipped build looks for is the
/// one that is there. Prints nothing but its length.
#[test]
#[ignore = "reads the real login keychain"]
fn the_shipped_pat_account_is_readable() {
    use pocketdesk_host::{store, KeyStore};
    let pat = store::read_secret(KeyStore::Keychain(store::ACCOUNT), store::PAT_ACCOUNT);
    println!("ado-pat: {} ký tự", pat.as_deref().map_or(0, str::len));
    assert!(pat.is_some_and(|p| !p.is_empty()), "no PAT under ado-pat");
}
