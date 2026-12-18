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

    private static let priorities = ["1", "2", "3", "4"]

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
            ContentUnavailableView("Không tải được danh mục", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let catalog {
            Form {
                Section("Issue Type → ADO") {
                    ForEach(catalog.jiraIssueTypes, id: \.self) { name in
                        mappingRow(name, binding: binding(\.types, key: name), options: catalog.adoWorkItemTypes)
                    }
                }
                Section("Trạng thái (Task)") {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.taskStates, key: name), options: adoStates)
                    }
                }
                Section("Trạng thái (khác)") {
                    ForEach(catalog.jiraStatuses, id: \.self) { name in
                        mappingRow(name, binding: binding(\.states, key: name), options: adoStates)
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

    /// Mọi state của mọi type gộp lại, khử trùng — ponytail: đơn giản hơn phải biết type nào
    /// đang map tới để lọc đúng, một state sai chỗ chỉ là một lựa chọn thừa trong Picker.
    private var adoStates: [String] {
        guard let catalog else { return [] }
        return Array(Set(catalog.adoStates.values.flatMap { $0 })).sorted()
    }

    private func mappingRow(_ name: String, binding: Binding<String>, options: [String]) -> some View {
        Picker(name, selection: binding) {
            if !options.contains(binding.wrappedValue), !binding.wrappedValue.isEmpty {
                Text(binding.wrappedValue).tag(binding.wrappedValue)
            }
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<JiraRules, [String: String]>, key: String) -> Binding<String> {
        Binding(
            get: { rules[keyPath: keyPath][key] ?? "" },
            set: { rules[keyPath: keyPath][key] = $0 }
        )
    }

    private var footer: some View {
        HStack {
            Button("Làm mới danh mục") { Task { await load() } }
            Spacer()
            Button("Đóng") { dismiss() }
            Button("Lưu") { host.setJiraRules(rules); dismiss() }
                .buttonStyle(.borderedProminent)
                .disabled(catalog == nil)
        }
        .padding(18)
    }

    private func load() async {
        loading = true
        loadError = nil
        rules = host.jiraRules()
        catalog = await host.jiraCatalog()
        if catalog == nil { loadError = String(localized: "Kiểm tra lại kết nối Jira/ADO rồi thử lại.") }
        loading = false
    }
}
#endif
