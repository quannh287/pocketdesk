#if os(iOS)
import SwiftUI

/// Landscape session screen, same layout as the Mac/Android `FocusView`; shown while the host reports `isFocusing`.
struct PocketFocusView: View {
    @Environment(PocketModel.self) private var model
    @State private var shift = CGSize.zero
    @State private var confirmsEnd = false

    /// The project or habit that has the clock itself, rather than one of its tasks.
    private var area: PArea? { model.current == nil ? model.focus.sessionArea : nil }

    var body: some View {
        GeometryReader { geo in
            let pane = geo.pane
            // The clock pane is ~115u wide ("25:00") and ~104u tall with the top row, label, dots and buttons.
            let u = pane.unit(ems: 115, lines: 104)
            pane.stack {
                if !pane.compact {
                    Group { if let area, area.habit != nil { habitColumn(area, u) } else { taskColumn(u) } }.frame(width: pane.sideFrame.width, height: pane.sideFrame.height)
                    Rectangle().fill(Color.fg.opacity(0.07))
                        .frame(width: pane.landscape ? 1 : nil, height: pane.landscape ? nil : 1)
                }
                clockColumn(u, compact: pane.compact).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.ink.ignoresSafeArea())
        .preferredColorScheme(.app)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .opacity(model.link == .lost ? 0.5 : 1)
        .onAppear { Orientation.lock(.landscape) }
        .onDisappear { Orientation.lock(.portrait); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: model.focus.isRunning, initial: true) { _, running in UIApplication.shared.isIdleTimerDisabled = running }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(.easeInOut(duration: 3)) { shift = CGSize(width: .random(in: -5...5), height: .random(in: -5...5)) }
            }
        }
    }

    private func label(_ u: CGFloat) -> Font { .app(max(9, 3.4 * u)) }

    private func taskColumn(_ u: CGFloat) -> some View {
        let groups = model.focus.sessionGroups(today: PlannedDay.key(.now))
        let list = groups.flatMap(\.items)
        return VStack(alignment: .leading, spacing: 3.5 * u) {
            let left = list.count { !model.focus.done.contains($0.id) }
            let project = model.focus.isProjectSession ? model.focus.sessionArea : nil
            (project.map { Text("\($0.name) · \(left) việc") } ?? Text("Đang focus · \(left)/\(list.count)"))
                .font(label(u)).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg3)
            ScrollView {
                VStack(alignment: .leading, spacing: 1.2 * u) {
                    if project != nil, list.isEmpty { Text("Không có việc nào xếp cho hôm nay.").font(label(u)).foregroundStyle(Color.fg2) }
                    ForEach(groups) { group in
                        if let parent = group.parent {
                            Text(verbatim: parent.title).font(label(u)).lineLimit(1).foregroundStyle(Color.fg2)
                                .padding(.top, group.id == groups.first?.id ? 0 : 3 * u)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(group.items) { item in
                                PocketFocusRow(task: item, u: u, isChild: group.parent != nil, isLast: item.id == group.items.last?.id)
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

    /// A habit session has no tasks; the column says how far along it is instead.
    private func habitColumn(_ area: PArea, _ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3.5 * u) {
            Text("Thói quen").tracking(1.4).textCase(.uppercase)
            Text(verbatim: area.name).font(.app(max(11, 4.6 * u), .medium)).foregroundStyle(Color.fg)
            if let habit = area.habit {
                Text("Mục tiêu hôm nay \(habit.amount(habit.target))")
                Text("Tuần này \(area.score(week: PlannedDay.weekStart(of: .now)))/\(habit.days.count) buổi")
            }
        }
        .font(label(u)).foregroundStyle(Color.fg2)
        .padding(.top, 8 * u).padding(.leading, 6 * u).padding(.trailing, 3 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var modeLabel: String {
        switch (model.focus.isPomodoro, model.focus.phase) {
        case (false, _): String(localized: "Timer · đếm lên")
        case (_, "shortBreak"): String(localized: "Nghỉ ngắn")
        case (_, "longBreak"): String(localized: "Nghỉ dài")
        default: String(localized: "Pomodoro · vòng \(model.focus.round)/4")
        }
    }

    private func clockColumn(_ u: CGFloat, compact: Bool = false) -> some View {
        let list = model.focusTasks
        return VStack(spacing: 3 * u) {
            Text(verbatim: compact && area == nil
                ? "\(modeLabel) · \(list.count(where: { !model.focus.done.contains($0.id) }))/\(list.count)"
                : modeLabel)
                .font(label(u)).tracking(1.6).textCase(.uppercase).foregroundStyle(Color.fg)
                .lineLimit(1).minimumScaleFactor(0.6)
            PocketClock(u: u)
            if model.focus.isPomodoro { PocketRoundDots(u: u) }
            currentTask(u)
            controls(u, compact: compact).padding(.top, 1.5 * u)
        }
        .offset(shift)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // safeAreaInset, not overlay: the strip must take height or it lands on the buttons.
        .safeAreaInset(edge: .bottom) {
            let f = model.focus
            if !compact, let sprint = f.sprint { SprintStrip(sprint: sprint, u: u, dim: !f.isRunning || f.phase != "focus").padding(.bottom, 3 * u).offset(shift) }
        }
        // The padding keeps the phase label below this row, which the sound pill made wide enough to reach it.
        .padding(.top, 9 * u)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 1.6 * u) {
                PocketSoundPill()
                TimelineView(.periodic(from: .now, by: 1)) { ctx in Text(verbatim: ctx.date.formatted(date: .omitted, time: .shortened)) }
                Circle().fill(model.link == .connected ? Color.positive : Color.accent).frame(width: 1.3 * u, height: 1.3 * u)
            }
            .font(label(u)).foregroundStyle(Color.fg3)
            .padding(.top, 3 * u).padding(.trailing, 5 * u)
        }
    }

    private func currentTask(_ u: CGFloat) -> some View {
        Group {
            if let area {
                Text(verbatim: area.name).foregroundStyle(Color.fg2)
            } else if let t = model.current {
                HStack(spacing: 1.4 * u) {
                    Text(verbatim: "#\(t.id)").font(.app(max(10, 4 * u), .medium)).foregroundStyle(Color.fg3)
                    Text(verbatim: t.title).foregroundStyle(Color.fg2)
                }
            } else {
                Text("Hết task trong phiên này").foregroundStyle(Color.fg3)
            }
        }
        .font(.app(max(10, 4 * u))).lineLimit(1).padding(.horizontal, 6 * u)
    }

    private func controls(_ u: CGFloat, compact: Bool) -> some View {
        GlassGroup {
            HStack(spacing: 1.4 * u) {
                Button(model.focus.overtime ? "Nghỉ" : (model.focus.isRunning ? "Tạm dừng" : "Tiếp tục")) { model.send(model.focus.isRunning ? "pause" : "resume") }.accessibilityIdentifier("focus.pause")
                if let whole = model.focus.sessionArea, model.focus.isProjectSession, model.current != nil {
                    Button("Cả dự án") { model.send("startArea", ["areaId": whole.id, "day": PlannedDay.key(.now)]) }.accessibilityIdentifier("focus.wholeProject")
                }
                if let t = model.current { Button("Xong") { model.send("taskDone", ["taskId": t.id]) }.accessibilityIdentifier("focus.done") }
                Button("Kết thúc") {
                    if model.current != nil || area != nil { confirmsEnd = true } else { model.send("stopFocus") }
                }
                .accessibilityIdentifier("focus.end")
            }
            .font(.app(max(12, 3.2 * u), .medium))
            .glassButton()
            .controlSize(compact ? .regular : .large)
        }
        .confirmationDialog("Kết thúc phiên focus?", isPresented: $confirmsEnd) {
            Button("Kết thúc", role: .destructive) { model.send("stopFocus") }
            Button("Để sau", role: .cancel) {}
        } message: {
            Text("Vòng đang chạy sẽ tính là bỏ dở.")
        }
    }
}

struct PocketFocusRow: View {
    @Environment(PocketModel.self) private var model
    let task: PTask
    let u: CGFloat
    var isChild = false
    var isLast = false

    var body: some View {
        let isCurrent = task.id == model.focus.currentId
        let isDone = model.focus.done.contains(task.id)
        let titleSize = max(11, 4.6 * u)
        let pad = 1.6 * u
        let gutter = titleSize * 0.6 * 3
        Button { model.send("selectTask", ["taskId": task.id]) } label: {
            VStack(alignment: .leading, spacing: 0.6 * u) {
                Text(verbatim: task.title).font(.app(titleSize, .medium)).strikethrough(isDone).lineLimit(2)
                Text(verbatim: "#\(task.id) · \(task.state) · P\(task.priority)").font(.app(max(9, 3.2 * u)))
            }
            .foregroundStyle(isCurrent ? Color.fg : isDone ? Color.fg3.opacity(0.6) : Color.fg3)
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
        .accessibilityIdentifier("focus.task.\(task.id)").accessibilityLabel(task.title).accessibilityValue(isCurrent ? "current" : isDone ? "done" : "queued")
    }
}

/// Big mono clock, no ring; tap pauses or resumes. Reads the host clock estimate, not the phone's.
struct PocketClock: View {
    @Environment(PocketModel.self) private var model
    let u: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25)) { ctx in
            let f = model.focus
            let ms = f.isPomodoro ? model.remainingMs(at: ctx.date) : model.elapsedMs(at: ctx.date)
            Text(verbatim: PocketFormat.clock(ms, countingDown: f.isPomodoro))
                .font(.app(34 * u, .ultraLight)).monospacedDigit()
                .foregroundStyle(f.isRunning ? Color.fg : Color.fg3)
                .onTapGesture { model.send(f.isRunning ? "pause" : "resume") }
                .accessibilityIdentifier("focus.clock").accessibilityLabel(PocketFormat.clock(ms, countingDown: f.isPomodoro)).accessibilityValue(f.isRunning ? "running" : "paused").accessibilityAddTraits(.isButton)
        }
    }
}

/// Finished rounds fill in; the current one traces its elapsed focus time.
struct PocketRoundDots: View {
    @Environment(PocketModel.self) private var model
    let u: CGFloat

    var body: some View {
        let size = max(10, 1.8 * u)
        let line = max(1, 0.25 * u)
        let f = model.focus
        let progress = f.phase == "focus" && f.totalMs > 0 ? 1 - Double(f.remainingMs) / Double(f.totalMs) : 1
        HStack(spacing: 1.6 * u) {
            ForEach(1...4, id: \.self) { i in
                let finished = i < f.round
                let current = i == f.round
                ZStack {
                    Circle().strokeBorder(Color.fg3, lineWidth: line)
                    Circle().fill(Color.fg).scaleEffect(finished ? 1 : 0.001)
                    if current {
                        Circle().inset(by: line / 2).trim(from: 0, to: progress)
                            .stroke(Color.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Circle().fill(Color.accent).frame(width: size * 0.3, height: size * 0.3)
                    }
                }
                .frame(width: size, height: size)
                .scaleEffect(current ? 1.25 : 1)
            }
        }
    }
}

/// Orientation is per screen: Tasks is portrait, Focus is landscape.
final class OrientationDelegate: NSObject, UIApplicationDelegate {
    nonisolated(unsafe) static var mask: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.mask }
}

@MainActor enum Orientation {
    static func lock(_ m: UIInterfaceOrientationMask) {
        OrientationDelegate.mask = m
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: m))
    }
}
#endif
