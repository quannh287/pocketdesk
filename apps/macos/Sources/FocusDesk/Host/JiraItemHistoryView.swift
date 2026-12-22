#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Every revision of an ADO work item, each labelled Sync (this host wrote it, per
/// `ado-writes.json`) or manual (ADR 0027). Items are picked from what the app already knows;
/// typing an ID only serves the ones it does not.
struct JiraItemHistoryView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss

    /// The work item to open on; `nil` opens on the newest.
    let initial: UInt64?

    private struct Item: Identifiable {
        let id: UInt64
        let title: String
        let jiraKey: String?
    }

    @State private var items: [Item] = []
    @State private var query = ""
    @State private var selected: UInt64?
    @State private var revisions: [JiraRevision] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Lịch sử work item").font(.title3.weight(.semibold)).padding(18)
            Divider()
            HStack(spacing: 0) {
                picker.frame(width: 280)
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(width: 760, height: 500)
        .onAppear {
            items = known()
            selected = initial ?? items.first?.id
        }
        .task(id: selected) { await load() }
    }

    private var matches: [Item] {
        let q = query.trimmed
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.localizedStandardContains(q) || String($0.id).contains(q)
                || ($0.jiraKey?.localizedStandardContains(q) ?? false)
        }
    }

    private var picker: some View {
        VStack(spacing: 0) {
            TextField("Tìm theo tên, mã Jira hoặc ID", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            List(selection: $selected) {
                ForEach(matches) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).lineLimit(1)
                        Text(verbatim: "#\(item.id)" + (item.jiraKey.map { " · \($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(item.id)
                }
                if let id = UInt64(query.trimmed), !items.contains(where: { $0.id == id }) {
                    Label("Xem #\(String(id)) trên ADO", systemImage: "magnifyingglass").tag(id)
                }
            }
            .overlay {
                if matches.isEmpty, UInt64(query.trimmed) == nil {
                    Text("Không có work item nào").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView()
        } else if let error {
            ContentUnavailableView("Không tải được lịch sử", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if selected == nil {
            ContentUnavailableView("Chọn một work item", systemImage: "clock.arrow.circlepath",
                                   description: Text("Mỗi revision sẽ ghi rõ có phải do PocketDesk tự ghi hay không."))
        } else if revisions.isEmpty {
            ContentUnavailableView("Không thấy revision nào", systemImage: "questionmark.circle")
        } else {
            List(revisions.reversed(), id: \.rev) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text("rev \(r.rev)").monospacedDigit()
                    VStack(alignment: .leading) {
                        Text(r.changedBy)
                        Text(Self.when(r.changedDate)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(r.source == "sync" ? String(localized: "Sync") : String(localized: "Thủ công"),
                          systemImage: r.source == "sync" ? "bolt.fill" : "person.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(r.source == "sync" ? Color.positive : Color.fg3)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let id = selected, let url = JiraText.adoURL(host.ado, id: id) {
                Link("Mở #\(String(id)) trên ADO", destination: url).font(.callout)
            }
            Spacer()
            Button("Đóng") { dismiss() }
        }
        .padding(18)
    }

    /// What the kept runs touched, newest run first, then the sprint's own work items.
    private func known() -> [Item] {
        let touched = host.jiraRuns().flatMap(\.tickets).compactMap { t in
            t.adoId.map { Item(id: $0, title: t.title.isEmpty ? t.jiraKey : t.title, jiraKey: t.jiraKey) }
        }
        let sprint = host.focus.tasks.filter { $0.ado != nil }.compactMap { t in
            UInt64(exactly: t.id).map { Item(id: $0, title: t.title, jiraKey: nil) }
        }
        var seen = Set<UInt64>()
        return (touched + sprint).filter { seen.insert($0.id).inserted }
    }

    private func load() async {
        revisions = []
        error = nil
        guard let id = selected else { loading = false; return }
        loading = true
        let result: Result<[JiraRevision], Error>
        do { result = .success(try await host.jiraItemHistory(id)) } catch { result = .failure(error) }
        // Another item was picked meanwhile; its own load owns the screen now.
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let rows): revisions = rows
        case .failure(let e): error = HostErrors.text(e, jira: true)
        }
        loading = false
    }

    private static func when(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let d = f.date(from: iso) ?? plain.date(from: iso) else { return iso }
        return viDateTime(d)
    }
}
#endif
