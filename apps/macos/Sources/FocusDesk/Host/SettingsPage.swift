#if os(macOS)
import SwiftUI
import SoundKit

struct SettingsPage: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        Form {
            Section("Trang khác") {
                ForEach(Page.settings.siblings.filter { $0 != .settings }) { PageLink(page: $0) }
            }
            Section("Giao diện") {
                ThemeCards()
                AppIconPicker()
                LiveWallpaperToggle()
            }
            Section("Pomodoro") { PomodoroRules() }
            Section {
                PinSettings()
            } header: {
                Text("Ghim cửa sổ")
            } footer: {
                Text("Cần quyền Ghi màn hình để hiện tên cửa sổ và quyền Trợ năng để tự vào toàn màn hình; cấp lại cho PocketDesk trong Cài đặt Hệ thống.")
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
            Section("Kết nối") {
                LabeledContent("Azure DevOps và Jira") { Button("Mở trang Nguồn") { host.page = .sources } }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Cài đặt")
    }
}

/// One page that lives behind Settings; the whole row opens it.
private struct PageLink: View {
    @Environment(HostModel.self) private var host
    let page: Page

    var body: some View {
        Button { host.page = page } label: {
            HStack {
                Label { Text(page.title) } icon: { Image(systemName: page.icon).foregroundStyle(.secondary) }
                Spacer()
                if page == .devices, !host.connected.isEmpty {
                    Text("\(host.connected.count) đang nối").foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.page.\(page.rawValue)")
    }
}

/// Each theme drawn in its own colors; a click applies it.
private struct ThemeCards: View {
    var body: some View {
        HStack(spacing: 12) {
            ForEach(Theme.allCases) { theme in
                let on = ThemeStore.shared.theme == theme
                Button { ThemeStore.shared.theme = theme } label: {
                    VStack(spacing: 6) {
                        preview(theme)
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Color.accent : Color.fg.opacity(0.14), lineWidth: on ? 2 : 1))
                        Text(verbatim: theme.rawValue.capitalized).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? Color.fg : Color.fg2)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: theme.rawValue.capitalized))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chủ đề màu")
    }

    private func preview(_ theme: Theme) -> some View {
        HStack(spacing: 0) {
            theme.color(0).frame(width: 26)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(theme.color(3)).frame(width: 34, height: 5)
                RoundedRectangle(cornerRadius: 4).fill(theme.color(2))
                    .overlay(alignment: .leading) { Capsule().fill(theme.color(6)).frame(width: 22, height: 6).padding(.leading, 7) }
                Capsule().fill(theme.color(4)).frame(width: 46, height: 4)
            }
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(theme.color(1))
        }
        .frame(height: 70)
        .clipShape(.rect(cornerRadius: 9))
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
