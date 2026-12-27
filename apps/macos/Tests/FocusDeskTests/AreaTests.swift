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

    @Test func aProjectSessionListsItsOwnWorkForToday() {
        var f = snapshot([task(1, day: "2026-12-22"), task(2, day: "2026-12-23"), task(3, day: "2026-12-22"), task(4)],
                         areas: [PArea(id: 1, name: "KAI", place: .office)], of: ["1": 1, "2": 1, "4": 1])
        f.selected = [3, 4]
        #expect(f.sessionGroups(today: "2026-12-22").flatMap(\.items).map(\.id) == [3, 4])
        f.currentArea = 1
        #expect(f.sessionGroups(today: "2026-12-22").flatMap(\.items).map(\.id) == [1, 4])
        #expect(f.lanes([], place: .office, today: tue).isEmpty)
        #expect(f.lanes([], place: .office, today: tue, projects: true).map(\.id) == [1])
    }

    @Test func looseTimeGoesToOpenTasksAndThoseFinishedThisSprint() {
        func done(_ id: Int, seen: Int64, day: String? = nil) -> PTask {
            var t = task(id, day: day, state: "Done")
            t.ado = AdoLink(pushedWork: 0, remoteWork: 0, remoteState: "Done", lastSeen: seen)
            return t
        }
        let log = ["2026-12-22": HabitDay(ms: 90_000, looseMs: 90_000), "2026-12-21": HabitDay(ms: 90_000, looseMs: 30_000)]
        let kai = PArea(id: 1, name: "KAI", place: .office, log: log)
        var f = snapshot([task(1), task(2, parent: 1), done(3, seen: 5), done(4, seen: 9, day: "2026-12-22"), task(6)],
                         areas: [kai], of: ["1": 1, "2": 1, "3": 1, "4": 1])
        f.syncedAt = 9
        #expect(f.looseTimes.map(\.day) == ["2026-12-22"])
        #expect(f.carriers(of: kai, day: "2026-12-22").map(\.id) == [4, 2])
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

/// The rules exist twice, here and in `core/crates/focus/src/today.rs`; both run the same file (ADR 0032).
@Suite("Bộ ca chung của Hôm nay")
struct TodayVectorTests {
    @Test func swiftAgreesWithTheCore() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../core/testvectors/today.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let base = try #require(file["base"] as? [String: Any])
        for case let c as [String: Any] in try #require(file["cases"] as? [Any]) {
            let name = try #require(c["name"] as? String)
            let state = base.merging(try #require(c["state"] as? [String: Any])) { _, new in new }
            let f = try JSONDecoder().decode(FocusSnapshot.self, from: JSONSerialization.data(withJSONObject: state))
            let e = try #require(c["expect"] as? [String: Any])
            let at = try #require(c["now"] as? String).split(separator: "T").map(String.init)
            let now = OfficeHours.time(at[1], on: try #require(PlannedDay.date(at[0])))
            let filter = c["filter"] as? String
            let place = filter == "auto" ? f.hours.place(at: now) : Place(rawValue: filter ?? "")

            #expect(place?.rawValue == e["place"] as? String, "\(name)")
            let next = f.hours.nextSwitch(after: now)
            let nextText = next == .distantFuture ? nil : "\(PlannedDay.key(next))T\(next.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: .current)))"
            #expect(nextText == e["nextSwitch"] as? String, "\(name)")
            #expect(PlannedDay.key(f.hours.nextWorkday(after: now)) == e["nextWorkday"] as? String, "\(name)")
            #expect(f.doing.map(\.id) == e["doing"] as? [Int], "\(name)")
            #expect(f.leftAtOffice(at: now).map(\.id).sorted() == (e["left"] as? [Int])?.sorted(), "\(name)")

            let queue = f.queue(today: at[0])
            let lanes = f.lanes(queue.filter { f.shows(f.area(of: $0), in: place) }, place: place, today: now)
            let wanted = try #require(e["lanes"] as? [[String: Any]])
            #expect(lanes.map(\.id) == wanted.map { $0["area"] as? Int }, "\(name)")
            #expect(lanes.map { $0.tasks.map(\.id) } == wanted.map { $0["tasks"] as? [Int] }, "\(name)")

            let projects = f.lanes([], place: place, today: now, projects: true).filter { $0.area?.habit == nil }.map(\.id)
            let wantedProjects = try #require(e["projects"] as? [[String: Any]])
            #expect(projects == wantedProjects.map { $0["area"] as? Int }, "\(name)")
            for p in wantedProjects {
                let loose = f.looseTimes.filter { $0.area.id == p["area"] as? Int }.reduce(0) { $0 + $1.ms }
                #expect(Int(loose / 60_000) == p["looseMin"] as? Int, "\(name)")
            }
            let session = f.isProjectSession ? f.sessionGroups(today: at[0]).flatMap(\.items).map(\.id) : []
            #expect(session.sorted() == (e["session"] as? [Int])?.sorted(), "\(name)")

            let days = Dictionary(uniqueKeysWithValues: f.tasks.compactMap { t in f.day(of: t).map { (String(t.id), $0) } })
            #expect(days == e["days"] as? [String: String], "\(name)")
            let later = Dictionary(uniqueKeysWithValues: f.leaves.map { (String($0.id), PlannedDay.key(f.deferDay(of: $0, now: now))) })
            #expect(later == e["deferTo"] as? [String: String], "\(name)")

            for h in try #require(e["habits"] as? [[String: Any]]) {
                let area = try #require(f.allAreas.first { $0.id == h["area"] as? Int })
                #expect(area.got(at[0]) == h["got"] as? Int, "\(name)")
                #expect(area.score(week: PlannedDay.weekStart(of: now)) == h["score"] as? Int, "\(name)")
                #expect(area.owed(today: now) == h["owed"] as? String, "\(name)")
                #expect(area.isDue(now) == h["due"] as? Bool, "\(name)")
            }
        }
    }
}

@Suite("Tập chú ý")
struct AttentionTests {
    private let today = PlannedDay.date("2026-12-22")!

    private func area(target: Int, days: [Int] = Array(1...7), minutes: [String: Int]) -> PArea {
        PArea(id: 1, name: "Tập", place: .home, habit: Habit(days: days, unit: .time, target: target, attention: true),
              log: minutes.mapValues { HabitDay(ms: Int64($0) * 60_000, count: $0) })
    }

    @Test func aLongerSessionIsOfferedAfterFiveFullDaysInSeven() {
        var log = ["2026-12-15": 5, "2026-12-16": 5, "2026-12-18": 5, "2026-12-19": 5, "2026-12-21": 4, "2026-12-22": 5]
        #expect(area(target: 5, minutes: log).nextAttentionTarget(today: today) == nil)
        log["2026-12-21"] = 5
        #expect(area(target: 5, minutes: log).nextAttentionTarget(today: today) == 8)
        // The raise itself restarts the count: those days are short of the new target.
        #expect(area(target: 8, minutes: log).nextAttentionTarget(today: today) == nil)
    }

    @Test func theOfferStopsAtTheCapAndFollowsThePlannedDays() {
        let log = ["2026-12-18": 13, "2026-12-21": 13]
        #expect(area(target: 12, days: [1, 5], minutes: log).nextAttentionTarget(today: today) == 13)
        #expect(area(target: 13, days: [1, 5], minutes: log).nextAttentionTarget(today: today) == nil)
    }

    @Test func thePreviousDaySkipsTodayAndDaysWithoutTraining() {
        var a = area(target: 5, minutes: ["2026-12-19": 3, "2026-12-20": 5, "2026-12-22": 4])
        a.log?["2026-12-21"] = HabitDay(done: true)
        #expect(a.lastTrained(before: "2026-12-22")?.count == 5)
        #expect(a.lastTrained(before: "2026-12-19") == nil)
    }

    @Test func lapsesCutTheSessionIntoStretches() {
        let trace = AttentionTrace(lapses: [100, 20], length: 300)
        #expect(trace.stretches == [0...20, 20...100, 100...300])
        #expect(trace.longest == 100...300)
        #expect(AttentionTrace(lapses: [], length: 60).longest == 0...60)
        // A key pressed as the session ends may land past it.
        #expect(AttentionTrace(lapses: [61], length: 60).stretches == [0...60, 60...60])
    }

    @Test func theReportComparesWeeksAndSkipsUnmeasuredDays() throws {
        var a = area(target: 5, minutes: [:])
        #expect(AttentionReport(a, today: today) == nil)
        a.log = [
            "2026-12-22": HabitDay(ms: 300_000, count: 5, bestMs: 120_000),
            "2026-12-16": HabitDay(ms: 300_000, count: 10, bestMs: 60_000),
            "2026-12-15": HabitDay(ms: 60_000, count: 4, bestMs: 30_000),
            "2026-12-20": HabitDay(ms: 1_500_000),
        ]
        let r = try #require(AttentionReport(a, today: today))
        #expect(r.week == .init(days: 2, bestMs: 90_000, lapsesPerMinute: 1.5))
        #expect(r.weekBefore == .init(days: 1, bestMs: 30_000, lapsesPerMinute: 4))
        #expect(r.days.count == 30 && r.days.last?.bestMs == 120_000 && r.days[27].bestMs == 0)
        #expect(r.recordMs == 120_000)
    }
}
