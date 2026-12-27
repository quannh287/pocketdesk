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

/// Area 1 is a project holding tasks 1 and 2; task 3 is in no area.
async fn project(m: &mut FocusModule) {
    ok(m, "addArea", json!({"name": "KAI", "place": "office"})).await;
    for (title, area) in [("a", json!(1)), ("b", json!(1)), ("other", json!(0))] {
        ok(m, "addTask", json!({"title": title, "area": area})).await;
    }
}

#[tokio::test]
async fn a_project_session_narrows_to_a_task_and_comes_back() {
    let (t, mut m) = module();
    project(&mut m).await;
    // Picked before, in no area: the project session must never hand it the clock.
    ok(&mut m, "toggleSelected", json!({"taskId": 3})).await;
    ok(&mut m, "startArea", json!({"areaId": 1, "day": DAY})).await;
    let s = state(&m);
    assert_eq!(
        (&s["currentArea"], &s["currentId"], s.get("currentHabit")),
        (&json!(1), &json!(null), None)
    );
    t.fetch_add(4 * MIN, Ordering::SeqCst);
    ok(&mut m, "selectTask", json!({"taskId": 2})).await;
    assert_eq!(state(&m)["currentArea"], 1);
    t.fetch_add(6 * MIN, Ordering::SeqCst);
    ok(&mut m, "taskDone", json!({"taskId": 2})).await;
    assert_eq!(m.current_id(), None, "back to the project, not to task 3");
    t.fetch_add(2 * MIN, Ordering::SeqCst);
    ok(&mut m, "selectTask", json!({"taskId": 1})).await;
    t.fetch_add(MIN, Ordering::SeqCst);
    ok(&mut m, "startArea", json!({"areaId": 1, "day": DAY})).await;
    assert_eq!(m.current_id(), None);
    t.fetch_add(MIN, Ordering::SeqCst);
    ok(&mut m, "pause", json!({})).await;

    let work: Vec<i64> = m
        .tasks()
        .iter()
        .map(|t| (t.completed_work * 60.0).round() as i64)
        .collect();
    assert_eq!(work, [1, 6, 0]);
    assert_eq!(state(&m)["areas"][0]["log"][DAY]["looseMs"], 7 * MIN);
    let stats = m.stats(0);
    assert_eq!(
        stats["perArea"],
        json!([{"areaId": 1, "name": "KAI", "ms": 14 * MIN}])
    );
    assert_eq!(stats["roundsStarted"], 1, "narrowing stays in the round");

    // A task outside the project ends the project session.
    ok(&mut m, "selectTask", json!({"taskId": 3})).await;
    assert_eq!(state(&m).get("currentArea"), None);
}

#[tokio::test]
async fn only_an_open_task_of_the_project_can_take_its_clock() {
    let (_t, mut m) = module();
    project(&mut m).await;
    ok(&mut m, "startArea", json!({"areaId": 1, "day": DAY})).await;
    let pick = json!({"taskId": 3});
    assert_eq!(
        run(&mut m, "selectTask", pick).await,
        Err(AckError::Unknown)
    );
    ok(&mut m, "completeTask", json!({"taskId": 1, "on": true})).await;
    let pick = json!({"taskId": 1});
    assert_eq!(
        run(&mut m, "selectTask", pick).await,
        Err(AckError::Unknown)
    );
    let start = |task: u64| json!({"areaId": 1, "day": DAY, "taskId": task});
    assert_eq!(
        run(&mut m, "startArea", start(3)).await,
        Err(AckError::Unknown)
    );
    ok(&mut m, "startArea", start(2)).await;
    assert_eq!(m.current_id(), Some(2));
    // Renaming the project mid-session must not stop it; pausing it does.
    ok(&mut m, "editArea", json!({"areaId": 1, "name": "K"})).await;
    assert_eq!(state(&m)["currentArea"], 1);
    ok(&mut m, "editArea", json!({"areaId": 1, "paused": true})).await;
    assert_eq!(state(&m).get("currentArea"), None);
}

#[tokio::test]
async fn project_time_waits_until_it_is_given_to_tasks() {
    let (t, mut m) = module();
    project(&mut m).await;
    ok(&mut m, "selectMode", json!({"mode": "timer"})).await;
    ok(&mut m, "startArea", json!({"areaId": 1, "day": DAY})).await;
    t.fetch_add(60 * MIN, Ordering::SeqCst);
    ok(&mut m, "stopFocus", json!({})).await;

    let give = |task: Value, ms: i64| json!({"areaId": 1, "day": DAY, "taskId": task, "ms": ms});
    let bad = give(json!(1), 0);
    assert_eq!(run(&mut m, "assignTime", bad).await, Err(AckError::BadArgs));
    let gone = give(json!(99), MIN);
    assert_eq!(
        run(&mut m, "assignTime", gone).await,
        Err(AckError::Unknown)
    );
    ok(&mut m, "assignTime", give(json!(1), 15 * MIN)).await;
    // Survives a restart, and asking for more than is left takes what is left.
    let saved = m.persisted();
    assert!(m.restore(&saved));
    assert_eq!(state(&m)["areas"][0]["log"][DAY]["looseMs"], 45 * MIN);
    ok(&mut m, "assignTime", give(json!(null), 15 * MIN)).await;
    ok(&mut m, "assignTime", give(json!(2), 90 * MIN)).await;
    assert_eq!(
        (m.tasks()[0].completed_work, m.tasks()[1].completed_work),
        (0.25, 0.5)
    );
    let day = state(&m)["areas"][0]["log"][DAY].clone();
    assert_eq!((day.get("looseMs"), &day["ms"]), (None, &json!(60 * MIN)));
    let again = json!({"areaId": 1, "day": DAY, "taskId": 1});
    assert_eq!(
        run(&mut m, "assignTime", again).await,
        Err(AckError::Failed)
    );
}

/// Lapses share the day with the minutes but never finish it, and a counted habit cannot train.
#[tokio::test]
async fn an_attention_session_logs_its_minutes_and_lapses_in_one_command() {
    let (_t, mut m) = module();
    let habit = |unit: &str| json!({"days": [1], "unit": unit, "target": 5, "attention": true});
    ok(
        &mut m,
        "addArea",
        json!({"name": "a", "place": "home", "habit": habit("time")}),
    )
    .await;
    let log = |ms: i64, add: i64| json!({"areaId": 1, "day": DAY, "ms": ms, "add": add});
    ok(&mut m, "logHabit", log(2 * MIN, 9)).await;
    let day = |m: &FocusModule| state(m)["areas"][0]["log"][DAY].clone();
    assert_eq!(day(&m)["done"], false);
    ok(&mut m, "logHabit", log(3 * MIN, 0)).await;
    let d = day(&m);
    assert_eq!(
        (&d["ms"], &d["count"], &d["done"]),
        (&json!(5 * MIN), &json!(9), &json!(true))
    );
    for ms in [json!(0), json!(-1), json!(86_400_001), json!("5")] {
        assert_eq!(
            run(
                &mut m,
                "logHabit",
                json!({"areaId": 1, "day": DAY, "ms": ms})
            )
            .await,
            Err(AckError::BadArgs)
        );
    }
    assert_eq!(state(&m)["areas"][0]["habit"]["attention"], true);
    ok(
        &mut m,
        "editArea",
        json!({"areaId": 1, "habit": habit("count")}),
    )
    .await;
    assert_eq!(state(&m)["areas"][0]["habit"].get("attention"), None);
}

#[tokio::test]
async fn the_day_keeps_its_longest_stretch() {
    let (_t, mut m) = module();
    habit(&mut m, "time", 5).await;
    let log = |ms: i64, best: i64| json!({"areaId": 1, "day": DAY, "ms": ms, "bestMs": best});
    ok(&mut m, "logHabit", log(5 * MIN, 2 * MIN)).await;
    ok(&mut m, "logHabit", log(5 * MIN, MIN)).await;
    assert_eq!(state(&m)["areas"][0]["log"][DAY]["bestMs"], 2 * MIN);
    for bad in [
        log(MIN, 2 * MIN),
        log(MIN, 0),
        json!({"areaId": 1, "day": DAY, "bestMs": 5}),
    ] {
        assert_eq!(run(&mut m, "logHabit", bad).await, Err(AckError::BadArgs));
    }
}
