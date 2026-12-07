use pocketdesk_focus::*;

const MIN: i64 = 60_000;
const _: () = assert!(LONG_BREAK_MS > SHORT_BREAK_MS);

#[test]
fn pomodoro_counts_down_on_absolute_time() {
    let mut t = Timer::default();
    t.start(1_000);
    assert_eq!(t.ends_at, Some(1_000 + FOCUS_MS));
    // A late or skipped tick does not drift the deadline.
    assert_eq!(t.tick(1_000 + FOCUS_MS - 1), Tick::Idle);
    assert_eq!(t.ends_at, Some(1_000 + FOCUS_MS));
}

#[test]
fn pause_and_resume_keep_the_remaining_time() {
    let mut t = Timer::default();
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
    let mut t = Timer::default();
    assert!(t.set_mode(Mode::Timer));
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
    let mut t = Timer::default();
    t.start(0);
    assert_eq!(t.tick(FOCUS_MS), Tick::FocusDone);
    assert_eq!((t.phase, t.running, t.round), (Phase::ShortBreak, true, 1));
    assert_eq!(t.ends_at, Some(FOCUS_MS + SHORT_BREAK_MS));

    assert_eq!(t.tick(FOCUS_MS + SHORT_BREAK_MS), Tick::Advanced);
    assert_eq!((t.phase, t.running, t.round), (Phase::Focus, false, 2));
    assert_eq!(t.remaining_ms, FOCUS_MS);
    assert_eq!(t.tick(i64::MAX), Tick::Idle, "no self-start after a break");

    assert!(t.resume(10_000_000));
    assert_eq!(t.ends_at, Some(10_000_000 + FOCUS_MS));
}

#[test]
fn every_fourth_round_gets_a_long_break() {
    let mut t = Timer::default();
    t.start(0);
    let mut now = 0;
    for round in 1..=ROUNDS_BEFORE_LONG {
        now += FOCUS_MS;
        assert_eq!(t.tick(now), Tick::FocusDone);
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
fn mode_cannot_change_mid_session() {
    let mut t = Timer::default();
    t.start(0);
    assert!(!t.set_mode(Mode::Timer));
    t.stop();
    assert!(t.set_mode(Mode::Timer));
}
