#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Lịch sử mọi lần "Nhập từ Jira" — Dry Run, Retry Failed, và log từng lời gọi HTTP mỗi ticket
/// (ADR 0027). Việc ghi thật vẫn ở `JiraImportSheet`; trang này chỉ xem lại và các thao tác sâu.
struct JiraSyncPage: View {
    @Environment(HostModel.self) private var host
    @State private var runs: [JiraRun] = []
    @State private var selectedId: UInt64?
    @State private var busy = false
    @State private var showsMappings = false
    @State private var showsHistory = false
    @State private var progress = JiraProgress(done: 0, total: 0, running: false)
    @State private var notice: String?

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
        .task(id: host.demoSheet) {
            showsMappings = host.demoSheet == "mappings"
            showsHistory = host.demoSheet == "history"
        }
        .alert("Không chạy được", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("Đóng", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .sheet(isPresented: $showsMappings) { JiraMappingsView() }
        .sheet(isPresented: $showsHistory) { JiraItemHistoryView() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Dò trước (Dry Run)", systemImage: "eye") { Task { await dryRun() } }
                .disabled(busy)
            Button("Mappings", systemImage: "arrow.left.arrow.right") { showsMappings = true }
            Button("Lịch sử 1 work item", systemImage: "clock.arrow.circlepath") { showsHistory = true }
        }
    }

    private var runList: some View {
        List(selection: $selectedId) {
            if runs.isEmpty {
                Text("Chưa có lần nhập nào").foregroundStyle(.secondary)
            }
            ForEach(runs, id: \.id) { run in
                runRow(run).tag(run.id)
            }
        }
        .listStyle(.sidebar)
        .frame(width: 260)
        .onChange(of: runs) { _, rs in if selectedId == nil { selectedId = rs.first?.id } }
    }

    private func runRow(_ run: JiraRun) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(kindTitle(run.kind), systemImage: kindIcon(run.kind))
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

    private func kindTitle(_ k: JiraRunKind) -> String {
        switch k {
        case .sync: String(localized: "Đồng bộ")
        case .dryRun: String(localized: "Dry Run")
        case .retry: String(localized: "Thử lại")
        }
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
        return parts.isEmpty ? String(localized: "Không có thay đổi") : parts.joined(separator: " · ")
    }

    @ViewBuilder private var detail: some View {
        if let run = selected {
            runDetail(run)
        } else {
            ContentUnavailableView("Chọn một lần chạy", systemImage: "list.bullet.rectangle",
                                   description: Text("Chạy Dry Run hoặc nhập từ Jira ở Tasks để xem lịch sử tại đây."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func runDetail(_ run: JiraRun) -> some View {
        let failedKeys = run.tickets.filter { $0.outcome == .failed }.map(\.key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lần chạy #\(run.id)").font(.title3.weight(.semibold))
                    Text("\(viDateTime(Date(timeIntervalSince1970: Double(run.startedMs) / 1000))) · \(Self.duration(run.durationMs)) · \(run.tickets.count) issue")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if busy {
                    Button("Dừng") { host.jiraCancel() }
                }
                if !failedKeys.isEmpty {
                    Button(busy ? "Đang thử lại…" : "Thử lại \(failedKeys.count) ticket hỏng") {
                        Task { await retry(run) }
                    }
                    .disabled(busy)
                }
                Button("Xuất JSON") { export(run) }
            }
            .padding(16)
            if busy {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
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
            banner(String(localized: "Dry Run: không có gì được gửi lên ADO."), icon: "eye", tint: .secondary)
        }
        if let e = run.error {
            let extra = run.detail.flatMap { $0.isEmpty ? nil : ": \($0)" } ?? ""
            banner(HostErrors.text(e) + extra, icon: "exclamationmark.triangle", tint: Color.accent)
        }
        if run.cancelled {
            banner(String(localized: "Đã dừng giữa chừng: các issue còn lại chưa được ghi."), icon: "stop.circle", tint: Color.accent)
        }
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
                outcomeBadge(t.outcome)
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
            }
        }
        .font(.caption)
    }

    private func outcomeBadge(_ o: JiraOutcome) -> some View {
        let (text, color): (String, Color) = switch o {
        case .created: (String(localized: "Tạo"), .positive)
        case .updated: (String(localized: "Cập nhật"), .positive)
        case .skipped: (String(localized: "Bỏ qua"), .fg3)
        case .failed: (String(localized: "Hỏng"), .accent)
        }
        return Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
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
        if let id = selectedId, !runs.contains(where: { $0.id == id }) { selectedId = runs.first?.id }
    }

    /// Polls the core's counter while a run is in flight; `work` is the run itself.
    private func tracking(_ work: () async -> JiraApplyResult) async {
        busy = true
        notice = nil
        progress = JiraProgress(done: 0, total: 0, running: true)
        let poll = Task {
            while !Task.isCancelled {
                progress = host.jiraProgress()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        let result = await work()
        poll.cancel()
        busy = false
        reload()
        if result.runId != 0 { selectedId = result.runId }
        if result.results.isEmpty, result.runId == 0 { notice = String(localized: "Không có gì để chạy.") }
    }

    private func dryRun() async {
        await tracking {
            do {
                let keys = try await host.jiraPreview().filter { $0.action != .held }.map(\.key)
                return await host.jiraApply(keys, dryRun: true)
            } catch {
                notice = HostErrors.text(error, jira: true)
                return JiraApplyResult(runId: 0, results: [])
            }
        }
    }

    private func retry(_ run: JiraRun) async {
        await tracking { await host.jiraRetryFailed(run.id) }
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
