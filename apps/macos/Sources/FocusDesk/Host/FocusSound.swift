#if os(macOS)
import SoundKit
import SwiftUI

/// Sound status beside the Focus window's clock; opens the in-session controls.
struct FocusSoundPill: View {
    @Environment(HostModel.self) private var host

    var body: some View { Pill(mixer: host.mixer, ticker: host.ticker) }

    private struct Pill: View {
        @ObservedObject var mixer: Mixer
        @ObservedObject var ticker: Ticker
        @State private var open = ProcessInfo.processInfo.environment["FOCUS_SHEET"] == "sound"

        var body: some View {
            let playing = !mixer.mix.isEmpty
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    if playing {
                        Image(systemName: "waveform").foregroundStyle(Color.accent)
                            .symbolEffect(.variableColor.iterative, isActive: !mixer.hushed)
                        Text(verbatim: mixer.playingName ?? String(localized: "Mix riêng"))
                    } else if ticker.enabled {
                        Text("Tích tắc")
                    } else {
                        Image(systemName: "speaker.slash")
                        Text("Âm thanh")
                    }
                    if ticker.enabled { Image(systemName: "metronome").foregroundStyle(Color.accent) }
                }
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(playing || ticker.enabled ? Color.fg : Color.fg2)
                .overlay(Capsule().strokeBorder(Color.fg.opacity(0.1)))
                .opacity(mixer.hushed ? 0.55 : 1)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            // Same reason as the clock: no focus ring stolen from the pause button.
            .focusable(false)
            .help(Text("Âm thanh"))
            .popover(isPresented: $open, arrowEdge: .bottom) { FocusSoundPanel(mixer: mixer, ticker: ticker) }
        }
    }
}

private struct FocusSoundPanel: View {
    @Environment(HostModel.self) private var host
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var mixer: Mixer
    @ObservedObject var ticker: Ticker

    var body: some View {
        @Bindable var host = host
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Preset").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button("Mở trang Âm thanh") { host.page = .sounds; openWindow(id: "main"); NSApp.activate() }
                    .buttonStyle(.link).font(.caption)
            }
            FlowLayout(spacing: 6) {
                ForEach(Preset.groups[0] + mixer.userPresets) { preset in
                    PresetChip(name: preset.name, active: mixer.mix == preset.mix, suggested: false) { mixer.apply(preset) }
                }
            }
            Divider()
            HStack {
                Image(systemName: "speaker.wave.2").foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(mixer.master) }, set: { mixer.setMaster(Float($0)) }))
                    .accessibilityLabel(Text("Âm lượng chung"))
            }
            Divider()
            SwitchRow("Tích tắc", detail: "Chỉ kêu khi đồng hồ chạy", isOn: $ticker.enabled)
            SwitchRow("Tắt nhạc khi nghỉ", isOn: $host.soundHushOnBreak)
            HStack {
                Button("Trộn ngẫu nhiên", systemImage: "shuffle") { mixer.shuffle() }.disabled(!mixer.canAuto)
                Spacer()
                if !mixer.mix.isEmpty { Button("Dừng", systemImage: "stop.fill", role: .destructive) { mixer.stopAll() } }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
        .tint(Color.accent)
    }
}

private struct SwitchRow: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// Tick and session-start options on the Sounds page.
struct FocusSoundSettings: View {
    @Environment(HostModel.self) private var host
    @ObservedObject var mixer: Mixer
    @ObservedObject var ticker: Ticker

    var body: some View {
        @Bindable var host = host
        Section("Tích tắc") {
            Toggle("Bật tiếng đồng hồ", isOn: $ticker.enabled)
            LabeledContent("Kiểu") {
                HStack {
                    Picker("Kiểu", selection: $ticker.kind) {
                        Text("Treo tường").tag(TickKind.wall)
                        Text("Để bàn").tag(TickKind.desk)
                        Text("Báo thức").tag(TickKind.alarm)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    Button(ticker.previewing ? "Dừng nghe" : "Nghe thử", systemImage: ticker.previewing ? "stop.fill" : "play.fill") {
                        ticker.preview(!ticker.previewing)
                    }
                    .buttonStyle(.borderless)
                }
            }
            Slider(value: Binding(get: { Double(ticker.volume) }, set: { ticker.volume = Float($0) })) { Text("Âm lượng") }
            Picker("Kêu khi", selection: $ticker.focusOnly) {
                Text("Chỉ pha focus").tag(true)
                Text("Cả giờ nghỉ").tag(false)
            }
            Toggle("Dồn nhịp 1 phút cuối", isOn: $ticker.rush)
        }
        .onDisappear { ticker.preview(false) }
        Section("Khi bắt đầu focus") {
            Picker("Tự bật", selection: $host.soundOnFocus) {
                Text("Không").tag("")
                Text("Mix gần nhất").tag(HostModel.lastMixTag)
                ForEach(mixer.presets) { Text(verbatim: $0.name).tag($0.name) }
            }
            Toggle("Tắt nhạc khi nghỉ", isOn: $host.soundHushOnBreak)
            Toggle("Dừng khi kết thúc phiên", isOn: $host.soundStopOnEnd)
        }
    }
}
#endif
