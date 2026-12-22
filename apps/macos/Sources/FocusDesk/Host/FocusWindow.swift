#if os(macOS)
import SwiftUI

func nowMs(_ date: Date = .now) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

/// The separate Focus window: same snapshot the phone mirrors, true black like the phone screen.
struct FocusView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.controlActiveState) private var controlActive
    @State private var appeared = false
    @State private var confirmStop = false

    var body: some View {
        GeometryReader { geo in
            let pane = geo.pane
            // The clock pane is ~115u wide ("25:00") and ~104u tall with the top row, label, dots and buttons.
            let u = pane.unit(ems: 115, lines: 104)
            pane.stack {
                if !pane.compact {
                    taskColumn(u).frame(width: pane.sideFrame.width, height: pane.sideFrame.height)
                    Rectangle().fill(Color.fg.opacity(0.07))
                        .frame(width: pane.landscape ? 1 : nil, height: pane.landscape ? nil : 1)
                }
                clockColumn(u, compact: pane.compact).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 320, minHeight: 220)
        .background(Color.ink)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.985)
        // macOS restores this window from saved state; without a session its buttons talk to nothing.
        .onAppear {
            guard host.focus.isFocusing else { return dismissWindow(id: "focus") }
            withAnimation(.smooth(duration: 0.4)) { appeared = true }
        }
        .onChange(of: host.focus.isFocusing) { _, on in if !on { dismissWindow(id: "focus") } }
        // A phone joining mid-session takes over the screen; the Mac window stops mirroring it.
        .onChange(of: host.isConnected) { _, on in if on { dismissWindow(id: "focus") } }
        .preferredColorScheme(.app)
    }

    private func label(_ u: CGFloat) -> Font { .app(max(9, 3.4 * u)) }

    private func taskColumn(_ u: CGFloat) -> some View {
        let f = host.focus
        let groups = f.sessionGroups(today: PlannedDay.key(HostModel.now()))
        let items = groups.flatMap(\.items)
        let left = items.count { !f.done.contains($0.id) }
        return VStack(alignment: .leading, spacing: 3.5 * u) {
            Group {
                if let area = f.sessionArea, f.isProjectSession {
                    Text("\(area.name) · \(left) việc")
                } else {
                    Text("Đang focus · \(left)/\(items.count)")
                }
            }
                .font(label(u)).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg2)
            ScrollView {
                VStack(alignment: .leading, spacing: 1.2 * u) {
                    if items.isEmpty, f.isProjectSession {
                        Text("Không có việc nào xếp cho hôm nay.").font(label(u)).foregroundStyle(Color.fg2)
                    }
                    ForEach(groups) { group in
                        if let parent = group.parent {
                            Text(verbatim: parent.title).font(label(u)).lineLimit(1)
                                .foregroundStyle(Color.fg2)
                                .padding(.top, group.id == groups.first?.id ? 0 : 3 * u)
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

    private func clockColumn(_ u: CGFloat, compact: Bool = false) -> some View {
        let f = host.focus
        return VStack(spacing: 3 * u) {
            Text(verbatim: compact && !f.isProjectSession
                ? "\(f.phaseLabel) · \(f.focusTasks.count(where: { !f.done.contains($0.id) }))/\(f.focusTasks.count)"
                : f.phaseLabel)
                .font(label(u)).tracking(1.6).textCase(.uppercase).foregroundStyle(Color.fg)
                .lineLimit(1).minimumScaleFactor(0.6)

            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Button(action: togglePause) {
                    Text(verbatim: f.clockText(now: nowMs(ctx.date)))
                        .font(.app(34 * u, .ultraLight))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: f.isPomodoro))
                        .animation(.smooth(duration: 0.4), value: f.clockText(now: nowMs(ctx.date)))
                        .foregroundStyle(f.isRunning ? Color.fg : Color.fg2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(f.overtime ? Text("Nghỉ") : (f.isRunning ? Text("Tạm dừng") : Text("Tiếp tục")))
                // A button for the pointer and VoiceOver, but not a tab stop: it would take initial
                // focus and ring the whole clock, and the button below does the same thing with ⎵.
                .focusable(false)
            }

            if f.isPomodoro { RoundDots(u: u) }

            Group {
                if let area = f.sessionArea, f.current == nil {
                    Text(verbatim: area.name)
                        .font(.app(max(12, 6 * u), .medium)).foregroundStyle(Color.fg)
                } else if let task = f.current {
                    HStack(spacing: 1.4 * u) {
                        Text(verbatim: "#\(task.id)").foregroundStyle(Color.fg2)
                        Text(verbatim: task.title).fontWeight(.medium).foregroundStyle(Color.fg)
                    }
                } else {
                    Text("Hết task trong phiên này").foregroundStyle(Color.fg2)
                }
            }
            .font(.app(max(11, 4.4 * u)))
            .lineLimit(1)
            .padding(.horizontal, 6 * u)

            // Far enough apart that the glass capsules do not melt into one.
            GlassGroup {
                HStack(spacing: max(12, 3 * u)) {
                    Button(f.overtime ? "Nghỉ" : (f.isRunning ? "Tạm dừng" : "Tiếp tục"), action: togglePause)
                        .keyboardShortcut(.space, modifiers: [])
                        // An inactive window loses the prominent fill, and `ink` on bare glass is unreadable.
                        .glassButton(prominent: true).tint(Color.fg)
                        .foregroundStyle(controlActive == .inactive ? Color.fg : Color.ink)
                    if let area = f.sessionArea, f.isProjectSession, f.current != nil {
                        Button("Cả dự án") { host.startArea(area.id, at: HostModel.now()) }
                            .help("Đồng hồ chạy tiếp cho cả \(area.name)")
                    }
                    if let cur = f.current {
                        Button("Xong") { host.send("taskDone", ["taskId": cur.id]) }
                    }
                    Button("Kết thúc", role: .destructive) {
                        if f.current != nil || f.sessionArea != nil { confirmStop = true } else { host.send("stopFocus") }
                    }
                }
                .font(.app(max(12, 3.2 * u), .medium))
                .glassButton()
                .controlSize(compact ? .regular : .large)
            }
            .padding(.top, 1.5 * u)
            .confirmationDialog("Kết thúc phiên focus?", isPresented: $confirmStop) {
                Button("Kết thúc", role: .destructive) { host.send("stopFocus") }
                Button("Để sau", role: .cancel) {}
            } message: {
                Text("Vòng đang chạy sẽ tính là bỏ dở.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // safeAreaInset, not overlay: the strip must take height or it lands on the buttons.
        .safeAreaInset(edge: .bottom) {
            if !compact, let sprint = f.sprint { SprintStrip(sprint: sprint, u: u, dim: !f.isRunning || f.phase != "focus").padding(.bottom, 3 * u) }
        }
        // The padding keeps the phase label below this row, which the sound pill made wide enough to reach it.
        .padding(.top, 9 * u)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 1.6 * u) {
                FocusSoundPill()
                TimelineView(.everyMinute) { ctx in Text(verbatim: ctx.date.formatted(date: .omitted, time: .shortened)) }
                Circle().fill(host.isConnected ? Color.positive : Color.fg2).frame(width: 1.3 * u, height: 1.3 * u)
                    .accessibilityLabel(host.isConnected ? Text("Điện thoại đã kết nối") : Text("Chưa có điện thoại"))
                    .help(host.isConnected ? Text("Điện thoại đã kết nối") : Text("Chưa có điện thoại"))
            }
            .font(label(u)).foregroundStyle(Color.fg2)
            .padding(.top, 3 * u).padding(.trailing, 5 * u)
        }
    }

    private func togglePause() { host.send(host.focus.isRunning ? "pause" : "resume") }
}

/// Pomodoro rounds: finished rounds fill in, the current one traces its elapsed focus time as a ring.
struct RoundDots: View {
    @Environment(HostModel.self) private var host
    let u: CGFloat

    var body: some View {
        let f = host.focus
        let size = max(11, 2.6 * u)
        let line = max(1, 0.25 * u)
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let progress = f.phase == "focus" && f.totalMs > 0 ? 1 - Double(f.remainingMs(now: nowMs(ctx.date))) / Double(f.totalMs) : 1
            HStack(spacing: 2 * u) {
                ForEach(1...4, id: \.self) { i in
                    let finished = i < f.round
                    let current = i == f.round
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
                        }
                    }
                    .frame(width: size, height: size)
                    .scaleEffect(current ? 1.25 : 1)
                    .animation(.spring(duration: 0.5, bounce: 0.45), value: f.round)
                }
            }
        }
    }
}

/// Tap the current task to finish it; tap another to switch to it.
struct FocusRow: View {
    @Environment(HostModel.self) private var host
    let task: PTask
    let u: CGFloat
    var isChild = false
    var isLast = false

    var body: some View {
        let f = host.focus
        let isCurrent = task.id == f.currentId
        let isDone = f.done.contains(task.id)
        let titleSize = max(11, 4.6 * u)
        let pad = 1.6 * u
        let gutter = titleSize * 0.6 * 3   // "├─ " is three monospace cells
        Button {
            host.send(isCurrent ? "taskDone" : "selectTask", ["taskId": task.id])
        } label: {
            VStack(alignment: .leading, spacing: 0.6 * u) {
                Text(verbatim: task.title)
                    .font(.app(titleSize, .medium))
                    .strikethrough(isDone)
                    .lineLimit(2)
                Text(verbatim: "#\(task.id) · \(task.stateLabel) · P\(task.priority)")
                    .font(.app(max(9, 3.2 * u)))
            }
            .foregroundStyle(isCurrent ? Color.fg : isDone ? Color.fg2.opacity(0.6) : Color.fg2)
            .animation(.smooth(duration: 0.3), value: isCurrent)
            .animation(.smooth(duration: 0.3), value: isDone)
            .padding(.leading, isChild ? gutter : 0)
            .padding(.vertical, pad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isChild {
                    let cell = titleSize * 0.6
                    TreeBranch(isLast: isLast, trunkX: cell * 0.5, branchY: pad + titleSize * 0.66, branchEnd: cell * 2)
                        .stroke(isCurrent ? Color.fg2 : Color.fg3, lineWidth: 1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
#endif
