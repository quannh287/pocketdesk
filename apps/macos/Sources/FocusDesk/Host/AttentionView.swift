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
        .frame(minWidth: 480, minHeight: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink)
        .preferredColorScheme(.app)
    }
}

struct AttentionSession: View {
    private static let textHeight: CGFloat = 170
    private static let controlsHeight: CGFloat = 80

    private struct Run: Equatable {
        let start = Date.now
        let day: String
        let minutes: Int
    }

    private struct Result {
        let day: String
        let minutes: Int
        let full: Bool
        let trace: AttentionTrace
        let planned: Double
        /// The record this session was up against; 0 when there was none.
        let record: Double
    }

    @Environment(HostModel.self) private var host
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityReduceMotion) private var still
    let area: PArea
    let habit: Habit
    @State private var run: Run?
    @State private var result: Result?
    /// Seconds from the start of the run.
    @State private var lapses: [Double] = []
    @State private var stirred: Date?
    @State private var window: NSWindow?
    /// During a run the controls show only after the pointer moves.
    @State private var pointerMoves = 0
    @State private var controlsShown = true

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width * 0.5, geo.size.height * 0.42, 380)
            let gap = size * 0.12
            VStack(spacing: gap) {
                dial(size, width: geo.size.width)
                VStack(spacing: 20) {
                    if let result { summary(result) } else if run == nil { intro }
                }
                .padding(.horizontal, 32)
                .frame(height: Self.textHeight, alignment: .top)
                .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A run has no text, so the dot settles in the middle of the window.
            .offset(y: run == nil ? 0 : (Self.textHeight + gap + Self.controlsHeight) / 2)
        }
        .padding(.bottom, Self.controlsHeight)
        .overlay(alignment: .bottom) {
            controls
                .padding(.bottom, 32)
                // Not zero: a fully clear button leaves the accessibility tree.
                .opacity(run == nil || controlsShown ? 1 : 0.02)
        }
        .multilineTextAlignment(.center)
        .contentShape(.rect)
        .onContinuousHover { if case .active = $0, run != nil { pointerMoves += 1 } }
        .task(id: [pointerMoves, run == nil ? 0 : 1]) {
            withAnimation(.smooth(duration: 0.2)) { controlsShown = true }
            guard run != nil, (try? await Task.sleep(for: .seconds(2.5))) != nil else { return }
            withAnimation(.smooth(duration: 1.2)) { controlsShown = false }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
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
        .background(WindowReader { window = $0 })
    }

    // MARK: - Dial

    private func dial(_ size: CGFloat, width: CGFloat) -> some View {
        ZStack {
            if let result {
                Circle().strokeBorder(Color.fg.opacity(0.1), lineWidth: 1)
                TraceRing(trace: result.trace, planned: result.planned, line: max(5, size * 0.022))
                VStack(spacing: 2) {
                    Text(verbatim: "\(result.minutes)").font(.app(size * 0.34, .ultraLight)).monospacedDigit().foregroundStyle(Color.fg)
                    Text("phút").font(.callout).foregroundStyle(Color.fg2)
                }
                .transition(.opacity)
            } else {
                // Wider than the dial on purpose; the overlay keeps it out of the layout.
                Color.clear.overlay { Waves(stirred: stirred).frame(width: width, height: size) }.transition(.opacity)
                Glow(size: size * 0.9, breathing: run != nil)
                Circle().fill(Color.accent).frame(width: 14, height: 14)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(result == nil)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Text

    @ViewBuilder private var intro: some View {
        VStack(spacing: 10) {
            Text("Nhìn vào chấm này trong \(habit.target) phút").font(.title.weight(.medium)).foregroundStyle(Color.fg)
            Text("Khi nhận ra mình đang nghĩ chuyện khác, bấm phím cách rồi nhìn lại. Cứ chớp mắt bình thường.")
                .font(.title3).foregroundStyle(Color.fg2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 500)
        if let next = area.attentionStep {
            let streak = area.attentionStreak(today: HostModel.now())
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(0..<streak.need, id: \.self) { i in
                        Capsule().fill(i < streak.full ? Color.fg : Color.fg.opacity(0.16)).frame(width: 18, height: 3)
                    }
                }
                .accessibilityHidden(true)
                Text("\(min(streak.full, streak.need))/\(streak.need) ngày đủ để lên \(next) phút").foregroundStyle(Color.fg2)
            }
        }
    }

    @ViewBuilder private func summary(_ result: Result) -> some View {
        let longest = result.trace.longest
        HStack(alignment: .top, spacing: 44) {
            stat(Self.clock(longest.upperBound - longest.lowerBound), "chú ý liền mạch nhất", tint: .accent)
            stat("\(result.trace.lapses.count)", "lần lơ đãng")
            if let last = area.lastTrained(before: result.day) {
                stat("\(last.count)", "lần, ngày trước (\(Int(last.ms / 60_000)) phút)")
            }
        }
        if result.record > 0 {
            if longest.upperBound - longest.lowerBound > result.record {
                Label("Kỷ lục mới, trước đó là \(Self.clock(result.record))", systemImage: "sparkles").foregroundStyle(Color.fg)
            } else {
                Text("Kỷ lục gần đây: \(Self.clock(result.record))").foregroundStyle(Color.fg2)
            }
        }
        if result.full, let next = area.nextAttentionTarget(today: HostModel.now()) {
            HStack(spacing: 14) {
                Text("Bạn đã tập đều ở mức \(habit.target) phút.").foregroundStyle(Color.fg2)
                Button("Tăng lên \(next) phút") { raise(to: next) }
            }
        } else if !result.full {
            Text("Dừng sớm vẫn được ghi lại.").foregroundStyle(Color.fg2)
        }
    }

    private func stat(_ value: String, _ label: LocalizedStringKey, tint: Color = .fg) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: value).font(.app(30, .light)).monospacedDigit().foregroundStyle(tint)
            Text(label).font(.callout).foregroundStyle(Color.fg2)
        }
        .accessibilityElement(children: .combine)
    }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 12) {
            if result != nil {
                Button("Đóng") { dismissWindow(id: "attention") }.keyboardShortcut(.cancelAction)
            } else if let run {
                Button("Vừa lơ đãng") { lapse(run) }.keyboardShortcut(.space, modifiers: [])
                Button("Dừng") { stop() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Bắt đầu", action: start)
                    .keyboardShortcut(.space, modifiers: [])
                FocusSoundPill().fixedSize()
            }
        }
        .controlSize(.large)
    }

    /// The whole screen, menu bar and Dock included: whatever stays in view pulls at the eyes.
    private func fillScreen() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        // SwiftUI marks every window but the main one auxiliary, which refuses full screen.
        window.collectionBehavior.remove(.fullScreenAuxiliary)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toggleFullScreen(nil)
    }

    private func start() {
        fillScreen()
        withAnimation(still ? nil : .smooth(duration: 0.8)) {
            run = Run(day: PlannedDay.key(HostModel.now()), minutes: habit.target)
        }
    }

    private func lapse(_ run: Run) {
        lapses.append(Date.now.timeIntervalSince(run.start))
        stirred = .now
    }

    private func stop() {
        finish(full: false)
        if result == nil { dismissWindow(id: "attention") }
    }

    /// Under a minute is a start by mistake and leaves no trace.
    private func finish(full: Bool) {
        guard let run else { return }
        let target = Int64(run.minutes) * 60_000
        let ms = full ? target : min(target, Int64(Date.now.timeIntervalSince(run.start) * 1000))
        guard ms >= 60_000 else { return self.run = nil }
        let trace = AttentionTrace(lapses: lapses, length: Double(ms) / 1000)
        let record = Double(area.recordMs) / 1000
        host.send("logHabit", ["areaId": area.id, "day": run.day, "ms": ms, "add": min(lapses.count, 1000),
                               "bestMs": max(1, Int64((trace.longest.upperBound - trace.longest.lowerBound) * 1000))])
        withAnimation(still ? nil : .smooth(duration: 0.8)) {
            self.run = nil
            result = Result(day: run.day, minutes: Int(ms / 60_000), full: full,
                            trace: trace, planned: Double(target) / 1000, record: record)
        }
    }

    private func raise(to target: Int) {
        host.send("editArea", ["areaId": area.id, "habit": [
            "days": habit.days, "unit": habit.unit.rawValue, "target": target, "attention": true,
        ]])
    }
}

/// Hands over the window the view landed in.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    final class Probe: NSView {
        var found: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Next turn: writing SwiftUI state during a view update is refused.
            DispatchQueue.main.async { [weak self] in self?.found(self?.window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = found
        return probe
    }

    func updateNSView(_ view: Probe, context: Context) {}
}

/// Light around the dot, swelling about six times a minute during a run.
private struct Glow: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let size: CGFloat
    let breathing: Bool

    var body: some View {
        let halo = Circle().fill(RadialGradient(colors: [Color.accent.opacity(0.32), Color.accent.opacity(0.08), .clear],
                                                center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
        if breathing, !still {
            halo.phaseAnimator([false, true]) { view, wide in
                view.scaleEffect(wide ? 1 : 0.5).opacity(wide ? 1 : 0.6)
            } animation: { _ in .easeInOut(duration: 5) }
        } else {
            halo.scaleEffect(0.5).opacity(0.6)
        }
    }
}

/// Water around the dot: flat where the eyes rest, swelling to the sides. A lapse stirs it and it settles.
private struct Waves: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let stirred: Date?
    @State private var born = Date.now

    var body: some View {
        // 30 fps: the waves are slow, and a session runs for minutes on battery.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { ctx in
            let t = still ? 0 : ctx.date.timeIntervalSince(born)
            let stir = still ? 0 : stirred.map { Self.stir(ctx.date.timeIntervalSince($0)) } ?? 0
            Canvas { gc, size in
                for layer in 0..<4 { draw(layer, t, stir, gc, size) }
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                   .init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Rises in half a second, then dies away over about four.
    static func stir(_ s: Double) -> Double { s < 0 ? 0 : min(s / 0.5, 1) * exp(-s / 1.4) }

    private func draw(_ layer: Int, _ t: Double, _ stir: Double, _ gc: GraphicsContext, _ size: CGSize) {
        let k = Double(layer)
        let mid = size.height / 2
        let height = size.height * (0.05 + 0.03 * k) * (1 + 1.6 * stir)
        var path = Path()
        for x in stride(from: 0, through: size.width, by: 4) {
            let u = (x - size.width / 2) / (size.width / 2)
            let calm = 1 - exp(-pow(u / 0.32, 2))
            let phase = u * (5 + 0.9 * k)
            // Two sines at unrelated speeds, so the pattern never visibly repeats.
            let y = sin(phase - t * (0.5 + 0.07 * k) + k * 0.8) * 0.7 + sin(phase * 1.7 + t * 0.31 + k) * 0.3
            let point = CGPoint(x: x, y: mid + y * height * calm)
            if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        gc.stroke(path, with: .color(Color.accent.opacity((0.6 - 0.12 * k) * (1 + 0.8 * stir))), lineWidth: 1.5)
    }
}

/// The session as one turn, cut at each lapse; the longest stretch carries the accent.
private struct TraceRing: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let trace: AttentionTrace
    let planned: Double
    let line: CGFloat
    @State private var drawn = 0.0

    var body: some View {
        let longest = trace.longest
        // Many lapses share the ring, so the cuts shrink before they swallow the stretches.
        let gap = trace.lapses.isEmpty ? 0 : min(0.014, 0.4 / Double(trace.stretches.count))
        ZStack {
            ForEach(Array(trace.stretches.enumerated()), id: \.offset) { _, s in
                let from = s.lowerBound / planned + gap / 2
                let to = s.upperBound / planned - gap / 2
                if to > from {
                    Circle().inset(by: line / 2)
                        .trim(from: min(from, drawn), to: min(to, drawn))
                        .stroke(s == longest ? Color.accent : Color.fg.opacity(0.38), style: StrokeStyle(lineWidth: line))
                }
            }
        }
        .rotationEffect(.degrees(-90))
        .onAppear {
            if still { drawn = 1 } else { withAnimation(.easeInOut(duration: 1.6).delay(0.3)) { drawn = 1 } }
        }
    }
}
#endif
