#if os(iOS)
import Foundation
import Observation

struct HostInfo {
    var name: String
    var route: String
    var fingerprint: String
    var pv: Int
}

/// What a swipe changed, so it can be put back.
struct PocketUndo: Identifiable {
    struct Change {
        let id: Int
        let fields: [String: Any]
        let reselect: Bool
    }
    let id = UUID()
    let text: String
    let changes: [Change]
}

/// UI state for the phone app. Today the commands are applied locally so the design can be tried;
/// they are replaced by `PocketClient.send` once the Rust engine is linked.
@MainActor @Observable
final class PocketModel {
    enum Link { case unpaired, waiting, connected, lost, updateRequired }

    var link: Link
    var host: HostInfo
    var focus: FocusSnapshot { didSet { TimerAlarm.sync(focus, hostNow: hostNow()) } }
    var hostOffsetMs: Int64 = 0
    /// Commands waiting for a human on the Mac, like "deleteTask:5".
    var awaitingHost: Set<String> = []
    var toast: String?
    var sound = SoundState()
    private var placePick: (place: Place?, until: Date)?
    /// Shown until it runs out or is used; the last swipe is the one worth undoing.
    private(set) var undo: PocketUndo?

    init(link: Link, host: HostInfo, focus: FocusSnapshot) {
        self.link = link
        self.host = host
        self.focus = focus
        TimerAlarm.requestPermission()
        TimerAlarm.sync(focus, hostNow: hostNow())
    }

    var canSend: Bool { link == .connected }

    func hostNow(_ date: Date = .now) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) + hostOffsetMs }

    // MARK: Derived

    var openTasks: [PTask] { focus.openTasks }
    var doneTasks: [PTask] { focus.doneTasks }
    func children(of id: Int) -> [PTask] { focus.children(of: id) }
    var focusGroups: [FocusGroupView] { focus.focusGroups }
    var focusTasks: [PTask] { focus.focusTasks }
    var current: PTask? { focus.current }

    func remainingMs(at date: Date) -> Int64 { focus.remainingMs(now: hostNow(date)) }
    func elapsedMs(at date: Date) -> Int64 { focus.elapsedMs(now: hostNow(date)) }

    /// nil shows both places; a hand-made pick lasts until the office hours next switch.
    func place(at now: Date) -> Place? {
        // No areas means nothing to filter by.
        if focus.allAreas.isEmpty { return nil }
        if let pick = placePick, now < pick.until { return pick.place }
        return focus.hours.place(at: now)
    }

    func pickPlace(_ place: Place?, at now: Date) { placePick = (place, focus.hours.nextSwitch(after: now)) }

    // MARK: Planning (ADR 0032)

    func complete(_ task: PTask) {
        guard canSend else { return }
        let on = focus.selected.contains(task.id)
        send("completeTask", ["taskId": task.id, "on": true, "rev": task.rev ?? 0])
        offerUndo(String(localized: "Đã xong “\(task.title)”"), [.init(id: task.id, fields: ["state": task.state], reselect: on)])
    }

    /// Puts tasks on a later day and takes them out of the session.
    func putOff(_ tasks: [PTask], to day: Date) {
        guard canSend, !tasks.isEmpty else { return }
        let key = PlannedDay.key(day)
        let changes = tasks.map { t in PocketUndo.Change(id: t.id, fields: ["plannedOn": t.plannedOn ?? NSNull()], reselect: focus.selected.contains(t.id)) }
        plan(tasks.map { DayMove(id: $0.id, day: key) })
        for c in changes where c.reselect { send("toggleSelected", ["taskId": c.id]) }
        offerUndo(tasks.count == 1 ? String(localized: "Đã dời sang \(viDate(day))") : String(localized: "Đã dời \(tasks.count) việc sang \(viDate(day))"), changes)
    }

    func plan(_ wanted: [DayMove]) {
        let ops = focus.moves(wanted).map { m -> [String: Any] in
            ["action": "editTask", "args": ["taskId": m.id, "plannedOn": m.day ?? NSNull()] as [String: Any]]
        }
        // The core caps one batch at 50.
        for i in stride(from: 0, to: ops.count, by: 50) { send("batch", ["ops": Array(ops[i..<min(i + 50, ops.count)])]) }
    }

    func undoLast() {
        guard let undo else { return }
        self.undo = nil
        for c in undo.changes {
            guard let t = focus.tasks.first(where: { $0.id == c.id }) else { continue }
            send("editTask", c.fields.merging(["taskId": t.id, "rev": t.rev ?? 0]) { a, _ in a })
            if c.reselect, !focus.selected.contains(t.id) { send("toggleSelected", ["taskId": t.id]) }
        }
    }

    private func offerUndo(_ text: String, _ changes: [PocketUndo.Change]) {
        let offer = PocketUndo(text: text, changes: changes)
        undo = offer
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.undo?.id == offer.id { self?.undo = nil }
        }
    }

    // MARK: Commands (local stand-in for the host)

    func send(_ action: String, _ args: [String: Any] = [:]) {
        guard canSend else { return }
        let now = hostNow()
        switch action {
        case "selectMode":
            if !focus.isFocusing, let m = args["mode"] as? String { focus.mode = m }
        case "startFocus":
            guard let first = focusTasks.first else { return }
            focus.currentId = first.id; focus.currentHabit = nil; focus.currentArea = nil
            startClock(now)
        case "startHabit":
            focus.currentId = nil; focus.currentHabit = args["areaId"] as? Int; focus.currentArea = focus.currentHabit
            startClock(now)
        case "startArea":
            focus.currentId = nil; focus.currentHabit = nil; focus.currentArea = args["areaId"] as? Int
            if !focus.isFocusing { startClock(now) }
        case "logHabit":
            guard let i = focus.allAreas.firstIndex(where: { $0.id == args["areaId"] as? Int }), let key = args["day"] as? String else { return }
            var area = focus.allAreas[i]
            var day = area.day(key)
            if let add = args["add"] as? Int {
                day.count = max(0, day.count + add)
                let met = day.count >= area.habit?.target ?? 0
                day.done = add < 0 ? day.done && met : day.done || met
            }
            day.done = args["done"] as? Bool ?? day.done
            day.skip = args["skip"] as? Bool ?? day.skip
            area.log = (area.log ?? [:]).merging([key: day]) { _, new in new }
            focus.areas?[i] = area
        case "batch":
            for op in args["ops"] as? [[String: Any]] ?? [] { send(op["action"] as? String ?? "", op["args"] as? [String: Any] ?? [:]) }
        case "stopFocus":
            focus.isFocusing = false; focus.isRunning = false; focus.endsAt = nil; focus.startedAt = nil; focus.currentHabit = nil; focus.currentArea = nil
        case "pause":
            guard focus.isRunning else { return }
            if focus.isPomodoro { focus.remainingMs = max(0, (focus.endsAt ?? now) - now) } else { focus.elapsedMs = now - (focus.startedAt ?? now) }
            focus.isRunning = false; focus.endsAt = nil; focus.startedAt = nil
        case "resume":
            guard focus.isFocusing, !focus.isRunning else { return }
            if focus.isPomodoro { focus.endsAt = now + focus.remainingMs } else { focus.startedAt = now - focus.elapsedMs }
            focus.isRunning = true
        case "taskDone":
            guard let id = args["taskId"] as? Int else { return }
            if !focus.done.contains(id) { focus.done.append(id) }
            if focus.currentId == id { focus.currentId = focus.isProjectSession ? nil : focusTasks.first { !focus.done.contains($0.id) }?.id }
        case "selectTask":
            guard let id = args["taskId"] as? Int else { return }
            focus.done.removeAll { $0 == id }; focus.currentId = id
            if focus.isProjectSession, !focus.selected.contains(id) { focus.selected.append(id) }
        case "toggleSelected":
            guard let id = args["taskId"] as? Int else { return }
            if let i = focus.selected.firstIndex(of: id) { focus.selected.remove(at: i) } else { focus.selected.append(id) }
        case "toggleGroup":
            guard let id = args["groupId"] as? Int else { return }
            let kids = Set(children(of: id).map(\.id))
            if kids.isSubset(of: Set(focus.selected)) { focus.selected.removeAll { kids.contains($0) } } else { focus.selected += kids.subtracting(focus.selected) }
        case "addTask":
            guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return }
            let id = (focus.tasks.map(\.id).max() ?? 0) + 1
            focus.tasks.append(PTask(id: id, title: title, type: "Task", state: "New", priority: args["priority"] as? Int ?? 2, parentId: args["parentId"] as? Int,
                                     notes: args["notes"] as? String, estimate: args["estimate"] as? Double, plannedOn: args["plannedOn"] as? String))
            setArea(id, args["area"])
        case "editTask":
            guard let id = args["taskId"] as? Int, let i = focus.tasks.firstIndex(where: { $0.id == id }) else { return }
            if let t = args["title"] as? String, !t.isEmpty { focus.tasks[i].title = t }
            if let p = args["priority"] as? Int { focus.tasks[i].priority = p }
            if let n = args["notes"] as? String { focus.tasks[i].notes = n }
            if let e = args["estimate"] { focus.tasks[i].estimate = e as? Double }
            if let d = args["plannedOn"] { focus.tasks[i].plannedOn = d as? String }
            if let s = args["state"] as? String { focus.tasks[i].state = s }
            setArea(id, args["area"])
        case "completeTask":
            guard let id = args["taskId"] as? Int, let on = args["on"] as? Bool, let i = focus.tasks.firstIndex(where: { $0.id == id }) else { return }
            focus.tasks[i].state = on ? "Done" : "New"
            if on { focus.selected.removeAll { $0 == id }; if focus.currentId == id { focus.currentId = focusTasks.first?.id } }
        case "deleteTask":
            // High tier: the Mac asks first, so the row waits (stand-in: approved after a moment).
            guard let id = args["taskId"] as? Int else { return }
            let key = "deleteTask:\(id)"
            awaitingHost.insert(key)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.6))
                guard let self else { return }
                let gone = Set([id] + self.focus.tasks.filter { $0.parentId == id }.map(\.id))
                self.focus.tasks.removeAll { gone.contains($0.id) }
                self.focus.selected.removeAll { gone.contains($0) }
                self.awaitingHost.remove(key)
            }
        default: break
        }
    }

    private func startClock(_ now: Int64) {
        focus.done = []; focus.isFocusing = true; focus.isRunning = true
        focus.phase = "focus"; focus.round = 1; focus.startedAt = now; focus.elapsedMs = 0
        focus.totalMs = focus.isPomodoro ? 25 * 60_000 : 0
        focus.endsAt = focus.isPomodoro ? now + focus.totalMs : nil
    }

    private func setArea(_ id: Int, _ value: Any?) {
        guard let value, let i = focus.tasks.firstIndex(where: { $0.id == id }) else { return }
        focus.tasks[i].area = value as? Int
        focus.taskAreas = (focus.taskAreas ?? [:]).merging([String(id): value as? Int ?? 0]) { _, new in new }
    }

    /// Stand-in for the host's player: applies the command the way the Mac would report it back.
    func sendSound(_ action: String, _ args: [String: Any] = [:]) {
        guard canSend else { return }
        switch action {
        case "play": if let p = args["preset"] as? String { sound.preset = p; sound.playing = true; sound.hushed = false }
        case "stop": sound.playing = false; sound.preset = nil; sound.tick = false
        case "shuffle": sound.preset = nil; sound.playing = true
        case "setMaster": if let l = args["level"] as? Double { sound.master = l }
        case "setTick": if let on = args["on"] as? Bool { sound.tick = on }
        case "setHush": if let on = args["on"] as? Bool { sound.hushOnBreak = on }
        default: break
        }
    }

    func forgetHost() {
        link = .unpaired
        focus.isFocusing = false
        focus.isRunning = false
    }
}

// MARK: - Demo data

extension PocketModel {
    static let sampleHost = HostInfo(name: "MacBook của Quân", route: "LAN · 10.1.1.20", fingerprint: "3F:A1:9C:07:5B:E2", pv: 1)

    private static func day(_ offset: Int) -> String { PlannedDay.key(Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now) }

    static func sampleTasks() -> [PTask] {
        [
            PTask(id: 1, title: "Pocketdesk v0.1", type: "Task", state: "Active", priority: 1, parentId: nil, plannedOn: day(0), iteration: "KAI\\Sprint 24"),
            PTask(id: 2, title: "Ghép cặp qua QR", type: "Task", state: "Active", priority: 1, parentId: 1, estimate: 50.0 / 60, completedWork: 0.4, iteration: "KAI\\Sprint 24"),
            PTask(id: 3, title: "Màn Focus trên điện thoại", type: "Task", state: "Active", priority: 1, parentId: 1,
                  notes: "Ngang, nền đen, đồng hồ to.", estimate: 100.0 / 60, completedWork: 0.75, iteration: "KAI\\Sprint 24"),
            PTask(id: 4, title: "Đồng bộ todo với Mac", type: "Task", state: "New", priority: 2, parentId: 1, estimate: 1, plannedOn: day(1), iteration: "KAI\\Sprint 24"),
            PTask(id: 5, title: "Việc nhà", type: "Task", state: "New", priority: 3, parentId: nil),
            PTask(id: 6, title: "Mua cà phê", type: "Task", state: "New", priority: 3, parentId: 5, plannedOn: day(0)),
            PTask(id: 7, title: "Gọi điện cho bác sĩ", type: "Task", state: "New", priority: 2, parentId: 5, plannedOn: day(-1)),
            PTask(id: 8, title: "Đọc ADR 0004 về bảo mật", type: "Task", state: "New", priority: 2, parentId: nil, plannedOn: day(0)),
            PTask(id: 9, title: "Cài Xcode 27", type: "Task", state: "Done", priority: 3, parentId: nil, estimate: 0.5, iteration: "KAI\\Sprint 24"),
            PTask(id: 10, title: "Chọn tên sản phẩm", type: "Task", state: "Done", priority: 2, parentId: nil, estimate: 1.5, iteration: "KAI\\Sprint 24"),
        ]
    }

    static let sampleAreas = [
        PArea(id: 1, name: "Pocketdesk", place: .office),
        PArea(id: 2, name: "Việc nhà", place: .home),
        PArea(id: 3, name: "LeetCode", place: .home, habit: Habit(days: Array(1...7), unit: .count, target: 2, noun: "bài"), log: [day(-1): HabitDay(count: 2, done: true)]),
        PArea(id: 4, name: "Tiếng Anh", place: .home, habit: Habit(days: Array(1...7), unit: .time, target: 25)),
    ]

    static func emptyFocus(tasks: [PTask]) -> FocusSnapshot {
        FocusSnapshot(tasks: tasks, selected: [2], currentId: nil, done: [], mode: "pomodoro", phase: "focus",
                   isFocusing: false, isRunning: false, endsAt: nil, startedAt: nil, remainingMs: 25 * 60_000,
                   elapsedMs: 0, totalMs: 25 * 60_000, round: 1, overtime: false, pomodoros: [:], error: nil, areas: sampleAreas,
                   taskAreas: ["1": 1, "2": 1, "3": 1, "4": 1, "5": 2, "6": 2, "7": 2])
    }

    /// Scenarios for design review: `POCKET_DEMO=pair|idle|flat|habit|project|focus|paused|break|todo|host|lost|waiting|update|empty`.
    static func demo(_ name: String) -> PocketModel {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var focus = emptyFocus(tasks: sampleTasks())
        var link = Link.connected
        switch name {
        case "pair": link = .unpaired
        case "waiting": link = .waiting
        case "update": link = .updateRequired
        case "empty": focus.tasks = []; focus.selected = []; focus.areas = nil
        case "flat": focus.areas = nil; focus.taskAreas = nil
        case "habit":
            focus.isFocusing = true; focus.isRunning = true; focus.currentHabit = 4
            focus.startedAt = now - 60_000; focus.endsAt = now + 24 * 60_000
        case "project":
            focus.isFocusing = true; focus.isRunning = true; focus.currentArea = 1
            focus.startedAt = now - 60_000; focus.endsAt = now + 24 * 60_000
        case "focus", "lost", "paused", "break":
            focus.isFocusing = true; focus.isRunning = name != "paused"; focus.selected = [2, 3, 6]; focus.currentId = 3; focus.done = [2]
            focus.round = 2; focus.pomodoros = ["2": 1, "3": 1]
            focus.startedAt = now - 16 * 60_000 + 20_000
            focus.endsAt = now + 9 * 60_000 + 20_000
            if name == "paused" { focus.remainingMs = 9 * 60_000 + 20_000; focus.endsAt = nil; focus.startedAt = nil }
            if name == "break" { focus.phase = "shortBreak"; focus.totalMs = 5 * 60_000; focus.endsAt = now + 3 * 60_000 + 40_000 }
            if name == "lost" { link = .lost }
        default: break
        }
        let model = PocketModel(link: link, host: sampleHost, focus: focus)
        model.sound = SoundState(available: true, playing: true, preset: "Coding & Logic",
                                 presets: ["Coding & Logic", "Reading & Study", "Brainstorming", "Noisy Room Masker"],
                                 master: 0.45, hushed: name == "break", tick: true)
        return model
    }

    static func launch() -> PocketModel {
        let name = ProcessInfo.processInfo.environment["POCKET_DEMO"] ?? "idle"
        return demo(name)
    }
}
#endif
