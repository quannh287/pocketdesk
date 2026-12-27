use crate::area::{self, Area, OfficeHours, AREAS_MAX};
use crate::history::{self, Daily, FocusRun, IMPORT_MAX};
use crate::{focus_tasks, toggle_group, AdoLink, Mode, Phase, Tick, Timer, WorkItem};
use pocketdesk_app::{BoxFuture, Module, Tier};
use pocketdesk_protocol::AckError;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

/// Ops one `batch` may carry; a week of planning is far below this.
const BATCH_MAX: usize = 50;

/// The action names a `batch` carries, for tiering it before it runs.
fn batch_ops(args: &Value) -> impl Iterator<Item = &str> {
    args.get("ops")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter_map(|op| op.get("action").and_then(Value::as_str))
}

/// Milliseconds since the Unix epoch; injected so tests control time.
pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

/// Hours below this count as settled; 0.001h is 3.6 seconds, far under what anyone types.
const SETTLED_EPS: f64 = 0.001;

/// Largest `completed_work` a human may type; a sprint task never comes near it.
const WORK_MAX: f64 = 1_000.0;

/// Longest overtime the setting accepts; beyond this a sleeping phone credits too much idle time (ADR 0016).
const MAX_OVERTIME_MIN: i64 = 30;

pub struct FocusModule {
    clock: Clock,
    rev: u64,
    next_id: u64,
    tasks: Vec<WorkItem>,
    selected: BTreeSet<u64>,
    current_id: Option<u64>,
    done: BTreeSet<u64>,
    pomodoros: BTreeMap<u64, u32>,
    timer: Timer,
    history: Vec<FocusRun>,
    daily: Daily,
    /// Identifies the current focus round, so a pause splits a record but not a round.
    run_seq: u64,
    /// Watermark for `importHistory`: runs up to here were already pushed to a host.
    exported_to: i64,
    /// Start of focus time not yet added to the current task's `completed_work`.
    credited_at: Option<i64>,
    synced_at: Option<i64>,
    error: Option<String>,
    /// Hand-typed sprint name for lists whose tasks carry no ADO iteration.
    sprint_name: String,
    areas: Vec<Area>,
    office_hours: OfficeHours,
    /// The habit or project the session is on, and the local day it counts for (ADR 0031, ADR 0034).
    /// The clock runs on it while `current_id` is null, else on that task inside it.
    session_area: Option<(u64, String)>,
    /// Ids the last command made; never saved.
    created: Vec<u64>,
    /// Counts changes made on this machine; an ADO pull is not one, every Mac redoes it (ADR 0038).
    edits: u64,
    edited_at: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct View<'a> {
    tasks: &'a [WorkItem],
    selected: &'a BTreeSet<u64>,
    current_id: Option<u64>,
    done: &'a BTreeSet<u64>,
    mode: Mode,
    phase: crate::Phase,
    is_focusing: bool,
    is_running: bool,
    ends_at: Option<i64>,
    started_at: Option<i64>,
    remaining_ms: i64,
    elapsed_ms: i64,
    total_ms: i64,
    round: u32,
    overtime: bool,
    overtime_min: i64,
    auto_next: bool,
    pomodoros: &'a BTreeMap<u64, u32>,
    synced_at: Option<i64>,
    #[serde(skip_serializing_if = "str::is_empty")]
    sprint_name: &'a str,
    areas: Vec<Area>,
    office_hours: &'a OfficeHours,
    /// Task id to the area it counts under, so clients never re-derive it.
    task_areas: BTreeMap<u64, u64>,
    /// Area id of the habit being focused; `current_id` is null meanwhile.
    #[serde(skip_serializing_if = "Option::is_none")]
    current_habit: Option<u64>,
    /// Area id of the project or habit the session is on, also while one of its tasks has the clock.
    #[serde(skip_serializing_if = "Option::is_none")]
    current_area: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: &'a Option<String>,
}

/// What survives a restart; the timer and the current session do not.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Persisted {
    tasks: Vec<WorkItem>,
    next_id: u64,
    selected: BTreeSet<u64>,
    pomodoros: BTreeMap<u64, u32>,
    #[serde(default)]
    history: Vec<FocusRun>,
    #[serde(default)]
    daily: Daily,
    #[serde(default)]
    run_seq: u64,
    #[serde(default)]
    exported_to: i64,
    #[serde(default)]
    sprint_name: String,
    #[serde(default)]
    overtime_min: i64,
    #[serde(default = "yes")]
    auto_next: bool,
    #[serde(default)]
    areas: Vec<Area>,
    #[serde(default)]
    office_hours: OfficeHours,
    #[serde(default)]
    edits: u64,
    #[serde(default)]
    edited_at: i64,
}

fn yes() -> bool {
    true
}

/// `Ok(None)` when absent; a present title must be a non-blank string.
fn title_arg(args: &Value) -> Result<Option<String>, AckError> {
    match args.get("title") {
        None => Ok(None),
        Some(v) => match v.as_str().map(str::trim) {
            Some(t) if !t.is_empty() => Ok(Some(t.to_string())),
            _ => Err(AckError::BadArgs),
        },
    }
}

fn priority_arg(v: &Value) -> Result<u32, AckError> {
    v.as_u64()
        .filter(|p| (1..=4).contains(p))
        .map(|p| p as u32)
        .ok_or(AckError::BadArgs)
}

/// Refuses a write based on an old copy of the task; `rev` is optional for local callers.
fn check_rev(t: &WorkItem, args: &Value) -> Result<(), AckError> {
    match args.get("rev") {
        None | Some(Value::Null) => Ok(()),
        Some(v) => match v.as_u64() {
            Some(r) if r == t.rev => Ok(()),
            Some(_) => Err(AckError::Conflict),
            None => Err(AckError::BadArgs),
        },
    }
}

const NOTES_MAX: usize = 10_000;

const STATE_MAX: usize = 40;

/// Free-form: Focus mirrors what the source system calls a state (ADO, Jira), it owns no set of its own.
fn state_arg(args: &Value) -> Result<Option<String>, AckError> {
    match args.get("state") {
        None => Ok(None),
        Some(v) => match v.as_str().map(str::trim) {
            Some(s) if !s.is_empty() && s.chars().count() <= STATE_MAX => Ok(Some(s.to_string())),
            _ => Err(AckError::BadArgs),
        },
    }
}

fn notes_arg(args: &Value) -> Result<Option<String>, AckError> {
    match args.get("notes") {
        None => Ok(None),
        Some(v) => match v.as_str() {
            Some(n) if n.chars().count() <= NOTES_MAX => Ok(Some(n.trim().to_string())),
            _ => Err(AckError::BadArgs),
        },
    }
}

/// `None` when absent, `Some(None)` when `null` (clears), else positive hours.
fn estimate_arg(args: &Value) -> Result<Option<Option<f64>>, AckError> {
    match args.get("estimate") {
        None => Ok(None),
        Some(Value::Null) => Ok(Some(None)),
        Some(v) => v
            .as_f64()
            .filter(|h| h.is_finite() && *h > 0.0)
            .map(|h| Some(Some(h)))
            .ok_or(AckError::BadArgs),
    }
}

/// Like `estimate_arg`, for a `yyyy-MM-dd` day. Parsed here, not in the UI, so every client
/// that writes a day agrees on the shape the board groups by.
fn planned_arg(args: &Value) -> Result<Option<Option<String>>, AckError> {
    let d = match args.get("plannedOn") {
        None => return Ok(None),
        Some(Value::Null) => return Ok(Some(None)),
        Some(v) => v.as_str().ok_or(AckError::BadArgs)?,
    };
    if !area::is_day(d) {
        return Err(AckError::BadArgs);
    }
    Ok(Some(Some(d.to_string())))
}

/// Like `estimate_arg`. The list shows two levels, so a parent must be a root and `child` must have no children.
fn parent_arg(
    tasks: &[WorkItem],
    args: &Value,
    child: Option<u64>,
) -> Result<Option<Option<u64>>, AckError> {
    let p = match args.get("parentId") {
        None => return Ok(None),
        Some(Value::Null) => return Ok(Some(None)),
        Some(v) => v.as_u64().ok_or(AckError::BadArgs)?,
    };
    let parent = tasks.iter().find(|t| t.id == p).ok_or(AckError::Unknown)?;
    let has_children = child.is_some_and(|c| tasks.iter().any(|t| t.parent_id == Some(c)));
    if parent.parent_id.is_some() || child == Some(p) || has_children {
        return Err(AckError::BadArgs);
    }
    Ok(Some(Some(p)))
}

/// A number of hours: finite, not negative, and inside what a human could have worked.
fn work_arg(args: &Value, key: &str) -> Result<f64, AckError> {
    match args.get(key).and_then(Value::as_f64) {
        Some(h) if h.is_finite() && (0.0..=WORK_MAX).contains(&h) => Ok(h),
        _ => Err(AckError::BadArgs),
    }
}

fn task_id(args: &Value, key: &str) -> Result<u64, AckError> {
    args.get(key)
        .and_then(Value::as_u64)
        .ok_or(AckError::BadArgs)
}

impl FocusModule {
    pub fn new(clock: Clock) -> Self {
        FocusModule {
            clock,
            rev: 1,
            next_id: 1,
            tasks: vec![],
            selected: BTreeSet::new(),
            current_id: None,
            done: BTreeSet::new(),
            pomodoros: BTreeMap::new(),
            timer: Timer::default(),
            history: Vec::new(),
            daily: Daily::new(),
            run_seq: 0,
            exported_to: 0,
            credited_at: None,
            synced_at: None,
            error: None,
            sprint_name: String::new(),
            areas: Vec::new(),
            office_hours: OfficeHours::default(),
            session_area: None,
            created: Vec::new(),
            edits: 0,
            edited_at: 0,
        }
    }

    fn edited(&mut self, now: i64) {
        self.edits += 1;
        self.edited_at = now;
    }

    fn now(&self) -> i64 {
        (self.clock)()
    }

    fn first_focus_task(&self) -> Option<u64> {
        focus_tasks(&self.tasks, &self.selected)
            .iter()
            .find(|t| !self.done.contains(&t.id))
            .map(|t| t.id)
    }

    /// The selection with `id` taken in, when `id` is a task the clock can move to inside `area`.
    fn picked_in(&self, area: u64, id: u64) -> Option<BTreeSet<u64>> {
        if area::effective(&self.tasks, &self.areas).get(&id) != Some(&area) {
            return None;
        }
        let mut picked = self.selected.clone();
        picked.insert(id);
        let open = focus_tasks(&self.tasks, &picked).iter().any(|t| t.id == id);
        open.then_some(picked)
    }

    /// What the clock moves to when its task is gone: back to the area the session is on, if any.
    fn next_current(&self) -> Option<u64> {
        if self.session_area.is_some() {
            return None;
        }
        self.first_focus_task()
    }

    /// Keeps the clock on a task that is still in the session: focus time goes to `current_id`,
    /// so a task taken out must stop being it, and a running clock with no task takes the next one.
    fn follow_selection(&mut self) {
        let gone = self
            .current_id
            .is_some_and(|id| !self.selected.contains(&id));
        let idle = self.timer.focusing && self.current_id.is_none();
        if gone || idle {
            self.current_id = self.next_current();
        }
    }

    fn area_mut(&mut self, args: &Value) -> Result<&mut Area, AckError> {
        let id = task_id(args, "areaId")?;
        self.areas
            .iter_mut()
            .find(|a| a.id == id)
            .ok_or(AckError::Unknown)
    }

    /// Merges a sync result in. ADO owns the fields it tracks, Focus keeps the hours and the
    /// planning it measured itself, and a task with no link is never touched.
    pub fn apply(&mut self, items: Vec<WorkItem>) {
        let now = self.now();
        let seen: BTreeSet<u64> = items.iter().map(|t| t.id).collect();
        self.next_id = self
            .next_id
            .max(seen.iter().copied().max().unwrap_or(0) + 1);
        for incoming in items {
            let link = AdoLink {
                pushed_work: incoming.completed_work,
                remote_work: incoming.completed_work,
                remote_state: incoming.state.clone(),
                remote_priority: Some(incoming.priority),
                remote_rev: incoming.ado_rev,
                area_hint: incoming.area_hint.clone(),
                last_seen: now,
            };
            match self.tasks.iter_mut().find(|t| t.id == incoming.id) {
                Some(t) => {
                    // Adopting a task that had no link must not propose its whole local history.
                    let pushed = t.ado.as_ref().map_or(t.completed_work, |l| l.pushed_work);
                    // Priority is contested like hours: a pull takes ADO's value only once the
                    // local edit it was waiting on has gone through (or there never was one).
                    let old_remote_priority = t.ado.as_ref().and_then(|l| l.remote_priority);
                    let priority_settled =
                        old_remote_priority.is_none() || old_remote_priority == Some(t.priority);
                    t.title = incoming.title;
                    t.kind = incoming.kind;
                    t.state = incoming.state;
                    t.iteration = incoming.iteration;
                    t.parent_id = incoming.parent_id;
                    if priority_settled {
                        t.priority = incoming.priority;
                        t.ado = Some(AdoLink {
                            pushed_work: pushed,
                            ..link
                        });
                    } else {
                        t.ado = Some(AdoLink {
                            pushed_work: pushed,
                            remote_priority: old_remote_priority,
                            ..link
                        });
                    }
                }
                None => self.tasks.push(WorkItem {
                    ado: Some(link),
                    ..incoming
                }),
            }
        }
        // A missing task may only have lost its query match, or been dropped by `errorPolicy=omit`;
        // the two look identical here, so it goes only once there is nothing left to write.
        self.tasks.retain(|t| match &t.ado {
            Some(l) => seen.contains(&t.id) || t.completed_work - l.pushed_work > SETTLED_EPS,
            None => true,
        });
        // A sync that marks a selected task done must clear it, or the apps keep a Start button that fails.
        let open: BTreeSet<u64> = self
            .tasks
            .iter()
            .filter(|t| !t.is_done())
            .map(|t| t.id)
            .collect();
        self.selected.retain(|id| open.contains(id));
        let ids: BTreeSet<u64> = self.tasks.iter().map(|t| t.id).collect();
        if self.current_id.is_some_and(|id| !ids.contains(&id)) {
            self.current_id = self.next_current();
        }
        self.rev += 1;
    }

    /// Rows the end-of-day sheet offers: linked tasks whose hours, state or priority are not in
    /// ADO yet.
    pub fn ado_pending(&self) -> Vec<Value> {
        self.tasks
            .iter()
            .filter_map(|t| {
                let l = t.ado.as_ref()?;
                let owed = t.completed_work - l.pushed_work;
                let remote_priority = l.remote_priority.unwrap_or(t.priority);
                let priority_pending = remote_priority != t.priority;
                (owed > SETTLED_EPS || t.state != l.remote_state || priority_pending).then(|| {
                    json!({
                        "id": t.id,
                        "title": t.title,
                        "state": t.state,
                        "remoteState": l.remote_state,
                        "priority": t.priority,
                        "remotePriority": remote_priority,
                        "measured": t.completed_work,
                        "pushedWork": l.pushed_work,
                        "remoteWork": l.remote_work,
                        "targetWork": l.remote_work + owed.max(0.0),
                        "remoteRev": l.remote_rev,
                        "lastSeen": l.last_seen,
                        "stale": self.synced_at.is_some_and(|s| l.last_seen < s),
                    })
                })
            })
            .collect()
    }

    /// Longest overtime after 25:00 before the break starts by itself; 0 skips overtime.
    pub fn set_overtime_ms(&mut self, ms: i64) {
        self.timer.overtime_ms = ms.max(0);
    }

    pub fn set_synced(&mut self, at: i64) {
        self.synced_at = Some(at);
        self.error = None;
        self.rev += 1;
    }

    pub fn set_error(&mut self, message: impl Into<String>) {
        self.error = Some(message.into());
        self.rev += 1;
    }

    pub fn persisted(&self) -> Value {
        let p = Persisted {
            tasks: self.tasks.clone(),
            next_id: self.next_id,
            selected: self.selected.clone(),
            pomodoros: self.pomodoros.clone(),
            history: self.history.clone(),
            daily: self.daily.clone(),
            run_seq: self.run_seq,
            exported_to: self.exported_to,
            sprint_name: self.sprint_name.clone(),
            overtime_min: self.timer.overtime_ms / 60_000,
            auto_next: self.timer.auto_next,
            areas: self.areas.clone(),
            office_hours: self.office_hours.clone(),
            edits: self.edits,
            edited_at: self.edited_at,
        };
        serde_json::to_value(p).unwrap_or(Value::Null)
    }

    /// Loads saved state; returns false (and changes nothing) if `v` is not a valid save.
    pub fn restore(&mut self, v: &Value) -> bool {
        let Ok(p) = serde_json::from_value::<Persisted>(v.clone()) else {
            return false;
        };
        let top = p.tasks.iter().map(|t| t.id).max().unwrap_or(0) + 1;
        self.next_id = p.next_id.max(top);
        self.selected = p.selected;
        self.pomodoros = p.pomodoros;
        self.history = p.history;
        self.daily = p.daily;
        self.run_seq = p.run_seq;
        self.exported_to = p.exported_to;
        self.sprint_name = p.sprint_name;
        self.timer.overtime_ms = p.overtime_min.clamp(0, MAX_OVERTIME_MIN) * 60_000;
        self.timer.auto_next = p.auto_next;
        self.tasks = p.tasks;
        self.areas = p.areas;
        self.office_hours = p.office_hours;
        self.edits = p.edits;
        self.edited_at = p.edited_at;
        self.rev += 1;
        true
    }

    /// Replaces everything with another Mac's save; refused mid-session, whose clock would lose its task.
    fn adopt(&mut self, v: &Value) -> Result<bool, AckError> {
        if self.timer.focusing {
            return Err(AckError::Failed);
        }
        let edits = self.edits;
        if !self.restore(v) {
            return Err(AckError::BadArgs);
        }
        self.edits = edits;
        self.done.clear();
        self.session_area = None;
        self.current_id = None;
        Ok(true)
    }

    /// Drops a task from the session (selection, done, current) after it is deleted or completed.
    fn forget(&mut self, id: u64) {
        self.selected.remove(&id);
        self.done.remove(&id);
        if self.current_id == Some(id) {
            self.current_id = self.next_current();
        }
    }

    /// Adds focus time since the last call to the current task, then re-arms if focus is still running.
    /// Host-owned and does not bump the task's `rev`, so a client editing that task is not refused.
    fn settle(&mut self, now: i64) {
        let area = match self.current_id {
            None => self.session_area.clone(),
            Some(_) => None,
        };
        if let (Some(since), true) = (
            self.credited_at,
            self.current_id.is_some() || area.is_some(),
        ) {
            let spent = (now - since).max(0);
            if spent > 0 {
                self.edited(now);
            }
            if let Some((id, day)) = &area {
                if let Some(a) = self.areas.iter_mut().find(|a| a.id == *id) {
                    if spent > 0 {
                        a.add_ms(day, spent);
                    }
                }
            } else if let Some(t) = self
                .tasks
                .iter_mut()
                .find(|t| Some(t.id) == self.current_id)
            {
                t.completed_work += spent as f64 / 3_600_000.0;
            }
            history::push(
                &mut self.history,
                &mut self.daily,
                FocusRun {
                    from: since,
                    to: now,
                    task: self.current_id.unwrap_or(0),
                    area: area.map(|(id, _)| id),
                    seq: self.run_seq,
                    mode: self.timer.mode,
                    done: false,
                    src: None,
                },
            );
        }
        self.credited_at = (self.timer.running && self.timer.phase == Phase::Focus).then_some(now);
    }

    pub fn tasks(&self) -> &[WorkItem] {
        &self.tasks
    }

    pub fn current_id(&self) -> Option<u64> {
        self.current_id
    }

    /// Returns whether state changed.
    fn run(&mut self, action: &str, args: &Value) -> Result<bool, AckError> {
        let now = self.now();
        match action {
            "selectMode" => {
                let mode = match args.get("mode").and_then(Value::as_str) {
                    Some("pomodoro") => Mode::Pomodoro,
                    Some("timer") => Mode::Timer,
                    _ => return Err(AckError::BadArgs),
                };
                if mode == self.timer.mode {
                    return Ok(false);
                }
                self.timer
                    .set_mode(mode, now)
                    .then_some(true)
                    .ok_or(AckError::Failed)
            }
            "startFocus" => {
                if focus_tasks(&self.tasks, &self.selected).is_empty() {
                    return Err(AckError::Failed);
                }
                self.done.clear();
                self.session_area = None;
                self.current_id = self.next_current();
                self.run_seq += 1;
                self.timer.start(now);
                Ok(true)
            }
            "stopFocus" => {
                let was = self.timer.focusing;
                if was {
                    self.timer.stop();
                }
                self.session_area = None;
                // Done in a session is undoable until it ends (selectTask revives it); ending makes it the task's state.
                let finished = std::mem::take(&mut self.done);
                for &id in &finished {
                    if let Some(t) = self.tasks.iter_mut().find(|t| t.id == id && !t.is_done()) {
                        t.state = "Done".into();
                        t.rev += 1;
                    }
                    self.forget(id);
                }
                Ok(was || !finished.is_empty())
            }
            "pause" => self
                .timer
                .pause(now)
                .then_some(true)
                .ok_or(AckError::Failed),
            "resume" => self
                .timer
                .resume(now)
                .then_some(true)
                .ok_or(AckError::Failed),
            "selectTask" => {
                let id = task_id(args, "taskId")?;
                let area = self.session_area.as_ref().map(|(a, _)| *a);
                let picked = area.and_then(|a| self.picked_in(a, id));
                let selected = || focus_tasks(&self.tasks, &self.selected);
                if picked.is_none() && !selected().iter().any(|t| t.id == id) {
                    return Err(AckError::Unknown);
                }
                if self.current_id == Some(id) && !self.done.contains(&id) {
                    return Ok(false);
                }
                self.done.remove(&id);
                // A task outside the area ends the area's session.
                match picked {
                    Some(p) => self.selected = p,
                    None => self.session_area = None,
                }
                self.current_id = Some(id);
                Ok(true)
            }
            "taskDone" => {
                let id = task_id(args, "taskId")?;
                if !focus_tasks(&self.tasks, &self.selected)
                    .iter()
                    .any(|t| t.id == id)
                {
                    return Err(AckError::Unknown);
                }
                self.done.insert(id);
                if self.current_id == Some(id) {
                    self.current_id = self.next_current();
                }
                Ok(true)
            }
            "setSprint" => {
                let name = args
                    .get("name")
                    .and_then(Value::as_str)
                    .ok_or(AckError::BadArgs)?;
                let name: String = name.trim().chars().take(40).collect();
                Ok(std::mem::replace(&mut self.sprint_name, name) != self.sprint_name)
            }
            "setTimer" => {
                let min = match args.get("overtimeMinutes") {
                    None => self.timer.overtime_ms / 60_000,
                    Some(v) => v
                        .as_i64()
                        .filter(|m| (0..=MAX_OVERTIME_MIN).contains(m))
                        .ok_or(AckError::BadArgs)?,
                };
                let auto = match args.get("autoNext") {
                    None => self.timer.auto_next,
                    Some(v) => v.as_bool().ok_or(AckError::BadArgs)?,
                };
                let changed =
                    (min * 60_000, auto) != (self.timer.overtime_ms, self.timer.auto_next);
                self.timer.overtime_ms = min * 60_000;
                self.timer.auto_next = auto;
                Ok(changed)
            }
            "toggleSelected" => {
                let id = task_id(args, "taskId")?;
                if !self.tasks.iter().any(|t| t.id == id) {
                    return Err(AckError::Unknown);
                }
                if !self.selected.remove(&id) {
                    self.selected.insert(id);
                }
                self.follow_selection();
                Ok(true)
            }
            "toggleGroup" => {
                let id = task_id(args, "groupId")?;
                let before = self.selected.clone();
                toggle_group(&self.tasks, &mut self.selected, id);
                self.follow_selection();
                Ok(before != self.selected)
            }
            "addArea" => {
                if self.areas.len() >= AREAS_MAX {
                    return Err(AckError::BadArgs);
                }
                let a = Area {
                    // Areas are never deleted, so the next id is always unused.
                    id: self.areas.iter().map(|a| a.id).max().unwrap_or(0) + 1,
                    name: area::name_arg(args)?.ok_or(AckError::BadArgs)?,
                    place: area::place_arg(args)?.ok_or(AckError::BadArgs)?,
                    paused: false,
                    hint: area::match_arg(&self.areas, args, None)?.flatten(),
                    habit: area::habit_arg(args)?.flatten(),
                    log: BTreeMap::new(),
                };
                self.created.push(a.id);
                self.areas.push(a);
                Ok(true)
            }
            "editArea" => {
                let id = task_id(args, "areaId")?;
                let name = area::name_arg(args)?;
                let place = area::place_arg(args)?;
                let hint = area::match_arg(&self.areas, args, Some(id))?;
                let habit = area::habit_arg(args)?;
                let paused = match args.get("paused") {
                    None => None,
                    Some(v) => Some(v.as_bool().ok_or(AckError::BadArgs)?),
                };
                let a = self.area_mut(args)?;
                let before = a.clone();
                a.name = name.unwrap_or_else(|| before.name.clone());
                a.place = place.unwrap_or(before.place);
                a.hint = hint.unwrap_or_else(|| before.hint.clone());
                a.habit = habit.unwrap_or_else(|| before.habit.clone());
                a.paused = paused.unwrap_or(before.paused);
                let lost_habit = before.habit.is_some() && a.habit.is_none();
                let (changed, closed) = (*a != before, a.paused || lost_habit);
                if closed && self.session_area.as_ref().is_some_and(|s| s.0 == id) {
                    self.session_area = None;
                }
                if paused == Some(true) {
                    let of = area::effective(&self.tasks, &self.areas);
                    self.selected.retain(|t| of.get(t) != Some(&id));
                    self.follow_selection();
                }
                Ok(changed)
            }
            "setOfficeHours" => {
                let h = area::hours_arg(args)?;
                Ok(std::mem::replace(&mut self.office_hours, h) != self.office_hours)
            }
            "logHabit" => {
                let day = area::day_arg(args)?;
                let int = |key: &str, range: std::ops::RangeInclusive<i64>| match args.get(key) {
                    None => Ok(None),
                    Some(v) => v
                        .as_i64()
                        .filter(|n| range.contains(n))
                        .map(Some)
                        .ok_or(AckError::BadArgs),
                };
                let add = int("add", -1_000..=1_000)?;
                let ms = int("ms", 1..=86_400_000)?;
                // A stretch is part of the session it came from.
                let best = int("bestMs", 1..=ms.unwrap_or(0))?;
                let flag = |key: &str| match args.get(key) {
                    None => Ok(None),
                    Some(v) => v.as_bool().map(Some).ok_or(AckError::BadArgs),
                };
                let (done, skip) = (flag("done")?, flag("skip")?);
                if add.is_none() && ms.is_none() && done.is_none() && skip.is_none() {
                    return Err(AckError::BadArgs);
                }
                let a = self.area_mut(args)?;
                if a.habit.is_none() {
                    return Err(AckError::BadArgs);
                }
                if let Some(ms) = ms {
                    a.add_ms(day, ms);
                }
                if let Some(best) = best {
                    a.note_best(day, best);
                }
                Ok(a.log_day(day, add, done, skip) || ms.is_some())
            }
            "startHabit" | "startArea" => {
                let day = area::day_arg(args)?.to_string();
                let a = self.area_mut(args)?;
                if a.paused || (action == "startHabit" && a.habit.is_none()) {
                    return Err(AckError::Failed);
                }
                let id = a.id;
                // One command, so a client cannot have the project started and the task refused.
                let task = match args.get("taskId") {
                    None => None,
                    Some(_) => Some(task_id(args, "taskId")?),
                };
                if let Some(t) = task {
                    self.selected = self.picked_in(id, t).ok_or(AckError::Unknown)?;
                    self.done.remove(&t);
                }
                let was = self.current_id;
                self.current_id = task;
                if self.timer.focusing {
                    // The running session keeps the day it started on, past midnight too.
                    if self.session_area.as_ref().is_some_and(|s| s.0 == id) {
                        return Ok(was != task);
                    }
                } else {
                    self.done.clear();
                    self.run_seq += 1;
                    self.timer.start(now);
                }
                self.session_area = Some((id, day));
                Ok(true)
            }
            // Project time has no task until the person picks one; `null` keeps it off every task.
            "assignTime" => {
                let day = area::day_arg(args)?;
                let to = match args.get("taskId") {
                    Some(Value::Null) => None,
                    _ => Some(task_id(args, "taskId")?),
                };
                if to.is_some_and(|id| !self.tasks.iter().any(|t| t.id == id)) {
                    return Err(AckError::Unknown);
                }
                let want = match args.get("ms") {
                    None => None,
                    Some(v) => Some(v.as_i64().filter(|ms| *ms > 0).ok_or(AckError::BadArgs)?),
                };
                let ms = self.area_mut(args)?.take_loose(day, want);
                if ms == 0 {
                    return Err(AckError::Failed);
                }
                if let Some(t) = self.tasks.iter_mut().find(|t| Some(t.id) == to) {
                    t.completed_work += ms as f64 / 3_600_000.0;
                }
                Ok(true)
            }
            "addTask" => {
                let title = title_arg(args)?.ok_or(AckError::BadArgs)?;
                let parent_id = parent_arg(&self.tasks, args, None)?.flatten();
                let priority = match args.get("priority") {
                    None | Some(Value::Null) => 2,
                    Some(v) => priority_arg(v)?,
                };
                self.tasks.push(WorkItem {
                    id: self.next_id,
                    title,
                    kind: "Task".into(),
                    state: "New".into(),
                    priority,
                    completed_work: 0.0,
                    iteration: String::new(),
                    parent_id,
                    notes: notes_arg(args)?.unwrap_or_default(),
                    estimate: estimate_arg(args)?.flatten(),
                    planned_on: planned_arg(args)?.flatten(),
                    area: area::area_arg(&self.areas, args)?.flatten(),
                    rev: 0,
                    ado: None,
                    ado_rev: 0,
                    area_hint: None,
                });
                self.created.push(self.next_id);
                self.next_id += 1;
                Ok(true)
            }
            "editTask" => {
                let id = task_id(args, "taskId")?;
                let title = title_arg(args)?;
                let priority = args.get("priority").map(priority_arg).transpose()?;
                let notes = notes_arg(args)?;
                let estimate = estimate_arg(args)?;
                let planned = planned_arg(args)?;
                let area = area::area_arg(&self.areas, args)?;
                let state = state_arg(args)?;
                let parent = parent_arg(&self.tasks, args, Some(id))?;
                if title.is_none()
                    && priority.is_none()
                    && notes.is_none()
                    && estimate.is_none()
                    && planned.is_none()
                    && area.is_none()
                    && state.is_none()
                    && parent.is_none()
                {
                    return Err(AckError::BadArgs);
                }
                let t = self
                    .tasks
                    .iter_mut()
                    .find(|t| t.id == id)
                    .ok_or(AckError::Unknown)?;
                check_rev(t, args)?;
                let before = t.clone();
                if let Some(title) = title {
                    t.title = title;
                }
                if let Some(p) = priority {
                    t.priority = p;
                }
                if let Some(n) = notes {
                    t.notes = n;
                }
                if let Some(e) = estimate {
                    t.estimate = e;
                }
                if let Some(d) = planned {
                    t.planned_on = d;
                }
                if let Some(a) = area {
                    t.area = a;
                }
                if let Some(s) = state {
                    t.state = s;
                }
                if let Some(p) = parent {
                    t.parent_id = p;
                }
                let changed = *t != before;
                if changed {
                    t.rev += 1;
                }
                // Same bookkeeping `completeTask` does: a task that just became done leaves the
                // selection and stops being the current one.
                let finished = t.is_done() && !before.is_done();
                if finished {
                    self.forget(id);
                }
                Ok(changed)
            }
            // The four actions below are the host's sync seam; no client sends them.
            "adoptState" => self.adopt(args),
            "applySync" => {
                if let Some(e) = args.get("error").and_then(Value::as_str) {
                    self.error = Some(e.chars().take(STATE_MAX * 4).collect());
                    return Ok(true);
                }
                let items: Vec<WorkItem> =
                    serde_json::from_value(args.get("tasks").cloned().ok_or(AckError::BadArgs)?)
                        .map_err(|_| AckError::BadArgs)?;
                self.apply(items);
                self.synced_at = Some(now);
                self.error = None;
                Ok(true)
            }
            "applyPush" => {
                let id = task_id(args, "taskId")?;
                let pushed = work_arg(args, "pushedWork")?;
                let remote = work_arg(args, "remoteWork")?;
                let state = state_arg(args)?;
                let priority = args.get("priority").map(priority_arg).transpose()?;
                let remote_rev = args.get("remoteRev").and_then(Value::as_u64);
                let t = self
                    .tasks
                    .iter_mut()
                    .find(|t| t.id == id)
                    .ok_or(AckError::Unknown)?;
                let link = t.ado.as_mut().ok_or(AckError::Unknown)?;
                let before = link.clone();
                // Only ever forward: a replayed or late commit must not re-open written hours.
                link.pushed_work = pushed.max(link.pushed_work);
                link.remote_work = remote;
                if let Some(s) = &state {
                    link.remote_state = s.clone();
                }
                if let Some(p) = priority {
                    link.remote_priority = Some(p);
                }
                if let Some(r) = remote_rev {
                    link.remote_rev = r;
                }
                let changed = *link != before;
                if let Some(s) = state {
                    t.state = s;
                }
                if let Some(p) = priority {
                    t.priority = p;
                }
                Ok(changed)
            }
            "setCompletedWork" => {
                let id = task_id(args, "taskId")?;
                let hours = work_arg(args, "hours")?;
                let t = self
                    .tasks
                    .iter_mut()
                    .find(|t| t.id == id)
                    .ok_or(AckError::Unknown)?;
                check_rev(t, args)?;
                if t.completed_work == hours {
                    return Ok(false);
                }
                t.completed_work = hours;
                // Unlike `settle`, a human typed this, so it bumps `rev` and loses a stale write.
                t.rev += 1;
                Ok(true)
            }
            "completeTask" => {
                let id = task_id(args, "taskId")?;
                let on = args
                    .get("on")
                    .and_then(Value::as_bool)
                    .ok_or(AckError::BadArgs)?;
                let t = self
                    .tasks
                    .iter_mut()
                    .find(|t| t.id == id)
                    .ok_or(AckError::Unknown)?;
                check_rev(t, args)?;
                let state = if on { "Done" } else { "New" };
                if t.state == state {
                    return Ok(false);
                }
                t.state = state.into();
                t.rev += 1;
                if on {
                    self.forget(id);
                }
                Ok(true)
            }
            "deleteTask" => {
                let id = task_id(args, "taskId")?;
                let t = self
                    .tasks
                    .iter()
                    .find(|t| t.id == id)
                    .ok_or(AckError::Unknown)?;
                check_rev(t, args)?;
                let gone: Vec<u64> = self
                    .tasks
                    .iter()
                    .filter(|t| t.id == id || t.parent_id == Some(id))
                    .map(|t| t.id)
                    .collect();
                self.tasks.retain(|t| !gone.contains(&t.id));
                for g in gone {
                    self.pomodoros.remove(&g);
                    self.forget(g);
                }
                Ok(true)
            }
            "markExported" => {
                let to = args
                    .get("to")
                    .and_then(Value::as_i64)
                    .ok_or(AckError::BadArgs)?;
                self.mark_exported(to);
                Ok(true)
            }
            "importHistory" => {
                let runs = args
                    .get("runs")
                    .and_then(Value::as_array)
                    .ok_or(AckError::BadArgs)?;
                if runs.len() > IMPORT_MAX {
                    return Err(AckError::BadArgs);
                }
                let mut known: BTreeSet<(i64, u64)> = self
                    .history
                    .iter()
                    .filter(|r| r.src.is_some())
                    .map(|r| (r.from, r.seq))
                    .collect();
                let mut added = 0;
                for v in runs {
                    let mut r: FocusRun =
                        serde_json::from_value(v.clone()).map_err(|_| AckError::BadArgs)?;
                    // The host decides the source; it never trusts a field the phone sent.
                    r.src = Some("device".into());
                    // Area ids are the host's own; the phone's would name some other area here.
                    r.area = None;
                    if r.to <= r.from || !known.insert((r.from, r.seq)) {
                        continue;
                    }
                    self.history.push(r);
                    added += 1;
                }
                if added > 0 {
                    self.history.sort_by_key(|r| r.from);
                    history::trim(&mut self.history, &mut self.daily);
                }
                Ok(added > 0)
            }
            // Planning a week is dozens of edits; applying half of them leaves the board wrong.
            "batch" => {
                let ops = args
                    .get("ops")
                    .and_then(Value::as_array)
                    .ok_or(AckError::BadArgs)?;
                if ops.len() > BATCH_MAX {
                    return Err(AckError::BadArgs);
                }
                let undo = (
                    self.tasks.clone(),
                    self.next_id,
                    self.selected.clone(),
                    self.done.clone(),
                    self.current_id,
                    self.pomodoros.clone(),
                );
                let mut changed = false;
                let mut failed = None;
                for op in ops {
                    let action = op.get("action").and_then(Value::as_str).unwrap_or_default();
                    // Only what `tier` accounts for; anything else would skip its approval.
                    let res = if matches!(
                        action,
                        "addTask" | "editTask" | "completeTask" | "deleteTask"
                    ) {
                        self.run(action, op.get("args").unwrap_or(&Value::Null))
                    } else {
                        Err(AckError::BadArgs)
                    };
                    match res {
                        Ok(c) => changed |= c,
                        Err(e) => {
                            failed = Some(e);
                            break;
                        }
                    }
                }
                if let Some(e) = failed {
                    (
                        self.tasks,
                        self.next_id,
                        self.selected,
                        self.done,
                        self.current_id,
                        self.pomodoros,
                    ) = undo;
                    self.created.clear();
                    return Err(e);
                }
                Ok(changed)
            }
            _ => Err(AckError::Unknown),
        }
    }

    /// The numbers behind the macOS Stats page; `tz_ms` is the viewer's UTC offset.
    pub fn stats(&self, tz_ms: i64) -> Value {
        history::stats(
            &self.history,
            &self.daily,
            &self.tasks,
            &self.areas,
            self.now(),
            tz_ms,
        )
    }

    /// Runs this engine has not pushed to a host yet, capped to one batch.
    pub fn unsent_history(&self) -> Vec<FocusRun> {
        self.history
            .iter()
            .filter(|r| r.src.is_none() && r.to > self.exported_to)
            .take(IMPORT_MAX)
            .cloned()
            .collect()
    }

    /// Moves the export watermark after a host acked an `importHistory` batch.
    pub fn mark_exported(&mut self, to: i64) {
        self.exported_to = self.exported_to.max(to);
    }
}

impl Module for FocusModule {
    fn name(&self) -> &str {
        "focus"
    }

    fn snapshot(&self) -> (u64, Value) {
        let t = &self.timer;
        let view = View {
            tasks: &self.tasks,
            selected: &self.selected,
            current_id: self.current_id,
            done: &self.done,
            mode: t.mode,
            phase: t.phase,
            is_focusing: t.focusing,
            is_running: t.running,
            ends_at: t.ends_at,
            started_at: t.started_at,
            remaining_ms: t.remaining_ms,
            elapsed_ms: t.elapsed_ms,
            total_ms: t.total_ms(),
            round: t.round,
            overtime: t.overtime,
            overtime_min: t.overtime_ms / 60_000,
            auto_next: t.auto_next,
            pomodoros: &self.pomodoros,
            synced_at: self.synced_at,
            sprint_name: &self.sprint_name,
            error: &self.error,
            areas: self.areas.iter().map(Area::shown).collect(),
            office_hours: &self.office_hours,
            task_areas: area::effective(&self.tasks, &self.areas),
            current_habit: self
                .session_area
                .as_ref()
                .filter(|_| self.current_id.is_none())
                .map(|(id, _)| *id)
                .filter(|id| self.areas.iter().any(|a| a.id == *id && a.habit.is_some())),
            current_area: self.session_area.as_ref().map(|(id, _)| *id),
        };
        (self.rev, serde_json::to_value(view).unwrap_or(json!({})))
    }

    fn tier(&self, action: &str, args: &Value) -> Option<Tier> {
        match action {
            "deleteTask" => Some(Tier::High),
            // The host's own sync seam: a remote principal reaches a person every time.
            "applySync" | "applyPush" | "adoptState" => Some(Tier::Top),
            // One batch asks once: a delete anywhere in it lifts the whole batch to High.
            "batch" if batch_ops(args).any(|a| a == "deleteTask") => Some(Tier::High),
            "selectMode" | "startFocus" | "stopFocus" | "pause" | "resume" | "selectTask"
            | "taskDone" | "toggleSelected" | "toggleGroup" | "addTask" | "editTask"
            | "setSprint" | "setTimer" | "completeTask" | "importHistory" | "markExported"
            | "setCompletedWork" | "batch" | "addArea" | "editArea" | "setOfficeHours"
            | "logHabit" | "startHabit" | "startArea" | "assignTime" => Some(Tier::Low),
            _ => None,
        }
    }

    fn describe(&self, action: &str, args: &Value) -> Option<String> {
        let ids: Vec<u64> = match action {
            "deleteTask" => args["taskId"].as_u64().into_iter().collect(),
            "batch" => args["ops"]
                .as_array()?
                .iter()
                .filter(|op| op["action"] == "deleteTask")
                .filter_map(|op| op["args"]["taskId"].as_u64())
                .collect(),
            _ => return None,
        };
        let gone: Vec<String> = self
            .tasks
            .iter()
            .filter(|t| ids.contains(&t.id) || t.parent_id.is_some_and(|p| ids.contains(&p)))
            .map(|t| t.title.replace(['\n', '\r'], " "))
            .collect();
        (!gone.is_empty()).then(|| gone.join("\n"))
    }

    fn created(&self) -> &[u64] {
        &self.created
    }

    fn persisted(&self) -> Option<Value> {
        Some(FocusModule::persisted(self))
    }

    fn query(&self, name: &str, args: &Value) -> Option<Value> {
        match name {
            "stats" => Some(self.stats(args.get("tzMs").and_then(Value::as_i64).unwrap_or(0))),
            "today" => Some(crate::history::today(
                &self.history,
                self.now(),
                args.get("tzMs").and_then(Value::as_i64).unwrap_or(0),
            )),
            "unsentHistory" => serde_json::to_value(self.unsent_history()).ok(),
            "adoPending" => Some(json!(self.ado_pending())),
            "edits" => Some(json!({
                "edits": self.edits,
                "editedAt": self.edited_at,
                "busy": self.timer.focusing,
                "empty": self.tasks.is_empty() && self.areas.is_empty()
                    && self.history.is_empty() && self.daily.is_empty(),
            })),
            _ => None,
        }
    }

    fn tick(&mut self, now_ms: i64) -> bool {
        let focus_end = self.timer.ends_at.unwrap_or(now_ms).min(now_ms);
        let outcome = self.timer.tick(now_ms);
        if outcome == Tick::FocusDone {
            if let Some(id) = self.current_id {
                *self.pomodoros.entry(id).or_insert(0) += 1;
            }
        } else if outcome == Tick::Advanced {
            self.run_seq += 1;
        }
        let changed = outcome != Tick::Idle;
        if changed {
            // A phone asleep in the background ticks late; credit the round up to where it ended, not to now.
            // Both ends of a round are stamped where the clock ran out, not where a sleeping phone woke up.
            self.settle(focus_end);
            if outcome == Tick::FocusDone {
                if let Some(last) = self.history.last_mut() {
                    last.done = last.src.is_none() && last.seq == self.run_seq;
                }
            }
            self.rev += 1;
        }
        changed
    }

    fn next_tick(&self) -> Option<i64> {
        self.timer.next_tick()
    }

    fn command<'a>(
        &'a mut self,
        action: &'a str,
        args: &'a Value,
    ) -> BoxFuture<'a, Result<(), AckError>> {
        Box::pin(async move {
            let now = self.now();
            self.settle(now);
            self.created.clear();
            let changed = self.run(action, args);
            self.settle(now);
            if changed? {
                self.rev += 1;
                if !matches!(action, "applySync" | "adoptState") {
                    self.edited(now);
                }
            }
            Ok(())
        })
    }
}
