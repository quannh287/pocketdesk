//! Pure state machine on absolute millisecond timestamps; no I/O, time is passed in.

use serde::{Deserialize, Serialize};

pub const FOCUS_MS: i64 = 25 * 60_000;
pub const SHORT_BREAK_MS: i64 = 5 * 60_000;
pub const LONG_BREAK_MS: i64 = 15 * 60_000;
/// Longest overtime to offer; 0 (the default) goes straight to the break. Unbounded, a phone that slept
/// through the round would credit the sleep as work (ADR 0016, ADR 0020).
pub const OVERTIME_MS: i64 = 5 * 60_000;
/// A long break follows every Nth focus round.
pub const ROUNDS_BEFORE_LONG: u32 = 4;
/// A break that ends this much before the tick arrives means nobody was watching (ADR 0042).
pub const STALE_MS: i64 = 60_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Mode {
    Pomodoro,
    Timer,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Phase {
    Focus,
    ShortBreak,
    LongBreak,
}

impl Phase {
    fn len_ms(self) -> i64 {
        match self {
            Phase::Focus => FOCUS_MS,
            Phase::ShortBreak => SHORT_BREAK_MS,
            Phase::LongBreak => LONG_BREAK_MS,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tick {
    Idle,
    /// A break started or ended.
    Advanced,
    /// A focus round just completed (the caller credits a pomodoro to the current task); overtime starts.
    FocusDone,
    /// Overtime ran out and the break began; the round was already credited at `FocusDone`.
    BreakStarted,
}

/// While running, clients derive the clock from `ends_at` (Pomodoro) or `started_at` (Timer).
/// `remaining_ms` and `elapsed_ms` are only meaningful while paused or waiting.
#[derive(Clone, Debug, PartialEq)]
pub struct Timer {
    pub mode: Mode,
    pub phase: Phase,
    pub focusing: bool,
    pub running: bool,
    pub started_at: Option<i64>,
    pub ends_at: Option<i64>,
    pub remaining_ms: i64,
    pub elapsed_ms: i64,
    pub round: u32,
    /// Past 25:00 and still working: the clock counts up and the break waits for you (ADR 0016).
    pub overtime: bool,
    /// How long a finished round may count up before the break starts by itself; 0 = no overtime.
    pub overtime_ms: i64,
    /// A finished break starts the next focus round instead of waiting for a tap; never after a long break
    /// or a late tick, so a forgotten session stops (ADR 0042).
    pub auto_next: bool,
}

impl Default for Timer {
    fn default() -> Self {
        Timer {
            mode: Mode::Pomodoro,
            phase: Phase::Focus,
            focusing: false,
            running: false,
            started_at: None,
            ends_at: None,
            remaining_ms: FOCUS_MS,
            elapsed_ms: 0,
            round: 1,
            overtime: false,
            overtime_ms: 0,
            auto_next: true,
        }
    }
}

impl Timer {
    /// Length of the current phase for the progress ring; 0 for the open-ended stopwatch.
    pub fn total_ms(&self) -> i64 {
        if self.mode == Mode::Pomodoro {
            self.phase.len_ms()
        } else {
            0
        }
    }

    /// Flipping mid-session carries the time already spent in this round over to the other clock;
    /// a break has nothing to carry, so it is refused there.
    pub fn set_mode(&mut self, mode: Mode, now: i64) -> bool {
        if !self.focusing {
            self.mode = mode;
            return true;
        }
        if self.phase != Phase::Focus {
            return false;
        }
        let spent = self.spent_ms(now);
        self.mode = mode;
        match mode {
            Mode::Timer => {
                self.overtime = false;
                self.remaining_ms = 0;
                self.ends_at = None;
                if self.running {
                    self.started_at = Some(now - spent);
                } else {
                    self.elapsed_ms = spent;
                }
            }
            Mode::Pomodoro => {
                self.elapsed_ms = 0;
                // Past 25 minutes the round is already over: `tick` then ends it on the next poll.
                let left = (FOCUS_MS - spent).max(0);
                if self.running {
                    self.started_at = Some(now - spent);
                    self.ends_at = Some(now + left);
                    self.remaining_ms = 0;
                } else {
                    self.remaining_ms = left;
                }
            }
        }
        true
    }

    /// Time spent in the current round, read from whichever clock is showing it.
    fn spent_ms(&self, now: i64) -> i64 {
        if self.running {
            return (now - self.started_at.unwrap_or(now)).max(0);
        }
        match self.mode {
            Mode::Pomodoro => (self.phase.len_ms() - self.remaining_ms).max(0),
            Mode::Timer => self.elapsed_ms,
        }
    }

    pub fn start(&mut self, now: i64) {
        *self = Timer {
            mode: self.mode,
            overtime_ms: self.overtime_ms,
            auto_next: self.auto_next,
            focusing: true,
            running: true,
            started_at: Some(now),
            ..Timer::default()
        };
        if self.mode == Mode::Pomodoro {
            self.ends_at = Some(now + FOCUS_MS);
        }
    }

    pub fn stop(&mut self) {
        *self = Timer {
            mode: self.mode,
            overtime_ms: self.overtime_ms,
            auto_next: self.auto_next,
            ..Timer::default()
        };
    }

    pub fn pause(&mut self, now: i64) -> bool {
        if !self.focusing || !self.running {
            return false;
        }
        if self.overtime {
            return self.start_break(now);
        }
        match self.mode {
            Mode::Pomodoro => self.remaining_ms = (self.ends_at.unwrap_or(now) - now).max(0),
            Mode::Timer => self.elapsed_ms = now - self.started_at.unwrap_or(now),
        }
        self.running = false;
        self.ends_at = None;
        self.started_at = None;
        true
    }

    /// Also starts the next round after a break (only when `auto_next` is off does the machine wait).
    pub fn resume(&mut self, now: i64) -> bool {
        if !self.focusing || self.running {
            return false;
        }
        match self.mode {
            Mode::Pomodoro => {
                self.ends_at = Some(now + self.remaining_ms);
                self.started_at = Some(now - (self.phase.len_ms() - self.remaining_ms));
            }
            Mode::Timer => self.started_at = Some(now - self.elapsed_ms),
        }
        self.running = true;
        self.remaining_ms = 0;
        self.elapsed_ms = 0;
        true
    }

    /// The break the finished round earns; overtime holds it until you stop working.
    fn start_break(&mut self, now: i64) -> bool {
        self.overtime = false;
        self.phase = if self.round.is_multiple_of(ROUNDS_BEFORE_LONG) {
            Phase::LongBreak
        } else {
            Phase::ShortBreak
        };
        self.running = true;
        self.started_at = Some(now);
        self.ends_at = Some(now + self.phase.len_ms());
        self.remaining_ms = 0;
        self.elapsed_ms = 0;
        true
    }

    /// When `tick` next changes something; only a running Pomodoro has a deadline.
    pub fn next_tick(&self) -> Option<i64> {
        (self.running && self.mode == Mode::Pomodoro)
            .then_some(self.ends_at)
            .flatten()
    }

    pub fn tick(&mut self, now: i64) -> Tick {
        let due =
            self.running && self.mode == Mode::Pomodoro && self.ends_at.is_some_and(|e| now >= e);
        if !due {
            return Tick::Idle;
        }
        if self.phase == Phase::Focus {
            // Where the clock said the round (or its overtime) ran out, which is not `now` on a phone that woke late.
            let deadline = self.ends_at.unwrap_or(now);
            if self.overtime {
                self.start_break(deadline);
                return Tick::BreakStarted;
            }
            if self.overtime_ms == 0 {
                self.start_break(deadline);
                return Tick::FocusDone;
            }
            // 25:00 credits the round, then the clock counts up until you stop or the grace runs out.
            self.overtime = true;
            self.ends_at = Some(deadline + self.overtime_ms);
            Tick::FocusDone
        } else {
            let deadline = self.ends_at.unwrap_or(now);
            self.phase = Phase::Focus;
            let set_done = self.round.is_multiple_of(ROUNDS_BEFORE_LONG);
            let woke_late = now - deadline > STALE_MS;
            self.round += 1;
            self.remaining_ms = FOCUS_MS;
            if self.auto_next && !set_done && !woke_late {
                self.started_at = Some(deadline);
                self.ends_at = Some(deadline + FOCUS_MS);
                self.remaining_ms = 0;
            } else {
                self.running = false;
                self.started_at = None;
                self.ends_at = None;
            }
            Tick::Advanced
        }
    }
}
