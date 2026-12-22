import Foundation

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
    /// Day planned for the task, `yyyy-MM-dd`; the board column it sits in (ADR 0019).
    var plannedOn: String?
    var completedWork: Double?
    /// ADO iteration path, e.g. `KAI\Sprint 24`.
    var iteration: String?
    /// Absent means the task was made in Focus and a sync never touches it (ADR 0021).
    var ado: AdoLink?
    /// The area the person chose; absent means automatic, 0 means none on purpose (ADR 0030).
    var area: Int?

    var isDone: Bool { ["Done", "Closed", "Removed"].contains(state) }

    /// The source's state is an ADO/English word; never show it to a Vietnamese reader as-is.
    var stateLabel: String {
        switch state {
        case "New": String(localized: "Chưa làm")
        case "Active", "In Progress", "Doing", "Committed": String(localized: "Đang làm")
        case "Resolved": String(localized: "Đã xử lý")
        case "Done": String(localized: "Xong")
        case "Closed": String(localized: "Đã đóng")
        case "Removed": String(localized: "Đã bỏ")
        default: state
        }
    }
}

/// What Focus remembers about the Azure DevOps work item a task mirrors.
struct AdoLink: Codable, Hashable, Sendable {
    /// Hours already settled with ADO; what is owed is `completedWork` minus this.
    var pushedWork: Double
    var remoteWork: Double
    var remoteState: String
    /// `Priority` as of the last pull accepted or push settled; absent means nothing pending.
    var remotePriority: Int?
    /// ADO's `rev` as of the last read or write.
    var remoteRev: Int64?
    var lastSeen: Int64
    /// What ADO suggests the task's area is called.
    var areaHint: String?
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
    /// Past 25:00 and still working: the clock counts up and the break waits (ADR 0016).
    var overtime: Bool
    /// Minutes a finished round may keep counting up before the break starts by itself; 0 = straight to the break.
    var overtimeMin: Int?
    /// A finished break starts the next round without a tap.
    var autoNext: Bool?
    var pomodoros: [String: Int]
    var error: String?
    /// Hand-typed sprint name for lists whose tasks carry no iteration; the host stores it.
    var sprintName: String?
    /// Epoch ms of the last successful ADO pull.
    var syncedAt: Int64?
    var areas: [PArea]?
    var officeHours: OfficeHours?
    /// Task id to the area it counts under; the core derives it (ADR 0030).
    var taskAreas: [String: Int]?
    /// Area id of the habit being focused; `currentId` is nil meanwhile (ADR 0031).
    var currentHabit: Int?
    /// Area id of the project or habit the session is on, also while one of its tasks has the clock (ADR 0034).
    var currentArea: Int?

    var isPomodoro: Bool { mode == "pomodoro" }

    static let empty = FocusSnapshot(tasks: [], selected: [], currentId: nil, done: [], mode: "pomodoro", phase: "focus",
                                     isFocusing: false, isRunning: false, endsAt: nil, startedAt: nil, remainingMs: 25 * 60_000,
                                     elapsedMs: 0, totalMs: 25 * 60_000, round: 1, overtime: false, pomodoros: [:], error: nil)
}

struct FocusGroupView: Identifiable {
    let id: Int
    let parent: PTask?
    let items: [PTask]
}

/// Grouping and clock math shared by the phone and Mac screens.
extension FocusSnapshot {
    var openTasks: [PTask] { tasks.filter { !$0.isDone } }
    var adoTasks: [PTask] { tasks.filter { $0.ado != nil } }
    var syncedAtDate: Date? { syncedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } }

    /// Hours measured in Focus that ADO has not been told about yet.
    var unsettledHours: Double {
        adoTasks.reduce(0) { $0 + max(0, ($1.completedWork ?? 0) - ($1.ado?.pushedWork ?? 0)) }
    }
    var doneTasks: [PTask] { tasks.filter(\.isDone) }

    var roots: [PTask] {
        let ids = Set(openTasks.map(\.id))
        return openTasks.filter { $0.parentId == nil || !ids.contains($0.parentId!) }
    }

    func children(of id: Int) -> [PTask] { openTasks.filter { $0.parentId == id } }

    var focusGroups: [FocusGroupView] { groups { selected.contains($0.id) } }

    func groups(_ shown: (PTask) -> Bool) -> [FocusGroupView] {
        roots.compactMap { root in
            let kids = children(of: root.id)
            let items = (kids.isEmpty ? [root] : kids).filter(shown)
            return items.isEmpty ? nil : FocusGroupView(id: root.id, parent: kids.isEmpty ? nil : root, items: items)
        }
    }

    var focusTasks: [PTask] { focusGroups.flatMap(\.items) }
    var current: PTask? { tasks.first { $0.id == currentId } }

    /// `now` is on the host's clock.
    func remainingMs(now: Int64) -> Int64 {
        if isRunning, isPomodoro, let ends = endsAt { return max(0, ends - now) }
        return remainingMs
    }

    func elapsedMs(now: Int64) -> Int64 {
        if isRunning, let start = startedAt { return max(0, now - start) }
        return elapsedMs
    }

    /// Minutes past the round, once 25:00 is gone.
    func overtimeMs(now: Int64) -> Int64 { max(0, elapsedMs(now: now) - FocusSnapshot.focusMs) }

    func clockText(now: Int64) -> String {
        if overtime {
            let s = Int(overtimeMs(now: now) / 1000)
            return String(format: "+%02d:%02d", s / 60, s % 60)
        }
        let s = Int((isPomodoro ? remainingMs(now: now) : elapsedMs(now: now)) / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    static let focusMs: Int64 = 25 * 60_000

    var phaseLabel: String {
        switch (isPomodoro, phase) {
        case (false, _): String(localized: "Timer · đếm lên")
        case (_, _) where overtime: String(localized: "Pomodoro · quá giờ")
        case (_, "shortBreak"): String(localized: "Nghỉ ngắn")
        case (_, "longBreak"): String(localized: "Nghỉ dài")
        default: String(localized: "Pomodoro · vòng \(round)/4")
        }
    }

    /// SF Symbol for a running or paused session; only meaningful while `isFocusing`.
    var phaseSymbol: String {
        switch (isPomodoro, phase) {
        case (_, _) where !isRunning: "pause.circle.fill"
        case (false, _): "stopwatch.fill"
        case (_, _) where overtime: "flame.fill"
        case (_, "shortBreak"): "cup.and.heat.waves.fill"
        case (_, "longBreak"): "beach.umbrella.fill"
        default: "brain.head.profile.fill"
        }
    }
}

/// Progress of the sprint the session works in; `fraction` weighs each task by its estimate.
struct SprintSummary: Equatable {
    var name: String
    var done: Int
    var total: Int
    var hoursLeft: Double
    var fraction: Double
    var isComplete: Bool { done == total }
}

extension FocusSnapshot {
    /// True once any task comes with an ADO iteration; then the typed sprint name is not used.
    var hasIteration: Bool { tasks.contains { !($0.iteration ?? "").isEmpty } }

    /// The current task's iteration, else the most common one. Without any iteration (local todos) the whole list is the sprint, named ""; nil only when there are no tasks.
    var sprint: SprintSummary? {
        let counts = Dictionary(grouping: tasks.compactMap { $0.iteration.flatMap { $0.isEmpty ? nil : $0 } }, by: { $0 }).mapValues(\.count)
        let path = current?.iteration.flatMap { $0.isEmpty ? nil : $0 } ?? counts.max(by: { $0.value < $1.value })?.key ?? ""
        let inSprint = path.isEmpty ? tasks : tasks.filter { $0.iteration == path }
        guard !inSprint.isEmpty else { return nil }
        let finished = inSprint.filter { isDone($0) }
        let planned = inSprint.reduce(0) { $0 + ($1.estimate ?? 0) }
        let doneHours = finished.reduce(0) { $0 + ($1.estimate ?? 0) }
        let left = inSprint.filter { !isDone($0) }.reduce(0) { $0 + max(0, ($1.estimate ?? 0) - ($1.completedWork ?? 0)) }
        let fraction = planned > 0 ? doneHours / planned : Double(finished.count) / Double(inSprint.count)
        let name = path.isEmpty ? sprintName ?? "" : path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path
        return SprintSummary(name: name,
                             done: finished.count, total: inSprint.count, hoursLeft: left, fraction: fraction)
    }

    private func isDone(_ t: PTask) -> Bool { t.isDone || done.contains(t.id) }
}

/// Substring match, case and diacritics ignored: "dang nhap" finds "Sửa đăng nhập".
func searchMatch(_ text: String, _ query: String) -> Bool {
    let q = searchFold(query)
    return q.isEmpty || searchFold(text).contains(q)
}

/// `đ` is one letter, not d + a mark, so diacritic folding leaves it behind.
private func searchFold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "d")
}

extension PTask {
    func matches(_ query: String) -> Bool { searchMatch("\(title) #\(id)", query) }
}

extension FocusSnapshot {
    /// A root stays while it or a child matches, so a hit on a child keeps its parent for context.
    func roots(matching query: String) -> [PTask] {
        query.isEmpty ? roots : roots.filter { $0.matches(query) || children(of: $0.id).contains { $0.matches(query) } }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
