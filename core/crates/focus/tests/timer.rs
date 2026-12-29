use pocketdesk_focus::*;

const MIN: i64 = 60_000;
const _: () = assert!(LONG_BREAK_MS > SHORT_BREAK_MS);

fn legacy() -> Timer {
    Timer {
        overtime_ms: OVERTIME_MS,
        auto_next: false,
        ..Timer::default()
    }
}

#[test]
fn pomodoro_counts_down_on_absolute_time() {
    let mut t = legacy();
    t.start(1_000);
    assert_eq!(t.ends_at, Some(1_000 + FOCUS_MS));
    // A late or skipped tick does not drift the deadline.
    assert_eq!(t.tick(1_000 + FOCUS_MS - 1), Tick::Idle);
    assert_eq!(t.ends_at, Some(1_000 + FOCUS_MS));
}

#[test]
fn pause_and_resume_keep_the_remaining_time() {
    let mut t = legacy();
    t.start(0);
    assert!(t.pause(10 * MIN));
    assert_eq!(t.remaining_ms, FOCUS_MS - 10 * MIN);
    assert_eq!(t.tick(999 * MIN), Tick::Idle, "paused timers never fire");
    assert!(t.resume(100 * MIN));
    assert_eq!(t.ends_at, Some(100 * MIN + FOCUS_MS - 10 * MIN));
    assert!(!t.resume(101 * MIN), "already running");
}

#[test]
fn stopwatch_keeps_elapsed_across_pause() {
    let mut t = legacy();
    assert!(t.set_mode(Mode::Timer, 0));
    t.start(5_000);
    assert_eq!(t.ends_at, None);
    assert!(t.pause(65_000));
    assert_eq!(t.elapsed_ms, 60_000);
    assert!(t.resume(500_000));
    assert_eq!(t.started_at, Some(440_000));
    assert_eq!(t.tick(i64::MAX), Tick::Idle, "a stopwatch never ends");
}

#[test]
fn focus_then_short_break_then_waits_for_the_user() {
    let mut t = legacy();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!(t.tick(FOCUS_MS + OVERTIME_MS), Tick::BreakStarted);
    assert_eq!((t.phase, t.running, t.round), (Phase::ShortBreak, true, 1));
    let break_end = FOCUS_MS + OVERTIME_MS + SHORT_BREAK_MS;
    assert_eq!(t.ends_at, Some(break_end));

    assert_eq!(t.tick(break_end), Tick::Advanced);
    assert_eq!((t.phase, t.running, t.round), (Phase::Focus, false, 2));
    assert_eq!(t.remaining_ms, FOCUS_MS);
    assert_eq!(t.tick(i64::MAX), Tick::Idle, "no self-start after a break");

    assert!(t.resume(10_000_000));
    assert_eq!(t.ends_at, Some(10_000_000 + FOCUS_MS));
}

#[test]
fn every_fourth_round_gets_a_long_break() {
    let mut t = legacy();
    t.start(0);
    let mut now = 0;
    for round in 1..=ROUNDS_BEFORE_LONG {
        now += FOCUS_MS;
        assert_eq!(t.tick(now), Tick::FocusDone);
        now += OVERTIME_MS;
        assert_eq!(t.tick(now), Tick::BreakStarted);
        let expect = if round == ROUNDS_BEFORE_LONG {
            Phase::LongBreak
        } else {
            Phase::ShortBreak
        };
        assert_eq!(t.phase, expect, "round {round}");
        now = t.ends_at.unwrap();
        assert_eq!(t.tick(now), Tick::Advanced);
        t.resume(now);
    }
    assert_eq!(t.round, ROUNDS_BEFORE_LONG + 1);
}

#[test]
fn flipping_to_the_stopwatch_mid_round_keeps_the_time_spent() {
    let mut t = legacy();
    t.start(0);
    assert!(t.set_mode(Mode::Timer, 10 * MIN));
    // started_at stays the round's start, so the stopwatch reads 10:00 instead of restarting at 0:00.
    assert_eq!(t.started_at, Some(0));
    assert_eq!(t.ends_at, None);

    assert!(t.set_mode(Mode::Pomodoro, 15 * MIN));
    assert_eq!(
        t.ends_at,
        Some(15 * MIN + FOCUS_MS - 15 * MIN),
        "10 phút còn lại của vòng"
    );
}

#[test]
fn flipping_while_paused_carries_the_time_too() {
    let mut t = legacy();
    t.start(0);
    assert!(t.pause(8 * MIN));
    assert!(t.set_mode(Mode::Timer, 9 * MIN));
    assert_eq!((t.running, t.elapsed_ms), (false, 8 * MIN));
    assert!(t.set_mode(Mode::Pomodoro, 9 * MIN));
    assert_eq!(t.remaining_ms, FOCUS_MS - 8 * MIN);
}

#[test]
fn a_break_refuses_the_flip() {
    let mut t = legacy();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!(t.tick(FOCUS_MS + OVERTIME_MS), Tick::BreakStarted);
    assert!(
        !t.set_mode(Mode::Timer, FOCUS_MS + OVERTIME_MS + MIN),
        "nothing to carry out of a break"
    );
    assert_eq!(t.mode, Mode::Pomodoro);
}

#[test]
fn mode_changes_freely_outside_a_session() {
    let mut t = legacy();
    assert!(t.set_mode(Mode::Timer, 0));
    t.start(0);
    t.stop();
    assert!(t.set_mode(Mode::Pomodoro, MIN));
}

#[test]
fn overtime_counts_up_until_you_stop() {
    let mut t = legacy();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!((t.phase, t.overtime, t.running), (Phase::Focus, true, true));
    assert_eq!(
        t.started_at,
        Some(0),
        "the clock reads 25:xx, counting up from the round start"
    );
    assert_eq!(
        t.tick(FOCUS_MS + MIN),
        Tick::Idle,
        "nothing happens while you keep working"
    );

    // Stopping work is what starts the break, so pause means "nghỉ" here.
    assert!(t.pause(FOCUS_MS + 2 * MIN));
    assert_eq!(
        (t.phase, t.overtime, t.running),
        (Phase::ShortBreak, false, true)
    );
    assert_eq!(t.ends_at, Some(FOCUS_MS + 2 * MIN + SHORT_BREAK_MS));
}

#[test]
fn overtime_ends_on_its_own_after_the_grace() {
    let mut t = legacy();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!(
        t.ends_at,
        Some(FOCUS_MS + OVERTIME_MS),
        "the grace is bounded"
    );
    assert_eq!(t.tick(FOCUS_MS + OVERTIME_MS), Tick::BreakStarted);
    assert_eq!((t.phase, t.overtime), (Phase::ShortBreak, false));
    // Stamped where the grace ran out, not where a sleeping phone woke up.
    assert_eq!(t.ends_at, Some(FOCUS_MS + OVERTIME_MS + SHORT_BREAK_MS));
}

#[test]
fn leaving_overtime_for_the_stopwatch_keeps_counting() {
    let mut t = legacy();
    t.start(0);
    t.tick(FOCUS_MS);
    assert!(t.set_mode(Mode::Timer, FOCUS_MS + MIN));
    assert_eq!((t.overtime, t.ends_at), (false, None));
    assert_eq!(t.started_at, Some(0), "26 phút đã làm vẫn là 26 phút");
}

#[test]
fn default_goes_straight_to_the_break_and_back_to_focus() {
    let mut t = Timer::default();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!(
        (t.phase, t.running, t.overtime),
        (Phase::ShortBreak, true, false)
    );
    let end = FOCUS_MS + SHORT_BREAK_MS;
    assert_eq!(t.tick(end + 7), Tick::Advanced);
    assert_eq!((t.phase, t.running, t.round), (Phase::Focus, true, 2));
    assert_eq!(
        t.ends_at,
        Some(end + FOCUS_MS),
        "a late tick does not shift the round"
    );
}

#[test]
fn auto_next_stops_after_the_long_break() {
    let mut t = Timer::default();
    t.start(0);
    let mut now = 0;
    for round in 1..=ROUNDS_BEFORE_LONG {
        now += FOCUS_MS;
        assert_eq!(t.tick(now), Tick::FocusDone);
        now += if round < ROUNDS_BEFORE_LONG {
            SHORT_BREAK_MS
        } else {
            LONG_BREAK_MS
        };
        assert_eq!(t.tick(now), Tick::Advanced);
        assert_eq!(t.running, round < ROUNDS_BEFORE_LONG, "round {round}");
    }
    assert_eq!(
        (t.phase, t.ends_at),
        (Phase::Focus, None),
        "waits for a tap"
    );
}

#[test]
fn auto_next_waits_when_the_tick_comes_late() {
    let mut t = Timer::default();
    t.start(0);
    t.tick(FOCUS_MS);
    assert_eq!(
        t.tick(FOCUS_MS + SHORT_BREAK_MS + STALE_MS + 1),
        Tick::Advanced
    );
    assert!(!t.running, "the machine slept through the break");
}
