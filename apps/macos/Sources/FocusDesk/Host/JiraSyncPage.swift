#if os(macOS)
import SwiftUI
import PocketHostFFI

extension JiraProgress {
    static let idle = JiraProgress(running: false, kind: nil, startedMs: 0, phase: .connecting,
                                   done: 0, total: 0, current: "", matched: 0, lines: [])
}

/// Scan Jira, pick what to write, write it, retry what failed: one page (ADR 0039).
/// Everything on it is a kept run; only the newest scan can be written.
struct JiraSyncPage: View {
    @Environment(HostModel.self) private var host
    @State private var runs: [JiraRun] = []
    /// An older run being looked at; `nil` follows the newest.
    @State private var viewing: UInt64?
    /// What the person took out of the newest scan, so a fresh scan starts with everything in.
    @State private var excluded: Set<String> = []
    @State private var picked: String?
    @State private var showsKept = false
    @State private var showsInspector = true
    /// Set from the click until the run ends, covering the moment before the first poll sees it.
    @State private var starting = false
    @State private var confirmsWrite = false
    @State private var history: HistoryTarget?
    @State private var live = JiraProgress.idle
    @State private var notice: String?

    private struct HistoryTarget: Identifiable {
        let id = UUID()
        let item: UInt64?
    }

    private var busy: Bool { starting || live.running }
    private var run: JiraRun? { viewing.flatMap { id in runs.first { $0.id == id } } ?? runs.first }
    private var tickets: [JiraTicket] { run?.tickets ?? [] }
    private var isNewest: Bool { run?.id == runs.first?.id }
    private var isPlan: Bool { run?.dryRun ?? false }
    private var canPick: Bool { isPlan && isNewest && !busy }

    private var writable: [JiraTicket] { tickets.filter { $0.outcome == .created || $0.outcome == .updated } }
    private var kept: [JiraTicket] { tickets.filter { $0.outcome == .skipped } }
    private var failed: [JiraTicket] { tickets.filter { $0.outcome == .failed } }
    private var current: JiraTicket? { busy ? nil : tickets.first { $0.key == picked }.map(asPlanned) }
    private var chosen: [JiraTicket] { writable.filter { !excluded.contains($0.key) } }

    var body: some View {
        VStack(spacing: 0) {
            PageTabs()
            card.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 6)
            if busy { liveList } else { list }
        }
        .navigationTitle("Jira")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .task(id: host.jiraConnected) { reload() }
        .task { await watch() }
        .task(id: host.jiraScanWanted) {
            guard host.jiraScanWanted else { return }
            host.jiraScanWanted = false
            // Unstructured: clearing the flag cancels this task, not the scan.
            Task { await start { await host.jiraDryRun() } }
        }
        .task(id: host.demoSheet) {
            if host.demoSheet == "history" { history = HistoryTarget(item: nil) }
            if host.demoSheet == "import" { host.jiraScanWanted = true }
        }
        .onChange(of: runs.first?.id) { excluded = []; viewing = nil }
        .onChange(of: run?.id) { showsKept = false; picked = (failed + writable).first?.key }
        .onChange(of: picked) { old, new in if old != nil, new != nil { showsInspector = true } }
        .inspector(isPresented: $showsInspector) { inspector }
        .alert("Không chạy được", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("Đóng", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .confirmationDialog("Ghi \(chosen.count) issue lên ADO?", isPresented: $confirmsWrite) {
            Button("Ghi lên ADO") {
                let keys = chosen.map(\.key)
                Task { await start { await host.jiraApply(keys) } }
            }
        } message: {
            Text("Từng issue được so lại với ADO ngay trước khi ghi. Jira không thay đổi.")
        }
        .sheet(item: $history) { JiraItemHistoryView(initial: $0.item).sheetSurface() }
    }

    private var subtitle: String {
        let j = host.jira
        let sprint = currentSprintPath(root: j.sprintRoot, anchorSprint: Int(j.anchorSprint), anchorDate: j.anchorDate)
            .split(separator: "\\").last.map(String.init) ?? ""
        guard !busy, let run else { return sprint }
        return "\(sprint) · \(JiraText.kind(run.kind)): \(viDateTime(HostModel.date(run.startedMs)))"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button("Quét lại", systemImage: "arrow.triangle.2.circlepath", action: scan)
                .labelStyle(.titleAndIcon)
                .disabled(busy)
                .help("So Jira với ADO, chưa ghi gì")
        }
        ToolbarItemGroup {
            Menu("Lịch sử chạy", systemImage: "clock.arrow.circlepath") {
                Picker("Lịch sử chạy", selection: Binding(get: { run?.id }, set: { viewing = $0 })) {
                    ForEach(runs, id: \.id) { r in Text(verbatim: runLabel(r)).tag(Optional(r.id)) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            .disabled(runs.isEmpty || busy)
            .accessibilityLabel("Lịch sử chạy")
            .help("Xem lại các lần quét và ghi trước")
            Menu("Thao tác khác", systemImage: "ellipsis") {
                Button("Lịch sử work item", systemImage: "clock") { history = HistoryTarget(item: nil) }
                Button("Xuất JSON lần chạy này", systemImage: "square.and.arrow.down") { if let run { export(run) } }
                    .disabled(run == nil || busy)
                Button("Sửa mapping ở trang Nguồn", systemImage: "externaldrive") { host.page = .sources }
            }
            .accessibilityLabel("Thao tác khác")
            Button("Chi tiết", systemImage: "sidebar.right") { showsInspector.toggle() }
                .help("Xem đầy đủ một issue")
        }
    }

    private func runLabel(_ r: JiraRun) -> String {
        let result = r.error.map(HostErrors.text) ?? JiraText.summary(r.tickets)
        return "\(viDateTime(HostModel.date(r.startedMs))) · \(JiraText.kind(r.kind)) · \(result)"
    }

    // MARK: Status card

    @ViewBuilder private var card: some View {
        if busy {
            running
        } else if let run {
            if let e = run.error {
                StatusCard(symbol: "exclamationmark.triangle.fill",
                           title: run.dryRun ? String(localized: "Không quét được") : String(localized: "Không ghi được"),
                           detail: JiraText.failure(e, run.detail)) {
                    if !isNewest { backToNewest }
                    if JiraText.fixedInSettings(e) {
                        PrimaryButton(title: "Mở trang Nguồn", icon: "externaldrive") { host.page = .sources }
                    }
                }
            } else if isPlan {
                StatusCard(number: "\(writable.count)",
                           title: writable.isEmpty ? String(localized: "issue cần ghi, Jira và ADO đã khớp") : String(localized: "issue cần ghi lên ADO"),
                           detail: planDetail(run)) {
                    if !isNewest {
                        backToNewest
                    } else {
                        if !failed.isEmpty { retry(run).buttonStyle(.bordered) }
                        if !writable.isEmpty {
                            PrimaryButton(title: chosen.isEmpty ? "Chưa chọn issue" : "Ghi \(chosen.count) issue lên ADO",
                                          icon: "square.and.arrow.up") { confirmsWrite = true }
                                .disabled(chosen.isEmpty)
                        }
                    }
                }
            } else {
                StatusCard(number: "\(tickets.count - failed.count)/\(tickets.count)",
                           title: failed.isEmpty ? String(localized: "issue đã ghi lên ADO") : String(localized: "issue đã ghi, \(failed.count) hỏng"),
                           detail: writtenDetail(run)) {
                    if !isNewest { backToNewest }
                    if isNewest, !failed.isEmpty {
                        PrimaryButton(title: "Thử lại \(failed.count) issue hỏng", icon: "arrow.counterclockwise") { retryFailed(run) }
                    }
                }
            }
        } else {
            StatusCard(number: "0", title: String(localized: "Chưa quét lần nào"),
                       detail: String(localized: "Quét chỉ đọc Jira và ADO, chưa ghi gì.")) {
                PrimaryButton(title: "Quét Jira", icon: "arrow.triangle.2.circlepath", action: scan)
            }
        }
    }

    private var running: some View {
        StatusCard(number: live.phase == .connecting ? "0" : "\(live.done)/\(live.total)", title: step, detail: live.current,
                   since: live.running ? HostModel.date(live.startedMs) : nil,
                   fraction: live.phase == .connecting ? nil : Double(live.done) / Double(max(live.total, 1)), runs: true) {
            Button("Dừng", systemImage: "stop.fill") { host.jiraCancel() }.disabled(!live.running)
        }
    }

    private var step: String {
        switch live.phase {
        case .connecting: String(localized: "Đang kết nối và đọc issue từ Jira…")
        case .comparing: String(localized: "Đang so từng issue với ADO…")
        case .writing: String(localized: "Đang ghi lên ADO…")
        }
    }

    private var backToNewest: some View { Button("Về lần mới nhất") { viewing = nil } }

    private func retry(_ run: JiraRun) -> some View {
        Button("Thử lại \(failed.count) issue hỏng", systemImage: "arrow.counterclockwise") { retryFailed(run) }
    }

    private func planDetail(_ run: JiraRun) -> String {
        if run.cancelled { return String(localized: "Đã dừng giữa chừng nên mới so được một phần") }
        var parts = tickets.isEmpty ? [] : [JiraText.summary(tickets)]
        if run.matched > 0 { parts.append(String(localized: "\(run.matched) đã khớp")) }
        return parts.isEmpty ? String(localized: "Không có issue nào được giao") : parts.joined(separator: " · ")
    }

    private func writtenDetail(_ run: JiraRun) -> String {
        if run.cancelled { return String(localized: "Đã dừng giữa chừng: các issue còn lại chưa được ghi.") }
        let late = tickets.filter { JiraText.failedComments($0) > 0 }
        if late.count == 1 { return String(localized: "Comment của \(late[0].jiraKey) chưa sang ADO") }
        if !late.isEmpty { return String(localized: "Comment của \(late.count) issue chưa sang ADO") }
        if writable.isEmpty, let e = failed.first?.error { return HostErrors.text(e) }
        return JiraText.summary(writable + kept)
    }

    // MARK: Lists

    private var list: some View {
        List(selection: $picked) {
            if !failed.isEmpty {
                Section { rows(failed) } header: { header("Hỏng", failed.count) }
            }
            if !writable.isEmpty {
                Section { rows(writable) } header: {
                    HStack(spacing: 10) {
                        if canPick { pickAll }
                        header(isPlan ? "Cần ghi" : "Đã ghi", writable.count)
                        Spacer()
                        if canPick, chosen.count < writable.count { Text("\(chosen.count) đã chọn") }
                    }
                }
            }
            if !kept.isEmpty {
                Section {
                    if showsKept { rows(kept) }
                } header: {
                    Button { withAnimation(.snappy) { showsKept.toggle() } } label: {
                        Label { header(keptTitle, kept.count) } icon: { Image(systemName: showsKept ? "chevron.down" : "chevron.right") }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .overlay { if tickets.isEmpty { empty } }
    }

    private var keptTitle: LocalizedStringKey {
        kept.allSatisfy { $0.notes.contains { $0.code == "doneOnAdo" } } ? "Giữ nguyên vì đã Done trên ADO" : "Giữ nguyên trên ADO"
    }

    @ViewBuilder private var empty: some View {
        if let run, run.error != nil {
            if isNewest, let last = runs.first(where: { $0.dryRun && $0.error == nil }) {
                ContentUnavailableView {
                    Label("Kết quả lần quét trước vẫn còn", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(verbatim: "\(viDateTime(HostModel.date(last.startedMs))) · \(JiraText.summary(last.tickets))")
                } actions: {
                    Button("Xem kết quả đó") { viewing = last.id }
                }
            }
        } else if run == nil {
            ContentUnavailableView("Issue cần ghi sẽ hiện ở đây", systemImage: "arrow.triangle.branch",
                                   description: Text("Quét để so các issue được giao cho bạn với ADO, rồi chọn issue muốn ghi."))
        } else {
            ContentUnavailableView("Không có gì cần ghi", systemImage: "checkmark.circle",
                                   description: Text("Quét lại khi Jira có thay đổi."))
        }
    }

    private func header(_ title: LocalizedStringKey, _ count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Text(verbatim: "\(count)").fontWeight(.regular).monospacedDigit()
        }
    }

    private var pickAll: some View {
        // `sources:` is what gives the native checkbox its mixed state.
        Toggle(sources: writable.map(pick), isOn: \.self) { Text("Chọn tất cả") }
            .labelsHidden().toggleStyle(.checkbox).tint(Color.fg2)
    }

    /// A scan creates nothing, so it reports a parent as missing even when this same write creates it.
    private func asPlanned(_ t: JiraTicket) -> JiraTicket {
        guard isPlan, tickets.contains(where: { $0.jiraKey == t.parentKey && $0.outcome == .created && !excluded.contains($0.key) })
        else { return t }
        var t = t
        t.notes.removeAll { $0.code == "parentMissing" }
        return t
    }

    private func pick(_ t: JiraTicket) -> Binding<Bool> {
        Binding(get: { !excluded.contains(t.key) },
                set: { on in if on { excluded.remove(t.key) } else { excluded.insert(t.key) } })
    }

    private func rows(_ tickets: [JiraTicket]) -> some View {
        ForEach(Array(JiraText.grouped(tickets).enumerated()), id: \.offset) { _, line in
            switch line {
            case .ticket(let t, let indented):
                JiraTicketLine(ticket: asPlanned(t), planned: isPlan, pick: canPick && t.outcome != .failed && t.outcome != .skipped ? pick(t) : nil)
                    .padding(.leading, indented ? 26 : 0)
                    .tag(t.key)
            case .orphanParent(let key):
                Label("\(key) là issue cha, không có trong danh sách này", systemImage: "arrow.turn.down.right")
                    .font(.caption).foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
    }

    /// Issues as the core reaches them, newest on top.
    private var liveList: some View {
        List(Array(live.lines.enumerated().reversed()), id: \.offset) { _, line in
            HStack(spacing: 10) {
                Image(systemName: JiraText.symbol(line.outcome, planned: live.phase != .writing))
                    .foregroundStyle(line.outcome == .failed ? Color.accent : Color.fg2)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).lineLimit(1)
                    Text(verbatim: line.jiraKey).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(JiraText.outcome(line.outcome, planned: live.phase != .writing)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        }
        .overlay {
            if live.lines.isEmpty {
                ContentUnavailableView("Chưa thấy issue nào khác ADO", systemImage: "magnifyingglass",
                                       description: Text("Issue cần ghi sẽ hiện ở đây ngay khi so xong."))
            }
        }
    }

    private var inspector: some View {
        Group {
            if let t = current {
                JiraTicketDetail(ticket: t, planned: isPlan) { history = HistoryTarget(item: $0) }.id(t.key)
            } else {
                ContentUnavailableView("Chưa chọn issue nào", systemImage: "sidebar.right",
                                       description: Text("Các trường sẽ ghi và ghi chú hiện ở đây."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .pageSurface()
        .inspectorColumnWidth(min: 240, ideal: 300)
    }

    // MARK: Runs

    private func scan() { Task { await start { await host.jiraDryRun() } } }

    private func retryFailed(_ run: JiraRun) { Task { await start { await host.jiraRetryFailed(run.id) } } }

    private func reload() {
        runs = host.jiraRuns()
        if picked == nil { picked = (failed + writable).first?.key }
    }

    /// The core owns the run, so this also shows one started by an agent, or before the person left
    /// this page and came back.
    private func watch() async {
        while !Task.isCancelled {
            let now = host.jiraProgress()
            let ended = !now.running && (live.running || now.startedMs != live.startedMs)
            if now != live { live = now }
            if ended { reload() }
            try? await Task.sleep(for: .milliseconds(now.running ? 300 : 1000))
        }
    }

    private func start(_ work: () async -> JiraApplyResult) async {
        guard !busy else { return }
        starting = true
        let result = await work()
        live = host.jiraProgress()
        starting = false
        reload()
        if result.runId == 0 {
            notice = result.results.first?.error.map(HostErrors.text) ?? String(localized: "Không có gì để chạy.")
        }
    }

    private func export(_ run: JiraRun) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(JiraRunExport(run)) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "jira-run-\(run.id).json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// One number, what it counts, and the one button that matters.
private struct StatusCard<Actions: View>: View {
    var number: String?
    var symbol: String?
    let title: String
    let detail: String
    var since: Date?
    var fraction: Double?
    /// Draws the bar; without a `fraction` it only shows that something is going on.
    var runs = false
    @ViewBuilder let actions: Actions

    init(number: String? = nil, symbol: String? = nil, title: String, detail: String, since: Date? = nil,
         fraction: Double? = nil, runs: Bool = false, @ViewBuilder actions: () -> Actions) {
        (self.number, self.symbol, self.title, self.detail) = (number, symbol, title, detail)
        (self.since, self.fraction, self.runs) = (since, fraction, runs)
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { figure; words.fixedSize(horizontal: true, vertical: false); Spacer(minLength: 0); buttons }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 18) { figure; words }
                    buttons
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if runs {
                if let fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
            }
        }
        .card(padding: 18)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var figure: some View {
        if let number {
            Text(number).font(.app(44, .light)).monospacedDigit().lineLimit(1).fixedSize()
        } else if let symbol {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(Color.accent)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold))
            HStack(spacing: 6) {
                if let since {
                    Text(since, style: .timer).monospacedDigit().accessibilityLabel("Thời gian đã chạy")
                }
                Text(detail)
            }
            .foregroundStyle(Color.fg2)
        }
    }

    private var buttons: some View { HStack(spacing: 10) { actions }.controlSize(.large).fixedSize() }
}

private struct JiraTicketLine: View {
    let ticket: JiraTicket
    let planned: Bool
    /// Only the newest scan offers a choice.
    let pick: Binding<Bool>?

    var body: some View {
        HStack(spacing: 10) {
            if let pick {
                Toggle("Ghi \(ticket.jiraKey)", isOn: pick).labelsHidden().toggleStyle(.checkbox).tint(Color.fg2)
            } else {
                Image(systemName: JiraText.symbol(ticket.outcome, planned: planned))
                    .foregroundStyle(ticket.outcome == .failed ? Color.accent : Color.fg2)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { name.fixedSize(); Spacer(minLength: 0); change(named: true) }
                HStack(spacing: 16) { name; Spacer(minLength: 0); change(named: false) }
            }
            .opacity(pick?.wrappedValue == false ? 0.5 : 1)
        }
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityElement(children: .contain)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ticket.title.isEmpty ? ticket.jiraKey : ticket.title)
            HStack(spacing: 6) {
                Text(verbatim: ([ticket.jiraKey] + (ticket.adoId.map { ["#\($0)"] } ?? [])).joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if planned, let note = ticket.notes.lazy.compactMap(JiraText.brief).first { Text(note) }
            }
            .font(.caption)
        }
    }

    private func change(named: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            switch ticket.outcome {
            case .created: Text(planned ? "Tạo \(kind) mới" : "Đã tạo \(kind)")
            case .updated:
                if let c = JiraText.headline(ticket) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if named { Text(JiraText.field(c.name)).foregroundStyle(.secondary) }
                        // A description or a title is too long for a row; naming it is enough.
                        if ["description", "title", "parent"].contains(c.name) {
                            if !named { Text(JiraText.field(c.name)) }
                        } else {
                            JiraChangeText(change: c).fixedSize()
                        }
                    }
                }
            case .failed: Text("Hỏng")
            case .skipped: EmptyView()
            }
            extra.font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1).fixedSize()
    }

    @ViewBuilder private var extra: some View {
        let comments = JiraText.failedComments(ticket)
        if comments > 0 {
            Label("\(comments) comment chưa sang", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.accent)
        } else if let e = ticket.error {
            Text(HostErrors.text(e))
        } else if ticket.outcome == .created {
            Text("\(ticket.changes.count) trường")
        } else if ticket.outcome == .updated, ticket.changes.count > 1 {
            Text("và \(ticket.changes.count - 1) trường khác")
        }
    }

    private var kind: String { ticket.workItemType == "Product Backlog Item" ? "PBI" : ticket.workItemType }
}

/// `JiraRun` is a BoltFFI class wrapper, not `Codable`; this plain struct mirrors its shape for
/// the "Export JSON" button.
private struct JiraRunExport: Encodable {
    struct Call: Encodable {
        let method, url: String
        let status: UInt32?
        let request, response: String?
        let retries: UInt32
        let durationMs: UInt64
        let error: String?
    }
    struct Change: Encodable { let name, from, to: String }
    struct Note: Encodable { let code: String; let args: [String] }
    struct Ticket: Encodable {
        let key, jiraKey, title, outcome, workItemType: String
        let adoId: UInt64?
        let error: String?
        let detail: String?
        let changes: [Change]
        let notes: [Note]
        let calls: [Call]
    }
    let id: UInt64
    let startedMs: Int64
    let durationMs: UInt64
    let kind: String
    let dryRun: Bool
    let cancelled: Bool
    let error: String?
    let detail: String?
    let tickets: [Ticket]

    init(_ run: JiraRun) {
        id = run.id
        startedMs = run.startedMs
        durationMs = run.durationMs
        kind = String(describing: run.kind)
        dryRun = run.dryRun
        cancelled = run.cancelled
        error = run.error.map { String(describing: $0) }
        detail = run.detail
        tickets = run.tickets.map { t in
            Ticket(
                key: t.key, jiraKey: t.jiraKey, title: t.title, outcome: String(describing: t.outcome),
                workItemType: t.workItemType, adoId: t.adoId, error: t.error.map { String(describing: $0) },
                detail: t.detail,
                changes: t.changes.map { Change(name: $0.name, from: $0.from, to: $0.to) },
                notes: t.notes.map { Note(code: $0.code, args: $0.args) },
                calls: t.calls.map { c in
                    Call(method: c.method, url: c.url, status: c.status, request: c.request,
                         response: c.response, retries: c.retries, durationMs: c.durationMs, error: c.error)
                }
            )
        }
    }
}
#endif
