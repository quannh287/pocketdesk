#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Preview-then-apply import from Jira (ADR 0024): every row is a create or an update the person
/// confirms before anything is written. Checked rows live in `@State` only — close the window and
/// nothing was written.
struct JiraImportSheet: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [JiraPreviewRow] = []
    @State private var chosen: Set<String> = []
    @State private var results: [String: JiraResult] = [:]
    @State private var loading = true
    @State private var applying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 640, height: 460)
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nhập từ Jira").font(.title3.weight(.semibold))
            Text("Bản xem trước so Jira với ADO. Bỏ chọn dòng không muốn, rồi mới ghi.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
    }

    @ViewBuilder private var content: some View {
        if loading {
            center { ProgressView() }
        } else if rows.isEmpty {
            center {
                ContentUnavailableView("Không có gì để nhập", systemImage: "checkmark.circle",
                                       description: Text("Mọi issue được giao đã khớp với ADO."))
            }
        } else {
            ScrollView { LazyVStack(spacing: 0) { ForEach(rows, id: \.key) { row($0) } } }
        }
    }

    private func center<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack { Spacer(); c(); Spacer() }.frame(maxHeight: .infinity)
    }

    @ViewBuilder private func row(_ r: JiraPreviewRow) -> some View {
        let include = chosen.contains(r.key)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(isOn: binding(r)) { Text(r.jiraKey).monospacedDigit().foregroundStyle(.secondary) }
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                Text(r.title).lineLimit(2)
                Spacer()
                Label(r.action == .create ? String(localized: "Tạo mới") : String(localized: "Cập nhật"),
                      systemImage: r.action == .create ? "plus.circle" : "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !r.fields.isEmpty {
                HStack(spacing: 14) {
                    ForEach(r.fields, id: \.name) { f in
                        Text(f.from.isEmpty ? "\(f.name): \(f.to)" : "\(f.name): \(f.from) → \(f.to)")
                    }
                }
                .font(.callout)
                .disabled(!include || applying)
            }
            if let res = results[r.key] {
                Label(res.ok ? String(localized: "Đã ghi") : (res.error.map(HostErrors.text) ?? String(localized: "Hỏng")),
                      systemImage: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(res.ok ? Color.positive : Color.accent)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .opacity(include ? 1 : 0.5)
        Divider()
    }

    private func binding(_ r: JiraPreviewRow) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(r.key) },
            set: { on in if on { chosen.insert(r.key) } else { chosen.remove(r.key) } }
        )
    }

    private var confirmed: [JiraPreviewRow] {
        rows.filter { chosen.contains($0.key) }
    }

    private var footer: some View {
        HStack {
            if !rows.isEmpty {
                Text("\(confirmed.count)/\(rows.count) dòng đã chọn").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Đóng") { dismiss() }
            Button(applying ? "Đang ghi…" : "Ghi lên ADO") { Task { await apply() } }
                .buttonStyle(.borderedProminent)
                .disabled(confirmed.isEmpty || applying)
        }
        .padding(18)
    }

    private func load() async {
        loading = true
        rows = await host.jiraPreview()
        chosen = Set(rows.map(\.key))
        loading = false
    }

    private func apply() async {
        applying = true
        defer { applying = false }
        let keys = confirmed.map(\.key)
        for r in await host.jiraApply(keys).results { results[r.key] = r }
        let fresh = await host.jiraPreview()
        rows = fresh
        chosen.formIntersection(Set(fresh.map(\.key)))
        if rows.isEmpty { dismiss() }
    }
}
#endif
