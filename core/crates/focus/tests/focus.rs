use pocketdesk_app::{
    App, ApprovalRequest, Approver, BoxFuture, Grant, MemoryAudit, Module, Principal, Tier,
};
use pocketdesk_focus::*;
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

fn item(id: u64, state: &str, priority: u32, parent: Option<u64>) -> WorkItem {
    WorkItem {
        id,
        title: format!("t{id}"),
        kind: "Task".into(),
        state: state.into(),
        priority,
        completed_work: 0.0,
        iteration: "KAI\\Sprint 42".into(),
        parent_id: parent,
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

fn clock() -> (Arc<AtomicI64>, Clock) {
    let t = Arc::new(AtomicI64::new(1_000));
    let c = t.clone();
    (t, Arc::new(move || c.load(Ordering::SeqCst)))
}

/// 99 is a PBI with children 10, 11; 50 is a lone task; 7 points at a parent that is not loaded.
fn tasks() -> Vec<WorkItem> {
    vec![
        item(99, "New", 2, None),
        item(11, "Active", 3, Some(99)),
        item(10, "New", 2, Some(99)),
        item(50, "New", 1, None),
        item(7, "New", 2, Some(404)),
    ]
}

fn module() -> (Arc<AtomicI64>, FocusModule) {
    let (t, c) = clock();
    let mut m = FocusModule::new(c);
    m.apply(tasks());
    (t, m)
}

async fn run(m: &mut FocusModule, action: &str, args: Value) -> Result<(), AckError> {
    m.command(action, &args).await
}

fn state(m: &FocusModule) -> Value {
    m.snapshot().1
}

#[test]
fn sort_is_active_then_priority_then_id() {
    let sorted = sorted_for_focus(vec![
        item(10, "New", 2, None),
        item(99, "New", 2, None),
        item(11, "Active", 3, None),
    ]);
    assert_eq!(
        sorted.iter().map(|t| t.id).collect::<Vec<_>>(),
        [11, 10, 99]
    );
}

#[test]
fn roots_include_items_whose_parent_is_missing() {
    let t = tasks();
    let ids: Vec<_> = roots(&t).iter().map(|r| r.id).collect();
    assert_eq!(ids, [99, 50, 7]);
    assert_eq!(children_of(&t, 99).len(), 2);
}

/// A parent whose children are all done draws as a leaf row in both apps; selecting it must focus.
#[tokio::test]
async fn parent_with_only_done_children_can_be_focused() {
    let (_t, mut m) = module();
    run(&mut m, "completeTask", json!({"taskId": 10, "on": true}))
        .await
        .unwrap();
    run(&mut m, "completeTask", json!({"taskId": 11, "on": true}))
        .await
        .unwrap();
    run(&mut m, "toggleSelected", json!({"taskId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", json!({})).await.unwrap();
    assert_eq!(m.current_id(), Some(99));
}

/// A sync that marks the only selected task done leaves no selection, so the apps hide Start.
#[tokio::test]
async fn sync_drops_a_selection_that_went_done() {
    let (_t, mut m) = module();
    let mut sel = tasks();
    sel[3].state = "Done".into();
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    m.apply(sel);
    assert_eq!(state(&m)["selected"], json!([]));
}

#[test]
fn groups_hold_selected_children_and_lone_roots_stand_for_themselves() {
    let t = tasks();
    let sel = [11, 50, 99].into_iter().collect();
    let g = focus_groups(&t, &sel);
    assert_eq!(
        g.len(),
        2,
        "the PBI 99 itself is not selected; only its child 11 is"
    );
    assert_eq!(
        (
            g[0].id,
            g[0].parent.map(|p| p.id),
            g[0].items.iter().map(|i| i.id).collect::<Vec<_>>()
        ),
        (99, Some(99), vec![11])
    );
    assert_eq!((g[1].id, g[1].parent.is_none()), (50, true));
}

#[test]
fn toggling_a_group_selects_then_clears_all_children() {
    let t = tasks();
    let mut sel = Default::default();
    toggle_group(&t, &mut sel, 99);
    assert_eq!(sel.iter().copied().collect::<Vec<_>>(), [10, 11]);
    toggle_group(&t, &mut sel, 99);
    assert!(sel.is_empty());
}

#[tokio::test]
async fn apply_drops_stale_selection_and_moves_current() {
    let (_, mut m) = module();
    run(&mut m, "toggleSelected", json!({"taskId": 11}))
        .await
        .unwrap();
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert_eq!(m.current_id(), Some(11));
    m.apply(vec![item(50, "New", 1, None)]);
    assert_eq!(state(&m)["selected"], json!([50]));
    assert_eq!(m.current_id(), Some(50));
}

#[tokio::test]
async fn start_needs_a_selection_then_sets_first_task_and_clears_done() {
    let (_, mut m) = module();
    assert_eq!(
        run(&mut m, "startFocus", Value::Null).await,
        Err(AckError::Failed)
    );
    run(&mut m, "toggleGroup", json!({"groupId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    let s = state(&m);
    assert_eq!(
        (
            s["currentId"].clone(),
            s["isFocusing"].clone(),
            s["isRunning"].clone()
        ),
        (json!(11), json!(true), json!(true))
    );
    assert_eq!(s["endsAt"], json!(1_000 + FOCUS_MS));
}

#[tokio::test]
async fn done_advances_and_selecting_a_done_task_reopens_it() {
    let (_, mut m) = module();
    run(&mut m, "toggleGroup", json!({"groupId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    run(&mut m, "taskDone", json!({"taskId": 11}))
        .await
        .unwrap();
    assert_eq!(
        (state(&m)["currentId"].clone(), state(&m)["done"].clone()),
        (json!(10), json!([11]))
    );
    run(&mut m, "selectTask", json!({"taskId": 11}))
        .await
        .unwrap();
    assert_eq!(
        (state(&m)["currentId"].clone(), state(&m)["done"].clone()),
        (json!(11), json!([]))
    );
    run(&mut m, "taskDone", json!({"taskId": 11}))
        .await
        .unwrap();
    run(&mut m, "taskDone", json!({"taskId": 10}))
        .await
        .unwrap();
    assert_eq!(state(&m)["currentId"], Value::Null, "everything done");
}

#[tokio::test]
async fn stopping_focus_completes_the_tasks_done_in_the_session() {
    let (_, mut m) = module();
    run(&mut m, "toggleGroup", json!({"groupId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    run(&mut m, "taskDone", json!({"taskId": 11}))
        .await
        .unwrap();
    run(&mut m, "stopFocus", Value::Null).await.unwrap();
    let s = state(&m);
    let t = s["tasks"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["id"] == 11)
        .unwrap()
        .clone();
    assert_eq!(
        (t["state"].clone(), t["rev"].clone()),
        (json!("Done"), json!(1))
    );
    assert_eq!(
        (s["selected"].clone(), s["done"].clone()),
        (json!([10]), json!([]))
    );
}

#[tokio::test]
async fn bad_args_and_unknown_ids_are_reported_without_changing_state() {
    let (_, mut m) = module();
    let rev = m.snapshot().0;
    assert_eq!(
        run(&mut m, "selectTask", json!({})).await,
        Err(AckError::BadArgs)
    );
    assert_eq!(
        run(&mut m, "selectMode", json!({"mode": "x"})).await,
        Err(AckError::BadArgs)
    );
    assert_eq!(
        run(&mut m, "toggleSelected", json!({"taskId": 12345})).await,
        Err(AckError::Unknown)
    );
    assert_eq!(
        run(&mut m, "selectTask", json!({"taskId": 10})).await,
        Err(AckError::Unknown),
        "not selected"
    );
    assert_eq!(
        run(&mut m, "bogus", Value::Null).await,
        Err(AckError::Unknown)
    );
    assert_eq!(
        run(&mut m, "pause", Value::Null).await,
        Err(AckError::Failed),
        "not focusing"
    );
    assert_eq!(m.snapshot().0, rev);
}

#[tokio::test]
async fn rev_grows_only_on_real_changes() {
    let (_, mut m) = module();
    let r0 = m.snapshot().0;
    run(&mut m, "selectMode", json!({"mode": "pomodoro"}))
        .await
        .unwrap();
    assert_eq!(m.snapshot().0, r0, "same mode is a no-op");
    run(&mut m, "selectMode", json!({"mode": "timer"}))
        .await
        .unwrap();
    assert_eq!(m.snapshot().0, r0 + 1);
}

#[tokio::test]
async fn tick_credits_a_pomodoro_to_the_current_task() {
    let (_, mut m) = module();
    m.set_overtime_ms(OVERTIME_MS);
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert!(!m.tick(1_000 + FOCUS_MS - 1));
    assert!(m.tick(1_000 + FOCUS_MS));
    let s = state(&m);
    assert_eq!(
        (
            s["phase"].clone(),
            s["overtime"].clone(),
            s["pomodoros"].clone()
        ),
        (json!("focus"), json!(true), json!({"50": 1})),
        "the round is credited at 25:00 but the clock keeps counting up"
    );

    assert!(m.tick(1_000 + FOCUS_MS + OVERTIME_MS));
    let s = state(&m);
    assert_eq!(
        (
            s["phase"].clone(),
            s["overtime"].clone(),
            s["pomodoros"].clone()
        ),
        (json!("shortBreak"), json!(false), json!({"50": 1})),
        "the grace runs out and the break starts once"
    );
}

#[tokio::test]
async fn ticker_sleeps_until_the_round_ends_and_not_at_all_when_idle() {
    let (_, mut m) = module();
    assert_eq!(m.next_tick(), None, "idle: nothing to wake for");
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert_eq!(m.next_tick(), Some(1_000 + FOCUS_MS));
    run(&mut m, "pause", Value::Null).await.unwrap();
    assert_eq!(m.next_tick(), None, "paused: nothing to wake for");

    let (mut app, _rx) = App::new(Box::new(Yes), Arc::new(MemoryAudit::default()));
    assert_eq!(app.next_wake(0), None);
    let (_, mut m) = module();
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    app.register(Box::new(m));
    assert_eq!(
        app.next_wake(1_000),
        Some(pocketdesk_app::MAX_NAP),
        "capped"
    );
    assert_eq!(
        app.next_wake(1_000 + FOCUS_MS - 200),
        Some(std::time::Duration::from_millis(200))
    );
    assert_eq!(
        app.next_wake(1_000 + FOCUS_MS + 5),
        Some(std::time::Duration::ZERO),
        "overdue wakes at once"
    );
}

#[tokio::test]
async fn snapshot_matches_the_shared_vector() {
    let (_, mut m) = module();
    run(&mut m, "toggleGroup", json!({"groupId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    m.set_synced(900);
    let path = format!(
        "{}/../../testvectors/focus_state.json",
        env!("CARGO_MANIFEST_DIR")
    );
    let expected: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
    assert_eq!(state(&m), expected);
    assert!(
        state(&m).get("collapsed").is_none(),
        "collapsed stays in the UI"
    );
}

struct Yes;
impl Approver for Yes {
    fn approve<'a>(&'a self, _: &'a ApprovalRequest) -> BoxFuture<'a, bool> {
        Box::pin(async { true })
    }
}

#[tokio::test]
async fn through_the_command_bus_grants_decide() {
    let (_, m) = module();
    let (mut app, mut rx) = App::new(Box::new(Yes), Arc::new(MemoryAudit::default()));
    app.register(Box::new(m));
    let phone = Principal::Device("phone".into());
    let args = json!({"taskId": 50});

    assert_eq!(
        app.dispatch(&phone, "focus", "toggleSelected", &args).await,
        Err(AckError::Denied)
    );
    app.grants.set(phone.clone(), Grant::tiers([Tier::Low]));
    assert_eq!(
        app.dispatch(&phone, "focus", "toggleSelected", &args).await,
        Ok(())
    );
    assert_eq!(rx.try_recv().as_deref(), Ok("focus"));
    assert_eq!(app.snapshot("focus").unwrap().1["selected"], json!([50]));
}

#[tokio::test]
async fn todo_add_edit_complete_delete() {
    let (_, c) = clock();
    let mut m = FocusModule::new(c);
    run(&mut m, "addTask", json!({"title": "  write docs  "}))
        .await
        .unwrap();
    run(
        &mut m,
        "addTask",
        json!({"title": "outline", "parentId": 1, "priority": 1}),
    )
    .await
    .unwrap();
    let s = state(&m);
    assert_eq!(s["tasks"][0]["title"], "write docs");
    assert_eq!(
        (
            s["tasks"][1]["id"].clone(),
            s["tasks"][1]["parentId"].clone(),
            s["tasks"][1]["priority"].clone()
        ),
        (json!(2), json!(1), json!(1))
    );

    run(
        &mut m,
        "editTask",
        json!({"taskId": 2, "title": "outline v2", "priority": 3}),
    )
    .await
    .unwrap();
    assert_eq!(state(&m)["tasks"][1]["title"], "outline v2");

    run(&mut m, "toggleGroup", json!({"groupId": 1}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert_eq!(m.current_id(), Some(2));
    run(&mut m, "completeTask", json!({"taskId": 2, "on": true}))
        .await
        .unwrap();
    let s = state(&m);
    assert_eq!(
        (
            s["tasks"][1]["state"].clone(),
            s["selected"].clone(),
            s["currentId"].clone()
        ),
        (json!("Done"), json!([]), Value::Null)
    );
    run(&mut m, "completeTask", json!({"taskId": 2, "on": false}))
        .await
        .unwrap();
    assert_eq!(state(&m)["tasks"][1]["state"], "New");

    run(&mut m, "deleteTask", json!({"taskId": 1}))
        .await
        .unwrap();
    assert_eq!(state(&m)["tasks"], json!([]), "children go with the parent");
}

#[tokio::test]
async fn todo_validation_leaves_state_alone() {
    let (_, c) = clock();
    let mut m = FocusModule::new(c);
    let rev = m.snapshot().0;
    for (a, args, err) in [
        ("addTask", json!({}), AckError::BadArgs),
        ("addTask", json!({"title": "   "}), AckError::BadArgs),
        (
            "addTask",
            json!({"title": "x", "priority": 9}),
            AckError::BadArgs,
        ),
        (
            "addTask",
            json!({"title": "x", "parentId": 77}),
            AckError::Unknown,
        ),
        ("editTask", json!({"taskId": 1}), AckError::BadArgs),
        (
            "editTask",
            json!({"taskId": 1, "state": "  "}),
            AckError::BadArgs,
        ),
        (
            "editTask",
            json!({"taskId": 1, "title": "y"}),
            AckError::Unknown,
        ),
        ("completeTask", json!({"taskId": 1}), AckError::BadArgs),
        ("deleteTask", json!({"taskId": 1}), AckError::Unknown),
    ] {
        assert_eq!(run(&mut m, a, args).await, Err(err), "{a}");
    }
    assert_eq!(m.snapshot().0, rev);
    assert_eq!(m.tier("deleteTask", &Value::Null), Some(Tier::High));
    assert_eq!(m.tier("addTask", &Value::Null), Some(Tier::Low));
    let ops = |a: &str| json!({"ops": [{"action": a, "args": {}}]});
    assert_eq!(m.tier("batch", &ops("editTask")), Some(Tier::Low));
    assert_eq!(m.tier("batch", &ops("deleteTask")), Some(Tier::High));
}

#[tokio::test]
async fn deleting_the_current_task_moves_on_and_new_ids_do_not_collide() {
    let (_, mut m) = module();
    run(&mut m, "toggleGroup", json!({"groupId": 99}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    run(&mut m, "deleteTask", json!({"taskId": 11}))
        .await
        .unwrap();
    assert_eq!(m.current_id(), Some(10));
    run(&mut m, "addTask", json!({"title": "new"}))
        .await
        .unwrap();
    assert_eq!(
        state(&m)["tasks"].as_array().unwrap().last().unwrap()["id"],
        json!(100),
        "a new id never collides with an applied one"
    );
}

#[tokio::test]
async fn save_and_restore_round_trip() {
    let (_, c) = clock();
    let mut a = FocusModule::new(c.clone());
    run(&mut a, "addTask", json!({"title": "one"}))
        .await
        .unwrap();
    run(&mut a, "addTask", json!({"title": "two"}))
        .await
        .unwrap();
    run(&mut a, "toggleSelected", json!({"taskId": 2}))
        .await
        .unwrap();
    let saved = a.persisted();

    let mut b = FocusModule::new(c);
    assert!(b.restore(&saved));
    assert_eq!(state(&b)["tasks"], state(&a)["tasks"]);
    assert_eq!(state(&b)["selected"], json!([2]));
    run(&mut b, "addTask", json!({"title": "three"}))
        .await
        .unwrap();
    assert_eq!(state(&b)["tasks"][2]["id"], json!(3));
    assert!(!b.restore(&json!({"nope": 1})));
}

#[tokio::test]
async fn a_write_based_on_a_stale_rev_is_refused() {
    let (_, mut m) = module();
    run(
        &mut m,
        "editTask",
        json!({"taskId": 50, "title": "mac", "rev": 0}),
    )
    .await
    .unwrap();
    let rev = state(&m)["tasks"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["id"] == 50)
        .unwrap()["rev"]
        .clone();
    assert_eq!(rev, json!(1));
    for (action, args) in [
        (
            "editTask",
            json!({"taskId": 50, "title": "phone", "rev": 0}),
        ),
        ("completeTask", json!({"taskId": 50, "on": true, "rev": 0})),
        ("deleteTask", json!({"taskId": 50, "rev": 0})),
    ] {
        assert_eq!(
            run(&mut m, action, args).await,
            Err(AckError::Conflict),
            "{action}"
        );
    }
    assert_eq!(
        run(
            &mut m,
            "editTask",
            json!({"taskId": 50, "rev": "1", "title": "x"})
        )
        .await,
        Err(AckError::BadArgs)
    );
    run(
        &mut m,
        "completeTask",
        json!({"taskId": 50, "on": true, "rev": 1}),
    )
    .await
    .unwrap();
    run(
        &mut m,
        "editTask",
        json!({"taskId": 50, "title": "no rev, local caller"}),
    )
    .await
    .unwrap();
}

#[tokio::test]
async fn notes_and_estimate_are_set_cleared_and_validated() {
    let (_, c) = clock();
    let mut m = FocusModule::new(c);
    run(
        &mut m,
        "addTask",
        json!({"title": "a", "notes": " see spec ", "estimate": 1.5}),
    )
    .await
    .unwrap();
    let t = &state(&m)["tasks"][0];
    assert_eq!(
        (t["notes"].clone(), t["estimate"].clone(), t["rev"].clone()),
        (json!("see spec"), json!(1.5), json!(0))
    );

    run(
        &mut m,
        "editTask",
        json!({"taskId": 1, "notes": "", "estimate": null, "rev": 0}),
    )
    .await
    .unwrap();
    let t = &state(&m)["tasks"][0];
    assert!(
        t.get("notes").is_none() && t.get("estimate").is_none(),
        "empty notes and no estimate are left out"
    );
    assert_eq!(t["rev"], json!(1));

    for args in [
        json!({"taskId": 1, "estimate": 0}),
        json!({"taskId": 1, "estimate": -1}),
        json!({"taskId": 1, "estimate": "2"}),
        json!({"taskId": 1, "notes": 5}),
        json!({"taskId": 1, "notes": "x".repeat(10_001)}),
    ] {
        assert_eq!(
            run(&mut m, "editTask", args.clone()).await,
            Err(AckError::BadArgs),
            "{args}"
        );
    }
}

#[tokio::test]
async fn parent_is_moved_cleared_and_kept_to_two_levels() {
    let (_, c) = clock();
    let mut m = FocusModule::new(c);
    for t in ["a", "b", "c"] {
        run(&mut m, "addTask", json!({"title": t})).await.unwrap();
    }
    run(&mut m, "editTask", json!({"taskId": 2, "parentId": 1}))
        .await
        .unwrap();
    assert_eq!(state(&m)["tasks"][1]["parentId"], json!(1));

    for (args, err) in [
        (json!({"taskId": 3, "parentId": 2}), AckError::BadArgs),
        (json!({"taskId": 1, "parentId": 3}), AckError::BadArgs),
        (json!({"taskId": 3, "parentId": 3}), AckError::BadArgs),
        (json!({"taskId": 3, "parentId": 9}), AckError::Unknown),
    ] {
        assert_eq!(
            run(&mut m, "editTask", args.clone()).await,
            Err(err),
            "{args}"
        );
    }
    assert_eq!(
        run(&mut m, "addTask", json!({"title": "d", "parentId": 2})).await,
        Err(AckError::BadArgs)
    );

    run(&mut m, "editTask", json!({"taskId": 2, "parentId": null}))
        .await
        .unwrap();
    assert!(state(&m)["tasks"][1].get("parentId").is_none());
}

#[test]
fn saves_from_before_notes_estimate_and_planned_on_still_load() {
    let (_, c) = clock();
    let mut m = FocusModule::new(c);
    let old = json!({"tasks": [{"id": 1, "title": "old", "type": "Task", "state": "New", "priority": 2,
        "completedWork": 0.0, "iteration": "", "rev": 0}], "nextId": 2, "selected": [], "pomodoros": {}});
    assert!(m.restore(&old));
    assert_eq!(m.tasks()[0].planned_on, None);
}

#[tokio::test]
async fn planned_on_is_set_cleared_and_shape_checked() {
    let (_, mut m) = module();
    let day = |m: &FocusModule, id: u64| {
        m.tasks()
            .iter()
            .find(|t| t.id == id)
            .unwrap()
            .planned_on
            .clone()
    };
    // The day alone is enough to edit; no other field has to come with it.
    assert_eq!(
        run(
            &mut m,
            "editTask",
            json!({"taskId": 50, "plannedOn": "2026-12-11"})
        )
        .await,
        Ok(())
    );
    assert_eq!(day(&m, 50), Some("2026-12-11".into()));
    assert!(state(&m)["tasks"]
        .as_array()
        .unwrap()
        .iter()
        .any(|t| t["plannedOn"] == json!("2026-12-11")));
    assert_eq!(
        run(&mut m, "editTask", json!({"taskId": 50, "plannedOn": null})).await,
        Ok(())
    );
    assert_eq!(day(&m, 50), None, "null clears the day");

    for bad in [
        json!("2026-13-01"),
        json!("2026-12-32"),
        json!("2026-12-1"),
        json!("11/12/2026"),
        json!("hôm nay"),
        json!(20261211),
    ] {
        assert_eq!(
            run(&mut m, "editTask", json!({"taskId": 50, "plannedOn": bad})).await,
            Err(AckError::BadArgs),
            "{bad}"
        );
    }

    run(
        &mut m,
        "addTask",
        json!({"title": "họp", "plannedOn": "2026-12-12"}),
    )
    .await
    .unwrap();
    let added = m.tasks().last().unwrap();
    assert_eq!(added.planned_on, Some("2026-12-12".into()));
}

fn worked(m: &FocusModule, id: u64) -> f64 {
    m.tasks()
        .iter()
        .find(|t| t.id == id)
        .unwrap()
        .completed_work
}

#[tokio::test]
async fn focus_time_goes_to_the_task_that_was_current() {
    let (t, mut m) = module();
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "toggleSelected", json!({"taskId": 11}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert_eq!(m.current_id(), Some(11));

    t.store(1_000 + 600_000, Ordering::SeqCst);
    run(&mut m, "selectTask", json!({"taskId": 50}))
        .await
        .unwrap();
    assert_eq!(
        worked(&m, 11),
        600_000.0 / 3_600_000.0,
        "10 minutes on 11 before switching"
    );

    t.store(1_000 + 900_000, Ordering::SeqCst);
    run(&mut m, "pause", Value::Null).await.unwrap();
    t.store(1_000 + 9_000_000, Ordering::SeqCst);
    run(&mut m, "resume", Value::Null).await.unwrap();
    assert_eq!(
        worked(&m, 50),
        300_000.0 / 3_600_000.0,
        "paused time is not credited"
    );

    let rev = m.tasks().iter().find(|t| t.id == 50).unwrap().rev;
    assert_eq!(rev, 0, "crediting time does not make a client's rev stale");
}

#[tokio::test]
async fn a_late_tick_credits_only_up_to_the_end_of_the_round() {
    let (_, mut m) = module();
    m.set_overtime_ms(OVERTIME_MS);
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "startFocus", Value::Null).await.unwrap();
    assert!(
        m.tick(1_000 + FOCUS_MS + 3 * 3_600_000),
        "phone woke three hours late"
    );
    assert_eq!(worked(&m, 50), FOCUS_MS as f64 / 3_600_000.0);
    assert!(
        m.tick(1_000 + FOCUS_MS + 3 * 3_600_000),
        "the grace is long past"
    );
    assert_eq!(
        worked(&m, 50),
        (FOCUS_MS + OVERTIME_MS) as f64 / 3_600_000.0,
        "the sleep credits the grace at most, not three hours"
    );
    assert!(m.tick(1_000 + FOCUS_MS + 4 * 3_600_000), "the break ends");
    assert_eq!(
        worked(&m, 50),
        (FOCUS_MS + OVERTIME_MS) as f64 / 3_600_000.0,
        "the break is not credited"
    );
}

#[tokio::test]
async fn batch_moves_many_tasks_and_bumps_rev_once() {
    let (_, mut m) = module();
    let rev = m.snapshot().0;
    assert_eq!(
        run(
            &mut m,
            "batch",
            json!({"ops": [
                {"action": "editTask", "args": {"taskId": 50, "priority": 4}},
                {"action": "editTask", "args": {"taskId": 99, "priority": 1}},
                {"action": "completeTask", "args": {"taskId": 10, "on": true}},
                {"action": "addTask", "args": {"title": "họp", "priority": 3}},
            ]})
        )
        .await,
        Ok(())
    );
    let s = state(&m);
    let task = |id: u64| {
        s["tasks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|t| t["id"] == json!(id))
            .unwrap()
            .clone()
    };
    assert_eq!(task(50)["priority"], json!(4));
    assert_eq!(task(99)["priority"], json!(1));
    assert_eq!(task(10)["state"], json!("Done"));
    assert_eq!(s["tasks"].as_array().unwrap().len(), 6, "addTask ran too");
    assert_eq!(m.snapshot().0, rev + 1, "one batch, one rev");
}

#[tokio::test]
async fn a_failed_op_rolls_the_whole_batch_back() {
    let (_, mut m) = module();
    let before = state(&m);
    let rev = m.snapshot().0;
    for (ops, err) in [
        (
            json!([
                {"action": "editTask", "args": {"taskId": 50, "priority": 4}},
                {"action": "editTask", "args": {"taskId": 99, "priority": 1, "rev": 7}},
            ]),
            AckError::Conflict,
        ),
        (
            json!([
                {"action": "editTask", "args": {"taskId": 50, "priority": 4}},
                {"action": "editTask", "args": {"taskId": 404, "priority": 1}},
            ]),
            AckError::Unknown,
        ),
        (
            // Only actions `tier` accounts for; anything else would skip its confirmation.
            json!([
                {"action": "editTask", "args": {"taskId": 50, "priority": 4}},
                {"action": "startFocus", "args": {}},
            ]),
            AckError::BadArgs,
        ),
        (
            json!([
                {"action": "deleteTask", "args": {"taskId": 50}},
                {"action": "deleteTask", "args": {"taskId": 404}},
            ]),
            AckError::Unknown,
        ),
    ] {
        assert_eq!(run(&mut m, "batch", json!({ "ops": ops })).await, Err(err));
        assert_eq!(state(&m), before, "nothing applied");
        assert_eq!(m.snapshot().0, rev, "a refused batch bumps no rev");
    }
}

#[tokio::test]
async fn batch_wants_a_list_and_caps_its_length() {
    let (_, mut m) = module();
    let op = json!({"action": "editTask", "args": {"taskId": 50, "priority": 4}});
    assert_eq!(
        run(&mut m, "batch", json!({"ops": "editTask"})).await,
        Err(AckError::BadArgs)
    );
    assert_eq!(
        run(&mut m, "batch", json!({"ops": vec![op; 51]})).await,
        Err(AckError::BadArgs)
    );
    assert_eq!(run(&mut m, "batch", json!({"ops": []})).await, Ok(()));
}

#[tokio::test]
async fn sprint_name_is_trimmed_capped_persisted_and_validated() {
    let (_c, mut m) = module();
    run(&mut m, "setSprint", json!({"name": "  Sprint 24 "}))
        .await
        .unwrap();
    assert_eq!(state(&m)["sprintName"], "Sprint 24");
    let (_c2, mut m2) = module();
    assert!(m2.restore(&m.persisted()));
    assert_eq!(state(&m2)["sprintName"], "Sprint 24");
    run(&mut m, "setSprint", json!({"name": "x".repeat(100)}))
        .await
        .unwrap();
    assert_eq!(state(&m)["sprintName"].as_str().unwrap().len(), 40);
    run(&mut m, "setSprint", json!({"name": ""})).await.unwrap();
    assert!(
        state(&m).get("sprintName").is_none(),
        "empty name is left out"
    );
    assert!(matches!(
        run(&mut m, "setSprint", json!({"name": 5})).await,
        Err(AckError::BadArgs)
    ));
}

#[tokio::test]
async fn set_timer_changes_the_clock_rules_and_survives_a_restart() {
    let (_, mut m) = module();
    assert_eq!(
        (
            state(&m)["overtimeMin"].clone(),
            state(&m)["autoNext"].clone()
        ),
        (json!(0), json!(true))
    );
    run(
        &mut m,
        "setTimer",
        json!({"overtimeMinutes": 5, "autoNext": false}),
    )
    .await
    .unwrap();
    assert_eq!(
        (
            state(&m)["overtimeMin"].clone(),
            state(&m)["autoNext"].clone()
        ),
        (json!(5), json!(false))
    );
    assert!(run(&mut m, "setTimer", json!({"overtimeMinutes": 31}))
        .await
        .is_err());
    assert!(run(&mut m, "setTimer", json!({"autoNext": "x"}))
        .await
        .is_err());

    let (_, mut m2) = module();
    assert!(m2.restore(&m.persisted()));
    assert_eq!(
        (
            state(&m2)["overtimeMin"].clone(),
            state(&m2)["autoNext"].clone()
        ),
        (json!(5), json!(false))
    );
}

#[tokio::test]
async fn edit_task_mirrors_any_source_state() {
    let (_, mut m) = module();
    run(&mut m, "toggleSelected", json!({"taskId": 50}))
        .await
        .unwrap();
    run(&mut m, "selectTask", json!({"taskId": 50}))
        .await
        .unwrap();

    run(
        &mut m,
        "editTask",
        json!({"taskId": 50, "state": "In Progress"}),
    )
    .await
    .unwrap();
    let t = |m: &FocusModule, id: u64| {
        state(m)["tasks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|t| t["id"] == id)
            .cloned()
            .unwrap()
    };
    assert_eq!(
        t(&m, 50)["state"],
        "In Progress",
        "a state outside Done/New round-trips"
    );
    assert_eq!(
        state(&m)["selected"],
        json!([50]),
        "still active, still selected"
    );

    // A done state has to drop the task from the selection, like completeTask does.
    run(&mut m, "editTask", json!({"taskId": 50, "state": "Closed"}))
        .await
        .unwrap();
    assert_eq!(state(&m)["selected"], json!([]));
    assert_ne!(state(&m)["currentId"], json!(50));

    assert_eq!(
        run(
            &mut m,
            "editTask",
            json!({"taskId": 50, "state": "x".repeat(41)})
        )
        .await,
        Err(AckError::BadArgs),
        "an overlong state is refused"
    );
}
