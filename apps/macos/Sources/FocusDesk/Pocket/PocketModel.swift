#if os(iOS)
import Foundation
import Observation

/// Task as it arrives in the `focus` snapshot (docs/protocol.md); extra fields are ignored.
struct PTask: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var title: String
    var type: String
    var state: String
    var priority: Int
    var parentId: Int?
    var rev: Int?
    var notes: String?
    /// Hours, like `completedWork` (ADR 0010).
    var estimate: Double?
    var completedWork: Double?

    var isDone: Bool { ["Done", "Closed", "Removed"].contains(state) }
}

/// The `focus` module state, same shape as the host's snapshot.
struct FocusSnapshot: Codable, Sendable {
    var tasks: [PTask]
    var selected: [Int]
    var currentId: Int?
    var done: [Int]
    var mode: String
    var phase: String
    var isFocusing: Bool
    var isRunning: Bool
    var endsAt: Int64?
    var startedAt: Int64?
    var remainingMs: Int64
    var elapsedMs: Int64
    var totalMs: Int64
    var round: Int
    var pomodoros: [String: Int]
    var error: String?

    var isPomodoro: Bool { mode == "pomodoro" }
}

struct FocusGroupView: Identifiable {
    let id: Int
    let parent: PTask?
    let items: [PTask]
}

struct HostInfo {
    var name: String
    var route: String
    var fingerprint: String
    var pv: Int
}

/// UI state for the phone app. Today the commands are applied locally so the design can be tried;
/// they are replaced by `PocketClient.send` once the Rust engine is linked.
@MainActor @Observable
final class PocketModel {
    enum Link { case unpaired, waiting, connected, lost, updateRequired }

    var link: Link
    var host: HostInfo
    var focus: FocusSnapshot
    var hostOffsetMs: Int64 = 0
    /// Commands waiting for a human on the Mac, like "deleteTask:5".
    var awaitingHost: Set<String> = []
    var toast: String?

    init(link: Link, host: HostInfo, focus: FocusSnapshot) {
        self.link = link
        self.host = host
        self.focus = focus
    }

    var canSend: Bool { link == .connected }

    func hostNow(_ date: Date = .now) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) + hostOffsetMs }

    // MARK: Derived

    var openTasks: [PTask] { focus.tasks.filter { !$0.isDone } }
    var doneTasks: [PTask] { focus.tasks.filter(\.isDone) }

    var roots: [PTask] {
        let ids = Set(openTasks.map(\.id))
        return openTasks.filter { $0.parentId == nil || !ids.contains($0.parentId!) }
    }

    func children(of id: Int) -> [PTask] { openTasks.filter { $0.parentId == id } }

    var focusGroups: [FocusGroupView] {
        roots.compactMap { root in
            let kids = children(of: root.id)
            let items = (kids.isEmpty ? [root] : kids).filter { focus.selected.contains($0.id) }
            return items.isEmpty ? nil : FocusGroupView(id: root.id, parent: kids.isEmpty ? nil : root, items: items)
        }
    }

    var focusTasks: [PTask] { focusGroups.flatMap(\.items) }
    var current: PTask? { focus.tasks.first { $0.id == focus.currentId } }

    func remainingMs(at date: Date) -> Int64 {
        if focus.isRunning, focus.isPomodoro, let ends = focus.endsAt { return max(0, ends - hostNow(date)) }
        return focus.remainingMs
    }

    func elapsedMs(at date: Date) -> Int64 {
        if focus.isRunning, let start = focus.startedAt { return max(0, hostNow(date) - start) }
        return focus.elapsedMs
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
            focus.done = []; focus.currentId = first.id; focus.isFocusing = true; focus.isRunning = true
            focus.phase = "focus"; focus.round = 1; focus.startedAt = now; focus.elapsedMs = 0
            focus.totalMs = focus.isPomodoro ? 25 * 60_000 : 0
            focus.endsAt = focus.isPomodoro ? now + focus.totalMs : nil
        case "stopFocus":
            focus.isFocusing = false; focus.isRunning = false; focus.endsAt = nil; focus.startedAt = nil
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
            if focus.currentId == id { focus.currentId = focusTasks.first { !focus.done.contains($0.id) }?.id }
        case "selectTask":
            guard let id = args["taskId"] as? Int else { return }
            focus.done.removeAll { $0 == id }; focus.currentId = id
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
                                     notes: args["notes"] as? String, estimate: args["estimate"] as? Double))
        case "editTask":
            guard let id = args["taskId"] as? Int, let i = focus.tasks.firstIndex(where: { $0.id == id }) else { return }
            if let t = args["title"] as? String, !t.isEmpty { focus.tasks[i].title = t }
            if let p = args["priority"] as? Int { focus.tasks[i].priority = p }
            if let n = args["notes"] as? String { focus.tasks[i].notes = n }
            if let e = args["estimate"] { focus.tasks[i].estimate = e as? Double }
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

    func forgetHost() {
        link = .unpaired
        focus.isFocusing = false
        focus.isRunning = false
    }
}

// MARK: - Demo data

extension PocketModel {
    static let sampleHost = HostInfo(name: "MacBook của Quân", route: "LAN · 10.1.1.20", fingerprint: "3F:A1:9C:07:5B:E2", pv: 1)

    static func sampleTasks() -> [PTask] {
        [
            PTask(id: 1, title: "Pocketdesk v0.1", type: "Task", state: "Active", priority: 1, parentId: nil),
            PTask(id: 2, title: "Ghép cặp qua QR", type: "Task", state: "Active", priority: 1, parentId: 1, estimate: 50.0 / 60, completedWork: 0.4),
            PTask(id: 3, title: "Màn Focus trên điện thoại", type: "Task", state: "Active", priority: 1, parentId: 1,
                  notes: "Ngang, nền đen, đồng hồ to.", estimate: 100.0 / 60, completedWork: 0.75),
            PTask(id: 4, title: "Đồng bộ todo với Mac", type: "Task", state: "New", priority: 2, parentId: 1),
            PTask(id: 5, title: "Việc nhà", type: "Task", state: "New", priority: 3, parentId: nil),
            PTask(id: 6, title: "Mua cà phê", type: "Task", state: "New", priority: 3, parentId: 5),
            PTask(id: 7, title: "Gọi điện cho bác sĩ", type: "Task", state: "New", priority: 2, parentId: 5),
            PTask(id: 8, title: "Đọc ADR 0004 về bảo mật", type: "Task", state: "New", priority: 2, parentId: nil),
            PTask(id: 9, title: "Cài Xcode 27", type: "Task", state: "Done", priority: 3, parentId: nil),
            PTask(id: 10, title: "Chọn tên sản phẩm", type: "Task", state: "Done", priority: 2, parentId: nil),
        ]
    }

    static func emptyFocus(tasks: [PTask]) -> FocusSnapshot {
        FocusSnapshot(tasks: tasks, selected: [2, 3, 6], currentId: nil, done: [], mode: "pomodoro", phase: "focus",
                   isFocusing: false, isRunning: false, endsAt: nil, startedAt: nil, remainingMs: 25 * 60_000,
                   elapsedMs: 0, totalMs: 25 * 60_000, round: 1, pomodoros: [:], error: nil)
    }

    /// Scenarios for design review: `POCKET_DEMO=pair|idle|focus|paused|break|todo|host|lost|waiting|update|empty`.
    static func demo(_ name: String) -> PocketModel {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var focus = emptyFocus(tasks: sampleTasks())
        var link = Link.connected
        switch name {
        case "pair": link = .unpaired
        case "waiting": link = .waiting
        case "update": link = .updateRequired
        case "empty": focus.tasks = []; focus.selected = []
        case "focus", "lost", "paused", "break":
            focus.isFocusing = true; focus.isRunning = name != "paused"; focus.currentId = 3; focus.done = [2]
            focus.round = 2; focus.pomodoros = ["2": 1, "3": 1]
            focus.startedAt = now - 16 * 60_000 + 20_000
            focus.endsAt = now + 9 * 60_000 + 20_000
            if name == "paused" { focus.remainingMs = 9 * 60_000 + 20_000; focus.endsAt = nil; focus.startedAt = nil }
            if name == "break" { focus.phase = "shortBreak"; focus.totalMs = 5 * 60_000; focus.endsAt = now + 3 * 60_000 + 40_000 }
            if name == "lost" { link = .lost }
        default: break
        }
        return PocketModel(link: link, host: sampleHost, focus: focus)
    }

    static func launch() -> PocketModel {
        let name = ProcessInfo.processInfo.environment["POCKET_DEMO"] ?? "idle"
        return demo(name)
    }
}
#endif
