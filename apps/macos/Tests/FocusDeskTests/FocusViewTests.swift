import Foundation
import Testing
@testable import FocusDesk

@Suite("Tìm task")
struct FuzzySearchTests {
    private func task(_ id: Int, _ title: String, parent: Int? = nil) -> PTask {
        PTask(id: id, title: title, type: "Task", state: "New", priority: 2, parentId: parent, rev: 1, notes: nil, estimate: nil, completedWork: nil)
    }

    @Test func matchesSubstringIgnoringCaseAndDiacritics() {
        #expect(searchMatch("[GAL] Activities", "ACTI"))
        #expect(!searchMatch("[GAL] Activities", "gact"))
        #expect(searchMatch("Sửa đăng nhập", "dang nhap"))
        #expect(!searchMatch("[GAL] Activities", "zz"))
        #expect(searchMatch("bất kỳ", ""))
    }

    @Test func rootStaysWhenOnlyAChildMatches() {
        var f = FocusSnapshot.empty
        f.tasks = [task(1, "Sprint PBI"), task(2, "Viết test", parent: 1), task(3, "Khác")]
        #expect(f.roots(matching: "test").map(\.id) == [1])
        #expect(f.roots(matching: "#3").map(\.id) == [3])
        #expect(f.roots(matching: "zzz").isEmpty)
    }
}

@Suite("Quá giờ")
struct OvertimeTests {
    /// Started 26 minutes ago, still in the round: the clock counts up past 25:00.
    private var running: FocusSnapshot {
        var f = FocusSnapshot.empty
        f.isFocusing = true
        f.isRunning = true
        f.overtime = true
        f.startedAt = 0
        return f
    }

    @Test func clockCountsUpFromTheRoundEnd() {
        #expect(running.clockText(now: 26 * 60_000) == "+01:00")
        #expect(running.clockText(now: 25 * 60_000) == "+00:00")
        #expect(running.phaseLabel == "Pomodoro · quá giờ")
    }

    @Test func aNormalRoundStillCountsDown() {
        var f = FocusSnapshot.empty
        f.isFocusing = true
        f.isRunning = true
        f.endsAt = 25 * 60_000
        #expect(f.clockText(now: 24 * 60_000) == "01:00")
        #expect(f.phaseLabel == "Pomodoro · vòng 1/4")
    }
}

@Suite("Icon thanh menu")
struct PhaseSymbolTests {
    @Test func eachSessionStateHasItsOwnSymbol() {
        var f = FocusSnapshot.empty
        f.isFocusing = true
        f.isRunning = true
        #expect(f.phaseSymbol == "brain.head.profile.fill")
        f.overtime = true
        #expect(f.phaseSymbol == "flame.fill")
        f.overtime = false
        f.phase = "shortBreak"
        #expect(f.phaseSymbol == "cup.and.heat.waves.fill")
        f.phase = "longBreak"
        #expect(f.phaseSymbol == "beach.umbrella.fill")
        f.isRunning = false
        #expect(f.phaseSymbol == "pause.circle.fill")
        f.isRunning = true
        f.phase = "focus"
        f.mode = "timer"
        #expect(f.phaseSymbol == "stopwatch.fill")
    }
}
