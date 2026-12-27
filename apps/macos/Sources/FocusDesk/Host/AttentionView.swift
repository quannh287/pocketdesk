#if os(macOS)
import SwiftUI

/// One attention session (ADR 0040): a dot to look at, and a key for each time the mind wandered.
struct AttentionView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if let area = host.focus.allAreas.first(where: { $0.id == host.attentionId }), let habit = area.habit {
                AttentionSession(area: area, habit: habit).id(area.id)
            } else {
                // macOS restores this window from saved state, when no habit was picked yet.
                Color.clear.onAppear { dismissWindow(id: "attention") }
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink)
        .preferredColorScheme(.app)
    }
}

private struct AttentionSession: View {
    private struct Run: Equatable {
        let start = Date.now
        let day: String
        let minutes: Int
    }

    private struct Result {
        let day: String
        let minutes: Int
        let full: Bool
    }

    @Environment(HostModel.self) private var host
    @Environment(\.dismissWindow) private var dismissWindow
    let area: PArea
    let habit: Habit
    @State private var run: Run?
    @State private var result: Result?
    @State private var lapses = 0

    var body: some View {
        VStack(spacing: 40) {
            Spacer()
            if let result { summary(result) } else {
                Image(systemName: "circle.fill")
                    .font(.system(size: 14)).foregroundStyle(Color.accent)
                    .symbolEffect(.bounce, value: lapses)
                    .accessibilityHidden(true)
                if run == nil { intro }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .safeAreaInset(edge: .bottom) { controls.padding(.bottom, 32) }
        .padding(.horizontal, 32)
        .task(id: run) {
            guard let run else { return }
            // Nobody touches the Mac during a session, so the display would go dark midway.
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Attention session")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            guard (try? await Task.sleep(for: .seconds(run.minutes * 60))) != nil else { return }
            finish(full: true)
            NSSound(named: "Glass")?.play()
        }
        .onDisappear { finish(full: false) }
    }

    private var intro: some View {
        VStack(spacing: 10) {
            Text("Nhìn vào chấm này trong \(habit.target) phút").font(.title2).foregroundStyle(Color.fg)
            Text("Khi nhận ra mình đang nghĩ chuyện khác, bấm phím cách rồi nhìn lại. Cứ chớp mắt bình thường.")
                .foregroundStyle(Color.fg2)
        }
        .frame(maxWidth: 460)
    }

    @ViewBuilder private func summary(_ result: Result) -> some View {
        VStack(spacing: 10) {
            Text(result.full ? "Xong \(result.minutes) phút" : "Dừng sau \(result.minutes) phút").font(.title2).foregroundStyle(Color.fg)
            Text("Nhận ra lơ đãng \(lapses) lần").foregroundStyle(Color.fg)
            if let last = area.lastTrained(before: result.day) {
                Text("Ngày tập trước: \(last.count) lần trong \(Int(last.ms / 60_000)) phút").foregroundStyle(Color.fg2)
            }
        }
        if result.full, let next = area.nextAttentionTarget(today: HostModel.now()) {
            VStack(spacing: 12) {
                Text("Bạn đã tập đều ở mức \(habit.target) phút.").foregroundStyle(Color.fg2)
                Button("Tăng lên \(next) phút") { raise(to: next) }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 12) {
            if result != nil {
                Button("Đóng") { dismissWindow(id: "attention") }.keyboardShortcut(.cancelAction)
            } else if run != nil {
                Button("Vừa lơ đãng") { lapses += 1 }.keyboardShortcut(.space, modifiers: [])
                Button("Dừng") { stop() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Bắt đầu") { run = Run(day: PlannedDay.key(HostModel.now()), minutes: habit.target) }
                    .keyboardShortcut(.space, modifiers: [])
                FocusSoundPill()
            }
        }
        .controlSize(.large)
    }

    private func stop() {
        finish(full: false)
        if result == nil { dismissWindow(id: "attention") }
    }

    /// Under a minute is a start by mistake and leaves no trace.
    private func finish(full: Bool) {
        guard let run else { return }
        self.run = nil
        let target = Int64(run.minutes) * 60_000
        let ms = full ? target : min(target, Int64(Date.now.timeIntervalSince(run.start) * 1000))
        guard ms >= 60_000 else { return }
        host.send("logHabit", ["areaId": area.id, "day": run.day, "ms": ms, "add": min(lapses, 1000)])
        result = Result(day: run.day, minutes: Int(ms / 60_000), full: full)
    }

    private func raise(to target: Int) {
        host.send("editArea", ["areaId": area.id, "habit": [
            "days": habit.days, "unit": habit.unit.rawValue, "target": target, "attention": true,
        ]])
    }
}
#endif
