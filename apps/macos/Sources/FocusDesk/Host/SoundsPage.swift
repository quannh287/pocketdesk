#if os(macOS)
import SwiftUI
import SoundKit

/// Background Sounds mixer; preset names are proper names and double as `pocketdesk://sound/preset/<name>` keys.
struct SoundsPage: View {
    @ObservedObject var mixer: Mixer
    let ticker: Ticker

    var body: some View {
        Form {
            Section("Preset") { PresetPicker(mixer: mixer, ticker: ticker) }
            Section("Âm thanh") {
                TickRow(ticker: ticker)
                ForEach(mixer.catalog) { sound in row(sound) }
                if mixer.catalog.isEmpty { Text("Đang tải danh sách…").foregroundStyle(.secondary) }
            }
            FocusSoundSettings(mixer: mixer, ticker: ticker)
            Section("Tự động") {
                Slider(value: Binding(get: { Double(mixer.master) }, set: { mixer.setMaster(Float($0)) })) { Text("Âm lượng chung") }
                Picker("Đổi mix sau", selection: Binding(get: { mixer.autoEvery }, set: { mixer.setAuto($0) })) {
                    Text("Tắt").tag(Int?.none)
                    ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) phút").tag(Int?.some($0)) }
                }
                Picker("Tự tắt sau", selection: Binding(get: { mixer.muteAfter }, set: { mixer.mute(after: $0) })) {
                    Text("Không").tag(Int?.none)
                    ForEach([30, 60], id: \.self) { Text("\($0) phút").tag(Int?.some($0)) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Âm thanh")
    }

    private func row(_ sound: Sound) -> some View {
        let on = mixer.isOn(sound.name)
        return HStack {
            Toggle(isOn: Binding(get: { on }, set: { _ in mixer.toggle(sound) })) {
                Label { Text(verbatim: sound.display) } icon: { Image(systemName: sound.symbol) }
            }
            if let pct = mixer.progress[sound.name] {
                Text("\(Int(pct * 100))%").foregroundStyle(.secondary).monospacedDigit()
            } else if !mixer.downloaded.contains(sound.name) {
                Text("Tải \(sound.bytes / 1_000_000) MB").foregroundStyle(.secondary).font(.caption)
            } else if on {
                Slider(value: Binding(get: { Double(mixer.mix[sound.name] ?? 0.8) }, set: { mixer.setVolume(sound.name, Float($0)) }))
                    .frame(width: 160)
            }
        }
    }
}

/// The tick as one more sound in the list; its options sit in the Tích tắc section.
private struct TickRow: View {
    @ObservedObject var ticker: Ticker

    var body: some View {
        HStack {
            Toggle(isOn: $ticker.enabled) { Label("Tích tắc", systemImage: "metronome") }
            if ticker.enabled {
                Slider(value: Binding(get: { Double(ticker.volume) }, set: { ticker.volume = Float($0) }))
                    .frame(width: 160)
                    .accessibilityLabel(Text("Âm lượng tích tắc"))
            }
        }
    }
}

private struct PresetPicker: View {
    @Environment(HostModel.self) private var host
    @ObservedObject var mixer: Mixer
    @ObservedObject var ticker: Ticker
    private let hint = Preset.suggested()

    private var groups: [(String, [Preset])] {
        let titles = [String(localized: "Làm việc"), String(localized: "Thư giãn"), String(localized: "Ngủ"), String(localized: "Di chuyển")]
        var out = zip(titles, Preset.groups).map { ($0, $1) }
        if !mixer.userPresets.isEmpty { out.append((String(localized: "Của tôi"), mixer.userPresets)) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups, id: \.0) { title, presets in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(presets) { preset in
                            PresetChip(name: preset.name, active: mixer.mix == preset.mix, suggested: preset.name == hint) { mixer.apply(preset) }
                                .contextMenu {
                                    if !Preset.builtin.contains(preset) { Button("Xoá", role: .destructive) { mixer.deletePreset(preset.name) } }
                                }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Trộn ngẫu nhiên", systemImage: "shuffle") { mixer.shuffle() }.disabled(!mixer.canAuto)
                Button("Lưu mix hiện tại", systemImage: "plus") { mixer.savePreset(nextName) }.disabled(mixer.mix.isEmpty)
                Spacer()
                if !mixer.mix.isEmpty || ticker.enabled { Button("Dừng", systemImage: "stop.fill", role: .destructive) { host.stopSounds() } }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private var nextName: String {
        let taken = Set(mixer.presets.map(\.name))
        return (1...).lazy.map { "Mix \($0)" }.first { !taken.contains($0) }!
    }
}

/// Lit when the mix is exactly this preset; outlined for the one that suits the hour.
struct PresetChip: View {
    let name: String
    let active: Bool
    let suggested: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if active { Image(systemName: "waveform").font(.caption2) }
                Text(verbatim: name).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .foregroundStyle(active ? Color.accent : Color.primary)
            .background(active ? Color.accent.opacity(0.18) : Color.primary.opacity(0.06), in: .capsule)
            .overlay(Capsule().strokeBorder(Color.accent.opacity(active ? 0.7 : suggested ? 0.5 : 0), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Left-to-right rows that wrap; keeps chips at their natural width so no row ends in a stretched orphan.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        var frames: [CGRect] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), frames)
    }
}
#endif
