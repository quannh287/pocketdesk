use pocketdesk_app::*;
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::mpsc::UnboundedReceiver;

struct Counter {
    rev: u64,
    n: Arc<Mutex<u32>>,
}

impl Module for Counter {
    fn name(&self) -> &str {
        "focus"
    }
    fn snapshot(&self) -> (u64, Value) {
        (self.rev, json!({ "n": *self.n.lock().unwrap() }))
    }
    fn tier(&self, action: &str, _args: &Value) -> Option<Tier> {
        match action {
            "peek" => Some(Tier::Read),
            "inc" | "fail" => Some(Tier::Low),
            "wipe" => Some(Tier::High),
            "reveal" => Some(Tier::Top),
            _ => None,
        }
    }
    fn tick(&mut self, now_ms: i64) -> bool {
        self.rev += 1;
        now_ms > 0
    }
    fn command<'a>(
        &'a mut self,
        action: &'a str,
        _: &'a Value,
    ) -> BoxFuture<'a, Result<(), AckError>> {
        Box::pin(async move {
            if action == "fail" {
                return Err(AckError::Failed);
            }
            self.rev += 1;
            *self.n.lock().unwrap() += 1;
            Ok(())
        })
    }
}

enum Answer {
    Yes,
    No,
    Never,
}

struct Human(Answer);

impl Approver for Human {
    fn approve<'a>(&'a self, _: &'a ApprovalRequest) -> BoxFuture<'a, bool> {
        Box::pin(async move {
            match self.0 {
                Answer::Yes => true,
                Answer::No => false,
                Answer::Never => {
                    tokio::time::sleep(Duration::from_secs(3600)).await;
                    true
                }
            }
        })
    }
}

struct Fixture {
    app: App,
    rx: UnboundedReceiver<String>,
    audit: Arc<MemoryAudit>,
    n: Arc<Mutex<u32>>,
}

fn fixture(answer: Answer) -> Fixture {
    let audit = Arc::new(MemoryAudit::default());
    let (mut app, rx) = App::new(Box::new(Human(answer)), audit.clone());
    let n = Arc::new(Mutex::new(0));
    app.register(Box::new(Counter {
        rev: 1,
        n: n.clone(),
    }));
    Fixture { app, rx, audit, n }
}

fn dev() -> Principal {
    Principal::Device("phone".into())
}

async fn run(f: &mut Fixture, who: &Principal, action: &str) -> Result<(), AckError> {
    f.app
        .dispatch(who, "focus", action, &json!({"secret": "hunter2"}))
        .await
}

#[tokio::test]
async fn tick_announces_only_modules_that_changed() {
    let mut f = fixture(Answer::Yes);
    f.app.tick(0);
    assert!(f.rx.try_recv().is_err());
    f.app.tick(1);
    assert_eq!(f.rx.try_recv().as_deref(), Ok("focus"));
}

#[tokio::test]
async fn local_user_runs_every_tier_without_approval() {
    let mut f = fixture(Answer::No);
    for a in ["peek", "inc", "wipe", "reveal"] {
        assert_eq!(run(&mut f, &Principal::LocalUser, a).await, Ok(()), "{a}");
    }
}

#[tokio::test]
async fn device_without_grant_is_denied_and_state_is_untouched() {
    let mut f = fixture(Answer::Yes);
    assert_eq!(run(&mut f, &dev(), "inc").await, Err(AckError::Denied));
    assert_eq!(*f.n.lock().unwrap(), 0);
    assert_eq!(f.audit.entries()[0].outcome, Outcome::Denied("no grant"));
    assert!(f.rx.try_recv().is_err(), "denied commands must not notify");
}

#[tokio::test]
async fn grants_by_tier_and_by_command() {
    let mut f = fixture(Answer::Yes);
    f.app.grants.set(dev(), Grant::tiers([Tier::Low]));
    assert_eq!(run(&mut f, &dev(), "inc").await, Ok(()));
    assert_eq!(run(&mut f, &dev(), "wipe").await, Err(AckError::Denied));

    f.app
        .grants
        .set(dev(), Grant::default().command("focus", "wipe"));
    assert_eq!(run(&mut f, &dev(), "wipe").await, Ok(()));
    assert_eq!(run(&mut f, &dev(), "inc").await, Err(AckError::Denied));

    f.app.grants.revoke(&dev());
    assert_eq!(run(&mut f, &dev(), "wipe").await, Err(AckError::Denied));
}

#[tokio::test]
async fn high_and_top_need_a_human() {
    let all = Grant::tiers([Tier::Low, Tier::High, Tier::Top]);

    let mut f = fixture(Answer::Yes);
    f.app.grants.set(dev(), all.clone());
    assert_eq!(run(&mut f, &dev(), "wipe").await, Ok(()));
    assert_eq!(run(&mut f, &dev(), "reveal").await, Ok(()));

    let mut f = fixture(Answer::No);
    f.app.grants.set(dev(), all);
    assert_eq!(run(&mut f, &dev(), "wipe").await, Err(AckError::Denied));
    assert_eq!(*f.n.lock().unwrap(), 0);
    assert_eq!(f.audit.entries()[0].outcome, Outcome::Rejected);
}

#[tokio::test]
async fn an_unattended_grant_skips_the_dialog_for_high_but_never_for_top() {
    // Answer::No would refuse anything that still reaches the person.
    let mut f = fixture(Answer::No);
    f.app.grants.set(
        dev(),
        Grant::tiers([Tier::Low, Tier::High, Tier::Top]).unattended(),
    );
    assert_eq!(run(&mut f, &dev(), "wipe").await, Ok(()));
    assert_eq!(run(&mut f, &dev(), "reveal").await, Err(AckError::Denied));
}

#[tokio::test(start_paused = true)]
async fn unanswered_approval_expires() {
    let mut f = fixture(Answer::Never);
    f.app.grants.set(dev(), Grant::tiers([Tier::High]));
    assert_eq!(run(&mut f, &dev(), "wipe").await, Err(AckError::Expired));
    assert_eq!(f.audit.entries()[0].outcome, Outcome::Expired);
}

#[tokio::test]
async fn unknown_module_action_and_module_failure() {
    let mut f = fixture(Answer::Yes);
    f.app.grants.set(dev(), Grant::tiers([Tier::Low]));
    assert_eq!(run(&mut f, &dev(), "nope").await, Err(AckError::Unknown));
    assert_eq!(
        f.app.dispatch(&dev(), "ghost", "inc", &Value::Null).await,
        Err(AckError::Unknown)
    );
    assert_eq!(run(&mut f, &dev(), "fail").await, Err(AckError::Failed));
    let outcomes: Vec<_> = f.audit.entries().into_iter().map(|e| e.outcome).collect();
    assert_eq!(
        outcomes,
        [Outcome::Unknown, Outcome::Unknown, Outcome::Failed]
    );
}

#[tokio::test]
async fn success_notifies_and_every_attempt_is_audited_without_args() {
    let mut f = fixture(Answer::Yes);
    f.app.grants.set(dev(), Grant::tiers([Tier::Low]));
    run(&mut f, &dev(), "inc").await.unwrap();
    assert_eq!(f.rx.try_recv().as_deref(), Ok("focus"));
    let e = &f.audit.entries()[0];
    assert_eq!(
        (&e.principal, e.module.as_str(), e.action.as_str()),
        (&dev(), "focus", "inc")
    );
    assert!(!format!("{e:?}").contains("hunter2"));
    f.app.notify("focus");
    assert_eq!(f.rx.try_recv().as_deref(), Ok("focus"));
}

#[tokio::test(start_paused = true)]
async fn over_the_session_denied_then_granted_and_resend_applies_once() {
    use pocketdesk_protocol::Message;
    use pocketdesk_session::{run_client, ClientInfo, Host};
    use tokio::io::duplex;
    use tokio::sync::mpsc::unbounded_channel as chan;

    let mut f = fixture(Answer::Yes);
    f.app
        .grants
        .set(Principal::Device("peer".into()), Grant::tiers([Tier::Low]));
    let audit = f.audit.clone();
    let n = f.n.clone();
    let mut host = Host::new(f.app, "h", "n");
    let mut updates = f.rx;

    let (a, b) = duplex(8192);
    let h = tokio::spawn(async move { host.serve(a, "peer", &mut updates).await });
    let (out, mut out_rx) = chan();
    let (ev_tx, mut ev) = chan();
    let info = ClientInfo {
        id: "x".into(),
        name: "n".into(),
        panel: pocketdesk_protocol::Panel {
            w: 1,
            h: 1,
            scale: 1.0,
        },
        features: vec!["focus".into()],
    };
    let c = tokio::spawn(async move { run_client(b, &info, &mut out_rx, &ev_tx).await });
    let cmd = |id: &str, action: &str| Message::Cmd {
        id: id.into(),
        module: "focus".into(),
        action: action.into(),
        args: Value::Null,
    };

    ev.recv().await; // welcome
    ev.recv().await; // snapshot
    out.send(cmd("c1", "wipe")).unwrap();
    assert!(matches!(
        ev.recv().await,
        Some(Message::Ack {
            ok: false,
            error: Some(AckError::Denied),
            ..
        })
    ));
    out.send(cmd("c2", "inc")).unwrap();
    assert!(matches!(
        ev.recv().await,
        Some(Message::Ack { ok: true, .. })
    ));
    assert!(matches!(
        ev.recv().await,
        Some(Message::Snapshot { rev: 2, .. })
    ));
    out.send(cmd("c2", "inc")).unwrap();
    assert!(matches!(
        ev.recv().await,
        Some(Message::Ack { ok: true, .. })
    ));
    assert_eq!(*n.lock().unwrap(), 1);
    assert_eq!(
        audit.entries().len(),
        2,
        "the resend must not be audited or applied again"
    );
    drop(out);
    c.await.unwrap().unwrap();
    h.await.unwrap().unwrap();
}

/// Modules must stay reachable only through `app`: they may not depend on transport or adapters.
#[test]
fn module_crates_do_not_depend_on_infrastructure() {
    let root = format!("{}/..", env!("CARGO_MANIFEST_DIR"));
    let forbidden = ["session", "transport-", "ffi", "mcp", "cli"];
    for module in ["focus", "vault", "control"] {
        let toml = std::fs::read_to_string(format!("{root}/{module}/Cargo.toml")).unwrap();
        for f in forbidden {
            assert!(
                !toml.contains(&format!("pocketdesk-{f}")),
                "{module} depends on {f}"
            );
        }
    }
}

/// `ado` is infrastructure, not a module (docs/architecture.md): it is injected into the host,
/// so the dependency rule runs the other way and nothing from the module side may leak in.
#[test]
fn ado_stays_standalone_infrastructure() {
    let toml = std::fs::read_to_string(format!("{}/../ado/Cargo.toml", env!("CARGO_MANIFEST_DIR")))
        .unwrap();
    // Every in-workspace dependency is a path dependency; the package's own name is not one.
    assert!(
        !toml.contains("path = \"../"),
        "ado depends on another crate in this workspace"
    );
}

#[tokio::test(start_paused = true)]
async fn a_shared_app_stays_free_while_a_person_decides() {
    let mut f = fixture(Answer::Never);
    f.app.grants.set(dev(), Grant::tiers([Tier::High]));
    let app = Arc::new(tokio::sync::Mutex::new(f.app));
    let other = app.clone();
    let waiting = tokio::spawn(async move {
        let grant = |a: &App| a.grants.of(&dev());
        dispatch_shared(&other, &dev(), "focus", "wipe", &Value::Null, &grant).await
    });
    tokio::task::yield_now().await;
    app.try_lock()
        .expect("the open dialog holds the lock")
        .dispatch(&Principal::LocalUser, "focus", "inc", &Value::Null)
        .await
        .unwrap();
    assert_eq!(waiting.await.unwrap(), Err(AckError::Expired));
    assert_eq!(*f.n.lock().unwrap(), 1);
}
