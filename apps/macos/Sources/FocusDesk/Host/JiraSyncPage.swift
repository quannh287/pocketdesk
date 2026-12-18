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

    private var selected: JiraRun? { runs.first { $0.id == selectedId } }

    var body: some View {
        HStack(spacing: 0) {
            runList
            Divider()
            detail
        }
        .navigationTitle("Jira")
        .toolbar { toolbar }
        .task { reload() }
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
        let failed = run.tickets.filter { $0.outcome == .failed }.count
        var parts: [String] = []
        if created > 0 { parts.append(String(localized: "\(created) tạo")) }
        if updated > 0 { parts.append(String(localized: "\(updated) cập nhật")) }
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
                Text(outcomeSummary(run)).font(.title3.weight(.semibold))
                Spacer()
                if !failedKeys.isEmpty {
                    Button(busy ? "Đang thử lại…" : "Thử lại \(failedKeys.count) ticket hỏng") {
                        Task { await retry(run) }
                    }
                    .disabled(busy)
                }
                Button("Xuất JSON") { export(run) }
            }
            .padding(16)
            Divider()
            List {
                ForEach(run.tickets, id: \.key) { ticket in
                    ticketRow(ticket)
                }
            }
        }
    }

    private func ticketRow(_ t: JiraTicket) -> some View {
        DisclosureGroup {
            if t.calls.isEmpty {
                Text("Không có lời gọi HTTP nào ghi lại").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(t.calls.enumerated()), id: \.offset) { _, call in
                callRow(call)
            }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                outcomeBadge(t.outcome)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title.isEmpty ? t.jiraKey : t.title)
                    Text("\(t.jiraKey) · \(t.workItemType)\(t.adoId.map { " · #\($0)" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = t.error {
                        Text(error).font(.caption).foregroundStyle(Color.accent)
                    }
                }
            }
        }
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
                Text(call.status.map(String.init) ?? "—").font(.caption).foregroundStyle(.secondary)
            }
            Text("\(call.durationMs) ms · \(call.retries) lần thử lại")
                .font(.caption2).foregroundStyle(.secondary)
            if let response = call.response {
                Text(response).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(.leading, 20).padding(.vertical, 2)
    }

    private func reload() {
        runs = host.jiraRuns()
        if let id = selectedId, !runs.contains(where: { $0.id == id }) { selectedId = runs.first?.id }
    }

    private func dryRun() async {
        busy = true
        defer { busy = false }
        let keys = await host.jiraPreview().map(\.key)
        let result = await host.jiraApply(keys, dryRun: true)
        reload()
        selectedId = result.runId
    }

    private func retry(_ run: JiraRun) async {
        busy = true
        defer { busy = false }
        let result = await host.jiraRetryFailed(run.id)
        reload()
        selectedId = result.runId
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
    struct Ticket: Encodable {
        let key, jiraKey, title, outcome, workItemType: String
        let adoId: UInt64?
        let message: String
        let error: String?
        let calls: [Call]
    }
    let id: UInt64
    let startedMs: Int64
    let durationMs: UInt64
    let kind: String
    let error: String?
    let tickets: [Ticket]

    init(_ run: JiraRun) {
        id = run.id
        startedMs = run.startedMs
        durationMs = run.durationMs
        kind = String(describing: run.kind)
        error = run.error
        tickets = run.tickets.map { t in
            Ticket(
                key: t.key, jiraKey: t.jiraKey, title: t.title, outcome: String(describing: t.outcome),
                workItemType: t.workItemType, adoId: t.adoId, message: t.message, error: t.error,
                calls: t.calls.map { c in
                    Call(method: c.method, url: c.url, status: c.status, request: c.request,
                         response: c.response, retries: c.retries, durationMs: c.durationMs, error: c.error)
                }
            )
        }
    }
}
#endif
