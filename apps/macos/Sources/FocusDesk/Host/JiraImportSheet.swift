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
    @State private var loadError: String?
    @State private var applying = false
    @State private var progress = JiraProgress.idle
    @State private var applyError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 720, height: 520)
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nhập từ Jira").font(.title3.weight(.semibold))
            Text(summary)
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
    }

    private var summary: String {
        guard !rows.isEmpty else {
            return String(localized: "Bản xem trước so Jira với ADO. Bỏ chọn dòng không muốn, rồi mới ghi.")
        }
        let creates = rows.filter { $0.action == .create }.count
        let updates = rows.filter { $0.action == .update }.count
        let held = rows.filter { $0.action == .held }.count
        var parts = [String(localized: "\(creates) tạo"), String(localized: "\(updates) cập nhật")]
        if held > 0 { parts.append(String(localized: "\(held) giữ nguyên")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        if loading {
            center { JiraProgressBar(progress: progress).frame(maxWidth: 480) }
        } else if let loadError {
            center {
                ContentUnavailableView {
                    Label("Không xem trước được", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Thử lại") { Task { await load() } }
                }
            }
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
        let held = r.action == .held
        let include = chosen.contains(r.key)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle(isOn: binding(r)) { Text(r.jiraKey) }
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .disabled(held || applying)
                if let url = JiraText.jiraURL(site: host.jira.site, key: r.jiraKey) {
                    Link(r.jiraKey, destination: url).font(.callout.monospacedDigit())
                } else {
                    Text(r.jiraKey).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(r.title).lineLimit(2)
                Spacer()
                if let id = r.adoId, let url = JiraText.adoURL(host.ado, id: id) {
                    Link("#\(id)", destination: url).font(.caption.monospacedDigit())
                }
                Text(r.kind).font(.caption).foregroundStyle(.secondary)
                actionLabel(r.action).font(.caption)
            }
            if !r.fields.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    ForEach(r.fields, id: \.name) { f in
                        GridRow {
                            Text(JiraText.field(f.name)).foregroundStyle(.secondary)
                            Text(f.from.isEmpty ? JiraText.display(f.name, f.to) : "\(JiraText.display(f.name, f.from)) → \(JiraText.display(f.name, f.to))")
                                .lineLimit(2).truncationMode(.tail)
                        }
                    }
                }
                .font(.callout)
                .padding(.leading, 26)
            }
            ForEach(Array(r.notes.enumerated()), id: \.offset) { _, n in
                Label(JiraText.note(n), systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 26)
            }
            if let res = results[r.key] { result(res) }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .opacity(include || held ? 1 : 0.5)
        Divider()
    }

    @ViewBuilder private func actionLabel(_ a: JiraAction) -> some View {
        switch a {
        case .create: Label("Tạo mới", systemImage: "plus.circle").foregroundStyle(Color.positive)
        case .update: Label("Cập nhật", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
        case .held: Label("Giữ nguyên", systemImage: "lock").foregroundStyle(Color.fg3)
        }
    }

    private func result(_ res: JiraResult) -> some View {
        let text = res.ok
            ? String(localized: "Đã ghi")
            : (res.error.map(HostErrors.text) ?? String(localized: "Hỏng"))
        return Label(text, systemImage: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(res.ok ? Color.positive : Color.accent)
            .padding(.leading, 26)
    }

    private func binding(_ r: JiraPreviewRow) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(r.key) },
            set: { on in if on { chosen.insert(r.key) } else { chosen.remove(r.key) } }
        )
    }

    private var writable: [JiraPreviewRow] { rows.filter { $0.action != .held } }
    private var confirmed: [JiraPreviewRow] { writable.filter { chosen.contains($0.key) } }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let applyError {
                Label(applyError, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color.accent)
            }
            if applying {
                JiraProgressBar(progress: progress)
            }
            HStack {
                if !writable.isEmpty {
                    Text("\(confirmed.count)/\(writable.count) dòng đã chọn").foregroundStyle(.secondary)
                    Button("Chọn hết") { chosen = Set(writable.map(\.key)) }.disabled(applying)
                    Button("Bỏ chọn") { chosen = [] }.disabled(applying)
                }
                Spacer()
                if applying {
                    Button("Dừng") { host.jiraCancel() }
                } else {
                    Button("Đóng") { dismiss() }
                }
                Button(applying ? "Đang ghi…" : "Ghi lên ADO") { Task { await apply() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(confirmed.isEmpty || applying)
            }
        }
        .padding(18)
    }

    private func poll(_ read: @escaping @MainActor () -> JiraProgress) -> Task<Void, Never> {
        progress = .idle
        return Task {
            while !Task.isCancelled {
                let now = read()
                // The counters of the previous scan stay readable until this one starts.
                if now.running { progress = now }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func load() async {
        loading = true
        loadError = nil
        let poll = poll { host.jiraPreviewProgress() }
        defer { poll.cancel() }
        do {
            rows = try await host.jiraPreview()
            chosen = Set(writable.map(\.key))
        } catch {
            rows = []
            loadError = HostErrors.text(error, jira: true)
        }
        loading = false
    }

    private func apply() async {
        applying = true
        applyError = nil
        let poll = poll { host.jiraProgress() }
        let outcome = await host.jiraApply(confirmed.map(\.key))
        poll.cancel()
        applying = false
        for r in outcome.results { results[r.key] = r }
        // One cause for every row (pre-flight, a rejected token) is the batch's, not each row's.
        if let first = outcome.results.first, !first.ok, let kind = first.error,
           outcome.results.allSatisfy({ !$0.ok && $0.error == kind }) {
            applyError = HostErrors.text(kind) + (first.detail.flatMap { $0.isEmpty ? nil : ": \($0)" } ?? "")
            return
        }
        do {
            let fresh = try await host.jiraPreview()
            rows = fresh
            chosen.formIntersection(Set(fresh.map(\.key)))
            if rows.isEmpty { dismiss() }
        } catch {
            applyError = HostErrors.text(error, jira: true)
        }
    }
}
#endif
