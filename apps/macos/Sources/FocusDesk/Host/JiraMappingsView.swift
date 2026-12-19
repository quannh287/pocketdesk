#if os(macOS)
import SwiftUI
import PocketHostFFI

/// Issue-type/status/priority -> giá trị ADO, chọn từ catalog thật thay vì gõ tay (ADR 0027).
struct JiraMappingsView: View {
    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss

    @State private var catalog: JiraCatalog?
    @State private var rules = JiraRules(types: [:], taskStates: [:], states: [:], priorities: [:])
    @State private var loading = true
    @State private var loadError: String?
    @State private var saveError: String?

    private static let priorities = ["1", "2", "3", "4"]
    private static let unmapped = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 560, height: 520)
        .task { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Mappings").font(.title3.weight(.semibold))
            Text("Issue type, trạng thái và priority Jira ánh xạ sang giá trị ADO nào.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = loadError {
            ContentUnavailableView {
                Label("Không tải được danh mục", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Thử lại") { Task { await load() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let catalog {
            Form {
                Section {
                    ForEach(catalog.jiraIssueTypes, id: \.self) { name in
                        mappingRow(name, binding: binding(\.types, key: name), options: catalog.adoWorkItemTypes,
                                   empty: String(localized: "Tự động"))
                    }
                } header: {
                    Text("Issue Type → ADO")
                } footer: {
                    Text("Tự động: Sub-task thành Task, các loại khác thành Product Backlog Item.")
                }
                Section {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.taskStates, key: name), options: states(task: true))
                    }
                } header: {
                    Text("Trạng thái (Task)")
                } footer: {
                    Text("Để trống thì giữ nguyên trạng thái trên ADO.")
                }
                Section("Trạng thái (khác)") {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.states, key: name), options: states(task: false))
                    }
                }
                Section("Priority") {
                    ForEach(catalog.jiraPriorities, id: \.self) { name in
                        mappingRow(name, binding: binding(\.priorities, key: name), options: Self.priorities)
                    }
                }
            }
            .formStyle(.grouped)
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
            set: { rules[keyPath: keyPath][key] = $0.isEmpty ? nil : $0 }
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color.accent)
            }
            HStack {
                Button("Làm mới danh mục") { Task { await load(refresh: true) } }
                Button("Về mặc định") { rules = host.jiraDefaultRules() }
                Spacer()
                Button("Đóng") { dismiss() }
                Button("Lưu") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(catalog == nil)
            }
        }
        .padding(18)
    }

    private func save() {
        do {
            try host.setJiraRules(rules)
            dismiss()
        } catch {
            saveError = HostErrors.text(error)
        }
    }

    private func load(refresh: Bool = false) async {
        loading = true
        loadError = nil
        rules = host.jiraRules()
        do {
            catalog = try await host.jiraCatalog(refresh: refresh)
        } catch {
            catalog = nil
            loadError = HostErrors.text(error, jira: true)
        }
        loading = false
    }
}
#endif
