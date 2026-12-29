//! Focus module: sprint tasks grouped by parent, plus the Pomodoro/Timer state machine.
//! Behavior ported from Sources/FocusDesk/Store.swift; see docs/protocol.md for the wire state.

mod area;
mod date;
mod grouping;
mod history;
mod model;
mod state;
mod timer;
mod today;

pub use area::{Area, Habit, HabitDay, OfficeHours, Place, Unit, NO_AREA};
pub use date::{civil_from_days, days_from_civil};
pub use grouping::{children_of, focus_groups, focus_tasks, roots, toggle_group, FocusGroup};
pub use history::{stats, today, DayStat, FocusRun, HISTORY_MAX, IMPORT_MAX};
pub use model::{sorted_for_focus, AdoLink, WorkItem};
pub use state::{Clock, FocusModule};
pub use timer::{
    Mode, Phase, Tick, Timer, FOCUS_MS, LONG_BREAK_MS, OVERTIME_MS, ROUNDS_BEFORE_LONG,
    SHORT_BREAK_MS, STALE_MS,
};
pub use today::{plan_days, today_view, DayMove};
