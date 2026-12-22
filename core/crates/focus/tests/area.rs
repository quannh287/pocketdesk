//! Areas, office hours and habits (ADR 0030, ADR 0031).
use pocketdesk_app::Module;
use pocketdesk_focus::*;
use pocketdesk_protocol::AckError;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

const MIN: i64 = 60_000;
const DAY: &str = "2026-12-22";

fn module() -> (Arc<AtomicI64>, FocusModule) {
    let t = Arc::new(AtomicI64::new(1_000));
    let c = t.clone();
    (
        t,
        FocusModule::new(Arc::new(move || c.load(Ordering::SeqCst))),
    )
}

async fn run(m: &mut FocusModule, action: &str, args: Value) -> Result<(), AckError> {
    m.command(action, &args).await
}

async fn ok(m: &mut FocusModule, action: &str, args: Value) {
    assert_eq!(
        run(m, action, args.clone()).await,
        Ok(()),
        "{action} {args}"
    );
}

fn state(m: &FocusModule) -> Value {
    m.snapshot().1
}

fn synced(id: u64, parent: Option<u64>, hint: Option<&str>) -> Value {
    json!({"id": id, "title": format!("t{id}"), "type": "Task", "state": "New", "priority": 2,
        "completedWork": 0.0, "iteration": "S", "parentId": parent, "areaHint": hint})
}

async fn sync(m: &mut FocusModule, tasks: Vec<Value>) {
    ok(m, "applySync", json!({ "tasks": tasks })).await;
}

#[tokio::test]
async fn area_is_the_choice_then_the_hint_then_the_parent() {
    let (_t, mut m) = module();
    sync(
        &mut m,
        vec![
            synced(10, None, Some("kai")),
            synced(11, Some(10), None),
            synced(12, Some(10), Some("LAI")),
            synced(13, None, None),
        ],
    )
    .await;
    assert_eq!(
        state(&m)["taskAreas"],
        json!({}),
        "a hint alone makes no area"
    );

    ok(
        &mut m,
        "addArea",
        json!({"name": "Kai", "place": "office", "match": "KAI"}),
    )
    .await;
    ok(
        &mut m,
        "addArea",
        json!({"name": "Lai", "place": "office", "match": "LAI"}),
    )
    .await;
    assert_eq!(state(&m)["taskAreas"], json!({"10": 1, "11": 1, "12": 2}));

    ok(&mut m, "editTask", json!({"taskId": 11, "area": 2})).await;
    ok(&mut m, "editTask", json!({"taskId": 12, "area": 0})).await;
    // ADO moved item 10; the two choices above must survive the sync, the automatic one must not.
    sync(
        &mut m,
        vec![
            synced(10, None, Some("LAI")),
            synced(11, Some(10), None),
            synced(12, Some(10), Some("LAI")),
            synced(13, None, None),
        ],
    )
    .await;
    assert_eq!(state(&m)["taskAreas"], json!({"10": 2, "11": 2}));

    ok(&mut m, "editTask", json!({"taskId": 12, "area": null})).await;
    assert_eq!(state(&m)["taskAreas"]["12"], 2);
    assert_eq!(
        run(&mut m, "editTask", json!({"taskId": 12, "area": 9})).await,
        Err(AckError::Unknown)
    );
}

#[tokio::test]
async fn a_parent_cycle_from_ado_does_not_hang() {
    let (_t, mut m) = module();
    sync(
        &mut m,
        vec![synced(1, Some(2), None), synced(2, Some(1), None)],
    )
    .await;
    assert_eq!(state(&m)["taskAreas"], json!({}));
}

#[tokio::test]
async fn bad_areas_and_hours_are_refused() {
    let (_t, mut m) = module();
    ok(
        &mut m,
        "addArea",
        json!({"name": "KAI", "place": "office", "match": "KAI"}),
    )
    .await;
    for (action, args) in [
        ("addArea", json!({"name": " ", "place": "office"})),
        ("addArea", json!({"name": "x", "place": "moon"})),
        (
            "addArea",
            json!({"name": "x", "place": "home", "match": "kai"}),
        ),
        (
            "addArea",
            json!({"name": "x", "place": "home", "habit": {"days": [], "unit": "time", "target": 5}}),
        ),
        (
            "addArea",
            json!({"name": "x", "place": "home", "habit": {"days": [8], "unit": "time", "target": 5}}),
        ),
        (
            "addArea",
            json!({"name": "x", "place": "home", "habit": {"days": [1], "unit": "time", "target": 0}}),
        ),
        (
            "setOfficeHours",
            json!({"days": [1], "from": "17:00", "to": "08:00"}),
        ),
        (
            "setOfficeHours",
            json!({"days": [1], "from": "8:00", "to": "17:00"}),
        ),
        (
            "setOfficeHours",
            json!({"days": [1], "from": "08:00", "to": "24:00"}),
        ),
        ("logHabit", json!({"areaId": 1, "day": DAY, "done": true})),
    ] {
        assert_eq!(
            run(&mut m, action, args.clone()).await,
            Err(AckError::BadArgs),
            "{action} {args}"
        );
    }
    // Keeping its own match is not a clash.
    ok(
        &mut m,
        "editArea",
        json!({"areaId": 1, "match": "KAI", "name": "Kai"}),
    )
    .await;
    ok(
        &mut m,
        "setOfficeHours",
        json!({"days": [1, 2], "from": "09:00", "to": "18:00"}),
    )
    .await;

    let (_t, mut again) = module();
    assert!(again.restore(&m.persisted()));
    assert_eq!(state(&again)["areas"], state(&m)["areas"]);
    assert_eq!(state(&again)["officeHours"]["to"], "18:00");
}

/// Parking the running task must stop crediting it: those hours can be pushed to ADO.
#[tokio::test]
async fn a_parked_task_stops_earning_time() {
    let (t, mut m) = module();
    ok(&mut m, "addTask", json!({"title": "a"})).await;
    ok(&mut m, "addTask", json!({"title": "b"})).await;
    ok(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    ok(&mut m, "startFocus", json!({})).await;
    t.fetch_add(6 * MIN, Ordering::SeqCst);
    ok(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    assert_eq!(m.current_id(), None);
    t.fetch_add(6 * MIN, Ordering::SeqCst);
    // The urgent one that cut in takes the clock over.
    ok(&mut m, "toggleSelected", json!({"taskId": 2})).await;
    assert_eq!(m.current_id(), Some(2));
    t.fetch_add(3 * MIN, Ordering::SeqCst);
    ok(&mut m, "pause", json!({})).await;
    let worked: Vec<f64> = m.tasks().iter().map(|t| t.completed_work).collect();
    assert!((worked[0] - 0.1).abs() < 1e-9, "{worked:?}");
    assert!((worked[1] - 0.05).abs() < 1e-9, "{worked:?}");
}

#[tokio::test]
async fn pausing_an_area_takes_its_tasks_out_of_the_session() {
    let (_t, mut m) = module();
    ok(&mut m, "addArea", json!({"name": "KAI", "place": "office"})).await;
    ok(&mut m, "addTask", json!({"title": "a", "area": 1})).await;
    ok(&mut m, "addTask", json!({"title": "b"})).await;
    for id in [1, 2] {
        ok(&mut m, "toggleSelected", json!({"taskId": id})).await;
    }
    ok(&mut m, "startFocus", json!({})).await;
    ok(&mut m, "editArea", json!({"areaId": 1, "paused": true})).await;
    assert_eq!(state(&m)["selected"], json!([2]));
    assert_eq!(m.current_id(), Some(2));
}

async fn habit(m: &mut FocusModule, unit: &str, target: u32) {
    ok(
        m,
        "addArea",
        json!({"name": "LeetCode", "place": "home",
            "habit": {"days": [1, 2, 3], "unit": unit, "target": target, "noun": "bài"}}),
    )
    .await;
}

#[tokio::test]
async fn a_counted_habit_is_done_at_its_target_and_stays_done() {
    let (_t, mut m) = module();
    habit(&mut m, "count", 2).await;
    let log = |m: &FocusModule| state(m)["areas"][0]["log"][DAY].clone();
    ok(
        &mut m,
        "logHabit",
        json!({"areaId": 1, "day": DAY, "add": 1}),
    )
    .await;
    assert_eq!(log(&m)["done"], false);
    ok(
        &mut m,
        "logHabit",
        json!({"areaId": 1, "day": DAY, "add": 1}),
    )
    .await;
    assert_eq!(log(&m)["done"], true);
    // A harder target, or another unit, does not rewrite the day.
    ok(
        &mut m,
        "editArea",
        json!({"areaId": 1, "habit": {"days": [1], "unit": "time", "target": 90}}),
    )
    .await;
    assert_eq!(log(&m)["done"], true);
    ok(
        &mut m,
        "editArea",
        json!({"areaId": 1, "habit": {"days": [1], "unit": "count", "target": 2}}),
    )
    .await;
    // Taking a mistaken one back does.
    ok(
        &mut m,
        "logHabit",
        json!({"areaId": 1, "day": DAY, "add": -1}),
    )
    .await;
    assert_eq!(
        (&log(&m)["done"], &log(&m)["count"]),
        (&json!(false), &json!(1))
    );
    ok(
        &mut m,
        "logHabit",
        json!({"areaId": 1, "day": DAY, "add": -1}),
    )
    .await;
    assert_eq!(
        state(&m)["areas"][0].get("log"),
        None,
        "an empty day is not kept"
    );
}

/// Minutes land on the day the session started, on no task, and in the history under the area.
#[tokio::test]
async fn focusing_a_habit_logs_minutes_and_finishes_a_timed_one() {
    let (t, mut m) = module();
    habit(&mut m, "time", 25).await;
    ok(&mut m, "addTask", json!({"title": "a"})).await;
    ok(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    ok(&mut m, "startFocus", json!({})).await;
    ok(&mut m, "startHabit", json!({"areaId": 1, "day": DAY})).await;
    let s = state(&m);
    assert_eq!(
        (&s["currentHabit"], &s["currentId"]),
        (&json!(1), &json!(null))
    );
    t.fetch_add(10 * MIN, Ordering::SeqCst);
    // Asking again after midnight does not move the session to the new day.
    ok(
        &mut m,
        "startHabit",
        json!({"areaId": 1, "day": "2026-12-23"}),
    )
    .await;
    assert_eq!(state(&m)["areas"][0]["log"][DAY]["done"], false);
    let end = t.fetch_add(15 * MIN, Ordering::SeqCst) + 15 * MIN;
    assert!(m.tick(end));
    let day = &state(&m)["areas"][0]["log"][DAY];
    assert_eq!((&day["ms"], &day["done"]), (&json!(25 * MIN), &json!(true)));
    assert_eq!(m.tasks()[0].completed_work, 0.0);
    let per = m.stats(0)["perTask"].clone();
    assert_eq!(per[0]["title"], "LeetCode");
    assert_eq!(per[0]["areaId"], 1);

    ok(&mut m, "selectTask", json!({"taskId": 1})).await;
    assert_eq!(state(&m).get("currentHabit"), None);
    ok(&mut m, "startHabit", json!({"areaId": 1, "day": DAY})).await;
    ok(&mut m, "stopFocus", json!({})).await;
    assert_eq!(state(&m).get("currentHabit"), None);
}

#[tokio::test]
async fn focus_minutes_do_not_finish_a_counted_habit() {
    let (t, mut m) = module();
    habit(&mut m, "count", 1).await;
    ok(&mut m, "startHabit", json!({"areaId": 1, "day": DAY})).await;
    t.fetch_add(20 * MIN, Ordering::SeqCst);
    ok(&mut m, "stopFocus", json!({})).await;
    let day = &state(&m)["areas"][0]["log"][DAY];
    assert_eq!(
        (&day["ms"], &day["done"]),
        (&json!(20 * MIN), &json!(false))
    );
}

#[tokio::test]
async fn a_habit_needs_to_be_there_and_running_to_focus() {
    let (_t, mut m) = module();
    habit(&mut m, "time", 5).await;
    ok(&mut m, "editArea", json!({"areaId": 1, "paused": true})).await;
    assert_eq!(
        run(&mut m, "startHabit", json!({"areaId": 1, "day": DAY})).await,
        Err(AckError::Failed)
    );
    assert_eq!(
        run(&mut m, "startHabit", json!({"areaId": 2, "day": DAY})).await,
        Err(AckError::Unknown)
    );
}
