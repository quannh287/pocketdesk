use crate::{focus_tasks, toggle_group, Mode, Tick, Timer, WorkItem};
use pocketdesk_app::{BoxFuture, Module, Tier};
use pocketdesk_protocol::AckError;
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

/// Milliseconds since the Unix epoch; injected so tests control time.
pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

pub struct FocusModule {
    clock: Clock,
    rev: u64,
    tasks: Vec<WorkItem>,
    selected: BTreeSet<u64>,
    current_id: Option<u64>,
    done: BTreeSet<u64>,
    pomodoros: BTreeMap<u64, u32>,
    timer: Timer,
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
    round: u32,
    pomodoros: &'a BTreeMap<u64, u32>,
    synced_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: &'a Option<String>,
}

fn task_id(args: &Value, key: &str) -> Result<u64, AckError> {
    args.get(key).and_then(Value::as_u64).ok_or(AckError::BadArgs)
}

impl FocusModule {
    pub fn new(clock: Clock) -> Self {
        FocusModule {
            clock,
            rev: 1,
            tasks: vec![],
            selected: BTreeSet::new(),
            current_id: None,
            done: BTreeSet::new(),
            pomodoros: BTreeMap::new(),
            timer: Timer::default(),
            synced_at: None,
            error: None,
        }
    }

    fn now(&self) -> i64 {
        (self.clock)()
    }

    fn first_focus_task(&self) -> Option<u64> {
        focus_tasks(&self.tasks, &self.selected).first().map(|t| t.id)
    }

    /// Replaces the task list after a sync; keeps selection and current task where still valid.
    pub fn apply(&mut self, items: Vec<WorkItem>) {
        let ids: BTreeSet<u64> = items.iter().map(|t| t.id).collect();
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
                self.timer.set_mode(mode).then_some(true).ok_or(AckError::Failed)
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
                Ok(was)
            }
            "pause" => self.timer.pause(now).then_some(true).ok_or(AckError::Failed),
            "resume" => self.timer.resume(now).then_some(true).ok_or(AckError::Failed),
            "selectTask" => {
                let id = task_id(args, "taskId")?;
                if !focus_tasks(&self.tasks, &self.selected).iter().any(|t| t.id == id) {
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
                if !focus_tasks(&self.tasks, &self.selected).iter().any(|t| t.id == id) {
                    return Err(AckError::Unknown);
                }
                self.done.insert(id);
                if self.current_id == Some(id) {
                    self.current_id =
                        focus_tasks(&self.tasks, &self.selected).iter().find(|t| !self.done.contains(&t.id)).map(|t| t.id);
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
            round: t.round,
            pomodoros: &self.pomodoros,
            synced_at: self.synced_at,
            error: &self.error,
        };
        (self.rev, serde_json::to_value(view).unwrap_or(json!({})))
    }

    fn tier(&self, action: &str) -> Option<Tier> {
        matches!(
            action,
            "selectMode" | "startFocus" | "stopFocus" | "pause" | "resume" | "selectTask" | "taskDone" | "toggleSelected" | "toggleGroup"
        )
        .then_some(Tier::Low)
    }

    fn tick(&mut self, now_ms: i64) -> bool {
        let outcome = self.timer.tick(now_ms);
        if outcome == Tick::FocusDone {
            if let Some(id) = self.current_id {
                *self.pomodoros.entry(id).or_insert(0) += 1;
            }
        }
        let changed = outcome != Tick::Idle;
        if changed {
            self.rev += 1;
        }
        changed
    }

    fn command<'a>(&'a mut self, action: &'a str, args: &'a Value) -> BoxFuture<'a, Result<(), AckError>> {
        Box::pin(async move {
            if self.run(action, args)? {
                self.rev += 1;
            }
            Ok(())
        })
    }
}
