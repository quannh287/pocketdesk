//! The sync seam: what a pull may overwrite, what it must keep, and who may call it.

use pocketdesk_app::{App, ApprovalRequest, Approver, BoxFuture, MemoryAudit, Module, Principal};
use pocketdesk_focus::*;
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

const NOW: i64 = 1_700_000_000_000;

fn ado(id: u64, state: &str, hours: f64) -> WorkItem {
    WorkItem {
        id,
        title: format!("ado {id}"),
        kind: "Task".into(),
        state: state.into(),
        priority: 2,
        completed_work: hours,
        iteration: "KAI\\Sprint 90".into(),
        parent_id: None,
        notes: String::new(),
        estimate: None,
        planned_on: None,
        area: None,
        area_hint: None,
        rev: 0,
        ado: None,
        ado_rev: 0,
    }
}

fn module() -> FocusModule {
    FocusModule::new(Arc::new(|| NOW))
}

async fn run(m: &mut FocusModule, action: &str, args: Value) -> Result<(), AckError> {
    m.command(action, &args).await
}

fn task(m: &FocusModule, id: u64) -> &WorkItem {
    m.tasks().iter().find(|t| t.id == id).unwrap()
}

struct No;
impl Approver for No {
    fn approve<'a>(&'a self, _: &'a ApprovalRequest) -> BoxFuture<'a, bool> {
        Box::pin(async { false })
    }
}

#[tokio::test]
async fn a_pull_keeps_what_focus_owns_and_never_touches_a_hand_made_task() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "New", 0.0)]}),
    )
    .await
    .unwrap();
    run(&mut m, "addTask", json!({"title": "mine"}))
        .await
        .unwrap();
    let mine = task(&m, 101).id;
    run(
        &mut m,
        "editTask",
        json!({"taskId": 100, "plannedOn": "2026-12-11", "notes": "n", "estimate": 3.0}),
    )
    .await
    .unwrap();
    run(
        &mut m,
        "setCompletedWork",
        json!({"taskId": 100, "hours": 2.5}),
    )
    .await
    .unwrap();

    // The same item comes back renamed, moved on and with ADO's own hours.
    let mut again = ado(100, "Active", 1.0);
    again.title = "renamed".into();
    again.priority = 1;
    run(&mut m, "applySync", json!({"tasks": [again]}))
        .await
        .unwrap();

    let t = task(&m, 100);
    assert_eq!(
        (t.title.as_str(), t.state.as_str(), t.priority),
        ("renamed", "Active", 1)
    );
    assert_eq!(t.completed_work, 2.5, "ADO does not own the measured hours");
    assert_eq!(t.planned_on.as_deref(), Some("2026-12-11"));
    assert_eq!(t.notes, "n");
    assert_eq!(t.estimate, Some(3.0));
    let link = t.ado.as_ref().unwrap();
    assert_eq!(
        (link.remote_work, link.remote_state.as_str()),
        (1.0, "Active")
    );
    assert_eq!(link.pushed_work, 0.0, "a pull never settles anything");
    assert_eq!(
        task(&m, mine).ado,
        None,
        "a hand-made task stays out of sync"
    );
}

#[tokio::test]
async fn a_pending_priority_edit_survives_a_pull_and_a_settled_one_does_not() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "Active", 0.0)]}),
    )
    .await
    .unwrap();
    assert_eq!(task(&m, 100).priority, 2, "both start equal to ADO's");

    // The person raises the priority locally, waiting to push it.
    run(&mut m, "editTask", json!({"taskId": 100, "priority": 1}))
        .await
        .unwrap();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "Active", 0.0)]}),
    )
    .await
    .unwrap();
    assert_eq!(
        task(&m, 100).priority,
        1,
        "a pull must not overwrite an edit still waiting to push"
    );
    let pending = m.ado_pending();
    let row = pending.iter().find(|r| r["id"] == json!(100)).unwrap();
    assert_eq!(
        (row["priority"].clone(), row["remotePriority"].clone()),
        (json!(1), json!(2)),
        "the sheet shows both sides of the edit waiting to push"
    );

    // ADO settles on a third value of its own; nothing was pushed, so the pull still waits.
    let mut moved = ado(100, "Active", 0.0);
    moved.priority = 3;
    run(&mut m, "applySync", json!({"tasks": [moved]}))
        .await
        .unwrap();
    assert_eq!(
        task(&m, 100).priority,
        1,
        "still pending, so a second pull does not fold in ADO's own change either"
    );

    // Pushing the edit settles it; the next pull then adopts ADO's value cleanly.
    run(
        &mut m,
        "applyPush",
        json!({"taskId": 100, "pushedWork": 0.0, "remoteWork": 0.0, "priority": 1, "remoteRev": 7}),
    )
    .await
    .unwrap();
    assert!(!m.ado_pending().iter().any(|r| r["id"] == json!(100)));
    let mut again = ado(100, "Active", 0.0);
    again.priority = 4;
    run(&mut m, "applySync", json!({"tasks": [again]}))
        .await
        .unwrap();
    assert_eq!(task(&m, 100).priority, 4, "settled, so the next pull wins");
}

#[tokio::test]
async fn ids_never_collide_with_ado() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(4242, "New", 0.0)]}),
    )
    .await
    .unwrap();
    run(&mut m, "addTask", json!({"title": "mine"}))
        .await
        .unwrap();
    assert_eq!(m.tasks().last().unwrap().id, 4243);
}

#[tokio::test]
async fn a_task_that_falls_out_of_the_query_goes_only_once_it_owes_nothing() {
    let mut m = module();
    let items = json!({"tasks": [ado(100, "New", 0.0), ado(200, "New", 0.0)]});
    run(&mut m, "applySync", items).await.unwrap();
    run(
        &mut m,
        "setCompletedWork",
        json!({"taskId": 200, "hours": 1.5}),
    )
    .await
    .unwrap();

    run(&mut m, "applySync", json!({"tasks": []}))
        .await
        .unwrap();
    assert!(m.tasks().iter().all(|t| t.id != 100), "settled and gone");
    assert_eq!(
        task(&m, 200).completed_work,
        1.5,
        "unsettled hours are not dropped"
    );

    run(
        &mut m,
        "applyPush",
        json!({"taskId": 200, "pushedWork": 1.5, "remoteWork": 1.5}),
    )
    .await
    .unwrap();
    run(&mut m, "applySync", json!({"tasks": []}))
        .await
        .unwrap();
    assert!(m.tasks().is_empty(), "nothing left to write, so it may go");
}

#[tokio::test]
async fn pending_rows_are_the_hours_and_states_ado_has_not_seen() {
    let mut m = module();
    let items = json!({"tasks": [ado(100, "New", 2.0), ado(200, "Active", 0.0)]});
    run(&mut m, "applySync", items).await.unwrap();
    assert_eq!(
        m.ado_pending(),
        Vec::<Value>::new(),
        "a fresh pull owes nothing"
    );

    run(
        &mut m,
        "setCompletedWork",
        json!({"taskId": 100, "hours": 3.42}),
    )
    .await
    .unwrap();
    run(&mut m, "completeTask", json!({"taskId": 200, "on": true}))
        .await
        .unwrap();

    let p = m.ado_pending();
    assert_eq!(p.len(), 2);
    assert_eq!(p[0]["measured"], json!(3.42));
    assert_eq!(p[0]["remoteWork"], json!(2.0));
    assert_eq!(
        p[0]["targetWork"],
        json!(3.42),
        "ADO's own hours are where Focus started counting"
    );
    assert_eq!(
        (p[1]["state"].clone(), p[1]["remoteState"].clone()),
        (json!("Done"), json!("Active"))
    );
}

#[tokio::test]
async fn a_push_forgives_the_rounding_it_was_told_to_forgive() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "New", 2.0)]}),
    )
    .await
    .unwrap();
    run(
        &mut m,
        "setCompletedWork",
        json!({"taskId": 100, "hours": 3.42}),
    )
    .await
    .unwrap();
    // 5.0 went to ADO, but the proposal was built on 3.42 measured, so 0.42h is forgiven.
    run(
        &mut m,
        "applyPush",
        json!({"taskId": 100, "pushedWork": 3.42, "remoteWork": 5.0, "state": "Done"}),
    )
    .await
    .unwrap();
    assert_eq!(m.ado_pending(), Vec::<Value>::new());
    assert_eq!(task(&m, 100).state, "Done");

    // A replayed commit must not re-open hours already written.
    run(
        &mut m,
        "applyPush",
        json!({"taskId": 100, "pushedWork": 1.0, "remoteWork": 5.0}),
    )
    .await
    .unwrap();
    assert_eq!(task(&m, 100).ado.as_ref().unwrap().pushed_work, 3.42);
}

#[tokio::test]
async fn a_failed_sync_leaves_the_tasks_and_shows_the_reason() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "New", 0.0)]}),
    )
    .await
    .unwrap();
    run(&mut m, "applySync", json!({"error": "PAT hết hạn"}))
        .await
        .unwrap();
    let s = m.snapshot().1;
    assert_eq!(s["error"], "PAT hết hạn");
    assert_eq!(s["tasks"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn a_hand_typed_hour_bumps_rev_so_a_stale_write_loses() {
    let mut m = module();
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "New", 0.0)]}),
    )
    .await
    .unwrap();
    let rev = task(&m, 100).rev;
    run(
        &mut m,
        "setCompletedWork",
        json!({"taskId": 100, "hours": 1.0, "rev": rev}),
    )
    .await
    .unwrap();
    assert_eq!(task(&m, 100).rev, rev + 1);
    assert_eq!(
        run(
            &mut m,
            "setCompletedWork",
            json!({"taskId": 100, "hours": 2.0, "rev": rev})
        )
        .await,
        Err(AckError::Conflict)
    );
    assert_eq!(
        run(
            &mut m,
            "setCompletedWork",
            json!({"taskId": 100, "hours": -1.0})
        )
        .await,
        Err(AckError::BadArgs)
    );
}

#[tokio::test]
async fn the_sync_seam_is_not_a_client_action() {
    let (mut app, _rx) = App::new(Box::new(No), Arc::new(MemoryAudit::default()));
    app.register(Box::new(module()));
    let phone = Principal::Device("phone".into());
    app.grants.set(
        phone.clone(),
        pocketdesk_app::Grant::tiers([
            pocketdesk_app::Tier::Read,
            pocketdesk_app::Tier::Low,
            pocketdesk_app::Tier::High,
            pocketdesk_app::Tier::Top,
        ]),
    );
    for action in ["applySync", "applyPush"] {
        assert_eq!(
            app.dispatch(&phone, "focus", action, &json!({"tasks": []}))
                .await,
            Err(AckError::Denied),
            "{action} always reaches a person, and this one says no"
        );
    }
    assert_eq!(
        app.dispatch(
            &Principal::LocalUser,
            "focus",
            "applySync",
            &json!({"tasks": []})
        )
        .await,
        Ok(())
    );
}

#[tokio::test]
async fn focus_time_lands_on_the_task_and_shows_up_as_owed() {
    let t = Arc::new(AtomicI64::new(NOW));
    let c = t.clone();
    let mut m = FocusModule::new(Arc::new(move || c.load(Ordering::SeqCst)));
    run(
        &mut m,
        "applySync",
        json!({"tasks": [ado(100, "Active", 1.0)]}),
    )
    .await
    .unwrap();
    run(&mut m, "toggleSelected", json!({"taskId": 100}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    t.store(NOW + 1_800_000, Ordering::SeqCst);
    run(&mut m, "pause", Value::Null).await.unwrap();

    assert_eq!(
        task(&m, 100).completed_work,
        1.5,
        "half an hour on top of ADO's one"
    );
    assert_eq!(m.ado_pending()[0]["targetWork"], json!(1.5));
}

#[tokio::test]
async fn project_time_reaches_ado_only_through_the_task_it_is_given_to() {
    let t = Arc::new(AtomicI64::new(NOW));
    let clock = t.clone();
    let mut m = FocusModule::new(Arc::new(move || clock.load(Ordering::SeqCst)));
    let mut sync = ado(100, "Done", 1.0);
    sync.area_hint = Some("KAI".into());
    let area = json!({"name": "KAI", "place": "office", "match": "KAI"});
    run(&mut m, "addArea", area).await.unwrap();
    run(&mut m, "applySync", json!({"tasks": [sync]}))
        .await
        .unwrap();
    let mut args = json!({"areaId": 1, "day": "2026-12-22"});
    run(&mut m, "startArea", args.clone()).await.unwrap();
    t.store(NOW + 1_800_000, Ordering::SeqCst);
    run(&mut m, "stopFocus", Value::Null).await.unwrap();
    assert_eq!(m.ado_pending(), Vec::<Value>::new());

    // A task already finished may still take the time.
    args["taskId"] = json!(100);
    run(&mut m, "assignTime", args).await.unwrap();
    assert_eq!(m.ado_pending()[0]["targetWork"], json!(1.5));
}
