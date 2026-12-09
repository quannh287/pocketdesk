#if os(macOS)
import SwiftUI

struct SettingsPage: View {
    var body: some View {
        Form {
            Section("Pomodoro") { PomodoroRules() }
            Section("Giao diện") {
                ThemePicker()
                AppIconPicker()
            }
            Section {
                AppPresencePicker()
            } header: {
                Text("Hiển thị")
            } footer: {
                Text("Ở chế độ chỉ thanh menu, mở cửa sổ và Cài đặt từ icon PocketDesk trên thanh menu.")
            }
            Section("Khởi động") { LoginItemToggle() }
            AgentSection()
        }
        .formStyle(.grouped)
        .navigationTitle("Cài đặt")
    }
}

struct PomodoroRules: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        let f = host.focus
        Toggle("Tự chạy vòng kế tiếp sau giờ nghỉ", isOn: Binding(get: { f.autoNext ?? true }, set: { host.send("setTimer", ["autoNext": $0]) }))
        Picker("Làm thêm sau 25 phút", selection: Binding(get: { f.overtimeMin ?? 0 }, set: { host.send("setTimer", ["overtimeMinutes": $0]) })) {
            Text("Không, nghỉ ngay").tag(0)
            ForEach([5, 10, 15, 30], id: \.self) { Text("Tối đa \($0) phút").tag($0) }
        }
    }
}
#endif
