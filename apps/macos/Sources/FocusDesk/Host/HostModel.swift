#if os(macOS)
import AppKit
import Combine
import CoreImage.CIFilterBuiltins
import IOKit.usb
import Observation
import PocketHostFFI
import SoundKit
import SwiftUI

// BoltFFI exports classes as Send + Sync on the Rust side but does not mark the Swift wrapper.
extension PocketHost: @unchecked Sendable {}

/// Mac side of the phone link: owns the Rust `HostEngine` and turns its questions into native dialogs.
@MainActor @Observable
final class HostModel {
    enum Prompt {
        case pair(id: UInt64, device: String, fp: String)
        case approve(id: UInt64, device: String, module: String, action: String, detail: String?)
    }

    private(set) var devices: [DeviceRecord] = []
    private(set) var panels: [PanelRecord] = []
    private(set) var connected: Set<String> = []
    /// Root of the Kindle currently mounted over USB, if any.
    private(set) var kindleVolume: URL? = HostModel.mountedKindle()
    private(set) var invite: String?
    private(set) var inviteExpires: Date?
    var error: String?
    private(set) var focus = FocusSnapshot.empty
    let mixer = Mixer()
    let pin = PinSession()
    /// Pin the chosen window and dim the rest whenever a focus session runs.
    var pinOnFocus = UserDefaults.standard.bool(forKey: "pinOnFocus") {
        didSet { UserDefaults.standard.set(pinOnFocus, forKey: "pinOnFocus") }
    }
    let ticker = Ticker()
    /// What plays when a session starts: "" nothing, `lastMixTag` the last mix, else a preset name.
    var soundOnFocus = UserDefaults.standard.string(forKey: "soundOnFocus") ?? "" {
        didSet { UserDefaults.standard.set(soundOnFocus, forKey: "soundOnFocus") }
    }
    static let lastMixTag = "_last"
    var soundHushOnBreak = UserDefaults.standard.object(forKey: "soundHushOnBreak") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundHushOnBreak, forKey: "soundHushOnBreak"); syncSound(); reportSound() }
    }
    var soundStopOnEnd = UserDefaults.standard.object(forKey: "soundStopOnEnd") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundStopOnEnd, forKey: "soundStopOnEnd") }
    }
    @ObservationIgnored private var soundWasFocusing = false
    @ObservationIgnored private var soundSink: AnyCancellable?
    @ObservationIgnored private var lastSoundReport = ""
    private(set) var focusRev: UInt64 = 0
    private(set) var audit: [AuditRecord] = []
    private(set) var stats = FocusStats()
    /// Epoch ms the agent lease runs to; 0 means agents on this Mac may only read. Mirrored so the
    /// Settings row redraws on the grant, not on the next 20 s tick.
    private(set) var agentLeaseUntil: Int64 = 0
    /// Where `focus.json`, devices and `audit.jsonl` live.
    private(set) var dir: URL?
    /// The saved Azure DevOps connection; never carries the token.
    private(set) var ado = AdoConfig(host: "https://dev.azure.com", org: "", project: "", team: "", hasPat: false)
    private(set) var adoSyncing = false
    private(set) var icloudOn = false
    private(set) var icloud = IcloudStatus.off
    /// The other copy last asked about: after "later", editing here must not ask about the same one again.
    @ObservationIgnored private var askedIcloud: IcloudSide?
    /// Set by the last manual sync only; the automatic ones stay quiet about failing.
    private(set) var adoError: String?
    private(set) var adoErrorDetail: String?
    /// The saved Jira connection; never carries the token.
    private(set) var jira = JiraConfig(
        site: "", email: "", hasToken: false, extraJql: "", keyField: "Custom.JiraID",
        areaPath: "", sprintRoot: "", anchorSprint: 1, anchorDate: "", syncComments: false
    )
    private(set) var jiraError: String?
    private(set) var jiraErrorDetail: String?
    /// Demo only: the sheet FOCUS_SHEET asked for, offered once the demo connection exists.
    private(set) var demoSheet: String?
    /// Another page asked for a scan; the Jira page starts it when it opens.
    var jiraScanWanted = false

    // Navigation lives here because the menu bar extra opens pages of the main window.
    var page: Page = Page(rawValue: ProcessInfo.processInfo.environment["FOCUS_PAGE"] ?? "") ?? .today
    /// A place picked by hand on Today or Week; the office hours take over again at `until`.
    private var placePick: (place: Place?, until: Date)?
    var pairing = ProcessInfo.processInfo.environment["FOCUS_PAIR"] != nil

    /// Set by the menu bar item, the one scene that is always alive; `main`, `focus` or `attention`.
    @ObservationIgnored var openWindow: (String) -> Void = { _ in }

    /// The habit the Attention window trains.
    private(set) var attentionId: Int?

    func startAttention(_ id: Int) {
        attentionId = id
        openWindow("attention")
    }

    var isConnected: Bool { !connected.isEmpty }
    var isReady: Bool { host != nil }

    /// Menu bar icon (nil: the Pocket mark) and its VoiceOver text: the session wins, then an error, then the phone link.
    var menuBarStatus: (symbol: String?, text: String) {
        if focus.isFocusing {
            return (focus.phaseSymbol, focus.isRunning ? focus.phaseLabel : String(localized: "\(focus.phaseLabel) · tạm dừng"))
        }
        if let error { return ("exclamationmark.triangle.fill", error) }
        return isConnected
            ? ("iphone.radiowaves.left.and.right", String(localized: "Điện thoại đang kết nối"))
            : (nil, String(localized: "Chưa có điện thoại kết nối"))
    }
    let isDemo = ProcessInfo.processInfo.environment["FOCUS_DEMO"] != nil

    private var host: PocketHost?
    private var prompts: [Prompt] = []
    private var showing = false
    private var wantsInvite = false

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            // App-lifetime observer: the model lives as long as the app.
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.kindleVolume = Self.mountedKindle() }
            }
        }
        // Debounced: a crossfade publishes ~30 changes, the phone needs the settled result.
        soundSink = mixer.objectWillChange.merge(with: ticker.objectWillChange)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.reportSound() }
        Task { await start() }
    }

    private func start() async {
        // Demo runs on a throwaway dir so screenshots never touch real tasks or pairings.
        let dir = isDemo
            // Short suffix: a full UUID pushes agent.sock past the 104-byte limit on Unix sockets.
            ? FileManager.default.temporaryDirectory.appendingPathComponent("pd-demo-\(UUID().uuidString.prefix(8))")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PocketDesk")
        self.dir = dir
        // One reader keeps events in order; a Task per event could apply Disconnected before Connected.
        let (events, sink) = AsyncStream.makeStream(of: HostEvent.self)
        Task { [weak self] in
            for await e in events { self?.handle(e) }
        }
        do {
            let host = try await startHost(
                // Demo keeps its key in the throwaway dir; sharing the Keychain item would
                // hand a screenshot run the real host identity.
                settings: HostSettings(dir: dir.path, useKeychain: !isDemo, androidUsbPort: 47870,
                                       icloudDir: icloudDir(demo: dir).path, deviceName: Host.current().localizedName ?? "Mac"),
                listener: Bridge { sink.yield($0) }
            )
            self.host = host
            devices = host.devices()
            panels = host.panels()
            // FOCUS_AGENT=1: a demo an agent may drive without a click in Settings.
            if isDemo, ProcessInfo.processInfo.environment["FOCUS_AGENT"] != nil { host.setAgentLease(minutes: 60) }
            agentLeaseUntil = host.agentLeaseUntil()
            ado = host.adoConfig()
            jira = host.jiraConfig()
            if wantsInvite { newInvite() }
            if isDemo { await seedDemo() }
            if isDemo, Self.demoDrive != nil { try? await host.setIcloud(on: true) }
            reloadIcloud()
            await reloadFocus()
            reportSound()
            reloadAudit()
        } catch {
            self.error = String(localized: "Không khởi động được: \(HostErrors.text(error))")
        }
    }

    /// Runs a `focus` command as the person at the Mac; the new state arrives through `StateChanged`.
    func send(_ action: String, _ args: [String: Any] = [:]) {
        guard let host, let data = try? JSONSerialization.data(withJSONObject: args), let json = String(data: data, encoding: .utf8) else { return }
        Task {
            do {
                try await host.localCommand(module: "focus", action: action, argsJson: json)
            } catch {
                self.error = String(localized: "Không chạy được \(action): \(HostErrors.text(error))")
            }
        }
    }

    /// Core cap on one `batch`.
    private static let batchMax = 50

    /// Every op names its final day, so a plan longer than one batch still ends up right.
    /// Puts the clock on a whole project; while one of its tasks has it, this takes it back.
    func startArea(_ id: Int, task: Int? = nil, at now: Date) {
        var args: [String: Any] = ["areaId": id, "day": PlannedDay.key(now)]
        if let task { args["taskId"] = task }
        send("startArea", args)
    }

    func plan(_ wanted: [DayMove]) {
        let ops = focus.moves(wanted).map { m -> [String: Any] in
            ["action": "editTask", "args": ["taskId": m.id, "plannedOn": m.day ?? NSNull()] as [String: Any]]
        }
        for i in stride(from: 0, to: ops.count, by: Self.batchMax) {
            send("batch", ["ops": Array(ops[i..<min(i + Self.batchMax, ops.count)])])
        }
    }

    /// nil shows both places.
    func place(at now: Date) -> Place? {
        if let pick = placePick, now < pick.until { return pick.place }
        return focus.hours.place(at: now)
    }

    func pickPlace(_ place: Place?, at now: Date) {
        placePick = (place, focus.hours.nextSwitch(after: now))
    }

    /// Back to following the office hours.
    func autoPlace() { placePick = nil }
    var isPlaceAuto: Bool { placePick.map { $0.until <= Self.now() } ?? true }

    /// FOCUS_NOW=HH:mm shows the office-hours screens at another time of day.
    static func now() -> Date {
        demoTime.map { OfficeHours.time($0, on: .now) } ?? .now
    }

    var agentToken: String { host?.agentToken() ?? "" }

    // MARK: - iCloud Drive

    /// FOCUS_ICLOUD=<folder> stands in for iCloud Drive; two demo runs given the same one share their tasks.
    /// Read once: `environment` builds a dictionary of every variable, and the wallpaper asks for the time on every frame.
    private static let demoTime = ProcessInfo.processInfo.environment["FOCUS_NOW"]
    private static let demoDrive = ProcessInfo.processInfo.environment["FOCUS_ICLOUD"].map { URL(filePath: $0) }

    /// The demo never reaches the real iCloud Drive: without a stand-in it points where nothing exists.
    private func icloudDir(demo dir: URL) -> URL {
        let drive = isDemo
            ? Self.demoDrive ?? dir.appending(path: "no-icloud")
            : URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs")
        return drive.appending(path: "Pocketdesk")
    }

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    static func describe(_ side: IcloudSide) -> String {
        side.editedAt > 0
            ? String(localized: "\(Int(side.tasks)) task · sửa lần cuối \(viDateTime(date(side.editedAt)))")
            : String(localized: "\(Int(side.tasks)) task")
    }

    private func reloadIcloud() {
        guard let host else { return }
        icloudOn = host.icloudEnabled()
        icloud = host.icloudStatus()
        askAboutIcloud()
    }

    func setIcloud(_ on: Bool) {
        icloudOn = on
        if on { askedIcloud = nil }
        Task {
            do { try await host?.setIcloud(on: on) } catch { self.error = HostErrors.text(error) }
            reloadIcloud()
        }
    }

    func resolveIcloud(keepMine: Bool) {
        Task {
            try? await host?.resolveIcloud(keepMine: keepMine)
            reloadIcloud()
        }
    }

    /// Asked wherever the person is, since the two copies only drift further apart; a session is left alone.
    private func askAboutIcloud() {
        guard case .conflict(let mine, let theirs) = icloud, theirs != askedIcloud, !focus.isFocusing, !showing else { return }
        askedIcloud = theirs
        let alert = NSAlert()
        alert.messageText = String(localized: "Hai Mac đã sửa task khác nhau")
        alert.informativeText = String(localized: "Mac này: \(Self.describe(mine))\n\(theirs.device): \(Self.describe(theirs))\n\nChọn một bản để giữ. Bản kia được sao lưu trên Mac này.")
        alert.addButton(withTitle: String(localized: "Để sau"))
        alert.addButton(withTitle: String(localized: "Giữ bản của Mac này"))
        alert.addButton(withTitle: String(localized: "Lấy bản của \(theirs.device)"))
        alert.icon = NSApp.applicationIconImage
        NSApp.activate()
        switch alert.runModal() {
        case .alertSecondButtonReturn: resolveIcloud(keepMine: true)
        case .alertThirdButtonReturn: resolveIcloud(keepMine: false)
        default: break
        }
    }

    // MARK: - Azure DevOps

    var adoConnected: Bool { ado.hasPat && !ado.org.isEmpty && !ado.project.isEmpty }

    func reloadAdo() {
        ado = host?.adoConfig() ?? ado
    }

    /// An empty `pat` keeps the stored one, so editing the project does not make you retype it.
    func saveAdo(_ config: AdoConfig, pat: String) {
        do {
            try host?.setAdoConfig(config: config, pat: pat)
            adoError = nil
            reloadAdo()
            if adoConnected { syncAdo() }
        } catch {
            adoError = HostErrors.text(error)
            adoErrorDetail = HostErrors.detail(error)
            log.error("ado save failed: \(HostErrors.detail(error) ?? "-", privacy: .public)")
        }
    }

    func clearAdo() {
        host?.clearAdoConfig()
        adoError = nil
        adoErrorDetail = nil
        reloadAdo()
    }

    func syncAdo() {
        guard let host, !adoSyncing else { return }
        adoSyncing = true
        Task {
            defer { adoSyncing = false }
            do {
                _ = try await host.adoSync()
                adoError = nil
                adoErrorDetail = nil
            } catch {
                adoError = HostErrors.text(error)
                adoErrorDetail = HostErrors.detail(error)
                log.error("ado sync failed: \(HostErrors.detail(error) ?? "-", privacy: .public)")
            }
        }
    }

    func adoPending() async -> [AdoRow] {
        (try? await host?.adoPending()) ?? []
    }

    func adoPush(_ rows: [AdoPushRow]) async -> [AdoResult] {
        (try? await host?.adoPush(rows: rows)) ?? []
    }

    // MARK: - Jira

    var jiraConnected: Bool { jira.hasToken && !jira.site.isEmpty && !jira.email.isEmpty }

    func reloadJira() {
        jira = host?.jiraConfig() ?? jira
    }

    /// An empty `token` keeps the stored one, so editing a field does not make you retype it.
    func saveJira(_ config: JiraConfig, token: String) {
        do {
            try host?.setJiraConfig(config: config, token: token)
            jiraError = nil
            jiraErrorDetail = nil
            reloadJira()
        } catch {
            jiraError = HostErrors.text(error)
            jiraErrorDetail = HostErrors.detail(error)
            log.error("jira save failed: \(HostErrors.detail(error) ?? "-", privacy: .public)")
        }
    }

    func clearJira() {
        host?.clearJiraConfig()
        jiraError = nil
        jiraErrorDetail = nil
        reloadJira()
    }

    /// A refused or failed run still comes back as results, one failed row per key.
    func jiraApply(_ keys: [String]) async -> JiraApplyResult {
        guard let host else { return JiraApplyResult(runId: 0, results: []) }
        return (try? await host.jiraApply(keys: keys, dryRun: false)) ?? JiraApplyResult(runId: 0, results: [])
    }

    func jiraRetryFailed(_ runId: UInt64) async -> JiraApplyResult {
        guard let host else { return JiraApplyResult(runId: 0, results: []) }
        return (try? await host.jiraRetryFailed(runId: runId)) ?? JiraApplyResult(runId: 0, results: [])
    }

    func jiraRuns() -> [JiraRun] {
        host?.jiraRuns() ?? []
    }

    func jiraDryRun() async -> JiraApplyResult {
        guard let host else { return JiraApplyResult(runId: 0, results: []) }
        return (try? await host.jiraDryRun()) ?? JiraApplyResult(runId: 0, results: [])
    }

    func jiraProgress() -> JiraProgress {
        host?.jiraProgress() ?? .idle
    }

    func jiraCancel() {
        host?.jiraCancel()
    }

    /// The Jira account's name once both tokens and every path an import writes check out.
    func jiraCheck() async throws -> String {
        guard let host else { throw HostFfiError.jira(kind: .notConfigured, detail: "") }
        return try await host.jiraCheck()
    }

    func jiraCatalog(refresh: Bool = false) async throws -> JiraCatalog {
        guard let host else { throw HostFfiError.jira(kind: .notConfigured, detail: "") }
        return try await host.jiraCatalog(refresh: refresh)
    }

    func jiraRules() -> JiraRules {
        host?.jiraRules() ?? JiraRules(types: [:], taskStates: [:], states: [:], priorities: [:])
    }

    func jiraDefaultRules() -> JiraRules {
        host?.jiraDefaultRules() ?? jiraRules()
    }

    func setJiraRules(_ rules: JiraRules) throws {
        try host?.setJiraRules(rules: rules)
    }

    func jiraItemHistory(_ id: UInt64) async throws -> [JiraRevision] {
        guard let host else { return [] }
        return try await host.jiraItemHistory(id: id)
    }

    func setAgentLease(minutes: UInt32) {
        host?.setAgentLease(minutes: minutes)
        agentLeaseUntil = host?.agentLeaseUntil() ?? 0
        reloadAudit()
    }

    func reloadAudit() {
        audit = host?.audit(limit: 500) ?? []
    }

    /// The core keeps no timezone, so the viewer's offset decides which local day each run lands in.
    func reloadStats() async {
        let tz = Int64(TimeZone.current.secondsFromGMT()) * 1000
        guard let json = try? await host?.focusStats(tzMs: tz),
              let s = try? JSONDecoder().decode(FocusStats.self, from: Data(json.utf8)) else { return }
        stats = s
    }

    private func reloadFocus() async {
        guard let snap = try? await host?.snapshot(module: "focus"), snap.rev >= focusRev,
              let state = try? JSONDecoder().decode(FocusSnapshot.self, from: Data(snap.stateJson.utf8)) else { return }
        focusRev = snap.rev
        focus = state
        syncPin()
        syncSound()
        askAboutIcloud()
    }

    /// Sound follows the same snapshot as the pin: start on a new session, hush on breaks, stop at the end.
    private func syncSound() {
        let f = focus
        let started = f.isFocusing && !soundWasFocusing
        let ended = !f.isFocusing && soundWasFocusing
        soundWasFocusing = f.isFocusing
        if started, mixer.mix.isEmpty {
            if soundOnFocus == Self.lastMixTag {
                mixer.resumeLast()
                if UserDefaults.standard.bool(forKey: "lastTick") { ticker.enabled = true }
            }
            else if let preset = mixer.presets.first(where: { $0.name == soundOnFocus }) { mixer.apply(preset) }
        }
        if ended, soundStopOnEnd { stopSounds() }
        mixer.hush(f.isFocusing && soundHushOnBreak && f.phase != "focus")
        let ends = f.isPomodoro ? f.endsAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } : nil
        ticker.follow(session: f.isFocusing, running: f.isRunning, focusPhase: f.phase == "focus", endsAt: ends)
    }

    /// The host's Pomodoro is the only clock; the pin just follows its phase.
    private func syncPin() {
        guard pinOnFocus, focus.isFocusing else {
            if pin.running { pin.stop(ended: "timer") }
            return
        }
        PinStyle.accent = NSColor(Color.accent)
        if !pin.running, pin.candidate != nil { pin.start(plannedMinutes: Int(focus.totalMs / 60_000)) }
        pin.setWorking(focus.phase == "focus")
    }

    private func seedDemo() async {
        guard let host else { return }
        let cmds: [(String, String)] = [
            ("addTask", #"{"title":"Pocketdesk v0.1","priority":1,"plannedOn":"\#(demoDay(0))"}"#),
            ("addTask", #"{"title":"Ghép cặp qua QR","parentId":1,"priority":1}"#),
            ("addTask", #"{"title":"Màn Focus trên điện thoại","parentId":1,"priority":1,"estimate":1.25,"notes":"Đồng hồ AMOLED, chạm để xong task.\nGiữ màn sáng khi đang focus."}"#),
            ("addTask", #"{"title":"Sidebar quản trị cho Mac","parentId":1,"priority":2}"#),
            ("addTask", #"{"title":"Việc nhà","priority":3,"plannedOn":"\#(demoDay(2))"}"#),
            ("addTask", #"{"title":"Mua cà phê","parentId":5,"priority":3}"#),
            ("addTask", #"{"title":"Đọc ADR 0004 về bảo mật","priority":2}"#),
            ("addTask", #"{"title":"Chọn tên sản phẩm","priority":2}"#),
            ("addArea", #"{"name":"Pocketdesk","place":"office"}"#),
            ("addArea", #"{"name":"KAI","place":"office","match":"KAI"}"#),
            ("addArea", #"{"name":"LeetCode","place":"home","habit":{"days":[1,2,3,4,5,6,7],"unit":"count","target":2,"noun":"bài"}}"#),
            ("addArea", #"{"name":"Tiếng Anh","place":"home","habit":{"days":[1,2,3,4,5],"unit":"time","target":25}}"#),
            ("addArea", #"{"name":"Gym","place":"home","habit":{"days":[1,3,5],"unit":"time","target":60}}"#),
            ("addArea", #"{"name":"Tập chú ý","place":"home","habit":{"days":[1,2,3,4,5,6,7],"unit":"time","target":5,"attention":true}}"#),
            ("editTask", #"{"taskId":1,"area":1}"#),
            ("logHabit", #"{"areaId":3,"day":"\#(demoDay(0))","add":2}"#),
            ("logHabit", #"{"areaId":3,"day":"\#(PlannedDay.key(.now))","add":1}"#),
            ("completeTask", #"{"taskId":8,"on":true}"#),
            ("toggleSelected", #"{"taskId":2}"#),
            ("toggleSelected", #"{"taskId":3}"#),
        ] + demoAttention + demoSession
        for (action, args) in cmds { try? await host.localCommand(module: "focus", action: action, argsJson: args) }
        try? await host.localCommand(module: "focus", action: "importHistory", argsJson: demoHistory())
        seedDemoJira(host)
    }

    /// Four full days this week, so finishing one demo session earns the offer of a longer one.
    private var demoAttention: [(String, String)] {
        [(1, 6, 118), (2, 7, 96), (3, 9, 104), (4, 11, 71), (8, 10, 64), (9, 12, 77), (10, 13, 52), (12, 14, 45),
         (13, 12, 58), (16, 15, 38), (17, 17, 41), (19, 16, 30), (21, 19, 26)].compactMap { ago, lapses, best in
            Calendar.current.date(byAdding: .day, value: -ago, to: .now).map {
                ("logHabit", #"{"areaId":6,"day":"\#(PlannedDay.key($0))","ms":300000,"bestMs":\#(best * 1000),"add":\#(lapses)}"#)
            }
        }
    }

    /// FOCUS_DEMO=focus starts a session on the selected tasks, FOCUS_DEMO=habit on a habit, FOCUS_DEMO=project on a project.
    private var demoSession: [(String, String)] {
        switch ProcessInfo.processInfo.environment["FOCUS_DEMO"] {
        case "focus": [("startFocus", "{}")]
        case "habit": [("startHabit", #"{"areaId":4,"day":"\#(PlannedDay.key(.now))"}"#)]
        case "project": [("startArea", #"{"areaId":1,"day":"\#(PlannedDay.key(.now))"}"#)]
        default: []
        }
    }

    /// FOCUS_FAKE=http://127.0.0.1:<port> points the demo's Jira and ADO at a local stand-in server.
    private static let fake = ProcessInfo.processInfo.environment["FOCUS_FAKE"]

    /// A Jira connection plus two kept runs, so the Jira page can be looked at without a real site.
    private func seedDemoJira(_ host: PocketHost) {
        try? host.setJiraConfig(
            config: JiraConfig(
                site: Self.fake ?? "https://demo.atlassian.net", email: "demo@example.com", hasToken: false, extraJql: "",
                keyField: "Custom.JiraID", areaPath: "Demo\\Team", sprintRoot: "Demo\\Weekly",
                anchorSprint: 63, anchorDate: "2026-06-01", syncComments: true
            ),
            token: "demo"
        )
        try? host.setAdoConfig(
            config: AdoConfig(host: Self.fake ?? "https://dev.azure.com", org: "demo", project: "Demo", team: "", hasPat: false),
            pat: "demo"
        )
        reloadJira()
        reloadAdo()
        guard let dir else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func call(_ method: String, _ url: String, _ status: Int?, _ request: String? = nil) -> [String: Any?] {
            ["method": method, "url": url, "status": status, "request": request, "response": status == nil ? nil : "{}",
             "retries": 0, "duration_ms": 140, "error": nil]
        }
        func ticket(_ key: String, _ title: String, _ outcome: String, _ kind: String, _ id: Int?,
                    changes: [[String: String]] = [], notes: [[String: Any]] = [], code: String? = nil,
                    error: String? = nil) -> [String: Any?] {
            ["key": "\(key) - 1", "jiraKey": key, "title": title, "outcome": outcome, "workItemType": kind,
             "adoId": id, "code": code, "error": error, "changes": changes, "notes": notes,
             "calls": [call("POST", "https://dev.azure.com/demo/_apis/wit/wiql", 200),
                       call("PATCH", "https://dev.azure.com/demo/_apis/wit/workitems/\(id ?? 0)", error == nil ? 200 : 400,
                            #"[{"op":"test","path":"/rev","value":3}]"#)]]
        }
        let change = { (n: String, f: String, t: String) in ["name": n, "from": f, "to": t] }
        let runs: [[String: Any?]] = [
            ["id": 2, "startedMs": now - 600_000, "durationMs": 4200, "kind": "dryRun", "dryRun": true, "cancelled": false,
             "errorCode": nil, "error": nil,
             "tickets": [ticket("DEMO-12", "Màn hình ghép cặp", "created", "Product Backlog Item", nil,
                                changes: [change("type", "", "Product Backlog Item"), change("title", "", "DEMO-12 Màn hình ghép cặp"),
                                          change("state", "", "New"), change("iteration", "", "Demo\\Weekly\\Sprint 80")]),
                         ticket("DEMO-13", "Gắn cha cho sub-task", "updated", "Task", 4821,
                                changes: [change("state", "In Progress", "Done"), change("completedWork", "", "1.5")],
                                notes: [["code": "completedFromEstimate", "args": ["1.5"]]])]],
            ["id": 1, "startedMs": now - 86_400_000, "durationMs": 9100, "kind": "sync", "dryRun": false, "cancelled": false,
             "errorCode": nil, "error": nil,
             "tickets": [ticket("DEMO-9", "Đồng bộ comment", "skipped", "Product Backlog Item", 4810,
                                notes: [["code": "doneOnAdo", "args": ["Done"]]]),
                         ticket("DEMO-10", "Sprint theo Jira", "failed", "Task", 4815, code: "adoHttp",
                                error: "Azure DevOps answered 400: TF401320")]],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: runs) {
            try? data.write(to: dir.appending(path: "jira-runs.json"))
        }
        if Self.fake != nil { syncAdo() }
        demoSheet = ProcessInfo.processInfo.environment["FOCUS_SHEET"]
        if demoSheet == "attention" { startAttention(6) }
    }

    /// Weekday `i` of the shown week as a `plannedOn` key, so demo cards land on the board.
    private func demoDay(_ i: Int) -> String {
        PlannedDay.key((TaskDay(rawValue: i) ?? .mon).date(in: PlannedDay.weekStart(of: .now)))
    }

    /// Two weeks of plausible rounds so the Stats page has something to draw in demo mode.
    private func demoHistory() -> String {
        let cal = Calendar.current
        var seq = 0
        var runs: [[String: Any]] = []
        for day in 0..<14 where day % 5 != 3 {
            let midnight = cal.startOfDay(for: cal.date(byAdding: .day, value: -day, to: Date()) ?? Date())
            for (hour, rounds) in [(9, 3), (14, 2), (21, 1)] {
                for r in 0..<rounds {
                    seq += 1
                    let start = Int(midnight.timeIntervalSince1970 * 1000) + hour * 3_600_000 + r * 30 * 60_000
                    if start > Int(Date().timeIntervalSince1970 * 1000) { continue }
                    let done = (seq + day) % 4 != 0
                    runs.append([
                        "from": start, "to": start + (done ? 25 : 11) * 60_000,
                        "task": [2, 3, 4][seq % 3], "seq": seq, "mode": "pomodoro", "done": done,
                    ])
                }
            }
        }
        return String(data: try! JSONSerialization.data(withJSONObject: ["runs": runs]), encoding: .utf8)!
    }

    func newInvite() {
        // Asked before the engine finished starting (pairing sheet open at launch): make it once ready.
        guard let host else { wantsInvite = true; return }
        invite = host.createInvite()
        inviteExpires = Date().addingTimeInterval(120)
    }

    func forget(_ device: DeviceRecord) {
        Task {
            try? await host?.forgetDevice(fp: device.fp)
            devices = host?.devices() ?? []
        }
    }

    /// Creates a Kindle panel and asks where to save its setup file (copied onto the Kindle over USB).
    func addKindle() {
        Task {
            guard let host else { return }
            do {
                let setup = try await host.addPanel(name: NSFullUserName(), serial: Self.kindleSerial())
                panels = host.panels()
                if let url = kindleVolume?.appending(path: "pocketdesk.json") {
                    try Data(setup.utf8).write(to: url, options: .atomic)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    return
                }
                let save = NSSavePanel()
                save.nameFieldStringValue = "pocketdesk.json"
                save.message = String(localized: "Không thấy Kindle đang cắm. Chép file này vào thư mục gốc của Kindle (cùng chỗ thư mục documents).")
                if save.runModal() == .OK, let url = save.url {
                    try Data(setup.utf8).write(to: url, options: .atomic)
                }
            } catch {
                self.error = String(localized: "Không thêm được Kindle: \(String(describing: error))")
            }
        }
    }

    /// A USB-mounted Kindle shows up as a volume with `documents/` and `system/` at its root.
    private static func mountedKindle() -> URL? {
        let fm = FileManager.default
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return volumes.first {
            fm.fileExists(atPath: $0.appending(path: "documents").path) && fm.fileExists(atPath: $0.appending(path: "system").path)
        }
    }

    /// The Kindle's USB serial (vendor 0x1949 = Amazon), the one id that survives reformatting.
    private static func kindleSerial() -> String? {
        let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        match["idVendor"] = 0x1949
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let dev = IOIteratorNext(it), dev != 0 {
            defer { IOObjectRelease(dev) }
            if let s = IORegistryEntryCreateCFProperty(dev, "kUSBSerialNumberString" as CFString, nil, 0)?.takeRetainedValue() as? String {
                return s
            }
        }
        return nil
    }

    func reloadPanels() {
        panels = host?.panels() ?? []
    }

    func forgetKindle(_ panel: PanelRecord) {
        Task {
            try? await host?.forgetPanel(id: panel.id)
            panels = host?.panels() ?? []
        }
    }

    /// New key: a fresh host identity, so every phone is unpaired and must scan a new QR.
    func newKey() {
        Task {
            do { try await host?.newKey() } catch { self.error = String(localized: "Không tạo được khoá mới: \(String(describing: error))") }
        }
    }

    private func handle(_ e: HostEvent) {
        switch e {
        case .paired:
            devices = host?.devices() ?? []
            invite = nil
        case .newKey:
            devices = []
            panels = []
            connected = []
            invite = nil
            reloadAudit()
        case .connected(let fp): connected.insert(fp)
        case .disconnected(let fp): connected.remove(fp)
        case .error(let kind, _):
            if let text = HostErrors.banner(kind) { error = text }
        case .stateChanged(let module):
            if module == "devices" {
                devices = host?.devices() ?? []
                panels = host?.panels() ?? []
            }
            if module == "icloud" { reloadIcloud() }
            // Stats fold over the whole history, so they are recomputed only while that page is open.
            if module == "focus" { Task { await reloadFocus(); if page == .stats { await reloadStats() } } }
            reloadAudit()
        case .pairRequested(let id, let device, let fp): enqueue(.pair(id: id, device: device, fp: fp))
        case .approvalRequested(let id, let device, let module, let action, let detail):
            enqueue(.approve(id: id, device: device, module: module, action: action, detail: detail))
        case .appRequested(let id, let action, let args):
            host?.answerApp(id: id, replyJson: AgentControl.reply(action, args, host: self))
        case .soundCommand(let action, let args): runSound(action, args)
        }
    }

    /// A client's `sound` command (ADR 0029); the result reaches it through the next report.
    private func runSound(_ action: String, _ json: String) {
        let args = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        switch action {
        case "play":
            if let name = args["preset"] as? String, let p = mixer.presets.first(where: { $0.name == name }) { mixer.apply(p) }
        case "stop": stopSounds()
        case "shuffle": mixer.shuffle()
        case "setMaster": if let level = args["level"] as? Double { mixer.setMaster(Float(level)) }
        case "setTick": if let on = args["on"] as? Bool { ticker.enabled = on }
        case "setHush": if let on = args["on"] as? Bool { soundHushOnBreak = on }
        default: break
        }
    }

    /// "Stop" means every sound, the tick included; "last mix" brings the tick back with the mix.
    func stopSounds() {
        if ticker.enabled || !mixer.mix.isEmpty { UserDefaults.standard.set(ticker.enabled, forKey: "lastTick") }
        mixer.stopAll()
        ticker.enabled = false
    }

    /// Mirrors the player into the core's `sound` module; skipped when nothing a client shows changed.
    private func reportSound() {
        let state: [String: Any] = [
            "playing": !mixer.mix.isEmpty,
            "preset": mixer.playingName ?? NSNull(),
            "presets": (Preset.groups[0] + mixer.userPresets).map(\.name),
            "master": (Double(mixer.master) * 100).rounded() / 100,
            "hushed": mixer.hushed,
            "tick": ticker.enabled,
            "hushOnBreak": soundHushOnBreak,
        ]
        guard let host, let data = try? JSONSerialization.data(withJSONObject: state, options: .sortedKeys),
              let json = String(data: data, encoding: .utf8), json != lastSoundReport else { return }
        lastSoundReport = json
        Task { try? await host.localCommand(module: "sound", action: "report", argsJson: json) }
    }

    private func enqueue(_ p: Prompt) {
        prompts.append(p)
        guard !showing else { return }
        showing = true
        Task { await drain() }
    }

    private func drain() async {
        while !prompts.isEmpty {
            let p = prompts.removeFirst()
            let (id, answer) = ask(p)
            host?.resolve(id: id, answer: answer)
            // Let the engine publish the outcome before the next dialog.
            await Task.yield()
        }
        showing = false
    }

    private func ask(_ p: Prompt) -> (UInt64, Bool) {
        let alert = NSAlert()
        let id: UInt64
        switch p {
        case .pair(let pid, let device, let fp):
            id = pid
            alert.messageText = String(localized: "Ghép “\(device)” với Mac này?")
            alert.informativeText = String(localized: "Chỉ ghép nếu chính bạn vừa quét lời mời trên điện thoại.\nVân tay: \(Self.groups(fp))")
            alert.addButton(withTitle: String(localized: "Ghép"))
            alert.addButton(withTitle: String(localized: "Từ chối"))
        case .approve(let pid, let device, let module, let action, let detail):
            id = pid
            alert.messageText = String(localized: "\(device) muốn \(Self.describe(module, action))")
            let note = String(localized: "Lệnh này cần bạn đồng ý trên Mac. Tự hết hạn sau 30 giây.")
            alert.informativeText = detail.map { "\($0)\n\n\(note)" } ?? note
            alert.alertStyle = .warning
            alert.addButton(withTitle: String(localized: "Cho phép"))
            alert.addButton(withTitle: String(localized: "Từ chối"))
            // The dialog takes focus from whatever was being typed in; a stray Return must not say yes.
            alert.buttons[0].keyEquivalent = ""
            alert.buttons[1].keyEquivalent = "\r"
        }
        alert.icon = NSApp.applicationIconImage
        NSApp.activate()
        return (id, alert.runModal() == .alertFirstButtonReturn)
    }

    static func describe(_ module: String, _ action: String) -> String {
        switch (module, action) {
        case ("focus", "deleteTask"): String(localized: "xoá một task")
        case ("focus", "batch"): String(localized: "xoá nhiều task")
        case ("ado", "push"): String(localized: "ghi lên Azure DevOps")
        case ("ado", "setConfig"): String(localized: "đổi kết nối Azure DevOps")
        case ("ado", "clearConfig"): String(localized: "ngắt kết nối Azure DevOps và xoá PAT")
        case ("jira", "apply"), ("jira", "retryFailed"): String(localized: "nhập ticket Jira vào Azure DevOps")
        case ("jira", "setRules"): String(localized: "đổi quy tắc ánh xạ Jira")
        case ("jira", "setConfig"): String(localized: "đổi kết nối Jira")
        case ("jira", "clearConfig"): String(localized: "ngắt kết nối Jira và xoá token")
        case ("devices", "forget"): String(localized: "gỡ một điện thoại đã ghép")
        case ("devices", "forgetPanel"): String(localized: "gỡ một Kindle")
        case ("devices", "newKey"): String(localized: "tạo khoá mới và gỡ mọi thiết bị")
        case ("app", "addKindle"): String(localized: "thêm một Kindle")
        default: String(localized: "chạy \(module).\(action)")
        }
    }

    /// First 8 bytes of the fingerprint in groups of 4 hex characters.
    static func groups(_ fp: String) -> String {
        let head = Array(fp.prefix(16))
        return stride(from: 0, to: head.count, by: 4).map { String(head[$0..<min($0 + 4, head.count)]) }.joined(separator: " ")
    }

    /// QR with the app icon in the middle; level H survives the ~30% the logo covers.
    static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "H"
        guard let out = f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .none
        rep.draw(in: NSRect(origin: .zero, size: rep.size))
        if let logo = AppIconStyle.current.image {
            let side = rep.size.width * 0.22
            let box = NSRect(x: (rep.size.width - side) / 2, y: (rep.size.height - side) / 2, width: side, height: side)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: box.insetBy(dx: -side * 0.08, dy: -side * 0.08), xRadius: side * 0.22, yRadius: side * 0.22).fill()
            NSGraphicsContext.current?.imageInterpolation = .high
            logo.draw(in: box)
        }
        img.unlockFocus()
        return img
    }
}

private final class Bridge: HostListener, @unchecked Sendable {
    let send: @Sendable (HostEvent) -> Void
    init(_ send: @escaping @Sendable (HostEvent) -> Void) { self.send = send }
    func onEvent(event: HostEvent) { send(event) }
}
#endif
