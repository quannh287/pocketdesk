import Foundation
import SwiftUI

enum Key {
    static let org = "org", project = "project", team = "team"
}

@MainActor @Observable
final class Store {
    enum Mode: String, CaseIterable { case pomodoro = "Pomodoro", timer = "Timer" }
    enum Phase { case focus, shortBreak, longBreak }
    struct FocusGroup: Identifiable { let id: Int; let parent: WorkItem?; let items: [WorkItem] }

    var tasks: [WorkItem] = []
    var pomodoros: [Int: Int] = [:]
    var selected: Set<Int> = []
    var collapsed: Set<Int> = []

    var syncedAt: Date?
    var isSyncing = false
    var error: String?
    var pat = Keychain.read()

    var mode: Mode = .pomodoro
    var phase: Phase = .focus
    var isFocusing = false
    var isRunning = false
    var currentId: Int?
    var done: Set<Int> = []
    var seconds = 25 * 60
    var round = 1
    var now = Date()

    private let isDemo = ProcessInfo.processInfo.environment["FOCUS_DEMO"] != nil
    private let defaults = UserDefaults.standard
    private static let cacheKey = "cachedTasks"
    private static let pollInterval: TimeInterval = 300

    // MARK: - Sync

    var config: ADOConfig {
        ADOConfig(org: defaults.string(forKey: Key.org) ?? "", project: defaults.string(forKey: Key.project) ?? "",
                  team: defaults.string(forKey: Key.team) ?? "", pat: pat)
    }
    var isConfigured: Bool { config.isComplete }

    func refresh() async {
        guard !isSyncing, !isDemo else { return }
        guard isConfigured else { error = ADOError.notConfigured.errorDescription; return }
        isSyncing = true
        defer { isSyncing = false }
        let client = ADOClient(config: config)
        do {
            apply(try await client.myTasks())
            syncedAt = .now
            error = nil
        } catch {
            // the last sync stays on screen: a dropped network must not empty the picker mid-focus
            self.error = (error as? ADOError)?.errorDescription ?? error.localizedDescription
            log.error("refresh failed: \(String(describing: error), privacy: .public)")
        }
    }

    func savePAT(_ value: String) {
        pat = value
        Keychain.save(value)
    }

    private func apply(_ items: [WorkItem]) {
        tasks = items
        let ids = Set(items.map(\.id))
        selected.formIntersection(ids)
        if let currentId, !ids.contains(currentId) { self.currentId = focusTasks.first?.id }
        // ponytail: a sprint's items are a few KB, UserDefaults saves a file layer
        defaults.set(try? JSONEncoder().encode(items), forKey: Self.cacheKey)
    }

    init() {
        if isDemo {
            tasks = Store.sample
            selected = [4821, 4790]
            pomodoros = [4821: 3, 4790: 1, 4811: 1]
            syncedAt = .now
            return  // no ADO call: the demo run is for UI work and screenshots
        }
        if let data = defaults.data(forKey: Self.cacheKey), let cached = try? JSONDecoder().decode([WorkItem].self, from: data) {
            tasks = cached
        }
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.now = .now
                if self.isRunning { self.seconds = self.mode == .pomodoro ? max(0, self.seconds - 1) : self.seconds + 1 }
                if !self.isDemo, self.syncedAt.map({ self.now.timeIntervalSince($0) > Self.pollInterval }) ?? true, self.isConfigured {
                    await self.refresh()
                }
            }
        }
    }

    // Sample sprint behind FOCUS_DEMO, so the UI can be run and captured without an ADO connection.
    static let sample: [WorkItem] = [
        .init(id: 4700, title: "Đồng bộ task ADO lên desk display", type: "Product Backlog Item", state: "Active", priority: 1, completedWork: 0, iteration: "KAI\\Sprint 42"),
        .init(id: 4821, title: "Fix token refresh khi ADO trả 401", type: "Task", state: "Active", priority: 1, completedWork: 2.5, iteration: "KAI\\Sprint 42", parentId: 4700),
        .init(id: 4790, title: "Offline queue cho sessions", type: "Task", state: "Active", priority: 1, completedWork: 1, iteration: "KAI\\Sprint 42", parentId: 4700),
        .init(id: 4766, title: "PATCH Completed Work lên ADO", type: "Task", state: "New", priority: 2, completedWork: 0, iteration: "KAI\\Sprint 42", parentId: 4700),
        .init(id: 4710, title: "Màn focus trên màn hình Android", type: "Product Backlog Item", state: "New", priority: 2, completedWork: 0, iteration: "KAI\\Sprint 42"),
        .init(id: 4802, title: "Pixel shifting cho khung đồng hồ", type: "Task", state: "New", priority: 2, completedWork: 0, iteration: "KAI\\Sprint 42", parentId: 4710),
        .init(id: 4811, title: "Giữ màn sáng khi đang focus", type: "Task", state: "New", priority: 2, completedWork: 0.5, iteration: "KAI\\Sprint 42", parentId: 4710),
        .init(id: 4755, title: "Đưa cửa sổ focus sang màn phụ", type: "Task", state: "New", priority: 3, completedWork: 0, iteration: "KAI\\Sprint 42", parentId: 4710),
        .init(id: 4833, title: "Crash khi PAT để trống", type: "Bug", state: "New", priority: 1, completedWork: 0, iteration: "KAI\\Sprint 42"),
        .init(id: 4749, title: "Review PR #312 – WIQL @CurrentIteration", type: "Task", state: "New", priority: 3, completedWork: 0, iteration: "KAI\\Sprint 42"),
    ]

    // MARK: - Grouping

    var roots: [WorkItem] { tasks.filter { t in t.parentId == nil || !tasks.contains { $0.id == t.parentId } } }
    func children(of id: Int) -> [WorkItem] { tasks.filter { $0.parentId == id } }

    func toggleGroup(_ id: Int) {
        let ids = Set(children(of: id).map(\.id))
        if ids.isSubset(of: selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
    }

    var focusGroups: [FocusGroup] {
        roots.compactMap { root in
            let kids = children(of: root.id)
            let items = (kids.isEmpty ? [root] : kids).filter { selected.contains($0.id) }
            return items.isEmpty ? nil : FocusGroup(id: root.id, parent: kids.isEmpty ? nil : root, items: items)
        }
    }

    // MARK: - Focus

    var focusTasks: [WorkItem] { focusGroups.flatMap(\.items) }
    var current: WorkItem? { tasks.first { $0.id == currentId } }
    var clockText: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }

    func start() {
        isFocusing = true; isRunning = true; done = []; phase = .focus
        currentId = focusTasks.first?.id
        seconds = mode == .pomodoro ? 25 * 60 : 0
    }

    func tap(_ id: Int) {
        if id == currentId {
            done.insert(id)
            currentId = focusTasks.first { !done.contains($0.id) }?.id
        } else {
            done.remove(id); currentId = id
        }
    }
}
