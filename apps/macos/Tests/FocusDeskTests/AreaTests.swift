import Foundation
import Testing
@testable import FocusDesk

@Suite("Mảng và ngày")
struct AreaTests {
    private let tue = OfficeHours.time("10:00", on: PlannedDay.date("2026-12-22")!)
    private func at(_ day: String, _ time: String) -> Date { OfficeHours.time(time, on: PlannedDay.date(day)!) }

    private func task(_ id: Int, parent: Int? = nil, day: String? = nil, state: String = "New", priority: Int = 2) -> PTask {
        PTask(id: id, title: "t\(id)", type: "Task", state: state, priority: priority, parentId: parent, plannedOn: day)
    }

    private func snapshot(_ tasks: [PTask], areas: [PArea] = [], of: [String: Int] = [:]) -> FocusSnapshot {
        var f = FocusSnapshot.empty
        f.tasks = tasks
        f.areas = areas
        f.taskAreas = of
        return f
    }

    private func habit(_ days: [Int], _ log: [String: HabitDay] = [:]) -> PArea {
        PArea(id: 1, name: "Gym", place: .home, habit: Habit(days: days, unit: .time, target: 60), log: log)
    }

    @Test func queueHoldsLeavesDueByTodayAndChildrenFollowTheirParent() {
        var f = snapshot([
            task(1, day: "2026-12-21"), task(2, parent: 1), task(3, parent: 1, day: "2026-12-23"),
            task(4, day: "2026-12-22", priority: 1), task(5), task(6, day: "2026-12-22"),
        ])
        #expect(f.queue(today: "2026-12-22").map(\.id) == [4, 2, 6])
        f.selected = [4]
        #expect(f.queue(today: "2026-12-22").map(\.id) == [2, 6])
        #expect(f.doing.map(\.id) == [4])
    }

    @Test func tasksInNoAreaShowInBothPlacesAndPausedAreasInNeither() {
        let areas = [PArea(id: 1, name: "KAI", place: .office), PArea(id: 2, name: "Cũ", place: .office, paused: true)]
        let f = snapshot([task(1), task(2), task(3)], areas: areas, of: ["1": 1, "2": 2])
        #expect(f.lanes(f.tasks, place: .home, today: tue).map(\.id) == [0])
        #expect(f.lanes(f.tasks, place: .office, today: tue).map(\.id) == [1, 0])
        #expect(f.lanes(f.tasks, place: nil, today: tue).map(\.id) == [1, 0])
    }

    /// Clearing only the child would hand it the parent's day again.
    @Test func takingAChildOffTheWeekMovesTheParentsDayToItsSiblings() {
        let f = snapshot([task(1, day: "2026-12-21"), task(2, parent: 1), task(3, parent: 1), task(4, parent: 1, day: "2026-12-24")])
        #expect(f.moves([DayMove(id: 2, day: nil)]) == [DayMove(id: 1, day: nil), DayMove(id: 3, day: "2026-12-21")])
        #expect(f.moves([DayMove(id: 4, day: nil)]) == [DayMove(id: 1, day: nil), DayMove(id: 2, day: "2026-12-21"),
                                                        DayMove(id: 3, day: "2026-12-21"), DayMove(id: 4, day: nil)])
        #expect(f.moves([DayMove(id: 4, day: "2026-12-24")]).isEmpty)
    }

    @Test func lateTasksSpreadOverTheWorkdaysLeft() {
        let f = snapshot((1...5).map { task($0) })
        #expect(f.spread(f.tasks, today: tue).map(\.day) == ["2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-22"])
        #expect(f.spread([f.tasks[0]], today: at("2026-12-26", "10:00")).map(\.day) == ["2026-12-28"])
    }

    @Test func suggestionsSkipClaimedAndDeclinedTasks() {
        func synced(_ id: Int, _ hint: String) -> PTask {
            var t = task(id)
            t.ado = AdoLink(pushedWork: 0, remoteWork: 0, remoteState: "New", lastSeen: 0, areaHint: hint)
            return t
        }
        var declined = synced(4, "KAI")
        declined.area = 0
        let f = snapshot([synced(1, "KAI"), synced(2, "kai"), synced(3, "LAI"), declined],
                         areas: [PArea(id: 1, name: "LAI", place: .office)], of: ["3": 1])
        #expect(f.areaSuggestions == [AreaSuggestion(name: "KAI", count: 2)])
    }

    @Test func officeHoursSwitchAtTheirEdges() {
        let h = OfficeHours()
        #expect(h.place(at: at("2026-12-22", "07:59")) == .home)
        #expect(h.place(at: at("2026-12-22", "08:00")) == .office)
        #expect(h.place(at: at("2026-12-22", "17:30")) == .home)
        #expect(h.place(at: at("2026-12-26", "10:00")) == .home)
        #expect(h.nextSwitch(after: tue) == at("2026-12-22", "17:30"))
        #expect(h.nextSwitch(after: at("2026-12-25", "18:00")) == at("2026-12-28", "08:00"))
        #expect(OfficeHours(days: []).nextSwitch(after: tue) == .distantFuture)
        #expect(PlannedDay.key(h.nextWorkday(after: at("2026-12-25", "18:00"))) == "2026-12-28")
    }

    @Test func aMissedSessionIsOwedOnAFreeDayOnly() {
        #expect(habit([1, 3, 5]).owed(today: tue) == "2026-12-21")
        #expect(habit([1, 2, 5]).owed(today: tue) == nil)
        #expect(habit(Array(1...7)).owed(today: tue) == nil)
        #expect(habit([1, 3, 5], ["2026-12-21": HabitDay(skip: true)]).owed(today: tue) == nil)
        let madeUp = habit([1, 3, 5], ["2026-12-22": HabitDay(done: true)])
        #expect(madeUp.owed(today: at("2026-12-24", "10:00")) == "2026-12-23")
        #expect(madeUp.score(week: PlannedDay.weekStart(of: tue)) == 1)
    }
}
