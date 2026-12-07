import SwiftUI

/// Color presets from DESIGN.md.
enum Theme: String, CaseIterable, Identifiable {
    case lumen, midnight, moss, everforest, kanagawa, moonlit, paper
    var id: Self { self }

    var tokens: [UInt32] {
        // ink, graphite, raise, fg, fg2, fg3, accent, positive, onAccent
        switch self {
        case .lumen: [0x000000, 0x0F1013, 0x1A1B20, 0xECE7DE, 0x8E8A82, 0x55524D, 0xFFB13B, 0x86B89D, 0x000000]
        case .midnight: [0x000000, 0x0B0F1A, 0x151B2B, 0xE6EAF5, 0x8A93AD, 0x525A73, 0x7AA2FF, 0x6FD3C0, 0x000000]
        case .moss: [0x000000, 0x0C110E, 0x151C17, 0xE4EBE0, 0x86918A, 0x4F5A53, 0xB8E65A, 0x5FD6A0, 0x000000]
        case .everforest: [0x1E2326, 0x272E33, 0x2E383C, 0xD3C6AA, 0x9DA9A0, 0x7A8478, 0xA7C080, 0x83C092, 0x1E2326]
        case .kanagawa: [0x0D0C0C, 0x12120F, 0x1D1C19, 0xC5C9C5, 0x8A9A7B, 0x625E5A, 0x87A987, 0x8EA4A2, 0x0D0C0C]
        case .moonlit: [0x0B140E, 0x122117, 0x1C2B1E, 0xEAF5EE, 0x8BAF8E, 0x4A7C59, 0xA1E3C2, 0x92C992, 0x122117]
        case .paper: [0xF6F2E9, 0xFBF9F4, 0xEFEAE0, 0x1C1B18, 0x6B665D, 0xA39E94, 0xC26A00, 0x3F7D5E, 0xFFFFFF]
        }
    }
}

/// Views read `Color.fg` etc. in `body`, so Observation re-renders them when the theme changes.
@MainActor @Observable final class ThemeStore {
    static let shared = ThemeStore()
    var theme = Theme(rawValue: UserDefaults.standard.string(forKey: Key.theme) ?? "") ?? .lumen {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Key.theme) }
    }

    func color(_ i: Int) -> Color { theme.color(i) }
}

extension Theme {
    func color(_ i: Int) -> Color {
        let v = tokens[i]
        return Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

@MainActor extension Color {
    static var ink: Color { ThemeStore.shared.color(0) }
    static var graphite: Color { ThemeStore.shared.color(1) }
    static var raise: Color { ThemeStore.shared.color(2) }
    static var fg: Color { ThemeStore.shared.color(3) }
    static var fg2: Color { ThemeStore.shared.color(4) }
    static var fg3: Color { ThemeStore.shared.color(5) }
    static var accent: Color { ThemeStore.shared.color(6) }
    static var positive: Color { ThemeStore.shared.color(7) }
    static var onAccent: Color { ThemeStore.shared.color(8) }
}

struct ThemePicker: View {
    var body: some View {
        Picker("Chủ đề màu", selection: Bindable(ThemeStore.shared).theme) {
            ForEach(Theme.allCases) { t in
                Label {
                    Text(t.rawValue.capitalized)
                } icon: {
                    Image(systemName: "circle.fill").foregroundStyle(t.color(6), t.color(1))
                }
                .tag(t)
            }
        }
    }
}

@MainActor extension ColorScheme {
    static var app: ColorScheme { ThemeStore.shared.theme == .paper ? .light : .dark }
}

private func hours(_ h: Double) -> String { h.formatted(.number.precision(.fractionLength(0...2))) + "h" }

// MARK: - Task picker (Mac screen)

struct TaskListView: View {
    @Environment(Store.self) private var state
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var active
    #endif
    @State private var isWide = false
    @State private var showsSettings = false

    var body: some View {
        Group {
            if isWide {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) { header; errorBanner; taskList }
                        .padding(28).frame(maxWidth: .infinity)
                    Rectangle().fill(Color.fg.opacity(0.07)).frame(width: 1)
                    VStack(alignment: .leading, spacing: 14) {
                        ModeTabs(mode: Bindable(state).mode)
                        modeHint
                        SessionPreview()
                        startButton
                    }
                    .padding(28).frame(width: 360)
                    .background(Color.ink.opacity(0.35))
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    header; errorBanner
                    ModeTabs(mode: Bindable(state).mode)
                    modeHint; taskList; startButton
                }
                .padding(20)
            }
        }
        .frame(minWidth: 340, minHeight: 520)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 760 } action: { isWide = $0 }
        .background(Color.graphite)
        .preferredColorScheme(.app)
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await state.refresh() } }
                .disabled(state.isSyncing)
        }
        .onAppear {
            if ProcessInfo.processInfo.environment["FOCUS_DEMO"] != nil {
                // mid-session so screenshots show a finished round and a partly traced ring
                startFocus(); state.round = 2; state.seconds = 9 * 60
            }
        }
        .task { await state.refresh() }
        #if os(iOS)
        .toolbar {
            Button("Settings", systemImage: "gearshape") { showsSettings = true }
        }
        .sheet(isPresented: $showsSettings) { NavigationStack { SettingsView() } }
        #endif
    }

    private func startFocus() {
        state.start()
        #if os(macOS)
        openWindow(id: "focus")
        #endif
    }

    @ViewBuilder private var settingsButton: some View {
        #if os(macOS)
        SettingsLink { Text("Settings").font(.app(11.5)) }
        #else
        Button { showsSettings = true } label: { Text("Settings").font(.app(11.5)) }
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(state.tasks.first?.sprint ?? "") · \(state.syncedAt.map { "Synced " + $0.formatted(date: .omitted, time: .shortened) } ?? "Chưa đồng bộ")")
                .font(.app(11)).tracking(1.2).textCase(.uppercase)
                .foregroundStyle(Color.fg2)
            Text("Task của tôi").font(.app(26, .semibold)).foregroundStyle(Color.fg)
        }
    }

    @ViewBuilder private var errorBanner: some View {
        if let error = state.error {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accent)
                Text(error).font(.app(11.5)).foregroundStyle(Color.fg2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                settingsButton.buttonStyle(.plain).foregroundStyle(Color.accent)
            }
            .padding(10).background(Color.raise, in: .rect(cornerRadius: 10))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var modeHint: some View {
        Text(state.mode == .pomodoro ? "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" : "Đếm lên, dừng khi bạn muốn")
            .font(.app(11.5)).foregroundStyle(Color.fg2)
            .contentTransition(.opacity)
            .animation(.smooth(duration: 0.25), value: state.mode)
    }

    private var taskList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(state.roots) { root in
                    let kids = state.children(of: root.id)
                    if kids.isEmpty {
                        TaskRow(task: root)
                    } else {
                        ParentRow(task: root, kids: kids)
                        if !state.collapsed.contains(root.id) {
                            VStack(spacing: 2) { ForEach(kids) { TaskRow(task: $0, isChild: true) } }
                                .padding(.leading, 26)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(Color.fg3.opacity(0.6)).frame(width: 1)
                                        .padding(.leading, 19).padding(.vertical, 4)
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
            .animation(.snappy, value: state.roots.map(\.id))
        }
        .scrollIndicators(.never)
    }

    // macOS drops the prominent tint in an inactive window, leaving plain glass behind the label.
    private var startLabel: Color {
        #if os(macOS)
        if active == .inactive { return Color.fg }
        #endif
        return Color.graphite
    }

    private var startButton: some View {
        Button(action: startFocus) {
            HStack {
                Text(state.selected.isEmpty ? "Chọn ít nhất 1 task" : "Bắt đầu focus").fontWeight(.semibold)
                Spacer()
                if !state.selected.isEmpty {
                    Text(verbatim: "\(state.selected.count) task · \(state.mode == .pomodoro ? "25:00" : "00:00 ↑")")
                        .font(.app(12)).opacity(0.65)
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
        }
        .glassButton(prominent: true).tint(Color.fg).foregroundStyle(startLabel)
        .controlSize(.extraLarge)
        .disabled(state.selected.isEmpty)
        .animation(.smooth(duration: 0.2), value: state.selected.isEmpty)
    }
}

/// Wide-layout side panel: what the next focus session will contain, in the focus screen's grouping.
struct SessionPreview: View {
    @Environment(Store.self) private var state

    var body: some View {
        let groups = state.focusGroups
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "Phiên tới · \(state.focusTasks.count) task · \(hours(state.focusTasks.reduce(0) { $0 + $1.completedWork }))")
                .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
            if groups.isEmpty {
                Text("Chọn task bên trái để đưa vào phiên focus.")
                    .font(.app(12.5)).foregroundStyle(Color.fg3)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            if let parent = group.parent {
                                Text(verbatim: parent.title).font(.app(11.5)).foregroundStyle(Color.fg2).lineLimit(1)
                            }
                            ForEach(group.items) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(verbatim: group.parent == nil ? "·" : item.id == group.items.last?.id ? "└─" : "├─")
                                        .foregroundStyle(Color.fg3)
                                    Text(verbatim: item.title).foregroundStyle(Color.fg).lineLimit(2)
                                    Spacer(minLength: 0)
                                    Text(verbatim: "#\(item.id)").foregroundStyle(Color.fg3)
                                }
                                .font(.app(12.5))
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct Check: View {
    enum Value { case off, on, mixed }
    let value: Value
    var size: CGFloat = 18

    var body: some View {
        let filled = value != .off
        Circle()
            .fill(filled ? Color.fg : .clear)
            .strokeBorder(filled ? Color.fg : Color.fg3, lineWidth: 1.5)
            .frame(width: size, height: size)
            .overlay {
                if filled {
                    Image(systemName: value == .on ? "checkmark" : "minus")
                        .font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(Color.ink)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.2), value: filled)
            .animation(.bouncy(duration: 0.35), value: value)
    }
}

struct TaskRow: View {
    @Environment(Store.self) private var state
    let task: WorkItem
    var isChild = false

    var body: some View {
        let on = state.selected.contains(task.id)
        Button {
            withAnimation(.smooth(duration: 0.2)) {
                if on { state.selected.remove(task.id) } else { state.selected.insert(task.id) }
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Check(value: on ? .on : .off, size: isChild ? 16 : 18).padding(.top, isChild ? 1 : 1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.app(isChild ? 13 : 14, .medium)).foregroundStyle(Color.fg)
                        .multilineTextAlignment(.leading)
                    MetaLine(task: task, pomodoros: state.pomodoros[task.id] ?? 0)
                }
                Spacer(minLength: 0)
            }
            .padding(isChild ? 8 : 10)
            .background(on ? Color.raise : .clear, in: .rect(cornerRadius: 12))
            .animation(.smooth(duration: 0.2), value: on)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { TaskActions() }
    }
}

struct ParentRow: View {
    @Environment(Store.self) private var state
    let task: WorkItem
    let kids: [WorkItem]

    var body: some View {
        let picked = kids.count { state.selected.contains($0.id) }
        let open = !state.collapsed.contains(task.id)
        HStack(alignment: .top, spacing: 12) {
            Button { withAnimation(.smooth(duration: 0.2)) { state.toggleGroup(task.id) } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Check(value: picked == 0 ? .off : picked == kids.count ? .on : .mixed).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(task.title).font(.app(15, .semibold)).foregroundStyle(Color.fg)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            MetaLine(task: task, showHours: false)
                            Text(verbatim: "\(picked)/\(kids.count)").font(.app(11)).foregroundStyle(picked > 0 ? Color.fg : Color.fg2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.snappy) {
                    if open { state.collapsed.insert(task.id) } else { state.collapsed.remove(task.id) }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.fg2)
                    .rotationEffect(.degrees(open ? 0 : -90))
                    .frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
    }
}

struct MetaLine: View {
    let task: WorkItem
    var pomodoros = 0
    var showHours = true

    private var typeLabel: String {
        switch task.type {
        case "Product Backlog Item": "PBI"
        case "User Story": "Story"
        default: task.type
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: typeLabel)
                .font(.app(9.5, .medium)).textCase(.uppercase)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(task.type == "Bug" ? Color.fg2 : Color.fg3))
            Text(verbatim: "#\(task.id)")
            Text(verbatim: task.state).foregroundStyle(task.isActive ? Color.fg : Color.fg2)
            Text(verbatim: "P\(task.priority)")
            if showHours { Text(verbatim: hours(task.completedWork)) }
            if pomodoros > 0 { Text(verbatim: String(repeating: "●", count: min(pomodoros, 8))) }
        }
        .font(.app(11))
        .foregroundStyle(Color.fg2)
        .lineLimit(1)
    }
}

struct TaskActions: View {
    var body: some View {
        Button("+0.5h Completed Work") {}
        Button("Đặt Active trên ADO") {}
        Button("Mark Resolved trên ADO") {}
    }
}

// MARK: - Focus (Android display, true black)

struct FocusView: View {
    @Environment(Store.self) private var state
    #if os(macOS)
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    @State private var appeared = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width >= geo.size.height
            // u ≈ 1% of the short side, capped so "25:00" (~102u wide) still fits the clock column on 4:3 tablets
            let clockWidth = landscape ? geo.size.width * 0.62 : geo.size.width
            let u = min((landscape ? geo.size.height : geo.size.width) / 100, clockWidth / 115)
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                taskColumn(u)
                    .frame(width: landscape ? geo.size.width * 0.38 : nil, height: landscape ? nil : geo.size.height * 0.36)
                Rectangle().fill(Color.fg.opacity(0.07))
                    .frame(width: landscape ? 1 : nil, height: landscape ? nil : 1)
                clockColumn(u).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.ink)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.985)
        .onAppear { withAnimation(.smooth(duration: 0.4)) { appeared = true } }
        .preferredColorScheme(.app)
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        #endif
    }

    private func label(_ u: CGFloat) -> Font { .app(max(9, 3.4 * u)) }

    private func taskColumn(_ u: CGFloat) -> some View {
        let list = state.focusTasks
        return VStack(alignment: .leading, spacing: 3.5 * u) {
            Text(verbatim: "Đang focus · \(list.count(where: { !state.done.contains($0.id) }))/\(list.count)")
                .font(label(u)).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg3)
            ScrollView {
                VStack(alignment: .leading, spacing: 1.2 * u) {
                    ForEach(state.focusGroups) { group in
                        if let parent = group.parent {
                            Text(verbatim: parent.title).font(label(u)).lineLimit(1)
                                .foregroundStyle(Color.fg2)
                                .padding(.top, group.id == state.focusGroups.first?.id ? 0 : 3 * u)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(group.items) { item in
                                FocusRow(task: item, u: u, isChild: group.parent != nil, isLast: item.id == group.items.last?.id)
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.top, 8 * u).padding(.leading, 6 * u).padding(.trailing, 3 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var modeLabel: String {
        switch (state.mode, state.phase) {
        case (.timer, _): "Timer · đếm lên"
        case (_, .focus): "Pomodoro · vòng \(state.round)/4"
        case (_, .shortBreak): "Nghỉ ngắn"
        case (_, .longBreak): "Nghỉ dài"
        }
    }

    private func clockColumn(_ u: CGFloat) -> some View {
        VStack(spacing: 3 * u) {
            Text(verbatim: modeLabel)
                .font(label(u)).tracking(1.6).textCase(.uppercase).foregroundStyle(Color.fg)

            Text(verbatim: state.clockText)
                .font(.app(34 * u, .ultraLight))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: state.mode == .pomodoro))
                .animation(.smooth(duration: 0.4), value: state.clockText)
                .animation(.smooth(duration: 0.3), value: state.isRunning)
                .foregroundStyle(state.isRunning ? Color.fg : Color.fg3)
                .onTapGesture { state.isRunning.toggle() }

            if state.mode == .pomodoro {
                RoundDots(u: u)
            }

            Group {
                if let task = state.current {
                    HStack(spacing: 1.4 * u) {
                        Text(verbatim: "#\(task.id)").font(.app(max(10, 4 * u), .medium)).foregroundStyle(Color.fg3)
                        Text(verbatim: task.title).foregroundStyle(Color.fg2)
                    }
                } else {
                    Text("Hết task trong phiên này").foregroundStyle(Color.fg3)
                }
            }
            .font(.app(max(10, 4 * u)))
            .lineLimit(1)
            .padding(.horizontal, 6 * u)

            GlassGroup {
                HStack(spacing: 1.4 * u) {
                    Button(state.isRunning ? "Tạm dừng" : "Tiếp tục") { state.isRunning.toggle() }
                        .keyboardShortcut(.space, modifiers: [])
                    Button("+0.5h") {}
                    Button("Kết thúc") {
                        state.isFocusing = false; state.isRunning = false
                        #if os(macOS)
                        dismissWindow(id: "focus")
                        #endif
                    }
                }
                .font(.app(max(12, 3.2 * u), .medium))
                .glassButton()
                .controlSize(.large)
                .focusEffectDisabled()
            }
            .padding(.top, 1.5 * u)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 1.6 * u) {
                Text(verbatim: state.now.formatted(date: .omitted, time: .shortened))
                Circle().fill(Color.positive).frame(width: 1.3 * u, height: 1.3 * u)
                    .phaseAnimator([1.0, 0.55]) { dot, scale in dot.scaleEffect(scale).opacity(0.5 + scale * 0.5) } animation: { _ in .easeInOut(duration: 1.1) }
            }
            .font(label(u)).foregroundStyle(Color.fg3)
            .padding(.top, 6 * u).padding(.trailing, 5 * u)
        }
    }
}

/// Pomodoro rounds: finished rounds fill in, the current one traces its elapsed focus time as a ring.
struct RoundDots: View {
    @Environment(Store.self) private var state
    let u: CGFloat

    var body: some View {
        let size = max(10, 1.8 * u)
        let line = max(1, 0.25 * u)
        let progress = state.phase == .focus ? 1 - Double(state.seconds) / Double(25 * 60) : 1
        HStack(spacing: 1.6 * u) {
            ForEach(1...4, id: \.self) { i in
                let finished = i < state.round
                let current = i == state.round
                ZStack {
                    Circle().strokeBorder(Color.fg3, lineWidth: line)
                    Circle().fill(Color.fg).scaleEffect(finished ? 1 : 0.001)
                    if current {
                        Circle()
                            .inset(by: line / 2)
                            .trim(from: 0, to: progress)
                            .stroke(Color.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: progress)
                        Circle().fill(Color.accent).frame(width: size * 0.3, height: size * 0.3)
                            .phaseAnimator([1.0, 0.4]) { dot, k in dot.opacity(state.isRunning ? k : 0.4) } animation: { _ in .easeInOut(duration: 1.2) }
                    }
                }
                .frame(width: size, height: size)
                .scaleEffect(current ? 1.25 : 1)
                .animation(.spring(duration: 0.5, bounce: 0.45), value: state.round)
            }
        }
    }
}

struct FocusRow: View {
    @Environment(Store.self) private var state
    let task: WorkItem
    let u: CGFloat
    var isChild = false
    var isLast = false

    var body: some View {
        let isCurrent = task.id == state.currentId
        let isDone = state.done.contains(task.id)
        let titleSize = max(11, 4.6 * u)
        let pad = 1.6 * u
        let gutter = titleSize * 0.6 * 3   // "├─ " is three monospace cells
        Button { state.tap(task.id) } label: {
            VStack(alignment: .leading, spacing: 0.6 * u) {
                Text(verbatim: task.title)
                    .font(.app(titleSize, .medium))
                    .strikethrough(isDone)
                    .lineLimit(2)
                Text(verbatim: "#\(task.id) · \(task.state) · \(hours(task.completedWork))")
                    .font(.app(max(9, 3.2 * u)))
            }
            .foregroundStyle(isCurrent ? Color.fg : isDone ? Color.fg3.opacity(0.6) : Color.fg3)
            .animation(.smooth(duration: 0.3), value: isCurrent)
            .animation(.smooth(duration: 0.3), value: isDone)
            .padding(.leading, isChild ? gutter : 0)
            .padding(.vertical, pad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isChild {
                    // Drawn instead of "├─" glyphs: stacked glyph lines leave seams and overshoot the last row
                    let cell = titleSize * 0.6
                    TreeBranch(isLast: isLast, trunkX: cell * 0.5, branchY: pad + titleSize * 0.66, branchEnd: cell * 2)
                        .stroke(isCurrent ? Color.fg2 : Color.fg3, lineWidth: 1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .contextMenu { TaskActions() }
    }
}

extension Font {
    /// The app's only typeface; registered from the bundle at launch.
    static func app(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("JetBrains Mono", size: size).weight(weight)
    }

    static func registerAppFont() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "JetBrainsMono", withExtension: "ttf", subdirectory: "Resources")
            ?? bundle.url(forResource: "JetBrainsMono", withExtension: "ttf") else {
            return log.error("JetBrainsMono.ttf missing from bundle")
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

struct ModeTabs: View {
    @Binding var mode: Store.Mode
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Store.Mode.allCases, id: \.self) { m in
                let on = m == mode
                Button {
                    withAnimation(.bouncy(duration: 0.4, extraBounce: 0.1)) { mode = m }
                } label: {
                    Label(m.rawValue, systemImage: m == .pomodoro ? "timer" : "stopwatch")
                        .font(.app(13, .semibold))
                        .foregroundStyle(on ? Color.onAccent : Color.fg2)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity)
                        .background {
                            if on { Capsule().fill(Color.accent).matchedGeometryEffect(id: "thumb", in: thumb) }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(4)
        .glassCapsule()
    }
}

/// One child's slice of a `├─` / `└─` tree; rows stack with no gap so the trunks join.
struct TreeBranch: Shape {
    var isLast: Bool
    var trunkX: CGFloat
    var branchY: CGFloat
    var branchEnd: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: trunkX, y: 0))
        p.addLine(to: CGPoint(x: trunkX, y: isLast ? branchY : rect.maxY))
        p.move(to: CGPoint(x: trunkX, y: branchY))
        p.addLine(to: CGPoint(x: branchEnd, y: branchY))
        return p
    }
}


// MARK: - Settings

struct SettingsView: View {
    @Environment(Store.self) private var state
    @AppStorage(Key.org) private var org = ""
    @AppStorage(Key.project) private var project = ""
    @AppStorage(Key.team) private var team = ""
    @State private var pat = ""

    var body: some View {
        #if os(macOS)
        TabView {
            Tab("Chung", systemImage: "gearshape") {
                Form { Section("Giao diện") { ThemePicker() } }.formStyle(.grouped)
            }
            Tab("Azure DevOps", systemImage: "checklist") { ado }
        }
        .frame(width: 460, height: 340)
        #else
        ado
        #endif
    }

    private var ado: some View {
        Form {
            Section {
                TextField("Organization", text: $org)
                TextField("Project", text: $project)
                TextField("Team (tuỳ chọn)", text: $team)
            }
            Section {
                SecureField("Personal Access Token", text: $pat)
            } footer: {
                Text("PAT được lưu trong Keychain.").foregroundStyle(.secondary)
            }
            Section {
                Button("Lưu & đồng bộ") {
                    state.savePAT(pat)
                    Task { await state.refresh() }
                }
                .disabled(org.isEmpty || project.isEmpty || pat.isEmpty)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .formStyle(.grouped)
        .onAppear { pat = state.pat }
    }
}

// MARK: - Liquid Glass fallbacks (iOS 18 has no glass APIs)

extension View {
    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26, macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.ultraThinMaterial, in: .capsule)
        }
    }

    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, macOS 26, *) { GlassEffectContainer { content } } else { content }
    }
}
