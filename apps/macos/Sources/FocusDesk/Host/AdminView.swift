#if os(macOS)
import SwiftUI
import PocketHostFFI

enum Page: String, CaseIterable, Identifiable {
    case today, week, tasks, areas, stats, sounds, sources, devices, jira, activity, settings
    var id: Self { self }

    static let sidebar: [Page] = [.today, .sources, .settings]

    /// The sidebar row this page is reached from.
    var home: Page {
        switch self {
        case .today, .week, .tasks: .today
        case .sources, .jira: .sources
        case .settings, .areas, .stats, .sounds, .devices, .activity: .settings
        }
    }

    /// The pages behind the same sidebar row, this one included.
    var siblings: [Page] { Page.allCases.filter { $0.home == home } }

    var title: String {
        switch self {
        case .today: String(localized: "Hôm nay")
        case .week: String(localized: "Tuần")
        case .tasks: String(localized: "Danh sách")
        case .areas: String(localized: "Dự án & thói quen")
        case .stats: String(localized: "Thống kê")
        case .sounds: String(localized: "Âm thanh")
        case .sources: String(localized: "Nguồn")
        case .devices: String(localized: "Thiết bị")
        case .jira: "Jira"
        case .activity: String(localized: "Hoạt động")
        case .settings: String(localized: "Cài đặt")
        }
    }

    var icon: String {
        switch self {
        case .today: "sun.max"
        case .week: "calendar"
        case .tasks: "checklist"
        case .areas: "square.stack.3d.up"
        case .stats: "chart.bar"
        case .sounds: "waveform"
        case .sources: "externaldrive"
        case .devices: "iphone"
        case .jira: "arrow.triangle.branch"
        case .activity: "list.bullet.rectangle"
        case .settings: "gearshape"
        }
    }
}

/// Switches between the pages behind one sidebar row, at the top of each of them.
struct PageTabs: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        @Bindable var host = host
        Picker("Trang", selection: $host.page) {
            ForEach(host.page.siblings) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityIdentifier("page.tabs")
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }
}

/// The main window: three sidebar rows with the rest of the pages behind them (ADR 0043).
struct AdminView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let page = Binding<Page?>(get: { host.page.home }, set: { if let p = $0 { host.page = p } })
        NavigationSplitView {
            List(selection: page) {
                ForEach(Page.sidebar) { row($0, badge: $0 == .today ? host.focus.openTasks.count : 0) }
            }
            .pageSurface(.ink)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if host.focus.isFocusing, host.page != .today { SidebarSession().padding(.bottom, host.devices.isEmpty ? 10 : 0) }
                    if !host.devices.isEmpty { status }
                }
                .background(Color.ink)
            }
        } detail: {
            Group {
                switch host.page {
                // One case for the three, so the selection and inspector survive switching between them.
                case .today, .week, .tasks: TasksPage(page: host.page)
                case .areas: AreasPage()
                case .stats: StatsPage()
                case .sounds: SoundsPage(mixer: host.mixer, ticker: host.ticker)
                case .sources: SourcesPage()
                case .devices: DevicesPage()
                case .jira: JiraSyncPage()
                case .activity: ActivityPage()
                case .settings: SettingsPage()
                }
            }
            .pageSurface()
            .alternatingRowBackgrounds(.disabled)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar {
                // The sidebar row is already selected here, so clicking it again does nothing.
                if host.page.home == .settings, host.page != .settings {
                    ToolbarItem(placement: .navigation) {
                        Button("Về Cài đặt", systemImage: "chevron.left") { host.page = .settings }.help("Về Cài đặt")
                    }
                }
            }
            .overlay(alignment: .top) { errorBanner }
            .overlay {
                if !host.isReady, host.error == nil {
                    ProgressView("Đang khởi động…").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.graphite)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 520)
        .containerBackground(Color.graphite, for: .window)
        // Opened here, never beside `startFocus`: the window dismisses itself without a live session,
        // and the command is a round trip through the core. A phone mirrors the session itself.
        .task(id: host.focus.isFocusing) { if host.focus.isFocusing, !host.isConnected { openWindow(id: "focus") } }
        .preferredColorScheme(.app)
        .tint(Color.accent)
    }

    private func row(_ p: Page, badge: Int = 0) -> some View {
        // Neutral icons: the sidebar otherwise paints them in the system accent, not the theme's.
        Label { Text(p.title) } icon: { Image(systemName: p.icon).foregroundStyle(.secondary) }.badge(badge).tag(p)
    }

    private var status: some View {
        Button { host.page = .devices } label: {
            HStack(spacing: 8) {
                Circle().fill(host.isConnected ? Color.positive : Color.fg3).frame(width: 8, height: 8)
                Text(statusText).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var statusText: String {
        if let d = host.devices.first(where: { host.connected.contains($0.fp) }) { return String(localized: "\(d.name) · đang nối") }
        return String(localized: "Điện thoại chưa nối")
    }

    @ViewBuilder private var errorBanner: some View {
        if let error = host.error {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accent)
                Text(error).font(.callout)
                Spacer(minLength: 0)
                Button("Đóng", systemImage: "xmark") { host.error = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .padding(10)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .padding(12)
        }
    }
}

/// "Hôm nay 23:24:47", "Hôm qua …", else "7 thg 12, 23:24:47": the UI is Vietnamese whatever the system locale.
func viDateTime(_ d: Date) -> String {
    let vi = Locale(identifier: "vi_VN")
    let time = d.formatted(Date.FormatStyle(time: .standard).locale(vi))
    let cal = Calendar.current
    if cal.isDateInToday(d) { return String(localized: "Hôm nay \(time)") }
    if cal.isDateInYesterday(d) { return String(localized: "Hôm qua \(time)") }
    return d.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(vi))
}

// MARK: - Tasks

// Plain keys, not @Entry: these closures capture the selection, so being replaced on every update is the point.
private struct NewTaskKey: FocusedValueKey { typealias Value = () -> Void }
private struct DeleteTaskKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    var newTask: (() -> Void)? {
        get { self[NewTaskKey.self] }
        set { self[NewTaskKey.self] = newValue }
    }
    var deleteTask: (() -> Void)? {
        get { self[DeleteTaskKey.self] }
        set { self[DeleteTaskKey.self] = newValue }
    }
}

/// File › Task mới (⌘N) and Edit › Xoá task (⌘⌫); disabled when the Tasks page is not showing.
struct TaskCommands: Commands {
    @FocusedValue(\.newTask) private var newTask
    @FocusedValue(\.deleteTask) private var deleteTask

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Task mới") { newTask?() }.keyboardShortcut("n").disabled(newTask == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("Xoá task") { deleteTask?() }.keyboardShortcut(.delete, modifiers: .command).disabled(deleteTask == nil)
        }
    }
}

/// Today, the week and the full list: three layouts around the same add field, search and inspector.
struct TasksPage: View {
    let page: Page
    @Environment(HostModel.self) private var host
    @State private var picked = Int(ProcessInfo.processInfo.environment["FOCUS_TASK"] ?? "")
    @State private var draft = ""
    @State private var sprintDraft = ""
    @State private var showsInspector = ProcessInfo.processInfo.environment["FOCUS_TASK"] != nil
    @State private var showsDone = false
    @State private var deleting: PTask?
    @State private var closing = ProcessInfo.processInfo.environment["FOCUS_CLOSE"] != nil
    @FocusState private var adding: Bool
    @Environment(\.undoManager) private var undo
    // FOCUS_SEARCH seeds the field for screenshots, like FOCUS_TASK and FOCUS_PAGE.
    @State private var query = ProcessInfo.processInfo.environment["FOCUS_SEARCH"] ?? ""
    /// Area a new task goes to; nil leaves it automatic.
    @State private var draftArea: Int?
    /// Project the Today and Week pages are narrowed to; nil shows all, 0 is the tasks in no project.
    @State private var onlyArea: Int?
    @State private var now = HostModel.now()

    private var list: some View {
        let f = host.focus
        return List(selection: $picked) {
            Section {
                ForEach(f.roots(matching: query)) { root in
                    let kids = f.children(of: root.id)
                    if kids.isEmpty {
                        TaskLine(task: root).tag(root.id).contextMenu { menu(root) }
                    } else {
                        TaskLine(task: root, kids: kids).tag(root.id).contextMenu { menu(root) }
                        ForEach(kids) { kid in
                            TaskLine(task: kid).tag(kid.id).contextMenu { menu(kid) }.padding(.leading, 22)
                        }
                    }
                }
            } header: {
                if !f.tasks.isEmpty {
                    HStack(spacing: 4) {
                        Text("Bấm")
                        Image(systemName: "circle.dashed")
                        Text("để đưa task vào phiên focus · chọn dòng để sửa")
                    }
                    .font(.caption).foregroundStyle(.secondary).textCase(nil)
                }
            }
            if !f.doneTasks.isEmpty {
                Section {
                    if showsDone {
                        ForEach(f.doneTasks.filter { $0.matches(query) }) { t in TaskLine(task: t).tag(t.id).contextMenu { menu(t) } }
                    }
                } header: {
                    Button { withAnimation(.snappy) { showsDone.toggle() } } label: {
                        Label("Đã xong · \(f.doneTasks.count)", systemImage: showsDone ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    var body: some View {
        let f = host.focus
        return Group {
            switch page {
            case .today: TodayList(place: host.place(at: now), only: onlyArea, query: query, now: now, picked: $picked) { AnyView(menu($0)) }
            case .week: TasksBoard(place: host.place(at: now), only: onlyArea, query: query, now: now, picked: $picked) { AnyView(menu($0)) }
            default: list
            }
        }
        // The office hours and the date both turn over while the page is open.
        .onReceive(Timer.publish(every: 20, on: .main, in: .common).autoconnect()) { _ in now = HostModel.now() }
        // Outside the List: a row inside it never takes focus from ⌘N.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PageTabs()
                if page == .today { SessionCard().padding(.horizontal, 18).padding(.top, 12) }
                // Two rows once the inspector squeezes the page, or the field shrinks to nothing.
                ViewThatFits(in: .horizontal) {
                    HStack { addField; filters }
                    VStack(alignment: .leading, spacing: 10) { addField; HStack { filters } }
                }
                .onAppear { sprintDraft = f.sprintName ?? "" }
                .onChange(of: f.sprintName) { _, name in sprintDraft = name ?? "" }
                .padding(.horizontal, 18).padding(.vertical, 10)
            }
            .background(Color.graphite)
        }
        // `defaultFocus` loses to the mode picker under keyboard navigation.
        .task { adding = true }
        .overlay {
            if f.tasks.isEmpty, f.allAreas.isEmpty {
                ContentUnavailableView("Chưa có task nào", systemImage: "checklist", description: Text("Gõ vào ô “Thêm task…” rồi nhấn Return."))
            } else if !query.isEmpty, f.roots(matching: query).isEmpty, f.doneTasks.allSatisfy({ !$0.matches(query) }) {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: Text("Tìm task"))
        .navigationTitle(page == .tasks ? String(localized: "Task của tôi") : page.title)
        .navigationSubtitle(page == .today ? viToday(now) : String(localized: "\(f.openTasks.count) việc · \(f.selected.count) đã chọn"))
        .toolbar { toolbar }
        .sheet(isPresented: $closing) { AdoCloseSheet().sheetSurface() }
        .task(id: host.demoSheet) { if host.demoSheet == "close" { closing = true } }
        .onChange(of: picked) { _, id in if id != nil { showsInspector = true } }
        .inspector(isPresented: $showsInspector) {
            Group {
                if let id = picked, let task = f.tasks.first(where: { $0.id == id }) {
                    TaskInspector(task: task, delete: { requestDelete(task) }).id(task.id)
                } else {
                    ContentUnavailableView("Chọn một task", systemImage: "sidebar.right", description: Text("Chi tiết task hiện ở đây."))
                }
            }
            .pageSurface()
            .inspectorColumnWidth(min: 240, ideal: 280)
        }
        .onDeleteCommand(perform: deletePicked)
        // Menu commands in FocusDeskApp reach the page through these; menu key equivalents work wherever focus is.
        .focusedSceneValue(\.newTask) { adding = true }
        .focusedSceneValue(\.deleteTask, deleteAction)
        .confirmationDialog("Xoá “\(deleting?.title ?? "")” và các task con?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Xoá cả task con", role: .destructive) {
                if let t = deleting { host.send("deleteTask", ["taskId": t.id]) }
                deleting = nil
            }
            Button("Giữ lại", role: .cancel) { deleting = nil }
        } message: {
            Text("Xoá cả các task con. Không hoàn tác được.")
        }
    }

    private var addField: some View {
        HStack {
            Image(systemName: "plus.circle").foregroundStyle(.secondary)
            TextField(page == .today ? "Thêm việc cho hôm nay… (⌘N)" : "Thêm task… (⌘N)", text: $draft)
                .textFieldStyle(.plain)
                .focused($adding)
                .onSubmit { add() }
        }
        .frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity)
    }

    @ViewBuilder private var filters: some View {
        let f = host.focus
        if page != .tasks, !f.allAreas.isEmpty {
            Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(.secondary)
            Picker("Lọc dự án", selection: $onlyArea) {
                Text("Tất cả dự án").tag(Int?.none)
                Text("Chưa có dự án").tag(Int?.some(0))
                ForEach(f.shownAreas(in: nil)) { Text($0.name).tag(Int?.some($0.id)) }
            }
            .labelsHidden().fixedSize()
            .help("Chỉ hiện task của một dự án")
            Picker("Task mới vào", selection: $draftArea) {
                Text("Chưa có dự án").tag(Int?.none)
                ForEach(f.shownAreas(in: nil)) { Text($0.name).tag(Int?.some($0.id)) }
            }
            .fixedSize()
            .help("Dự án của task mới")
        }
        if page != .tasks {
            Picker("Nơi làm", selection: Binding(get: { host.place(at: now) }, set: { host.pickPlace($0, at: now) })) {
                Text("Tất cả").tag(Place?.none)
                ForEach(Place.allCases) { Text($0.title).tag(Place?.some($0)) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Tự đổi theo giờ văn phòng (trang Dự án & thói quen); chọn tay có hiệu lực tới lần đổi kế tiếp")
        }
        if page == .tasks, !f.hasIteration {
            Image(systemName: "flag").foregroundStyle(.secondary)
            TextField("Tên sprint", text: $sprintDraft)
                .textFieldStyle(.plain).frame(width: 130)
                .onSubmit { host.send("setSprint", ["name": sprintDraft]) }
                .help("Tên sprint hiện trên màn Focus và Kindle. Nhấn Return để lưu.")
                .accessibilityIdentifier("tasks.sprintName")
        }
    }

    /// Off while typing so ⌘⌫ stays "delete to line start" in the add field.
    private var deleteAction: (() -> Void)? {
        picked == nil || adding ? nil : { deletePicked() }
    }

    private func deletePicked() {
        if let id = picked, let t = host.focus.tasks.first(where: { $0.id == id }) { requestDelete(t) }
    }

    /// A task with children asks first; a single task goes at once and ⌘Z adds it back (Android shows Undo the same way).
    private func requestDelete(_ t: PTask) {
        guard host.focus.tasks.allSatisfy({ $0.parentId != t.id }) else { deleting = t; return }
        host.send("deleteTask", ["taskId": t.id])
        var args: [String: Any] = ["title": t.title, "priority": t.priority]
        if let p = t.parentId { args["parentId"] = p }
        if let n = t.notes { args["notes"] = n }
        if let e = t.estimate { args["estimate"] = e }
        if let d = t.plannedOn { args["plannedOn"] = d }
        if let a = t.area { args["area"] = a }
        let restore = args
        // ponytail: comes back with a new id, not done/selected; restoring those needs a host-side undo.
        undo?.registerUndo(withTarget: host) { $0.send("addTask", restore) }
        undo?.setActionName(String(localized: "Xoá task"))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let f = host.focus
        // Only on the list: at the window's narrowest these push the start button into the overflow menu.
        if page == .tasks {
            ToolbarItem {
                Button("Thêm task", systemImage: "plus") { adding = true }
                    .help("Thêm task (⌘N)")
            }
        }
        // Only when there is something to close: no scheduler nags you, so the button is the nag.
        let owed = host.adoConnected ? f.unsettledHours : 0
        if owed > 0.01 || !f.looseTimes.isEmpty {
            ToolbarItem {
                Button("Chốt giờ", systemImage: "square.and.arrow.up.badge.clock") { closing = true }
                    .help(owed > 0.01 ? "Xem lại và ghi \(SprintStrip.hours(owed))h lên Azure DevOps" : "Chọn việc cho giờ focus cả dự án")
            }
        }
        if page == .tasks, host.jiraConnected {
            ToolbarItem {
                Button("Nhập từ Jira", systemImage: "square.and.arrow.down.on.square") {
                    host.jiraScanWanted = true
                    host.page = .jira
                }
                .help("Mở trang Jira và quét; chưa ghi gì lên ADO")
            }
        }
        if page == .tasks {
            ToolbarItem {
                Button("Xoá task", systemImage: "trash") { deletePicked() }
                    .disabled(picked == nil)
                    .help("Xoá task đang chọn (⌘⌫, hoàn tác bằng ⌘Z)")
            }
        }
        // Today has both on its session card.
        if page != .today {
            ToolbarItem { ModePicker() }
            ToolbarItem { StartFocusButton() }
        }
        ToolbarItem {
            Button("Chi tiết", systemImage: "sidebar.right") { showsInspector.toggle() }
        }
    }

    @ViewBuilder private func menu(_ t: PTask) -> some View {
        Button("Sửa") { picked = t.id; showsInspector = true }
        if t.parentId == nil, !t.isDone {
            Button("Thêm task con") { addChild(t) }
        }
        Button(t.isDone ? "Mở lại" : "Hoàn thành") { host.send("completeTask", ["taskId": t.id, "on": !t.isDone]) }
        Divider()
        Button("Xoá", role: .destructive) { requestDelete(t) }
    }

    /// On Today a new task is for today, or it would vanish from the page it was typed on.
    private func add() {
        let title = draft.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        var args: [String: Any] = ["title": title]
        if page == .today { args["plannedOn"] = PlannedDay.key(now) }
        if page != .tasks, let draftArea { args["area"] = draftArea }
        host.send("addTask", args)
        draft = ""
    }

    private func addChild(_ parent: PTask) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Thêm task con")
        alert.informativeText = parent.title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Thêm"))
        alert.addButton(withTitle: String(localized: "Huỷ"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = field.stringValue.trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { host.send("addTask", ["title": title, "parentId": parent.id]) }
    }
}

/// One task line: the circle picks it for the next focus session, the row itself opens the inspector.
struct TaskLine: View {
    @Environment(HostModel.self) private var host
    let task: PTask
    var kids: [PTask] = []
    /// Off on the board, where the column already says which day the task sits in.
    var showsDay = true
    /// Shown where the parent has no row of its own.
    var parent: String?
    /// The day it was planned for, once that day is over.
    var late: Date?

    var body: some View {
        let f = host.focus
        HStack(spacing: 10) {
            if !task.isDone {
                // A target, not a checkmark: a checkmark reads as "done", which is a different action.
                Button(action: toggle) {
                    Image(systemName: checkValue == .on ? "target" : checkValue == .mixed ? "circle.lefthalf.filled" : "circle.dashed")
                        .font(.title3)
                        .foregroundStyle(checkValue == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accent))
                        .contentTransition(.symbolEffect(.replace))
                }
                    .buttonStyle(.plain)
                    .help("Đưa vào phiên focus")
                    .accessibilityLabel(checkValue == .off ? "Chọn vào phiên focus" : "Bỏ khỏi phiên focus")
            } else {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.positive)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).strikethrough(task.isDone).foregroundStyle(task.isDone ? .secondary : .primary)
                HStack(spacing: 6) {
                    PriorityTag(priority: task.priority, dim: task.isDone)
                    if let late { Text("Trễ từ \(viDate(late))").foregroundStyle(Color.accent) }
                    if let parent { Text(verbatim: parent).lineLimit(1) }
                    if let e = task.estimate { Label("\(Int((e * 60).rounded())) phút", systemImage: "hourglass") }
                    if showsDay, let d = PlannedDay.date(task.plannedOn) { Label(viDate(d), systemImage: "calendar") }
                    if task.notes?.isEmpty == false { Image(systemName: "note.text").accessibilityLabel("Có ghi chú") }
                    if !kids.isEmpty { Text("\(kids.count { f.selected.contains($0.id) })/\(kids.count) trong phiên") }
                    if task.id == f.currentId, f.isFocusing { Label("Đang focus", systemImage: "timer").foregroundStyle(Color.accent) }
                    if let n = f.pomodoros[String(task.id)], n > 0 { Text(verbatim: "\(n) pomodoro") }
                    Text(verbatim: "#\(task.id)")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        // A Label in the row would otherwise start the separator at its own text.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .moves(with: checkValue)
    }

    private var checkValue: Check.Value {
        let sel = host.focus.selected
        guard !kids.isEmpty else { return sel.contains(task.id) ? .on : .off }
        let n = kids.count { sel.contains($0.id) }
        return n == 0 ? .off : n == kids.count ? .on : .mixed
    }

    private func toggle() {
        if kids.isEmpty { host.send("toggleSelected", ["taskId": task.id]) } else { host.send("toggleGroup", ["groupId": task.id]) }
    }
}

struct TaskInspector: View {
    @Environment(HostModel.self) private var host
    let task: PTask
    let delete: () -> Void
    @State private var title = ""
    @State private var notes = ""
    @FocusState private var editing: Field?

    enum Field { case title, notes }

    var body: some View {
        let f = host.focus
        // Two levels only: a parent must be a root, and a task with children stays a root (core `parent_arg`).
        let hasKids = f.tasks.contains { $0.parentId == task.id }
        let parents = f.tasks.filter { $0.parentId == nil && $0.id != task.id && !$0.isDone }
        Form {
            Section {
                TextField("Tên task", text: $title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .labelsHidden()
                    .focused($editing, equals: .title)
                    .onSubmit(saveTitle)
            }
            Section {
                Picker("Ưu tiên", selection: Binding(get: { task.priority }, set: { edit(["priority": $0]) })) {
                    ForEach(1...4, id: \.self) { Text("P\($0)").tag($0) }
                }
                LabeledContent("Ngày dự kiến") {
                    HStack(spacing: 6) {
                        DatePicker(
                            "Ngày dự kiến",
                            selection: Binding(
                                get: { PlannedDay.date(f.day(of: task)) ?? Calendar.current.startOfDay(for: .now) },
                                set: { edit(["plannedOn": PlannedDay.key($0)]) }),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        Button { host.plan([DayMove(id: task.id, day: nil)]) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain)
                            .disabled(f.day(of: task) == nil)
                            .help("Bỏ ngày dự kiến")
                            .accessibilityLabel("Bỏ ngày dự kiến")
                    }
                }
                Picker("Dự án", selection: Binding(get: { task.area }, set: { edit(["area": $0 ?? NSNull()]) })) {
                    Text(task.area == nil ? "Tự động (\(f.area(of: task)?.name ?? String(localized: "chưa có")))" : "Tự động").tag(Int?.none)
                    Text("Không thuộc dự án nào").tag(Int?.some(0))
                    ForEach(f.allAreas) { Text($0.name).tag(Int?.some($0.id)) }
                }
                Picker("Thuộc", selection: Binding(get: { task.parentId }, set: { edit(["parentId": $0 ?? NSNull()]) })) {
                    Text("Không (task gốc)").tag(Int?.none)
                    ForEach(parents) { Text($0.title).tag(Int?.some($0.id)) }
                }
                .disabled(hasKids)
                .help(hasKids ? "Task đang có task con nên phải là task gốc" : "")
            }
            Section("Ghi chú") {
                TextEditor(text: $notes)
                    .focused($editing, equals: .notes)
                    .frame(minHeight: 80)
                    .scrollContentBackground(.hidden)
            }
            Section("Thời gian") {
                Picker("Ước lượng", selection: Binding(get: { pomodoros(task.estimate) }, set: { setEstimate($0) })) {
                    Text("Chưa đặt").tag(0)
                    ForEach(1...12, id: \.self) { Text("\($0) pomodoro").tag($0) }
                }
                LabeledContent("Đã làm", value: progress)
                LabeledContent("Vòng xong", value: "\(f.pomodoros[String(task.id)] ?? 0)")
                LabeledContent("Trạng thái", value: task.stateLabel)
                LabeledContent("Mã", value: "#\(task.id)")
            }
            HStack {
                Button(task.isDone ? "Mở lại" : "Hoàn thành", systemImage: task.isDone ? "arrow.uturn.backward" : "checkmark") {
                    host.send("completeTask", ["taskId": task.id, "on": !task.isDone])
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("Xoá", systemImage: "trash", role: .destructive, action: delete)
                    .buttonStyle(.borderless)
                    // The window tints everything with the accent; delete must read as destructive.
                    .tint(.red)
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
            .listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
        .onAppear { title = task.title; notes = task.notes ?? "" }
        .onChange(of: task.title) { _, t in title = t }
        .onChange(of: task.notes) { _, n in if editing != .notes { notes = n ?? "" } }
        // Text goes out when the field loses focus, not per keystroke: each edit bumps the task's `rev`.
        .onChange(of: editing) { old, _ in
            if old == .title { saveTitle() }
            if old == .notes { saveNotes() }
        }
        .onDisappear { saveTitle(); saveNotes() }
    }

    private var progress: String {
        let done = Int(((task.completedWork ?? 0) * 60).rounded())
        guard let e = task.estimate else { return String(localized: "\(done) phút") }
        return String(localized: "\(done) / \(Int((e * 60).rounded())) phút")
    }

    private func pomodoros(_ hours: Double?) -> Int { hours.map { max(1, Int(($0 * 60 / 25).rounded())) } ?? 0 }

    private func setEstimate(_ n: Int) {
        edit(["estimate": n == 0 ? NSNull() : Double(n) * 25 / 60])
    }

    private func edit(_ fields: [String: Any]) {
        host.send("editTask", fields.merging(["taskId": task.id]) { a, _ in a })
    }

    private func saveTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != task.title { edit(["title": t]) }
    }

    private func saveNotes() {
        if notes != (task.notes ?? "") { edit(["notes": notes]) }
    }
}

// MARK: - Sources

struct SourcesPage: View {
    @Environment(HostModel.self) private var host
    @State private var savedAt: Date?

    private static func modified(_ file: URL?) async -> Date? {
        guard let file else { return nil }
        return await Task.detached {
            try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        }.value ?? nil
    }

    var body: some View {
        let file = host.dir?.appendingPathComponent("focus.json")
        Form {
            Section {
                LabeledContent("Trạng thái") { Label("Đang dùng", systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive) }
                LabeledContent("Số task", value: String(localized: "\(host.focus.openTasks.count) đang làm · \(host.focus.doneTasks.count) đã xong"))
                // The host saves on its own, with no event to wait for; read the stamp off the main
                // actor when the page appears rather than stat()-ing the file from the view body.
                LabeledContent("Lưu lần cuối", value: savedAt.map(viDateTime) ?? String(localized: "Chưa lưu"))
                    .task(id: host.focusRev) { savedAt = await Self.modified(file) }
                LabeledContent("Thư mục") {
                    HStack {
                        Text(host.dir.map { ($0.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath } ?? "—")
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button("Mở trong Finder") {
                            if let dir = host.dir { NSWorkspace.shared.activateFileViewerSelecting([dir]) }
                        }
                    }
                }
            } header: {
                Label("Mac này", systemImage: "laptopcomputer")
            } footer: {
                Text("Todo cục bộ do bạn tạo, lưu trên Mac. Điện thoại đã ghép thấy cùng danh sách này.")
            }
            IcloudSection()
            AdoSection()
            JiraSection()
            if host.jiraConnected { JiraMappingsSection() }
            Section {
                if host.devices.isEmpty {
                    Text("Chưa ghép điện thoại nào.").foregroundStyle(.secondary)
                }
                ForEach(host.devices, id: \.fp) { d in
                    LabeledContent(d.name) {
                        Text(host.connected.contains(d.fp) ? "Đang nhận cập nhật" : "Chưa nối")
                            .foregroundStyle(host.connected.contains(d.fp) ? Color.positive : .secondary)
                    }
                }
            } header: {
                Label("Đồng bộ tới điện thoại", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            if host.jiraConnected { PageTabs().background(Color.graphite) }
        }
        .navigationTitle("Nguồn")
    }
}

/// A connection failure: the sentence, then the technical detail the core sent (status, body, path)
/// where it can be read and copied, since the sentence alone cannot say what to fix.
struct ConnectionError: View {
    let message: String
    let detail: String?
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Color.accent)
            if let detail {
                DisclosureGroup("Chi tiết kỹ thuật", isExpanded: $expanded) {
                    Text(detail).font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        Button("Sao chép") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(detail, forType: .string)
                        }
                        Spacer()
                    }
                    Text("Log đầy đủ: mở Console.app, lọc subsystem FocusDesk.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }
    }
}

/// The Azure DevOps connection: the form before there is one, the status after.
private struct AdoSection: View {
    @Environment(HostModel.self) private var host
    @State private var org = ""
    @State private var project = ""
    @State private var team = ""
    @State private var pat = ""
    @State private var editing = false

    var body: some View {
        Section {
            if host.adoConnected && !editing {
                connected
            } else {
                form
            }
            if let e = host.adoError {
                ConnectionError(message: e, detail: host.adoErrorDetail)
            }
        } header: {
            Label("Azure DevOps", systemImage: "cloud")
        } footer: {
            Text(host.adoConnected
                 ? "Kéo sprint hiện tại của bạn về. Giờ và state chỉ được ghi lên ADO khi bạn xác nhận ở bảng chốt."
                 : "Nhập tổ chức, project và một Personal Access Token có quyền Work Items (Read & Write). Token nằm trong Keychain, không ghi ra file.")
        }
        .task { reset() }
    }

    @ViewBuilder private var connected: some View {
        LabeledContent("Tổ chức", value: "\(host.ado.org) / \(host.ado.project)")
        LabeledContent("Đồng bộ lần cuối", value: host.focus.syncedAtDate.map(viDateTime) ?? String(localized: "Chưa đồng bộ"))
        LabeledContent("Task từ ADO", value: String(localized: "\(host.focus.adoTasks.count) task · \(SprintStrip.hours(host.focus.unsettledHours))h chưa chốt"))
        HStack {
            Button(host.adoSyncing ? "Đang đồng bộ…" : "Đồng bộ ngay") { host.syncAdo() }
                .disabled(host.adoSyncing)
            Button("Sửa kết nối") { reset(); editing = true }
            Spacer()
            Button("Ngắt kết nối", role: .destructive) { host.clearAdo() }
        }
    }

    @ViewBuilder private var form: some View {
        TextField("Tổ chức", text: $org, prompt: Text(verbatim: "ats-technology"))
        TextField("Project", text: $project, prompt: Text(verbatim: "Tickets"))
        TextField("Team (tuỳ chọn)", text: $team, prompt: Text("Team mặc định của project"))
        SecureField("Personal Access Token", text: $pat,
                    prompt: Text(host.ado.hasPat ? "Giữ token đang lưu" : "Dán token vào đây"))
        HStack {
            Button("Lưu") { save() }
                .buttonStyle(.borderedProminent)
                .disabled(org.isEmpty || project.isEmpty || (pat.isEmpty && !host.ado.hasPat))
            if editing {
                Button("Huỷ") { reset(); editing = false }
            }
        }
    }

    private func reset() {
        org = host.ado.org
        project = host.ado.project
        team = host.ado.team
        pat = ""
    }

    private func save() {
        host.saveAdo(
            AdoConfig(host: host.ado.host, org: org.trimmed, project: project.trimmed, team: team.trimmed, hasPat: false),
            pat: pat
        )
        pat = ""
        editing = false
    }
}

/// The Jira connection: the form before there is one, the status after (ADR 0024).
private struct JiraSection: View {
    @Environment(HostModel.self) private var host
    @State private var site = ""
    @State private var email = ""
    @State private var extraJql = ""
    @State private var keyField = ""
    @State private var areaPath = ""
    @State private var sprintRoot = ""
    @State private var anchorSprint = ""
    @State private var anchorDate = ""
    @State private var syncComments = false
    @State private var token = ""
    @State private var editing = ProcessInfo.processInfo.environment["FOCUS_JIRA_EDIT"] != nil
    @State private var checking = false
    @State private var checkResult: (ok: Bool, text: String)?
    @State private var checkDetail: String?
    @State private var formError: String?

    var body: some View {
        Section {
            if host.jiraConnected && !editing {
                connected
            } else {
                form
            }
            if let e = formError ?? host.jiraError {
                ConnectionError(message: e, detail: formError == nil ? host.jiraErrorDetail : nil)
            }
            if let r = checkResult {
                if r.ok {
                    Label(r.text, systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive)
                } else {
                    ConnectionError(message: r.text, detail: checkDetail)
                }
            }
        } header: {
            Label("Jira", systemImage: "arrow.triangle.branch")
        } footer: {
            Text(host.jiraConnected
                 ? "Quét, ghi lên ADO và lịch sử mọi lần chạy nằm ở trang “Jira”. Chỉ ghi sau khi bạn chọn và xác nhận."
                 : "Nhập site Jira, email và một API token. Token nằm trong Keychain, không ghi ra file.")
        }
        .task { reset() }
    }

    @ViewBuilder private var connected: some View {
        LabeledContent("Site", value: host.jira.site)
        LabeledContent("Tài khoản", value: host.jira.email)
        Toggle("Đồng bộ comment", isOn: Binding(
            get: { host.jira.syncComments },
            set: { save(syncComments: $0) }
        ))
        HStack {
            Button(checking ? "Đang kiểm tra…" : "Kiểm tra kết nối") { Task { await check() } }
                .disabled(checking)
            Button("Sửa kết nối") { reset(); editing = true }
            Spacer()
            Button("Ngắt kết nối", role: .destructive) { host.clearJira() }
        }
    }

    @ViewBuilder private var form: some View {
        TextField("Site", text: $site, prompt: Text(verbatim: "https://my-team.atlassian.net"))
        TextField("Email", text: $email, prompt: Text(verbatim: "me@company.com"))
        SecureField("API Token", text: $token,
                    prompt: Text(host.jira.hasToken ? "Giữ token đang lưu" : "Dán token vào đây"))
        TextField("JQL thêm (tuỳ chọn)", text: $extraJql, prompt: Text("status != Backlog"))
        TextField("Field khoá", text: $keyField, prompt: Text(verbatim: "Custom.JiraID"))
        TextField("Area Path", text: $areaPath, prompt: Text(verbatim: "KAI\\Team"))
        TextField("Sprint Root", text: $sprintRoot, prompt: Text(verbatim: "Project\\Weekly Sprint"))
        Text("Thư mục chứa các sprint, không phải tên một sprint. Đường dẫn đầy đủ sẽ là «gốc\\Sprint N».")
            .font(.caption).foregroundStyle(.secondary)
        TextField("Sprint neo", text: $anchorSprint, prompt: Text(verbatim: "63"))
        TextField("Ngày neo (YYYY-MM-DD)", text: $anchorDate, prompt: Text(verbatim: "2026-06-01"))
        if let n = Int(anchorSprint.trimmed), !sprintRoot.trimmed.isEmpty {
            Text("Sprint hiện tại → \(currentSprintPath(root: sprintRoot.trimmed, anchorSprint: n, anchorDate: anchorDate.trimmed))")
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        Toggle("Đồng bộ comment", isOn: $syncComments)
        HStack {
            Button("Lưu") { save() }
                .buttonStyle(.borderedProminent)
                .disabled(site.isEmpty || email.isEmpty || (token.isEmpty && !host.jira.hasToken))
            if editing {
                Button("Huỷ") { reset(); editing = false }
            }
        }
    }

    private func reset() {
        site = host.jira.site
        email = host.jira.email
        extraJql = host.jira.extraJql
        keyField = host.jira.keyField
        areaPath = host.jira.areaPath
        sprintRoot = host.jira.sprintRoot
        anchorSprint = String(host.jira.anchorSprint)
        anchorDate = host.jira.anchorDate
        syncComments = host.jira.syncComments
        token = ""
    }

    /// The first thing wrong with the form, in the words the person reads; nil when it can be saved.
    private func problem() -> String? {
        let url = URL(string: site.trimmed)
        if url?.scheme != "https" || url?.host() == nil {
            return String(localized: "Site phải là địa chỉ https, ví dụ https://my-team.atlassian.net")
        }
        if !email.contains("@") { return String(localized: "Email không hợp lệ") }
        if UInt32(anchorSprint.trimmed) == nil { return String(localized: "Sprint neo phải là một số") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        if f.date(from: anchorDate.trimmed) == nil { return String(localized: "Ngày neo phải có dạng YYYY-MM-DD") }
        if areaPath.trimmed.isEmpty { return String(localized: "Cần nhập Area Path") }
        if sprintRoot.trimmed.isEmpty { return String(localized: "Cần nhập Sprint Root") }
        return nil
    }

    private func save() {
        formError = problem()
        guard formError == nil else { return }
        host.saveJira(
            JiraConfig(
                site: site.trimmed, email: email.trimmed, hasToken: false,
                extraJql: extraJql.trimmed, keyField: keyField.trimmed.isEmpty ? "Custom.JiraID" : keyField.trimmed,
                areaPath: areaPath.trimmed, sprintRoot: sprintRoot.trimmed,
                anchorSprint: UInt32(anchorSprint.trimmed) ?? 1, anchorDate: anchorDate.trimmed,
                syncComments: syncComments
            ),
            token: token
        )
        token = ""
        editing = false
        checkResult = nil
        Task { await check() }
    }

    /// Proves the Jira token, the PAT and every path an import writes, so a typo shows here rather
    /// than as a failed run.
    private func check() async {
        checking = true
        defer { checking = false }
        do {
            let name = try await host.jiraCheck()
            checkResult = (true, String(localized: "Kết nối ổn: \(name)"))
            checkDetail = nil
        } catch {
            checkResult = (false, HostErrors.text(error, jira: true))
            checkDetail = HostErrors.detail(error)
            log.error("jira check failed: \(HostErrors.detail(error) ?? "-", privacy: .public)")
        }
    }

    /// The toggle on the connected row saves immediately — it has no form to submit.
    private func save(syncComments: Bool) {
        var config = host.jira
        config.syncComments = syncComments
        host.saveJira(config, token: "")
    }
}

// MARK: - Activity

struct ActivityPage: View {
    @Environment(HostModel.self) private var host
    @State private var mode = Mode.all
    @State private var picked: Int?
    @State private var showsInspector = false

    enum Mode: String, CaseIterable { case all, failed, rollup }

    var body: some View {
        if mode == .rollup { rollup } else { log }
    }

    private struct Use: Identifiable {
        let id: String, used: Int, bad: Int
    }

    /// Which commands actually get used, and which have never run once: the list that says what to delete.
    @ViewBuilder private var rollup: some View {
        let counts = Dictionary(grouping: host.audit) { "\($0.module).\($0.action)" }
            .map { Use(id: $0.key, used: $0.value.count, bad: $0.value.filter { $0.outcome != "Ok" }.count) }
            .sorted { $0.used > $1.used }
        let unused = Self.known.filter { k in !counts.contains { $0.id == k } }
        Table(counts, columns: {
            TableColumn("Lệnh") { Text(command($0.id)).help($0.id) }
            TableColumn("Số lần") { Text("\($0.used)").monospacedDigit() }.width(min: 70, ideal: 80)
            TableColumn("Không thành công") { r in
                Text("\(r.bad)").monospacedDigit().foregroundStyle(r.bad == 0 ? Color.fg3 : Color.accent)
            }
            .width(min: 120, ideal: 140)
        })
        .navigationTitle("Hoạt động")
        .navigationSubtitle("\(counts.count) lệnh đã dùng · \(unused.count) chưa bao giờ")
        .safeAreaInset(edge: .bottom) {
            if !unused.isEmpty {
                Text("Chưa dùng bao giờ: \(unused.map(command).joined(separator: ", "))")
                    .font(.callout)
                    .foregroundStyle(Color.fg2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.graphite)
            }
        }
        .toolbar { toolbar }
        .onAppear { host.reloadAudit() }
    }

    /// Every action the core accepts, so the rollup can name the ones nothing ever calls.
    private static let known = [
        "focus.addTask", "focus.editTask", "focus.deleteTask", "focus.completeTask",
        "focus.toggleSelected", "focus.toggleGroup", "focus.selectMode", "focus.startFocus",
        "focus.stopFocus", "focus.pause", "focus.resume", "focus.selectTask", "focus.taskDone",
        "focus.importHistory", "focus.markExported", "focus.setCompletedWork", "focus.startArea", "focus.assignTime",
        "focus.applySync", "focus.applyPush", "ado.sync", "ado.push",
    ]

    @ViewBuilder private var log: some View {
        let rows = host.audit.enumerated().map { Entry(id: $0.offset, r: $0.element) }.filter { mode == .all || $0.r.outcome != "Ok" }
        // Audit is newest first, so consecutive runs of one day are the day groups.
        let days = rows.reduce(into: [(day: String, rows: [Entry])]()) { acc, e in
            let d = viDay(e.date)
            if acc.last?.day == d { acc[acc.count - 1].rows.append(e) } else { acc.append((d, [e])) }
        }
        Table(of: Entry.self, selection: $picked) {
            TableColumn("Giờ") { e in
                Text(e.date.formatted(Date.FormatStyle(time: .standard).locale(Locale(identifier: "vi_VN")))).monospacedDigit()
            }
            .width(min: 70, ideal: 80)
            TableColumn("Tác nhân") { e in Label(who(e.r.principal), systemImage: icon(e.r.principal)) }
            TableColumn("Lệnh") { e in Text(command(e.r.action)).help("\(e.r.module).\(e.r.action)") }
            TableColumn("Kết quả") { e in
                Text(outcome(e.r.outcome)).foregroundStyle(e.r.outcome == "Ok" ? Color.fg2 : Color.accent)
                    .help(e.r.detail ?? e.r.outcome)
            }
            .width(min: 90, ideal: 110)
        } rows: {
            ForEach(days, id: \.day) { g in
                Section(g.day) { ForEach(g.rows) { TableRow($0) } }
            }
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(mode == .failed ? "Không có lệnh bị chặn" : "Chưa có hoạt động", systemImage: "list.bullet.rectangle",
                                       description: Text("Mọi lệnh từ Mac, điện thoại và agent đều được ghi ở đây."))
            }
        }
        .navigationTitle("Hoạt động")
        .navigationSubtitle("\(host.audit.count) lệnh gần nhất")
        .toolbar { toolbar }
        .onChange(of: picked) { _, id in if id != nil { showsInspector = true } }
        .inspector(isPresented: $showsInspector) {
            Group {
                if let e = rows.first(where: { $0.id == picked }) {
                    AuditDetail(entry: e, who: who(e.r.principal), command: label(String(e.r.action.split(separator: ".").last ?? "")), outcome: outcome(e.r.outcome))
                        .id(e.id)
                } else {
                    ContentUnavailableView("Chọn một dòng", systemImage: "sidebar.right", description: Text("Chi tiết của lệnh hiện ở đây."))
                }
            }
            .pageSurface()
            .inspectorColumnWidth(min: 260, ideal: 320)
        }
        .onAppear { host.reloadAudit() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Picker("Lọc", selection: $mode) {
                Text("Tất cả").tag(Mode.all)
                Text("Không thành công").tag(Mode.failed)
                Text("Tổng hợp").tag(Mode.rollup)
            }
            .pickerStyle(.segmented)
            if mode != .rollup {
                Button("Chi tiết", systemImage: "sidebar.right") { showsInspector.toggle() }
                    .help("Xem đầy đủ một dòng nhật ký")
            }
            Button("Làm mới", systemImage: "arrow.clockwise") { host.reloadAudit() }
        }
    }

    struct Entry: Identifiable {
        let id: Int
        let r: AuditRecord
        var date: Date { Date(timeIntervalSince1970: Double(r.ts) / 1000) }
    }

    private func viDay(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return String(localized: "Hôm nay") }
        if cal.isDateInYesterday(d) { return String(localized: "Hôm qua") }
        return d.formatted(Date.FormatStyle(date: .long).locale(Locale(identifier: "vi_VN")))
    }

    // Unknown actions (new modules) fall back to the raw name; the tooltip always has it.
    private func command(_ key: String) -> String {
        let action = String(key.split(separator: ".").last ?? "")
        return label(action)
    }

    private func label(_ action: String) -> String {
        switch action {
        case "addTask": String(localized: "Thêm task")
        case "editTask": String(localized: "Sửa task")
        case "deleteTask": String(localized: "Xoá task")
        case "completeTask": String(localized: "Hoàn thành task")
        case "toggleSelected": String(localized: "Chọn/bỏ chọn task")
        case "toggleGroup": String(localized: "Chọn/bỏ chọn nhóm")
        case "selectMode": String(localized: "Đổi chế độ")
        case "startFocus": String(localized: "Bắt đầu focus")
        case "startArea": String(localized: "Focus cả dự án")
        case "assignTime": String(localized: "Ghi giờ dự án vào việc")
        case "addArea": String(localized: "Thêm dự án")
        case "editArea": String(localized: "Sửa dự án")
        case "setOfficeHours": String(localized: "Đổi giờ văn phòng")
        case "logHabit": String(localized: "Ghi thói quen")
        case "startHabit": String(localized: "Focus thói quen")
        case "setSprint": String(localized: "Đặt tên sprint")
        case "setTimer": String(localized: "Đổi luật Pomodoro")
        case "report": String(localized: "Báo trạng thái âm thanh")
        case "stopFocus": String(localized: "Kết thúc focus")
        case "pause": String(localized: "Tạm dừng")
        case "resume": String(localized: "Tiếp tục")
        case "selectTask": String(localized: "Chuyển task")
        case "taskDone": String(localized: "Xong task trong phiên")
        case "importHistory": String(localized: "Nhận lịch sử từ điện thoại")
        case "markExported": String(localized: "Đánh dấu đã gửi lịch sử")
        case "setCompletedWork": String(localized: "Sửa giờ đo được")
        case "sync": String(localized: "Gọi ADO lấy sprint")
        case "push": String(localized: "Gọi ADO ghi giờ")
        case "applySync": String(localized: "Nhận sprint từ ADO")
        case "applyPush": String(localized: "Chốt giờ lên ADO")
        case "adoptState": String(localized: "Nhận bản từ iCloud")
        case "icloudOn": String(localized: "Bật dùng chung qua iCloud")
        case "icloudOff": String(localized: "Tắt dùng chung qua iCloud")
        case "keepMac": String(localized: "Giữ bản trên Mac")
        case "keepIcloud": String(localized: "Giữ bản trên iCloud")
        case "connected": String(localized: "Kết nối")
        case "disconnected": String(localized: "Ngắt kết nối")
        case "paired": String(localized: "Ghép thiết bị")
        case "newKey": String(localized: "Tạo khoá mới")
        // Not "Lỗi": the outcome column already reads that, and two "Lỗi" say nothing.
        case "error": String(localized: "Sự cố hệ thống")
        default: action
        }
    }

    private func who(_ principal: String) -> String {
        if principal == "local" { return String(localized: "Mac này") }
        if principal.hasPrefix("device:") {
            let fp = String(principal.dropFirst(7))
            return host.devices.first { $0.fp == fp }?.name ?? String(localized: "Thiết bị \(HostModel.groups(fp))")
        }
        return principal
    }

    private func icon(_ principal: String) -> String {
        if principal == "local" { return "laptopcomputer" }
        if principal.hasPrefix("device:") { return "iphone" }
        return principal.hasPrefix("agent:") ? "terminal" : "questionmark.circle"
    }

    private func outcome(_ o: String) -> String {
        switch o {
        case "Ok": String(localized: "Thành công")
        case "Rejected": String(localized: "Bị từ chối")
        case "Expired": String(localized: "Hết hạn")
        case "Unknown": String(localized: "Không rõ lệnh")
        case "Failed": String(localized: "Lỗi")
        default: o.hasPrefix("Denied") ? String(localized: "Không có quyền") : o
        }
    }
}
#endif
