#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Lịch sử mọi lần "Nhập từ Jira" — Dry Run, Retry Failed, và log từng lời gọi HTTP mỗi ticket
/// (ADR 0027). Việc ghi thật vẫn ở `JiraImportSheet`; nút Sync ở đây mở đúng bảng đó.
struct JiraSyncPage: View {
    @Environment(HostModel.self) private var host
    @State private var runs: [JiraRun] = []
    @State private var selectedId: UInt64?
    /// Set from the click until the run ends, covering the moment before the first poll sees it.
    @State private var starting = false
    @State private var history: HistoryTarget?
    @State private var syncing = false
    @State private var confirmsApply = false
    @State private var live = JiraProgress.idle
    @State private var notice: String?

    /// Run ids start at 1, so 0 is free for the row of the run in flight.
    private static let liveId: UInt64 = 0

    private struct HistoryTarget: Identifiable {
        let id = UUID()
        let item: UInt64?
    }

    private var busy: Bool { starting || live.running }
    private var selected: JiraRun? { runs.first { $0.id == selectedId } }

    var body: some View {
        HStack(spacing: 0) {
            runList
            Divider()
            detail
        }
        .navigationTitle("Jira")
        .toolbar { toolbar }
        .task(id: host.jiraConnected) { reload() }
        .task { await watch() }
        .task(id: host.demoSheet) {
            if host.demoSheet == "history" { history = HistoryTarget(item: nil) }
        }
        .alert("Không chạy được", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("Đóng", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .sheet(isPresented: $syncing) { JiraImportSheet() }
        .sheet(item: $history) { JiraItemHistoryView(initial: $0.item) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Dry Run", systemImage: "eye") { Task { await start { await host.jiraDryRun() } } }
                .disabled(busy)
                .help("Dry Run: dò thử, không ghi gì lên ADO")
            Button("Sync", systemImage: "arrow.triangle.2.circlepath") { syncing = true }
                .disabled(busy)
                .help("Sync: xem trước rồi ghi lên ADO")
        }
    }

    private var runList: some View {
        List(selection: $selectedId) {
            if live.running {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Đang chạy \(JiraText.kind(live.kind))", systemImage: "circle.dotted")
                        .font(.callout.weight(.medium))
                    // One shape in both phases: a sidebar row keeps the height it was first given.
                    ProgressView(value: Double(live.done), total: Double(max(live.total, 1)))
                    Text(live.total > 0 ? "\(live.done)/\(live.total) issue" : "Đang kết nối…")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .tag(Self.liveId)
            } else if runs.isEmpty {
                Text("Chưa có lần nhập nào").foregroundStyle(.secondary)
            }
            ForEach(runs, id: \.id) { run in
                runRow(run).tag(run.id)
            }
        }
        .listStyle(.sidebar)
        // The finished run takes the live row's place and would keep its shorter height, clipped.
        .id(live.running)
        .frame(width: 260)
        .onChange(of: runs) { _, rs in if selectedId == nil { selectedId = rs.first?.id } }
    }

    private func runRow(_ run: JiraRun) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(JiraText.kind(run.kind), systemImage: kindIcon(run.kind))
                    .font(.callout.weight(.medium))
                Spacer()
                Text("#\(run.id)").font(.caption).foregroundStyle(.secondary)
            }
            Text(viDateTime(Date(timeIntervalSince1970: Double(run.startedMs) / 1000)))
                .font(.caption).foregroundStyle(.secondary)
            Text(outcomeSummary(run))
                .font(.caption)
            if run.cancelled {
                Text("Đã dừng giữa chừng").font(.caption2).foregroundStyle(Color.accent)
            } else if let e = run.error {
                Text(HostErrors.text(e)).font(.caption2).foregroundStyle(Color.accent).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func kindIcon(_ k: JiraRunKind) -> String {
        switch k {
        case .sync: "arrow.triangle.2.circlepath"
        case .dryRun: "eye"
        case .retry: "arrow.counterclockwise"
        }
    }

    private func outcomeSummary(_ run: JiraRun) -> String {
        let created = run.tickets.filter { $0.outcome == .created }.count
        let updated = run.tickets.filter { $0.outcome == .updated }.count
        let skipped = run.tickets.filter { $0.outcome == .skipped }.count
        let failed = run.tickets.filter { $0.outcome == .failed }.count
        var parts: [String] = []
        if created > 0 { parts.append(String(localized: "\(created) tạo")) }
        if updated > 0 { parts.append(String(localized: "\(updated) cập nhật")) }
        if skipped > 0 { parts.append(String(localized: "\(skipped) bỏ qua")) }
        if failed > 0 { parts.append(String(localized: "\(failed) hỏng")) }
        if parts.isEmpty { return String(localized: "Không có thay đổi") }
        let all = parts.joined(separator: " · ")
        return run.dryRun ? String(localized: "Sẽ ghi: \(all)") : all
    }

    @ViewBuilder private var detail: some View {
        if selectedId == Self.liveId, live.running {
            JiraLiveView(progress: live)
        } else if let run = selected {
            runDetail(run)
        } else {
            ContentUnavailableView("Chọn một lần chạy", systemImage: "list.bullet.rectangle",
                                   description: Text("Chạy Dry Run hoặc Sync để xem lịch sử tại đây."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func runDetail(_ run: JiraRun) -> some View {
        let failedKeys = run.tickets.filter { $0.outcome == .failed }.map(\.key)
        // Only the newest run: an older plan may no longer be what the person means to write.
        let plannedKeys = run.dryRun && run.id == runs.first?.id
            ? run.tickets.filter { $0.outcome == .created || $0.outcome == .updated }.map(\.key) : []
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lần chạy #\(run.id)").font(.title3.weight(.semibold))
                    Text("\(viDateTime(Date(timeIntervalSince1970: Double(run.startedMs) / 1000))) · \(Self.duration(run.durationMs)) · \(run.tickets.count) issue")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !failedKeys.isEmpty {
                    Button(busy ? "Đang thử lại…" : "Thử lại \(failedKeys.count) ticket hỏng") {
                        Task { await start { await host.jiraRetryFailed(run.id) } }
                    }
                    .disabled(busy)
                }
                Button("Xuất JSON") { export(run) }
                if !plannedKeys.isEmpty {
                    Button("Ghi \(plannedKeys.count) mục lên ADO", systemImage: "square.and.arrow.up") { confirmsApply = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                        .confirmationDialog("Ghi \(plannedKeys.count) mục lên ADO?", isPresented: $confirmsApply) {
                            Button("Ghi lên ADO") { Task { await start { await host.jiraApply(plannedKeys) } } }
                        } message: {
                            Text("Các issue này được so lại với ADO ngay trước khi ghi, nên giá trị ghi là bản mới nhất.")
                        }
                }
            }
            .padding(16)
            banners(run)
            stats(run)
            Divider()
            if run.tickets.isEmpty {
                ContentUnavailableView("Không có ticket nào", systemImage: "tray",
                                       description: Text(run.error == nil ? "Lần chạy này không có gì để ghi." : "Lần chạy dừng trước khi đọc issue nào."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(JiraText.grouped(run.tickets).enumerated()), id: \.offset) { _, line in
                        switch line {
                        case .ticket(let t, let indented):
                            ticketRow(t, dryRun: run.dryRun).padding(.leading, indented ? 22 : 0)
                        case .orphanParent(let key):
                            Label("\(key) · cha không có trong lần chạy này", systemImage: "arrow.turn.down.right")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private static func duration(_ ms: UInt64) -> String {
        ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }

    @ViewBuilder private func banners(_ run: JiraRun) -> some View {
        if run.dryRun {
            banner(dryRunSummary(run), icon: "eye", tint: .secondary)
        }
        if let e = run.error {
            let extra = run.detail.flatMap { $0.isEmpty ? nil : ": \($0)" } ?? ""
            banner(HostErrors.text(e) + extra, icon: "exclamationmark.triangle", tint: Color.accent)
        }
        if run.cancelled {
            banner(String(localized: "Đã dừng giữa chừng: các issue còn lại chưa được ghi."), icon: "stop.circle", tint: Color.accent)
        }
    }

    private func dryRunSummary(_ run: JiraRun) -> String {
        let nothing = String(localized: "Dry Run: chưa ghi gì lên ADO.")
        guard run.matched > 0 else { return nothing }
        return nothing + " " + String(localized: "\(run.matched) issue khác đã khớp ADO nên không liệt kê.")
    }

    private func banner(_ text: String, icon: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.callout).foregroundStyle(tint)
            .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func stats(_ run: JiraRun) -> some View {
        let n = { (o: JiraOutcome) in run.tickets.filter { $0.outcome == o }.count }
        return HStack(spacing: 10) {
            stat(run.dryRun ? "Sẽ tạo" : "Tạo", n(.created), .positive)
            stat(run.dryRun ? "Sẽ cập nhật" : "Cập nhật", n(.updated), .positive)
            stat("Bỏ qua", n(.skipped), .fg3)
            stat("Hỏng", n(.failed), Color.accent)
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func stat(_ title: LocalizedStringKey, _ count: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)").font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(count == 0 ? Color.fg3 : tint)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func ticketRow(_ t: JiraTicket, dryRun: Bool) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                links(t)
                if let e = t.error {
                    Label(HostErrors.text(e), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Color.accent)
                    if let d = t.detail, !d.isEmpty {
                        Text(d).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
                ForEach(Array(t.notes.enumerated()), id: \.offset) { _, n in
                    Label(JiraText.note(n), systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
                if t.changes.isEmpty {
                    if t.outcome != .failed {
                        Text("Không ghi gì lên ADO.").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(dryRun ? "Sẽ ghi" : "Đã ghi").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                        ForEach(t.changes, id: \.name) { c in
                            GridRow {
                                Text(JiraText.field(c.name)).foregroundStyle(.secondary)
                                Text(c.from.isEmpty ? JiraText.display(c.name, c.to) : "\(JiraText.display(c.name, c.from)) → \(JiraText.display(c.name, c.to))").lineLimit(2)
                            }
                        }
                    }
                    .font(.callout)
                }
                if t.calls.isEmpty {
                    Text("Không có lời gọi HTTP nào ghi lại").font(.caption).foregroundStyle(.secondary)
                } else {
                    DisclosureGroup("\(t.calls.count) lời gọi") {
                        ForEach(Array(t.calls.enumerated()), id: \.offset) { _, call in
                            callRow(call)
                        }
                    }
                    .font(.caption)
                }
            }
            .padding(.vertical, 4)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                JiraOutcomeBadge(outcome: t.outcome, planned: dryRun)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title.isEmpty ? t.jiraKey : t.title)
                    Text("\(t.jiraKey) · \(t.workItemType)\(t.adoId.map { " · #\($0)" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func links(_ t: JiraTicket) -> some View {
        HStack(spacing: 14) {
            if let url = JiraText.jiraURL(site: host.jira.site, key: t.jiraKey) {
                Link("Mở \(t.jiraKey) trên Jira", destination: url)
            }
            if let id = t.adoId, let url = JiraText.adoURL(host.ado, id: id) {
                Link("Mở #\(id) trên ADO", destination: url)
                Button("Xem lịch sử #\(String(id))") { history = HistoryTarget(item: id) }.buttonStyle(.link)
            }
        }
        .font(.caption)
    }

    private func callRow(_ call: JiraCall) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(call.method) \(call.url)").font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(call.status.map(String.init) ?? String(localized: "không gửi")).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(call.durationMs) ms · \(call.retries) lần thử lại")
                .font(.caption2).foregroundStyle(.secondary)
            if let error = call.error {
                Text(error).font(.caption2).foregroundStyle(Color.accent).lineLimit(3)
            }
            if call.request != nil || call.response != nil {
                DisclosureGroup("Chi tiết") {
                    if let request = call.request {
                        Text("Gửi").font(.caption2.weight(.semibold))
                        Text(request).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                    if let response = call.response {
                        Text("Nhận").font(.caption2.weight(.semibold))
                        Text(response).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
                .font(.caption2)
            }
        }
        .padding(.leading, 12).padding(.vertical, 2)
    }

    private func reload() {
        runs = host.jiraRuns()
        if live.running, selectedId == Self.liveId { return }
        if !runs.contains(where: { $0.id == selectedId }) { selectedId = runs.first?.id }
    }

    /// The core owns the run, so this also shows one started from the import sheet, by an agent, or
    /// before the person left this page and came back.
    private func watch() async {
        while !Task.isCancelled {
            let now = host.jiraProgress()
            let started = now.running && !live.running
            let ended = !now.running && (live.running || now.startedMs != live.startedMs)
            if now != live { live = now }
            if started { selectedId = Self.liveId }
            if ended { reload() }
            try? await Task.sleep(for: .milliseconds(now.running ? 300 : 1000))
        }
    }

    private func start(_ work: () async -> JiraApplyResult) async {
        starting = true
        let result = await work()
        starting = false
        reload()
        if result.runId != 0 {
            selectedId = result.runId
        } else {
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
