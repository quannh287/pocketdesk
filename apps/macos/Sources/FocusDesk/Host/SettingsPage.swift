#if os(macOS)
import SwiftUI
import SoundKit

struct SettingsPage: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        Form {
            Section {
                Button("Mở Azure DevOps và Jira", systemImage: "externaldrive") { host.page = .sources }
            } header: {
                Text("Kết nối")
            } footer: {
                Text("Kết nối ADO và Jira nằm ở trang Nguồn (thanh bên, mục Hệ thống).")
            }
            Section("Pomodoro") { PomodoroRules() }
            Section {
                PinSettings()
            } header: {
                Text("Ghim cửa sổ")
            } footer: {
                Text("Cần quyền Ghi màn hình để hiện tên cửa sổ và quyền Trợ năng để tự vào toàn màn hình; cấp lại cho PocketDesk trong Cài đặt Hệ thống.")
            }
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

struct PinSettings: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        @Bindable var host = host
        let pin = host.pin
        Toggle("Làm tối mọi thứ trừ cửa sổ đã chọn khi focus", isOn: $host.pinOnFocus)
        if host.pinOnFocus { PinOptions(pin: pin) }
    }
}

private struct PinOptions: View {
    @ObservedObject var pin: PinSession

    var body: some View {
        Picker("Cửa sổ", selection: Binding(get: { pin.candidate?.id }, set: { id in pin.candidate = pin.candidates.first { $0.window.id == id }?.window })) {
            ForEach(pin.candidates) { Text(verbatim: $0.label).tag(Optional($0.window.id)) }
        }
        Picker("Kiểu", selection: $pin.mode) {
            ForEach(FocusMode.allCases) { Text($0 == .dim ? "Tối" : "Mờ").tag($0) }
        }
        .onChange(of: pin.mode) { pin.applyAppearance() }
        LabeledContent("Độ đậm") {
            Slider(value: $pin.intensity, in: 0.2...1).frame(width: 180).onChange(of: pin.intensity) { pin.applyIntensity() }
        }
        Picker("Nhắc khi lạc sau", selection: $pin.nudgeGrace) {
            Text("Tắt").tag(0.0)
            ForEach([5.0, 15, 30], id: \.self) { Text("\(Int($0)) giây").tag($0) }
        }
        .onChange(of: pin.nudgeGrace) { pin.persist() }
        Toggle("Giữ sáng cả màn hình của cửa sổ", isOn: $pin.wholeDisplay).onChange(of: pin.wholeDisplay) { pin.persist() }
        Toggle("Toàn màn hình khi focus", isOn: $pin.fullScreen).onChange(of: pin.fullScreen) { pin.persist(); pin.requestFullScreenAccess() }
        if pin.fullScreenBlocked { Text("Chưa có quyền Trợ năng, nên chưa vào toàn màn hình được.").font(.caption).foregroundStyle(.secondary) }
        Color.clear.frame(height: 0).onAppear { pin.refreshCandidates() }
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
