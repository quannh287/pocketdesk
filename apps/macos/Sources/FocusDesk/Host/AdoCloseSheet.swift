#if os(macOS)
import SwiftUI
import PocketHostFFI

/// The end-of-day sheet: the one place Pocketdesk writes into somebody else's system, and the
/// only one that needs a person to press a button (ADR 0021).
///
/// Edits live in `@State` for exactly as long as they are worth: close the window mid-review and
/// nothing was written and nothing was lost. The measured hours are the exception — those are a
/// real correction, so they go to the host as you type.
struct AdoCloseSheet: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [AdoRow] = []
    @State private var draft: [UInt64: Draft] = [:]
    @State private var results: [UInt64: AdoResult] = [:]
    @State private var loading = true
    @State private var pushing = false

    private struct Draft {
        var include = true
        var work: Double
        var state: String?
        var priority: UInt32?
    }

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
            Text("Chốt giờ lên Azure DevOps").font(.title3.weight(.semibold))
            Text("Số đo được là sự thật Focus giữ; số bạn khai lên ADO là của bạn. Sửa, bỏ dòng, rồi mới ghi.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
    }

    @ViewBuilder private var content: some View {
        if loading {
            center { ProgressView() }
        } else if rows.isEmpty {
            center {
                ContentUnavailableView("Không còn gì để chốt", systemImage: "checkmark.circle",
                                       description: Text("Mọi giờ đo được đã có trên ADO."))
            }
        } else {
            ScrollView { LazyVStack(spacing: 0) { ForEach(rows, id: \.id) { row($0) } } }
        }
    }

    private func center<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack { Spacer(); c(); Spacer() }.frame(maxHeight: .infinity)
    }

    @ViewBuilder private func row(_ r: AdoRow) -> some View {
        let d = fresh(r)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Toggle(isOn: binding(r, \.include)) { Text(verbatim: "#\(r.id)").monospacedDigit().foregroundStyle(.secondary) }
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                Text(r.title).lineLimit(2)
                Spacer()
                if r.stale {
                    Label("Không còn trong sprint", systemImage: "questionmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                LabeledContent("Đo được") { Text(verbatim: "\(SprintStrip.hours(r.measured))h").monospacedDigit() }
                LabeledContent("ADO hiện tại") { Text(verbatim: "\(SprintStrip.hours(r.remoteWork))h").monospacedDigit() }
                LabeledContent("Ghi lên ADO") {
                    TextField("Giờ", value: binding(r, \.work), format: .number)
                        .monospacedDigit().frame(width: 64).multilineTextAlignment(.trailing)
                }
                if r.state != r.remoteState {
                    Toggle(isOn: Binding(
                        get: { fresh(r).state != nil },
                        set: { on in mutate(r) { $0.state = on ? r.state : nil } }
                    )) {
                        Text("State: \(r.remoteState) → \(r.state)")
                    }
                }
                if r.priority != r.remotePriority {
                    Toggle(isOn: Binding(
                        get: { fresh(r).priority != nil },
                        set: { on in mutate(r) { $0.priority = on ? r.priority : nil } }
                    )) {
                        Text("Priority: P\(r.remotePriority) → P\(r.priority)")
                    }
                }
            }
            .font(.callout)
            .disabled(!d.include || pushing)
            if let res = results[r.id] {
                Label(res.ok ? String(localized: "Đã ghi") : (res.error.map(HostErrors.text) ?? String(localized: "Hỏng")),
                      systemImage: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(res.ok ? Color.positive : Color.accent)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .opacity(d.include ? 1 : 0.5)
        Divider()
    }

    private var footer: some View {
        HStack {
            if !rows.isEmpty {
                Text("\(chosen.count) dòng · \(SprintStrip.hours(chosen.reduce(0) { $0 + $1.measured }))h đo được")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Đóng") { dismiss() }
            Button(pushing ? "Đang ghi…" : "Ghi lên ADO") { Task { await push() } }
                .buttonStyle(.borderedProminent)
                .disabled(chosen.isEmpty || pushing)
        }
        .padding(18)
    }

    private var chosen: [AdoRow] {
        rows.filter { draft[$0.id]?.include ?? true }
    }

    /// A row the person has not touched yet proposes the measured hours and the state Focus
    /// already shows; everything after that is their edit.
    private func fresh(_ r: AdoRow) -> Draft {
        draft[r.id] ?? Draft(
            work: r.targetWork,
            state: r.state == r.remoteState ? nil : r.state,
            priority: r.priority == r.remotePriority ? nil : r.priority
        )
    }

    private func binding<V>(_ r: AdoRow, _ key: WritableKeyPath<Draft, V>) -> Binding<V> {
        Binding(get: { fresh(r)[keyPath: key] }, set: { v in mutate(r) { $0[keyPath: key] = v } })
    }

    private func mutate(_ r: AdoRow, _ apply: (inout Draft) -> Void) {
        var d = fresh(r)
        apply(&d)
        draft[r.id] = d
    }

    private func load() async {
        loading = true
        rows = await host.adoPending()
        draft = [:]
        loading = false
    }

    private func push() async {
        pushing = true
        defer { pushing = false }
        let send = chosen.map { r -> AdoPushRow in
            let d = fresh(r)
            return AdoPushRow(
                id: r.id,
                targetWork: d.work,
                targetState: d.state,
                targetPriority: d.priority,
                // `remoteRev` is what the row was built on; a change since then is caught by the host.
                expectRev: r.remoteRev,
                // The measured figure, not the one sent: under-reporting is forgiven, not carried over.
                commitPushedWork: r.measured
            )
        }
        for r in await host.adoPush(send) { results[r.id] = r }
        let stillOwed = await host.adoPending()
        rows = rows.filter { r in stillOwed.contains { $0.id == r.id } }
        if rows.isEmpty { dismiss() }
    }
}
#endif
