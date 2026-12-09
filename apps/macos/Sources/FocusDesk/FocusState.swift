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
    var pomodoros: [String: Int]
    var error: String?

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
    var doneTasks: [PTask] { tasks.filter(\.isDone) }

    var roots: [PTask] {
        let ids = Set(openTasks.map(\.id))
        return openTasks.filter { $0.parentId == nil || !ids.contains($0.parentId!) }
    }

    func children(of id: Int) -> [PTask] { openTasks.filter { $0.parentId == id } }

    var focusGroups: [FocusGroupView] {
        roots.compactMap { root in
            let kids = children(of: root.id)
            let items = (kids.isEmpty ? [root] : kids).filter { selected.contains($0.id) }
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
}

/// Subsequence match, case and diacritics ignored: "ac" finds "[GAL] Activities".
func fuzzyMatch(_ text: String, _ query: String) -> Bool {
    let q = searchFold(query)
    guard !q.isEmpty else { return true }
    var i = q.startIndex
    for c in searchFold(text) where c == q[i] {
        i = q.index(after: i)
        if i == q.endIndex { return true }
    }
    return false
}

/// `đ` is one letter, not d + a mark, so diacritic folding leaves it behind.
private func searchFold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "d")
}

extension PTask {
    func matches(_ query: String) -> Bool { fuzzyMatch("\(title) #\(id)", query) }
}

extension FocusSnapshot {
    /// A root stays while it or a child matches, so a hit on a child keeps its parent for context.
    func roots(matching query: String) -> [PTask] {
        query.isEmpty ? roots : roots.filter { $0.matches(query) || children(of: $0.id).contains { $0.matches(query) } }
    }
}
