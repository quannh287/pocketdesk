import SwiftUI

@main
struct FocusDeskApp: App {
    @State private var demo = DemoState()

    // `swift run` binaries launch as background agents without a Dock icon or windows in front
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        Font.registerAppFont()
    }

    var body: some Scene {
        Window("Focus Desk", id: "tasks") {
            TaskListView().environment(demo)
        }
        .defaultSize(width: 380, height: 720)

        Window("Focus", id: "focus") {
            FocusView().environment(demo)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 440)
    }
}

// ponytail: UI-review stand-in for the real Store; swapped out once the UI is signed off
@MainActor @Observable
final class DemoState {
    enum Mode: String, CaseIterable { case pomodoro = "Pomodoro", timer = "Timer" }
    enum Phase { case focus, shortBreak, longBreak }

    var tasks: [WorkItem] = [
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
    var pomodoros: [Int: Int] = [4821: 3, 4790: 1, 4811: 1]
    var selected: Set<Int> = [4821, 4790]
    var collapsed: Set<Int> = []

    struct FocusGroup: Identifiable { let id: Int; let parent: WorkItem?; let items: [WorkItem] }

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
    var mode: Mode = .pomodoro
    var phase: Phase = .focus
    var isFocusing = false
    var isRunning = false
    var currentId: Int?
    var done: Set<Int> = []
    var seconds = 25 * 60
    var round = 2
    var now = Date()

    var focusTasks: [WorkItem] { focusGroups.flatMap(\.items) }
    var current: WorkItem? { tasks.first { $0.id == currentId } }
    var clockText: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }

    init() {
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.now = .now
                if self.isRunning { self.seconds = self.mode == .pomodoro ? max(0, self.seconds - 1) : self.seconds + 1 }
            }
        }
    }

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
