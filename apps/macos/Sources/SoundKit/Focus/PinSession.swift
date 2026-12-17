import AppKit
import Combine

/// Geometry is polled: reading another app's window bounds without Accessibility means asking
/// CGWindowList, and nothing pushes. A full copy per read, so 10 Hz rather than frame rate.
let trackInterval: TimeInterval = 1.0 / 10

/// CGWindowList reports no bounds for a window that is not on the active Space, which a
/// full-screen animation and a hop to another Desktop both look like. Without this grace
/// the display blacks out for the length of the animation, or for every desktop switch.
let lostGrace: TimeInterval = 2.0

/// Pins windows and dims the rest. It owns no clock: the host's Pomodoro decides when
/// work starts and stops (`setWorking`), so there is one timer engine in the app.
@MainActor
public final class PinSession: ObservableObject {
    @Published public private(set) var running = false
    @Published public private(set) var working = false
    @Published public private(set) var targets: [WindowInfo] = []
    @Published public private(set) var lostTargets = false
    @Published public private(set) var candidates: [WindowChoice] = []
    /// The window Start will pin, seeded from whatever was frontmost, then overridable.
    @Published public var candidate: WindowInfo?

    @Published public var mode = FocusMode(rawValue: UserDefaults.standard.string(forKey: "focusMode") ?? "") ?? .dim
    @Published public var intensity = UserDefaults.standard.object(forKey: "focusIntensity") as? Double ?? 0.75
    /// 0 means off. Drift is only meaningful because the target is pinned.
    @Published public var nudgeGrace = UserDefaults.standard.object(forKey: "focusGrace") as? Double ?? 5
    /// Clears the pinned window's whole display: a display frame never vanishes on a Desktop switch.
    @Published public var wholeDisplay = UserDefaults.standard.bool(forKey: "focusWholeDisplay")
    @Published public private(set) var focusedDisplayName: String?
    @Published public var fullScreen = UserDefaults.standard.bool(forKey: "focusFullScreen")
    /// Full screen was asked for and Accessibility is not granted to this build.
    @Published public private(set) var fullScreenBlocked = false

    private var overlays: [FocusOverlay] = []
    private var fullScreened: AXUIElement?
    private var focusedDisplay: CGDirectDisplayID?
    private var tick: Timer?
    private var peekUntil: Date?
    private var holes: [CGRect] = []
    /// Last known hole per pinned window, and when CGWindowList last actually reported it.
    private var seen: [CGWindowID: (hole: CGRect, at: Date)] = [:]
    private var awaySince: Date?
    private var lastNudgeAt: Date?
    private var log: AttentionLog?
    private var startedAt = Date()
    private var plannedMinutes = 0
    private var nudges = 0
    private var peeks = 0
    /// NSRunningApplication lookup is not free at 10Hz, and a pid's name never changes.
    private var appNames: [pid_t: String] = [:]

    public init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.rebuildOverlays() } }
    }

    // MARK: lifecycle

    /// `plannedMinutes` only feeds the session log.
    public func start(plannedMinutes: Int = 0) {
        guard !running, let first = candidate ?? WindowTracker.frontmost() else { return }
        targets = [first]
        let held = screen(mostlyHolding: WindowTracker.bounds(of: first.id) ?? first.bounds)
            ?? NSScreen.main
        focusedDisplay = held?.displayID
        focusedDisplayName = held?.localizedName
        self.plannedMinutes = plannedMinutes
        running = true
        appNames = [:]
        persist()
        beginWork()
        let timer = Timer(timeInterval: trackInterval, repeats: true) { _ in
            MainActor.assumeIsolated { self.onTick() }
        }
        // .default would stall the loop while AppKit tracks events (menus, window drags).
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    /// Break → false clears the dim; the next work block → true brings it back.
    public func setWorking(_ on: Bool) {
        guard running, on != working else { return }
        on ? beginWork() : beginBreak()
    }

    private func beginWork() {
        guard let first = targets.first else { return }
        let now = Date()
        fullScreenBlocked = fullScreen && !FullScreen.trusted(prompt: false)
        if fullScreen, !fullScreenBlocked, fullScreened == nil {
            fullScreened = FullScreen.enter(pid: first.pid,
                                            bounds: WindowTracker.bounds(of: first.id) ?? first.bounds)
        }
        working = true
        lostTargets = false
        seen = [:]
        awaySince = nil
        lastNudgeAt = nil
        peekUntil = nil
        startedAt = now
        log = AttentionLog(start: now)
        nudges = 0
        peeks = 0
        // Holes first: showing the overlays before the first tick computes them would
        // black the whole screen out, including the window being pinned.
        refreshHoles(now)
        rebuildOverlays()
    }

    private func beginBreak() {
        writeLog("pomodoro")
        working = false
        clearOverlays()
    }

    public func stop(ended: String = "user") {
        guard running else { return }
        if working { writeLog(ended) }
        tick?.invalidate()
        tick = nil
        working = false
        clearOverlays()
        targets = []
        focusedDisplay = nil
        focusedDisplayName = nil
        running = false
    }

    private func clearOverlays() {
        fullScreened.map(FullScreen.exit)
        fullScreened = nil
        overlays.forEach { $0.retire() }
        overlays = []
        holes = []
        peekUntil = nil
    }

    // MARK: tracking

    private func onTick() {
        guard working else { return }
        let now = Date()
        refreshHoles(now)
        // Only a deliberate peek hides the overlay.
        let hidden = peekUntil.map { now < $0 } ?? false
        if let peekUntil, now >= peekUntil { self.peekUntil = nil }
        for overlay in overlays {
            overlay.setHidden(hidden)
            overlay.update(holes: holes)
        }
        checkDrift(now)
    }

    private func refreshHoles(_ now: Date) {
        if wholeDisplay {
            holes = NSScreen.screens.first { $0.displayID == focusedDisplay }.map { [$0.frame] } ?? []
            let lost = holes.isEmpty
            if lost != lostTargets { lostTargets = lost }
            return
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        var live: [CGWindowID: CGRect] = [:]
        for target in targets {
            guard let cg = WindowTracker.bounds(of: target.id) else { continue }
            live[target.id] = cocoaRect(cg, screenTop: top)
        }
        holes = heldHoles(targets.map(\.id), live: live, seen: &seen, now: now, grace: lostGrace)
        // Assigning a @Published every tick republishes even when nothing changed.
        let lost = holes.isEmpty
        if lost != lostTargets { lostTargets = lost }
    }

    private func checkDrift(_ now: Date) {
        let front = WindowTracker.frontmost()
        let frozen = lostTargets || peekUntil != nil || NSApp.isActive
        let place: AttentionLog.Place = {
            guard !frozen, let front else { return .unknown }
            guard !onTarget(front) else { return .target }
            return .away(appName(front.pid))
        }()
        // Sampled before the grace: a glance too short to nudge is still a switch.
        log?.sample(place, at: now)

        guard nudgeGrace > 0, case .away = place, let front else { return awaySince = nil }

        let since = awaySince ?? now
        awaySince = since
        let sinceNudge = lastNudgeAt.map { now.timeIntervalSince($0) } ?? .infinity
        guard shouldNudge(awayFor: now.timeIntervalSince(since),
                          sinceLastNudge: sinceNudge, grace: nudgeGrace) else { return }
        lastNudgeAt = now
        nudges += 1
        let strayed = screen(mostlyHolding: front.bounds)
        for overlay in overlays {
            if overlay.screen === strayed { overlay.jolt() }
            overlay.flashRing()
        }
    }

    /// Asked when the box is ticked rather than at Start, so the trip to System Settings
    /// does not happen with a session already counting down.
    public func requestFullScreenAccess() {
        if fullScreen { _ = FullScreen.trusted(prompt: true) }
    }

    private func onTarget(_ front: WindowInfo) -> Bool {
        if wholeDisplay { return screen(mostlyHolding: front.bounds)?.displayID == focusedDisplay }
        return targets.contains { $0.id == front.id } || inFullScreenTarget(front)
    }

    private func inFullScreenTarget(_ front: WindowInfo) -> Bool {
        guard fullScreened != nil, let pinned = targets.first,
              let bounds = WindowTracker.bounds(of: pinned.id) else { return false }
        return WindowTracker.isPart(front, of: pinned, at: bounds)
    }

    // MARK: targets

    public func add(_ window: WindowInfo) {
        guard running, !targets.contains(where: { $0.id == window.id }) else { return }
        targets.append(window)
    }

    public func drop(_ id: CGWindowID) {
        guard targets.count > 1 else { return }
        targets.removeAll { $0.id == id }
    }

    /// Titles go stale the moment a browser tab changes, so the list is rebuilt when the
    /// UI shows it rather than on every tick.
    public func refreshCandidates() {
        let live = WindowTracker.onScreen()
        candidates = WindowTracker.choices(live)
        if candidate == nil || !live.contains(where: { $0.id == candidate?.id }) {
            candidate = live.first
        }
        for i in targets.indices {
            guard let match = live.first(where: { $0.id == targets[i].id }) else { continue }
            targets[i].title = match.title
        }
    }

    public func peek(_ seconds: TimeInterval = 10) {
        guard running, working else { return }
        peekUntil = Date().addingTimeInterval(seconds)
        peeks += 1
        awaySince = nil
    }

    // MARK: plumbing

    private func appName(_ pid: pid_t) -> String {
        if let cached = appNames[pid] { return cached }
        let name = WindowTracker.appName(pid)
        appNames[pid] = name
        return name
    }

    private func writeLog(_ ended: String) {
        guard var log else { return }
        let now = Date()
        log.finish(at: now)
        SessionLog.append(SessionLog.line(log, start: startedAt, end: now,
                                          planned: plannedMinutes, targets: targets.count,
                                          mode: mode.rawValue, preset: nil,
                                          nudges: nudges, peeks: peeks, ended: ended))
        self.log = nil
    }

    private func rebuildOverlays() {
        overlays.forEach { $0.retire() }
        guard running, working else { return overlays = [] }
        overlays = NSScreen.screens.map { FocusOverlay(screen: $0, mode: mode, intensity: intensity) }
        overlays.forEach { $0.update(holes: holes) }
    }

    public func applyAppearance() {
        persist()
        // Mode is baked into each overlay's content view, so a change means new overlays.
        rebuildOverlays()
    }

    public func applyIntensity() {
        persist()
        overlays.forEach { $0.setIntensity(intensity) }
    }

    public func persist() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "focusMode")
        d.set(intensity, forKey: "focusIntensity")
        d.set(nudgeGrace, forKey: "focusGrace")
        d.set(fullScreen, forKey: "focusFullScreen")
        d.set(wholeDisplay, forKey: "focusWholeDisplay")
    }
}
