#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Soi một work item ADO: mọi revision, kèm nhãn Sync (host này tự ghi) hay Manual — chính xác
/// theo "ado-writes.json", không đoán theo cửa sổ thời gian (ADR 0027).
struct JiraItemHistoryView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var revisions: [JiraRevision] = []
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 480, height: 420)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Item History").font(.title3.weight(.semibold))
            HStack {
                TextField("ID work item ADO", text: $input, prompt: Text(verbatim: "123456"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await search() } }
                Button(loading ? "Đang tìm…" : "Xem") { Task { await search() } }
                    .disabled(UInt64(input.trimmed) == nil || loading)
            }
        }
        .padding(18)
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error {
            ContentUnavailableView("Không tải được lịch sử", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !searched {
            ContentUnavailableView("Nhập ID work item", systemImage: "clock.arrow.circlepath",
                                   description: Text("Mỗi revision sẽ ghi rõ có phải do PocketDesk tự ghi hay không."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if revisions.isEmpty {
            ContentUnavailableView("Không thấy revision nào", systemImage: "questionmark.circle")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if let id = UInt64(input.trimmed), let url = JiraText.adoURL(host.ado, id: id) {
                Link("Mở #\(id) trên ADO", destination: url).font(.callout)
            }
            Spacer()
            Button("Đóng") { dismiss() }
        }
        .padding(18)
    }

    private func search() async {
        guard let id = UInt64(input.trimmed) else { return }
        loading = true
        error = nil
        do {
            revisions = try await host.jiraItemHistory(id)
        } catch {
            revisions = []
            self.error = HostErrors.text(error, jira: true)
        }
        searched = true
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
