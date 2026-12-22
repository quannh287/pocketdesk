use pocketdesk_app::Module;
use pocketdesk_focus::*;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

const MIN: i64 = 60_000;
const HOUR: i64 = 3_600_000;
const DAY: i64 = 86_400_000;
/// Vietnam, the offset the Stats page is read at.
const TZ: i64 = 7 * HOUR;

fn item(id: u64) -> WorkItem {
    WorkItem {
        id,
        title: format!("t{id}"),
        kind: "Task".into(),
        state: "New".into(),
        priority: 1,
        completed_work: 0.0,
        iteration: String::new(),
        parent_id: None,
        notes: String::new(),
        estimate: Some(2.0),
        planned_on: None,
        area: None,
        area_hint: None,
        rev: 0,
        ado: None,
        ado_rev: 0,
    }
}

fn module(start: i64) -> (Arc<AtomicI64>, FocusModule) {
    let t = Arc::new(AtomicI64::new(start));
    let c = t.clone();
    let mut m = FocusModule::new(Arc::new(move || c.load(Ordering::SeqCst)));
    m.apply(vec![item(1), item(2)]);
    (t, m)
}

async fn run(m: &mut FocusModule, action: &str, args: Value) {
    m.command(action, &args).await.unwrap();
}

fn stats_of(m: &FocusModule) -> Value {
    m.stats(TZ)
}

/// 2026-01-01T00:00:00Z, so a local day boundary (17:00Z) sits inside the test window.
const T0: i64 = 1_767_225_600_000;

#[tokio::test]
async fn a_round_is_one_record_even_when_paused() {
    let (clock, mut m) = module(T0);
    run(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    run(&mut m, "startFocus", json!({})).await;
    clock.store(T0 + 10 * MIN, Ordering::SeqCst);
    run(&mut m, "pause", json!({})).await;
    clock.store(T0 + 12 * MIN, Ordering::SeqCst);
    run(&mut m, "resume", json!({})).await;
    clock.store(T0 + 20 * MIN, Ordering::SeqCst);
    run(&mut m, "stopFocus", json!({})).await;

    let s = stats_of(&m);
    assert_eq!(s["roundsStarted"], 1);
    assert_eq!(s["roundsDone"], 0);
    // 10 minutes before the pause, 8 after; the 2 paused minutes are not focus.
    assert_eq!(s["todayMs"], 18 * MIN);
    assert_eq!(s["abandonedAvgMs"], 18 * MIN);
}

#[tokio::test]
async fn a_round_that_runs_out_counts_as_done() {
    let (clock, mut m) = module(T0);
    run(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    run(&mut m, "startFocus", json!({})).await;
    clock.store(T0 + FOCUS_MS, Ordering::SeqCst);
    assert!(m.tick(T0 + FOCUS_MS));

    let s = stats_of(&m);
    assert_eq!(s["roundsDone"], 1);
    assert_eq!(s["roundsStarted"], 1);
    assert_eq!(s["todayMs"], FOCUS_MS);
    assert_eq!(s["abandonedAvgMs"], 0);
    assert_eq!(s["modeMs"]["pomodoro"], FOCUS_MS);
}

#[tokio::test]
async fn focus_time_lands_in_the_local_day_and_hour_it_happened() {
    // Starts 16:40Z = 23:40 local, runs 40 minutes across local midnight.
    let start = T0 + 16 * HOUR + 40 * MIN;
    let (clock, mut m) = module(start);
    run(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    run(&mut m, "startFocus", json!({})).await;
    clock.store(start + 40 * MIN, Ordering::SeqCst);
    run(&mut m, "stopFocus", json!({})).await;

    let s = stats_of(&m);
    assert_eq!(s["perHour"][23], 20 * MIN, "before local midnight");
    assert_eq!(s["perHour"][0], 20 * MIN, "after local midnight");
    assert_eq!(s["todayMs"], 20 * MIN, "only the part on the current day");
    assert_eq!(s["perDay"][13], 20 * MIN);
    assert_eq!(s["perDay"][12], 20 * MIN);
    assert_eq!(s["streakDays"], 2);
}

#[tokio::test]
async fn switching_task_mid_round_splits_time_but_not_the_round() {
    let (clock, mut m) = module(T0);
    run(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    run(&mut m, "toggleSelected", json!({"taskId": 2})).await;
    run(&mut m, "startFocus", json!({})).await;
    clock.store(T0 + 5 * MIN, Ordering::SeqCst);
    run(&mut m, "selectTask", json!({"taskId": 2})).await;
    clock.store(T0 + 9 * MIN, Ordering::SeqCst);
    run(&mut m, "stopFocus", json!({})).await;

    let s = stats_of(&m);
    assert_eq!(s["roundsStarted"], 1);
    let per: Vec<(u64, i64)> = s["perTask"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| (t["taskId"].as_u64().unwrap(), t["ms"].as_i64().unwrap()))
        .collect();
    assert_eq!(per, [(1, 5 * MIN), (2, 4 * MIN)]);
}

#[tokio::test]
async fn importing_the_same_batch_twice_does_not_double_count() {
    let (_, mut m) = module(T0);
    let batch = json!({"runs": [
        {"from": T0 - DAY, "to": T0 - DAY + 25 * MIN, "task": 1, "seq": 4, "mode": "pomodoro", "done": true},
    ]});
    run(&mut m, "importHistory", batch.clone()).await;
    // A reconnect replays the batch; the watermark is the phone's, the host must not rely on it.
    assert!(m.command("importHistory", &batch).await.is_ok());

    let s = stats_of(&m);
    assert_eq!(s["bySource"]["device"], 25 * MIN);
    assert_eq!(s["bySource"]["host"], 0);
    assert_eq!(s["roundsDone"], 1);
}

#[tokio::test]
async fn an_imported_run_never_keeps_the_source_the_phone_claimed() {
    let (_, mut m) = module(T0);
    run(
        &mut m,
        "importHistory",
        json!({"runs": [
            {"from": T0, "to": T0 + MIN, "task": 1, "seq": 1, "mode": "timer", "src": null},
        ]}),
    )
    .await;
    assert_eq!(stats_of(&m)["bySource"]["device"], MIN);
}

#[tokio::test]
async fn unsent_history_stops_at_the_watermark() {
    let (clock, mut m) = module(T0);
    run(&mut m, "toggleSelected", json!({"taskId": 1})).await;
    run(&mut m, "startFocus", json!({})).await;
    clock.store(T0 + 5 * MIN, Ordering::SeqCst);
    run(&mut m, "stopFocus", json!({})).await;
    assert_eq!(m.unsent_history().len(), 1);

    m.mark_exported(T0 + 5 * MIN);
    assert!(m.unsent_history().is_empty());

    run(&mut m, "startFocus", json!({})).await;
    clock.store(T0 + 9 * MIN, Ordering::SeqCst);
    run(&mut m, "stopFocus", json!({})).await;
    assert_eq!(m.unsent_history().len(), 1, "only what came after");
}

#[tokio::test]
async fn an_oversized_batch_is_refused() {
    let (_, mut m) = module(T0);
    let runs: Vec<Value> = (0..IMPORT_MAX as i64 + 1)
        .map(|i| json!({"from": T0 + i * MIN, "to": T0 + i * MIN + 1, "task": 1, "seq": i, "mode": "timer"}))
        .collect();
    assert!(m
        .command("importHistory", &json!({ "runs": runs }))
        .await
        .is_err());
}

#[tokio::test]
async fn the_raw_window_is_capped_and_the_overflow_keeps_its_total() {
    let (_, mut m) = module(T0);
    let batches = (HISTORY_MAX / IMPORT_MAX) + 2;
    for b in 0..batches as i64 {
        let runs: Vec<Value> = (0..IMPORT_MAX as i64)
            .map(|i| {
                let seq = b * IMPORT_MAX as i64 + i;
                let from = T0 - (batches as i64 * IMPORT_MAX as i64 - seq) * HOUR;
                json!({"from": from, "to": from + 10 * MIN, "task": 1, "seq": seq, "mode": "pomodoro", "done": true})
            })
            .collect();
        run(&mut m, "importHistory", json!({ "runs": runs })).await;
    }
    let kept = m.persisted()["history"].as_array().unwrap().len();
    assert!(
        kept <= HISTORY_MAX,
        "raw history must stay bounded so focus.json stays small, kept {kept}"
    );

    let total = batches as i64 * IMPORT_MAX as i64 * 10 * MIN;
    let s = stats_of(&m);
    assert_eq!(s["totalMs"], total, "rolled-up time is not lost");
    assert_eq!(s["roundsDone"], batches as i64 * IMPORT_MAX as i64);
}

#[test]
fn a_save_from_before_history_existed_still_loads() {
    let (_, mut m) = module(T0);
    let old = json!({
        "tasks": [], "nextId": 7, "selected": [], "pomodoros": {"3": 2},
    });
    assert!(m.restore(&old));
    assert_eq!(stats_of(&m)["totalMs"], 0);
}

#[test]
fn today_clips_runs_to_the_local_day_and_counts_finished_rounds() {
    let midnight = 20 * DAY - TZ;
    let run = |from: i64, to: i64, seq: u64, done: bool| FocusRun {
        from,
        to,
        task: 1,
        area: None,
        seq,
        mode: Mode::Pomodoro,
        done,
        src: None,
    };
    let history = vec![
        run(midnight - 10 * MIN, midnight + 15 * MIN, 1, true),
        run(midnight + HOUR, midnight + HOUR + 25 * MIN, 2, true),
        run(midnight + 2 * HOUR, midnight + 2 * HOUR + 5 * MIN, 3, false),
    ];
    let t = today(&history, midnight + 3 * HOUR, TZ);
    assert_eq!(t["focusMs"], json!(45 * MIN));
    assert_eq!(t["rounds"], json!(2));
    assert_eq!(t["runs"][0], json!([midnight, midnight + 15 * MIN]));
    assert_eq!(t["runs"].as_array().unwrap().len(), 3);
}
