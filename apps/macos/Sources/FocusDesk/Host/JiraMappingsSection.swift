#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Issue-type/status/priority -> giá trị ADO, chọn từ catalog thật thay vì gõ tay (ADR 0027).
struct JiraMappingsSection: View {
    @Environment(HostModel.self) private var host

    @State private var catalog: JiraCatalog?
    @State private var rules = JiraRules(types: [:], taskStates: [:], states: [:], priorities: [:])
    @State private var loading = false
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var confirmsReset = false

    private static let priorities = ["1", "2", "3", "4"]
    private static let unmapped = ""

    var body: some View {
        Section {
            if let catalog {
                MappingGroup("Issue Type → ADO") {
                    ForEach(catalog.jiraIssueTypes, id: \.self) { name in
                        mappingRow(name, binding: binding(\.types, key: name), options: catalog.adoWorkItemTypes,
                                   empty: String(localized: "Tự động"))
                    }
                }
                MappingGroup("Trạng thái (Task)") {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.taskStates, key: name), options: states(task: true))
                    }
                }
                MappingGroup("Trạng thái (khác)") {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.states, key: name), options: states(task: false))
                    }
                }
                MappingGroup("Priority") {
                    ForEach(catalog.jiraPriorities, id: \.self) { name in
                        mappingRow(name, binding: binding(\.priorities, key: name), options: Self.priorities)
                    }
                }
            }
            if let e = loadError ?? saveError {
                Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Color.accent)
            }
            HStack {
                Button("Làm mới danh mục") { Task { await load(refresh: true) } }
                    .disabled(loading)
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                Button("Về mặc định") { confirmsReset = true }
            }
            .task(id: host.jira.site) { await load() }
            .confirmationDialog("Đưa mọi mapping về mặc định?", isPresented: $confirmsReset) {
                Button("Về mặc định", role: .destructive) { save(host.jiraDefaultRules()) }
            }
        } header: {
            Label("Mapping Jira → ADO", systemImage: "arrow.left.arrow.right")
        } footer: {
            Text("Lưu ngay khi chọn, dùng cho mọi lần nhập. Tự động: Sub-task thành Task, các loại khác thành Product Backlog Item. Trạng thái chưa map thì giữ nguyên trên ADO.")
        }
    }

    /// Task có state riêng; mọi type khác dùng chung phần còn lại (ADO đặt state theo type).
    private func states(task: Bool) -> [String] {
        guard let catalog else { return [] }
        let picked = catalog.adoStates.filter { ($0.key.caseInsensitiveCompare("Task") == .orderedSame) == task }
        return Array(Set(picked.values.flatMap { $0 })).sorted()
    }

    private func mappingRow(_ name: String, binding: Binding<String>, options: [String],
                            empty: String = String(localized: "Chưa map")) -> some View {
        Picker(name, selection: binding) {
            Text(empty).tag(Self.unmapped)
            if !options.contains(binding.wrappedValue), !binding.wrappedValue.isEmpty {
                Text(binding.wrappedValue).tag(binding.wrappedValue)
            }
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<JiraRules, [String: String]>, key: String) -> Binding<String> {
        Binding(
            get: { rules[keyPath: keyPath][key] ?? "" },
            set: {
                // Re-read first: an agent may have changed another mapping while this page was open.
                var next = host.jiraRules()
                // Keep the empty value: a missing key falls back to the compiled-in default.
                next[keyPath: keyPath][key] = $0
                save(next)
            }
        )
    }

    private func save(_ next: JiraRules) {
        do {
            try host.setJiraRules(next)
            rules = next
            saveError = nil
            // A newly mapped ADO type brings states the cached catalog lacks.
            Task { await load() }
        } catch {
            saveError = HostErrors.text(error)
        }
    }

    private func load(refresh: Bool = false) async {
        loading = true
        defer { loading = false }
        rules = host.jiraRules()
        do {
            catalog = try await host.jiraCatalog(refresh: refresh)
            loadError = nil
        } catch {
            loadError = HostErrors.text(error, jira: true)
        }
    }
}

private struct MappingGroup<Rows: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let rows: Rows
    @State private var expanded = ProcessInfo.processInfo.environment["FOCUS_SHEET"] == "mappings"

    init(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded) { rows }
    }
}
#endif
