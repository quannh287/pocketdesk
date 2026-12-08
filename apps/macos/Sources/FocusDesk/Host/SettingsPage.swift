#if os(macOS)
import SwiftUI

struct SettingsPage: View {
    var body: some View {
        Form {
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
#endif
