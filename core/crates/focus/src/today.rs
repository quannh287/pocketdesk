//! What Today and Week show, worked out from a snapshot on the viewer's own clock (ADR 0032).
//! Pure, so a client can run it on its last snapshot with no connection.

use crate::area::is_day;
use crate::{civil_from_days, days_from_civil, Area, OfficeHours, Place, Unit, NO_AREA};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// The part of a snapshot these rules read; lenient, because an older host sends less.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct State {
    #[serde(default)]
    tasks: Vec<Row>,
    #[serde(default)]
    selected: BTreeSet<u64>,
    #[serde(default)]
    done: BTreeSet<u64>,
    #[serde(default)]
    areas: Vec<Area>,
    #[serde(default)]
    office_hours: OfficeHours,
    #[serde(default)]
    task_areas: BTreeMap<u64, u64>,
    current_area: Option<u64>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Row {
    id: u64,
    #[serde(default)]
    state: String,
    #[serde(default)]
    priority: u32,
    parent_id: Option<u64>,
    planned_on: Option<String>,
}

impl Row {
    fn is_done(&self) -> bool {
        crate::model::is_done_state(&self.state)
    }
}

/// `day` of `None` takes the task off the week.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DayMove {
    pub id: u64,
    pub day: Option<String>,
}

#[derive(Serialize)]
struct Lane {
    /// `NO_AREA` for the tasks that are in none.
    area: u64,
    tasks: Vec<u64>,
}

/// A project the person can put the clock on, with or without work queued (ADR 0034).
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ProjectView {
    area: u64,
    /// Focus minutes no task has been given yet, over every logged day.
    loose_min: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct HabitView {
    area: u64,
    /// How far into the target today is, in the habit's own unit.
    got: i64,
    done: bool,
    /// Finished sessions this week, never more than planned.
    score: usize,
    planned: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    owed: Option<String>,
    due: bool,
}

fn parse_day(d: &str) -> Option<i64> {
    let num = |r: std::ops::Range<usize>| d[r].parse::<u32>().ok();
    is_day(d)
        .then(|| {
            Some(days_from_civil(
                i64::from(num(0..4)?),
                num(5..7)?,
                num(8..10)?,
            ))
        })
        .flatten()
}

fn key(day: i64) -> String {
    let (y, m, d) = civil_from_days(day);
    format!("{y:04}-{m:02}-{d:02}")
}

/// Monday = 1; 1970-01-01 was a Thursday.
fn weekday(day: i64) -> u8 {
    ((day + 3).rem_euclid(7) + 1) as u8
}

impl OfficeHours {
    fn is_workday(&self, day: i64) -> bool {
        self.days.contains(&weekday(day))
    }

    fn next_workday(&self, after: i64) -> i64 {
        (after + 1..=after + 7)
            .find(|d| self.is_workday(*d))
            .unwrap_or(after + 1)
    }

    /// `HH:mm` and `yyyy-MM-ddTHH:mm` both sort as text.
    fn next_switch(&self, day: i64, now: &str) -> Option<String> {
        (day..=day + 7)
            .filter(|d| self.is_workday(*d))
            .flat_map(|d| [&self.from, &self.to].map(|t| format!("{}T{t}", key(d))))
            .find(|t| t.as_str() > now)
    }
}

/// The missed session of this week that `today` could make up. A daily habit has no free day to
/// move it to, and a session already done on a free day pays the oldest miss.
fn owed(area: &Area, days: &BTreeSet<u8>, today: i64) -> Option<String> {
    let now = weekday(today);
    if days.len() == 7 || days.contains(&now) {
        return None;
    }
    let monday = today - i64::from(now - 1);
    let on = |d: u8| {
        let k = key(monday + i64::from(d - 1));
        let log = area.log.get(&k).copied().unwrap_or_default();
        (k, log)
    };
    let made_up = (1..=7)
        .filter(|d| !days.contains(d) && on(*d).1.done)
        .count();
    days.iter()
        .filter(|d| **d < now)
        .map(|d| on(*d))
        .filter(|(_, log)| !log.done && !log.skip)
        .nth(made_up)
        .map(|(k, _)| k)
}

fn habit_view(area: &Area, today: i64) -> Option<HabitView> {
    let habit = area.habit.as_ref()?;
    let log = area.log.get(&key(today)).copied().unwrap_or_default();
    let monday = today - i64::from(weekday(today) - 1);
    let finished = (monday..monday + 7)
        .filter(|d| area.log.get(&key(*d)).is_some_and(|l| l.done))
        .count();
    let owed = owed(area, &habit.days, today);
    Some(HabitView {
        area: area.id,
        got: match habit.unit {
            Unit::Count => i64::from(log.count),
            Unit::Time => log.ms / 60_000,
        },
        done: log.done,
        score: finished.min(habit.days.len()),
        planned: habit.days.len(),
        due: habit.days.contains(&weekday(today)) || log.done || owed.is_some(),
        owed,
    })
}

struct Board<'a> {
    s: &'a State,
    by_id: BTreeMap<u64, &'a Row>,
    areas: BTreeMap<u64, &'a Area>,
}

impl<'a> Board<'a> {
    fn new(s: &'a State) -> Self {
        Board {
            s,
            by_id: s.tasks.iter().map(|t| (t.id, t)).collect(),
            areas: s.areas.iter().map(|a| (a.id, a)).collect(),
        }
    }

    fn parent(&self, t: &Row) -> Option<&'a Row> {
        self.by_id.get(&t.parent_id?).copied()
    }

    /// A child without a day of its own follows its parent (ADR 0019).
    fn day(&self, t: &'a Row) -> Option<&'a str> {
        t.planned_on
            .as_deref()
            .or_else(|| self.parent(t)?.planned_on.as_deref())
    }

    fn area(&self, t: &Row) -> Option<&'a Area> {
        self.areas.get(self.s.task_areas.get(&t.id)?).copied()
    }

    /// A task in no area belongs to every place; a paused area to none.
    fn shows(area: Option<&Area>, place: Option<Place>) -> bool {
        area.is_none_or(|a| !a.paused && place.is_none_or(|p| a.place == p))
    }

    /// Open tasks with no open children, most urgent first.
    fn leaves(&self) -> Vec<&'a Row> {
        let open = || self.s.tasks.iter().filter(|t| !t.is_done());
        let parents: BTreeSet<u64> = open().filter_map(|t| t.parent_id).collect();
        let mut out: Vec<_> = open().filter(|t| !parents.contains(&t.id)).collect();
        out.sort_by_key(|t| (t.priority, self.day(t), t.id));
        out
    }

    /// The open tasks the clock can run on, in the order it takes them.
    fn pickable(&self) -> Vec<&'a Row> {
        let open = || self.s.tasks.iter().filter(|t| !t.is_done());
        let ids: BTreeSet<u64> = open().map(|t| t.id).collect();
        open()
            .filter(|t| t.parent_id.is_none_or(|p| !ids.contains(&p)))
            .flat_map(|root| {
                let kids: Vec<_> = open().filter(|t| t.parent_id == Some(root.id)).collect();
                if kids.is_empty() {
                    vec![root]
                } else {
                    kids
                }
            })
            .collect()
    }

    /// In the session and not finished in it.
    fn doing(&self) -> Vec<u64> {
        self.pickable()
            .iter()
            .filter(|t| self.s.selected.contains(&t.id) && !self.s.done.contains(&t.id))
            .map(|t| t.id)
            .collect()
    }

    /// What a session on a whole project lists: its picked tasks and those due by `today`.
    fn session(&self, today: &str) -> Vec<u64> {
        let on = self.s.current_area.and_then(|id| self.areas.get(&id));
        let Some(area) = on.filter(|a| a.habit.is_none()) else {
            return vec![];
        };
        self.pickable()
            .iter()
            .filter(|t| self.area(t).is_some_and(|a| a.id == area.id))
            .filter(|t| self.s.selected.contains(&t.id) || self.day(t).is_some_and(|d| d <= today))
            .map(|t| t.id)
            .collect()
    }

    /// Under a minute on a day is a start by mistake, not work to account for.
    fn projects(&self, place: Option<Place>) -> Vec<ProjectView> {
        self.s
            .areas
            .iter()
            .filter(|a| a.habit.is_none() && Self::shows(Some(a), place))
            .map(|a| ProjectView {
                area: a.id,
                loose_min: a
                    .log
                    .values()
                    .map(|d| d.loose_ms)
                    .filter(|ms| *ms >= 60_000)
                    .sum::<i64>()
                    / 60_000,
            })
            .collect()
    }

    /// One lane per area in the list's own order, tasks in no area last.
    fn lanes(&self, tasks: &[&Row], place: Option<Place>, keep: &BTreeSet<u64>) -> Vec<Lane> {
        let mut by: BTreeMap<u64, Vec<u64>> = BTreeMap::new();
        for t in tasks {
            let area = self.area(t).map_or(NO_AREA, |a| a.id);
            by.entry(area).or_default().push(t.id);
        }
        let shown = self.s.areas.iter().filter(|a| Self::shows(Some(a), place));
        shown
            .map(|a| a.id)
            .chain([NO_AREA])
            .filter_map(|area| {
                let tasks = by.remove(&area).unwrap_or_default();
                (!tasks.is_empty() || keep.contains(&area)).then_some(Lane { area, tasks })
            })
            .collect()
    }
}

/// The two phone screens as ids into the snapshot. `now` is the viewer's `yyyy-MM-ddTHH:mm`;
/// `filter` is `all`, `office`, `home` or `auto`, which follows the office hours.
pub fn today_view(state: &Value, now: &str, filter: &str) -> Option<Value> {
    let s = State::deserialize(state).ok()?;
    let (today, time) = now.split_once('T')?;
    let day = parse_day(today)?;
    let hours = &s.office_hours;
    let workday = hours.is_workday(day);
    let at = if workday && *time >= *hours.from && *time < *hours.to {
        Place::Office
    } else {
        Place::Home
    };
    let over = workday && *time >= *hours.to;
    let place = match filter {
        "auto" => Some(at),
        "office" => Some(Place::Office),
        "home" => Some(Place::Home),
        "all" => None,
        _ => return None,
    };

    let b = Board::new(&s);
    let leaves = b.leaves();
    let doing = b.doing();
    let waiting = |t: &&&Row| !doing.contains(&t.id) && !s.done.contains(&t.id);
    let due = |t: &Row| b.day(t).is_some_and(|d| d <= today);
    let queue: Vec<&Row> = leaves
        .iter()
        .filter(waiting)
        .filter(|t| due(t))
        .copied()
        .collect();
    let habits: Vec<HabitView> = s.areas.iter().filter_map(|a| habit_view(a, day)).collect();
    let habit_due: BTreeSet<u64> = habits.iter().filter(|h| h.due).map(|h| h.area).collect();
    let hidden = queue
        .iter()
        .filter(|t| Board::shows(b.area(t), None) && !Board::shows(b.area(t), place))
        .count();
    let is_office = |t: &Row| b.area(t).is_some_and(|a| a.place == Place::Office);
    let left: Vec<u64> = leaves
        .iter()
        .filter(|t| over && !s.done.contains(&t.id) && is_office(t) && due(t))
        .filter(|t| Board::shows(b.area(t), None))
        .map(|t| t.id)
        .collect();
    // A list that knows no areas is the phone's own, whose tasks may never have been given a day.
    let undated: Vec<u64> = leaves
        .iter()
        .filter(waiting)
        .filter(|t| s.areas.is_empty() && b.day(t).is_none())
        .map(|t| t.id)
        .collect();
    let days: BTreeMap<u64, &str> = s
        .tasks
        .iter()
        .filter_map(|t| Some((t.id, b.day(t)?)))
        .collect();
    let defer_to: BTreeMap<u64, String> = leaves
        .iter()
        .map(|t| {
            let from = b.day(t).and_then(parse_day).unwrap_or(day).max(day);
            let to = if is_office(t) {
                hours.next_workday(from)
            } else {
                from + 1
            };
            (t.id, key(to))
        })
        .collect();

    Some(json!({
        "today": today,
        "place": place,
        "nextSwitch": hours.next_switch(day, now),
        "doing": doing,
        "lanes": b.lanes(&queue, place, &habit_due),
        "projects": b.projects(place),
        "session": b.session(today),
        "undated": undated,
        "hidden": hidden,
        "left": left,
        "nextWorkday": key(hours.next_workday(day)),
        "habits": habits,
        "week": b.lanes(&leaves, None, &BTreeSet::new()),
        "days": days,
        "deferTo": defer_to,
    }))
}

/// `batch` ops putting each task on its day. Taking a child off the week while its parent holds a
/// day would hand it that day again, so the parent's day moves down to the other children first.
pub fn plan_days(state: &Value, wanted: &[DayMove]) -> Option<Value> {
    let s = State::deserialize(state).ok()?;
    let b = Board::new(&s);
    let mut out: BTreeMap<u64, Option<&str>> = BTreeMap::new();
    for w in wanted.iter().filter(|w| w.day.is_none()) {
        let Some(p) = b.by_id.get(&w.id).and_then(|t| b.parent(t)) else {
            continue;
        };
        let Some(held) = p.planned_on.as_deref() else {
            continue;
        };
        out.insert(p.id, None);
        for kid in s.tasks.iter().filter(|t| t.parent_id == Some(p.id)) {
            if kid.planned_on.is_none() && !kid.is_done() {
                out.insert(kid.id, Some(held));
            }
        }
    }
    for w in wanted {
        out.insert(w.id, w.day.as_deref());
    }
    let ops: Vec<Value> = out
        .into_iter()
        .filter(|(id, day)| {
            b.by_id
                .get(id)
                .is_some_and(|t| t.planned_on.as_deref() != *day)
        })
        .map(|(id, day)| json!({"action": "editTask", "args": {"taskId": id, "plannedOn": day}}))
        .collect();
    Some(Value::Array(ops))
}
