//! Focus history: one record per continuous stretch of focus, plus the fold that turns
//! them into the numbers the macOS Stats page shows. Pure; no I/O, no clock.

use crate::{Area, Mode, WorkItem};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// Raw runs kept in `focus.json`; older ones fold into `daily`. The file is rewritten on
/// every state change, so this cap is what keeps that write cheap.
pub const HISTORY_MAX: usize = 2000;
/// A batch sent by `importHistory`, bounded so a long-offline phone never pushes one huge frame.
pub const IMPORT_MAX: usize = 500;

const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 86_400_000;

/// One continuous stretch of focus on one task. `seq` identifies the round it belongs to, so a
/// pause splits the record but not the round. `src` is set only on records imported from a phone.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FocusRun {
    pub from: i64,
    pub to: i64,
    /// 0 when the time went to a habit or a whole project; then `area` says which.
    pub task: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub area: Option<u64>,
    pub seq: u64,
    pub mode: Mode,
    /// The round ran to its end instead of being stopped.
    #[serde(default)]
    pub done: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub src: Option<String>,
}

/// What a day keeps after its raw runs are dropped. Keyed by UTC day: only runs older than
/// `HISTORY_MAX` land here, far past the window any local-time chart covers.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DayStat {
    pub ms: i64,
    pub rounds: u32,
    pub done: u32,
}

pub type Daily = BTreeMap<i64, DayStat>;

/// Appends `run`, extending the last record only when it continues the same stretch with no
/// gap: a pause must stay a gap, or the totals would count paused time as focus.
pub fn push(history: &mut Vec<FocusRun>, daily: &mut Daily, run: FocusRun) {
    if run.to <= run.from {
        return;
    }
    match history.last_mut() {
        Some(last)
            if last.seq == run.seq
                && last.task == run.task
                && last.area == run.area
                && last.src == run.src
                && !last.done
                && last.to == run.from =>
        {
            last.to = run.to;
            last.done = run.done;
        }
        _ => history.push(run),
    }
    trim(history, daily);
}

/// Folds the oldest runs into `daily` once the raw window is full.
pub(crate) fn trim(history: &mut Vec<FocusRun>, daily: &mut Daily) {
    if history.len() <= HISTORY_MAX {
        return;
    }
    let drop = history.len() - HISTORY_MAX * 3 / 4;
    let mut seen = BTreeSet::new();
    for r in history.drain(..drop) {
        let d = daily.entry(r.from.div_euclid(DAY_MS)).or_default();
        d.ms += r.to - r.from;
        if seen.insert((r.src.clone(), r.seq)) {
            d.rounds += 1;
        }
        if r.done {
            d.done += 1;
        }
    }
}

/// Calls `f(local_day, local_hour, ms)` for each hour the run covers, so a run crossing
/// midnight or an hour boundary is split instead of landing wholly in its first bucket.
fn spread(run: &FocusRun, tz_ms: i64, mut f: impl FnMut(i64, usize, i64)) {
    let mut t = run.from;
    while t < run.to {
        let local = t + tz_ms;
        let next = local.div_euclid(HOUR_MS) * HOUR_MS + HOUR_MS - tz_ms;
        let end = next.min(run.to);
        f(
            local.div_euclid(DAY_MS),
            local.rem_euclid(DAY_MS).div_euclid(HOUR_MS) as usize,
            end - t,
        );
        t = end;
    }
}

pub const PER_DAY: usize = 14;

/// Today's runs (local day) for a glanceable panel: total focus, finished rounds, and the
/// stretches clipped to the day so a timeline can draw them.
pub fn today(history: &[FocusRun], now_ms: i64, tz_ms: i64) -> Value {
    let start = (now_ms + tz_ms).div_euclid(DAY_MS) * DAY_MS - tz_ms;
    let end = start + DAY_MS;
    let mut focus_ms = 0;
    let mut runs = Vec::new();
    let mut done = BTreeSet::new();
    for r in history {
        let (from, to) = (r.from.max(start), r.to.min(end));
        if from >= to {
            continue;
        }
        focus_ms += to - from;
        runs.push(json!([from, to]));
        if r.done {
            done.insert((r.src.clone(), r.seq));
        }
    }
    json!({"focusMs": focus_ms, "rounds": done.len(), "runs": runs})
}

/// Every number the Stats page needs, in one pass. `tz_ms` is the viewer's UTC offset; the
/// core has no timezone of its own, so the caller passes it in.
pub fn stats(
    history: &[FocusRun],
    daily: &Daily,
    tasks: &[WorkItem],
    areas: &[Area],
    now_ms: i64,
    tz_ms: i64,
) -> Value {
    let today = (now_ms + tz_ms).div_euclid(DAY_MS);
    let mut per_day = [0i64; PER_DAY];
    let mut per_hour = [0i64; 24];
    let mut by_day: BTreeMap<i64, i64> = BTreeMap::new();
    let mut per_task: BTreeMap<(u64, Option<u64>), i64> = BTreeMap::new();
    let mut per_area: BTreeMap<u64, i64> = BTreeMap::new();
    let area_of = crate::area::effective(tasks, areas);
    let mut pomodoro_ms = 0i64;
    let mut timer_ms = 0i64;
    let mut host_ms = 0i64;
    let mut device_ms = 0i64;
    let mut total_ms = 0i64;
    // `done` is set on the last record of a round, so rounds are folded before being counted.
    let mut rounds: BTreeMap<(Option<String>, u64), (i64, bool, Mode)> = BTreeMap::new();

    for r in history {
        let len = r.to - r.from;
        total_ms += len;
        *per_task.entry((r.task, r.area)).or_default() += len;
        if let Some(a) = r.area.or_else(|| area_of.get(&r.task).copied()) {
            *per_area.entry(a).or_default() += len;
        }
        match r.mode {
            Mode::Pomodoro => pomodoro_ms += len,
            Mode::Timer => timer_ms += len,
        }
        match r.src {
            None => host_ms += len,
            Some(_) => device_ms += len,
        }
        let e = rounds
            .entry((r.src.clone(), r.seq))
            .or_insert((0, false, r.mode));
        e.0 += len;
        e.1 |= r.done;
        spread(r, tz_ms, |day, hour, ms| {
            per_hour[hour] += ms;
            *by_day.entry(day).or_default() += ms;
            let i = PER_DAY as i64 - 1 - (today - day);
            if (0..PER_DAY as i64).contains(&i) {
                per_day[i as usize] += ms;
            }
        });
    }

    let done = rounds.values().filter(|r| r.1).count() as u32;
    let gave_up: Vec<i64> = rounds
        .values()
        .filter(|r| !r.1 && r.2 == Mode::Pomodoro)
        .map(|r| r.0)
        .collect();

    // A streak the user has not broken yet: today may still be empty.
    let mut streak = 0;
    let mut d = if by_day.get(&today).copied().unwrap_or(0) > 0 {
        today
    } else {
        today - 1
    };
    while by_day.get(&d).copied().unwrap_or(0) > 0 {
        streak += 1;
        d -= 1;
    }

    let archived: DayStat = daily.values().fold(DayStat::default(), |mut a, d| {
        a.ms += d.ms;
        a.rounds += d.rounds;
        a.done += d.done;
        a
    });

    json!({
        "todayMs": by_day.get(&today).copied().unwrap_or(0),
        "weekMs": (0..7).map(|i| by_day.get(&(today - i)).copied().unwrap_or(0)).sum::<i64>(),
        "totalMs": total_ms + archived.ms,
        "streakDays": streak,
        "perDay": per_day,
        "perHour": per_hour,
        "roundsStarted": rounds.len() as u32 + archived.rounds,
        "roundsDone": done + archived.done,
        "abandonedAvgMs": if gave_up.is_empty() { 0 } else { gave_up.iter().sum::<i64>() / gave_up.len() as i64 },
        "modeMs": {"pomodoro": pomodoro_ms, "timer": timer_ms},
        "bySource": {"host": host_ms, "device": device_ms},
        "perArea": areas.iter().filter_map(|a| {
            let ms = per_area.get(&a.id)?;
            Some(json!({"areaId": a.id, "name": a.name, "ms": ms}))
        }).collect::<Vec<_>>(),
        "perTask": per_task.iter().map(|((id, area), ms)| {
            let t = tasks.iter().find(|t| t.id == *id);
            let a = areas.iter().find(|a| Some(a.id) == *area);
            json!({
                "taskId": id,
                "areaId": area,
                "ms": ms,
                "title": t.map(|t| &t.title).or(a.map(|a| &a.name)).map_or("", String::as_str),
                "estimate": t.and_then(|t| t.estimate),
            })
        }).collect::<Vec<_>>(),
    })
}
