//! Areas, office hours and habits (ADR 0030, ADR 0031). Days and hours are the viewer's local
//! ones: the core stores and shape-checks them but never asks what time it is there.

use crate::WorkItem;
use pocketdesk_protocol::AckError;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

pub const AREAS_MAX: usize = 50;
const NAME_MAX: usize = 60;
const NOUN_MAX: usize = 20;
/// An ADO area node may be this long.
const MATCH_MAX: usize = 255;
const TARGET_MAX: u64 = 1_000;
/// Logged days kept per habit in `focus.json`, which is rewritten on every state change.
const LOG_MAX: usize = 400;
/// Logged days per habit in a snapshot, which goes to every client on every change.
const LOG_SHOWN: usize = 60;
/// `WorkItem::area` for "deliberately in no area"; real ids start at 1.
pub const NO_AREA: u64 = 0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Place {
    Office,
    Home,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Unit {
    /// Minutes.
    Time,
    Count,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Habit {
    /// ISO weekdays, Monday = 1.
    pub days: BTreeSet<u8>,
    pub unit: Unit,
    pub target: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub noun: Option<String>,
    /// Trained in short timed sessions; `HabitDay::count` then holds the lapses noticed (ADR 0040).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub attention: bool,
}

/// `done` is latched when the target is met, so a later change of unit or target leaves it alone.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct HabitDay {
    pub ms: i64,
    pub count: u32,
    pub done: bool,
    /// A missed session the person chose not to make up.
    pub skip: bool,
    /// The part of `ms` spent on a project as a whole and not yet given to a task (ADR 0034).
    #[serde(skip_serializing_if = "is_zero")]
    pub loose_ms: i64,
    /// Longest stretch without a lapse in the day's attention sessions (ADR 0040).
    #[serde(skip_serializing_if = "is_zero")]
    pub best_ms: i64,
}

fn is_zero(n: &i64) -> bool {
    *n == 0
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Area {
    pub id: u64,
    pub name: String,
    pub place: Place,
    #[serde(default)]
    pub paused: bool,
    /// The `areaHint` this area claims.
    #[serde(default, rename = "match", skip_serializing_if = "Option::is_none")]
    pub hint: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub habit: Option<Habit>,
    /// Keyed by `yyyy-MM-dd`; outlives `habit`, so dropping the habit keeps what was done.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub log: BTreeMap<String, HabitDay>,
}

impl Area {
    pub(crate) fn claims(&self, hint: &str) -> bool {
        self.hint.as_deref().is_some_and(|h| same(h, hint))
    }

    /// The copy a snapshot carries.
    pub(crate) fn shown(&self) -> Area {
        let mut a = self.clone();
        drop_oldest(&mut a.log, LOG_SHOWN);
        a
    }

    /// Focus time spent on the area itself; only a habit counted in minutes can be finished by it.
    pub(crate) fn add_ms(&mut self, day: &str, ms: i64) {
        let d = self.log.entry(day.to_string()).or_default();
        d.ms += ms;
        if let Some(h) = &self.habit {
            d.done |= h.unit == Unit::Time && d.ms >= i64::from(h.target) * 60_000;
        } else {
            d.loose_ms += ms;
        }
        drop_oldest(&mut self.log, LOG_MAX);
    }

    pub(crate) fn note_best(&mut self, day: &str, ms: i64) {
        if let Some(d) = self.log.get_mut(day) {
            d.best_ms = d.best_ms.max(ms);
        }
    }

    /// Takes up to `want` (all when `None`) of the day's loose time; returns what was there to take.
    pub(crate) fn take_loose(&mut self, day: &str, want: Option<i64>) -> i64 {
        let Some(d) = self.log.get_mut(day) else {
            return 0;
        };
        let ms = want.unwrap_or(d.loose_ms).min(d.loose_ms);
        d.loose_ms -= ms;
        ms
    }

    /// `add` moves the count, `done` and `skip` set their flag. Returns whether the day changed.
    pub(crate) fn log_day(
        &mut self,
        day: &str,
        add: Option<i64>,
        done: Option<bool>,
        skip: Option<bool>,
    ) -> bool {
        let before = self.log.get(day).copied().unwrap_or_default();
        let mut d = before;
        if let Some(n) = add {
            d.count = (i64::from(d.count) + n).clamp(0, i64::from(u32::MAX)) as u32;
            if let Some(h) = self.habit.as_ref().filter(|h| h.unit == Unit::Count) {
                let met = d.count >= h.target;
                // Taking one back is a correction, so it may also take the finished flag back.
                d.done = if n < 0 { d.done && met } else { d.done || met };
            }
        }
        d.done = done.unwrap_or(d.done);
        d.skip = skip.unwrap_or(d.skip);
        if d == HabitDay::default() {
            self.log.remove(day);
        } else {
            self.log.insert(day.to_string(), d);
            drop_oldest(&mut self.log, LOG_MAX);
        }
        d != before
    }
}

fn drop_oldest(log: &mut BTreeMap<String, HabitDay>, keep: usize) {
    while log.len() > keep {
        log.pop_first();
    }
}

fn same(a: &str, b: &str) -> bool {
    a.to_lowercase() == b.to_lowercase()
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OfficeHours {
    /// ISO weekdays, Monday = 1.
    pub days: BTreeSet<u8>,
    pub from: String,
    pub to: String,
}

impl Default for OfficeHours {
    fn default() -> Self {
        OfficeHours {
            days: (1..=5).collect(),
            from: "08:00".into(),
            to: "17:30".into(),
        }
    }
}

/// The area each task counts under: the person's choice, else the area claiming its ADO hint,
/// else its parent's. Tasks in no area are absent.
pub(crate) fn effective(tasks: &[WorkItem], areas: &[Area]) -> BTreeMap<u64, u64> {
    let by_id: BTreeMap<u64, &WorkItem> = tasks.iter().map(|t| (t.id, t)).collect();
    let own = |t: &WorkItem| {
        t.area.or_else(|| {
            let hint = t.ado.as_ref()?.area_hint.as_deref()?;
            areas.iter().find(|a| a.claims(hint)).map(|a| a.id)
        })
    };
    tasks
        .iter()
        .filter_map(|t| {
            let mut at = t;
            // Bounded, because ADO's parent links are not ours to trust: a cycle must not hang.
            for _ in 0..8 {
                if let Some(id) = own(at) {
                    return (id != NO_AREA).then_some((t.id, id));
                }
                at = by_id.get(&at.parent_id?)?;
            }
            None
        })
        .collect()
}

/// A real-looking `yyyy-MM-dd`; every client that writes a day must agree on the shape.
pub(crate) fn is_day(d: &str) -> bool {
    let b = d.as_bytes();
    let shaped = b.len() == 10
        && b.iter().enumerate().all(|(i, c)| match i {
            4 | 7 => *c == b'-',
            _ => c.is_ascii_digit(),
        });
    let num = |r: std::ops::Range<usize>| d[r].parse::<u32>().unwrap_or(0);
    shaped && (1..=12).contains(&num(5..7)) && (1..=31).contains(&num(8..10))
}

fn is_time(t: &str) -> bool {
    let b = t.as_bytes();
    let shaped = b.len() == 5
        && b.iter().enumerate().all(|(i, c)| match i {
            2 => *c == b':',
            _ => c.is_ascii_digit(),
        });
    shaped && &t[..2] < "24" && &t[3..] < "60"
}

fn text(v: &Value, max: usize) -> Result<String, AckError> {
    match v.as_str().map(str::trim) {
        Some(s) if !s.is_empty() && s.chars().count() <= max => Ok(s.to_string()),
        _ => Err(AckError::BadArgs),
    }
}

fn valid_days(days: &BTreeSet<u8>) -> bool {
    days.iter().all(|d| (1..=7).contains(d))
}

pub(crate) fn name_arg(args: &Value) -> Result<Option<String>, AckError> {
    args.get("name").map(|v| text(v, NAME_MAX)).transpose()
}

pub(crate) fn place_arg(args: &Value) -> Result<Option<Place>, AckError> {
    args.get("place")
        .map(|v| serde_json::from_value(v.clone()).map_err(|_| AckError::BadArgs))
        .transpose()
}

/// `None` when absent, `Some(None)` when `null` (clears). A hint another area holds is refused.
pub(crate) fn match_arg(
    areas: &[Area],
    args: &Value,
    own: Option<u64>,
) -> Result<Option<Option<String>>, AckError> {
    let hint = match args.get("match") {
        None => return Ok(None),
        Some(Value::Null) => return Ok(Some(None)),
        Some(v) => text(v, MATCH_MAX)?,
    };
    if areas.iter().any(|a| Some(a.id) != own && a.claims(&hint)) {
        return Err(AckError::BadArgs);
    }
    Ok(Some(Some(hint)))
}

/// Like `match_arg`.
pub(crate) fn habit_arg(args: &Value) -> Result<Option<Option<Habit>>, AckError> {
    let v = match args.get("habit") {
        None => return Ok(None),
        Some(Value::Null) => return Ok(Some(None)),
        Some(v) => v,
    };
    let mut h: Habit = serde_json::from_value(v.clone()).map_err(|_| AckError::BadArgs)?;
    if h.days.is_empty() || !valid_days(&h.days) || !(1..=TARGET_MAX).contains(&u64::from(h.target))
    {
        return Err(AckError::BadArgs);
    }
    // A counted habit needs `count` for its own target.
    h.attention &= h.unit == Unit::Time;
    h.noun = h
        .noun
        .map(|n| n.trim().chars().take(NOUN_MAX).collect::<String>())
        .filter(|n| !n.is_empty());
    Ok(Some(Some(h)))
}

pub(crate) fn hours_arg(args: &Value) -> Result<OfficeHours, AckError> {
    let h: OfficeHours = serde_json::from_value(args.clone()).map_err(|_| AckError::BadArgs)?;
    // Zero-padded `HH:mm` sorts as text.
    let ok = valid_days(&h.days) && is_time(&h.from) && is_time(&h.to) && h.from < h.to;
    ok.then_some(h).ok_or(AckError::BadArgs)
}

pub(crate) fn day_arg(args: &Value) -> Result<&str, AckError> {
    args.get("day")
        .and_then(Value::as_str)
        .filter(|d| is_day(d))
        .ok_or(AckError::BadArgs)
}

/// `None` when absent, `Some(None)` when `null` (back to automatic), else an area or `NO_AREA`.
pub(crate) fn area_arg(areas: &[Area], args: &Value) -> Result<Option<Option<u64>>, AckError> {
    match args.get("area") {
        None => Ok(None),
        Some(Value::Null) => Ok(Some(None)),
        Some(v) => match v.as_u64() {
            Some(id) if id == NO_AREA || areas.iter().any(|a| a.id == id) => Ok(Some(Some(id))),
            Some(_) => Err(AckError::Unknown),
            None => Err(AckError::BadArgs),
        },
    }
}
