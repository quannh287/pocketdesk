use crate::{focus_tasks, toggle_group, Mode, Phase, Tick, Timer, WorkItem};
use pocketdesk_app::{BoxFuture, Module, Tier};
use pocketdesk_protocol::AckError;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

/// Milliseconds since the Unix epoch; injected so tests control time.
pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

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
    /// Start of focus time not yet added to the current task's `completed_work`.
    credited_at: Option<i64>,
    synced_at: Option<i64>,
    error: Option<String>,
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
    pomodoros: &'a BTreeMap<u64, u32>,
    synced_at: Option<i64>,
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
            credited_at: None,
            synced_at: None,
            error: None,
        }
    }

    fn now(&self) -> i64 {
        (self.clock)()
    }

    fn first_focus_task(&self) -> Option<u64> {
        focus_tasks(&self.tasks, &self.selected)
            .first()
            .map(|t| t.id)
    }

    /// Replaces the task list after a sync; keeps selection and current task where still valid.
    pub fn apply(&mut self, items: Vec<WorkItem>) {
        let ids: BTreeSet<u64> = items.iter().map(|t| t.id).collect();
        self.next_id = self
            .next_id
            .max(items.iter().map(|t| t.id).max().unwrap_or(0) + 1);
        self.tasks = items;
        self.selected.retain(|id| ids.contains(id));
        if self.current_id.is_some_and(|id| !ids.contains(&id)) {
            self.current_id = self.first_focus_task();
        }
        self.rev += 1;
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
        self.tasks = p.tasks;
        self.rev += 1;
        true
    }

    /// Drops a task from the session (selection, done, current) after it is deleted or completed.
    fn forget(&mut self, id: u64) {
        self.selected.remove(&id);
        self.done.remove(&id);
        if self.current_id == Some(id) {
            self.current_id = self.first_focus_task();
        }
    }

    /// Adds focus time since the last call to the current task, then re-arms if focus is still running.
    /// Host-owned and does not bump the task's `rev`, so a client editing that task is not refused.
    fn settle(&mut self, now: i64) {
        if let (Some(since), Some(id)) = (self.credited_at, self.current_id) {
            if let Some(t) = self.tasks.iter_mut().find(|t| t.id == id) {
                t.completed_work += (now - since).max(0) as f64 / 3_600_000.0;
            }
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
                    .set_mode(mode)
                    .then_some(true)
                    .ok_or(AckError::Failed)
            }
            "startFocus" => {
                let first = self.first_focus_task().ok_or(AckError::Failed)?;
                self.done.clear();
                self.current_id = Some(first);
                self.timer.start(now);
                Ok(true)
            }
            "stopFocus" => {
                let was = self.timer.focusing;
                if was {
                    self.timer.stop();
                }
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
                if !focus_tasks(&self.tasks, &self.selected)
                    .iter()
                    .any(|t| t.id == id)
                {
                    return Err(AckError::Unknown);
                }
                if self.current_id == Some(id) && !self.done.contains(&id) {
                    return Ok(false);
                }
                self.done.remove(&id);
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
                    self.current_id = focus_tasks(&self.tasks, &self.selected)
                        .iter()
                        .find(|t| !self.done.contains(&t.id))
                        .map(|t| t.id);
                }
                Ok(true)
            }
            "toggleSelected" => {
                let id = task_id(args, "taskId")?;
                if !self.tasks.iter().any(|t| t.id == id) {
                    return Err(AckError::Unknown);
                }
                if !self.selected.remove(&id) {
                    self.selected.insert(id);
                }
                Ok(true)
            }
            "toggleGroup" => {
                let id = task_id(args, "groupId")?;
                let before = self.selected.clone();
                toggle_group(&self.tasks, &mut self.selected, id);
                Ok(before != self.selected)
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
                    rev: 0,
                });
                self.next_id += 1;
                Ok(true)
            }
            "editTask" => {
                let id = task_id(args, "taskId")?;
                let title = title_arg(args)?;
                let priority = args.get("priority").map(priority_arg).transpose()?;
                let notes = notes_arg(args)?;
                let estimate = estimate_arg(args)?;
                let parent = parent_arg(&self.tasks, args, Some(id))?;
                if title.is_none()
                    && priority.is_none()
                    && notes.is_none()
                    && estimate.is_none()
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
                if let Some(p) = parent {
                    t.parent_id = p;
                }
                let changed = *t != before;
                if changed {
                    t.rev += 1;
                }
                Ok(changed)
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
            _ => Err(AckError::Unknown),
        }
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
            pomodoros: &self.pomodoros,
            synced_at: self.synced_at,
            error: &self.error,
        };
        (self.rev, serde_json::to_value(view).unwrap_or(json!({})))
    }

    fn tier(&self, action: &str) -> Option<Tier> {
        match action {
            "deleteTask" => Some(Tier::High),
            "selectMode" | "startFocus" | "stopFocus" | "pause" | "resume" | "selectTask"
            | "taskDone" | "toggleSelected" | "toggleGroup" | "addTask" | "editTask"
            | "completeTask" => Some(Tier::Low),
            _ => None,
        }
    }

    fn persisted(&self) -> Option<Value> {
        Some(FocusModule::persisted(self))
    }

    fn tick(&mut self, now_ms: i64) -> bool {
        let focus_end = self.timer.ends_at.unwrap_or(now_ms).min(now_ms);
        let outcome = self.timer.tick(now_ms);
        if outcome == Tick::FocusDone {
            if let Some(id) = self.current_id {
                *self.pomodoros.entry(id).or_insert(0) += 1;
            }
        }
        let changed = outcome != Tick::Idle;
        if changed {
            // A phone asleep in the background ticks late; credit the round up to where it ended, not to now.
            self.settle(if outcome == Tick::FocusDone {
                focus_end
            } else {
                now_ms
            });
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
            let changed = self.run(action, args);
            self.settle(now);
            if changed? {
                self.rev += 1;
            }
            Ok(())
        })
    }
}
