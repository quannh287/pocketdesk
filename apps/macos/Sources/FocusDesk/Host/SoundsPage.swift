#if os(macOS)
import SwiftUI
import SoundKit

/// Background Sounds mixer; preset names are proper names and double as `pocketdesk://sound/preset/<name>` keys.
struct SoundsPage: View {
    @ObservedObject var mixer: Mixer
    let ticker: Ticker

    var body: some View {
        Form {
            Section { NowPlaying(mixer: mixer, ticker: ticker) }
            Section("Preset") { PresetPicker(mixer: mixer) }
            Section("Âm thanh") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                    SoundTile(name: String(localized: "Tích tắc"), symbol: "metronome", on: ticker.enabled, note: nil,
                              volume: Binding(get: { Double(ticker.volume) }, set: { ticker.volume = Float($0) })) { ticker.enabled.toggle() }
                    ForEach(mixer.catalog) { sound in tile(sound) }
                }
                .padding(.vertical, 4)
                if mixer.catalog.isEmpty { Text("Đang tải danh sách…").foregroundStyle(.secondary) }
            }
            FocusSoundSettings(mixer: mixer, ticker: ticker)
            Section("Tự động") {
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

    private func tile(_ sound: Sound) -> some View {
        let note: String? = if let pct = mixer.progress[sound.name] { "\(Int(pct * 100))%" }
            else if mixer.downloaded.contains(sound.name) { nil }
            else { String(localized: "Tải \(sound.bytes / 1_000_000) MB") }
        return SoundTile(name: sound.display, symbol: sound.symbol, on: mixer.isOn(sound.name), note: note,
                         volume: Binding(get: { Double(mixer.mix[sound.name] ?? 0.8) }, set: { mixer.setVolume(sound.name, Float($0)) })) { mixer.toggle(sound) }
    }
}

/// What plays right now and how loud, before any choosing.
private struct NowPlaying: View {
    @Environment(HostModel.self) private var host
    @ObservedObject var mixer: Mixer
    @ObservedObject var ticker: Ticker

    var body: some View {
        let playing = !mixer.mix.isEmpty
        HStack(spacing: 14) {
            Image(systemName: playing ? "waveform" : ticker.enabled ? "metronome" : "speaker.slash")
                .font(.title2).foregroundStyle(playing || ticker.enabled ? Color.accent : Color.fg3)
                .symbolEffect(.variableColor.iterative, isActive: playing && !mixer.hushed)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: playing ? mixer.playingName ?? String(localized: "Mix riêng")
                     : ticker.enabled ? String(localized: "Tích tắc") : String(localized: "Đang tắt"))
                    .font(.title3.weight(.semibold)).lineLimit(1)
                Text(playing ? "\(mixer.mix.count) âm thanh" : "Chọn một preset hoặc bấm vào âm thanh").foregroundStyle(Color.fg2).lineLimit(1)
            }
            Spacer(minLength: 12)
            Image(systemName: "speaker.wave.2").foregroundStyle(Color.fg2)
            Slider(value: Binding(get: { Double(mixer.master) }, set: { mixer.setMaster(Float($0)) }))
                .frame(width: 150)
                .labelsHidden()
                .accessibilityLabel(Text("Âm lượng chung"))
            Button("Dừng", systemImage: "stop.fill") { host.stopSounds() }.disabled(!playing && !ticker.enabled)
        }
        .padding(.vertical, 6)
    }
}

/// One sound: click to turn it on or off; its volume shows only while it plays.
private struct SoundTile: View {
    let name: String
    let symbol: String
    let on: Bool
    /// Download size or progress, while the sound is not on this Mac yet.
    let note: String?
    let volume: Binding<Double>
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(on ? Color.accent : Color.fg2).frame(height: 22)
                    Text(verbatim: name).fontWeight(on ? .semibold : .regular).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            // The clear layer keeps the row's height when there is nothing to show, so tiles stay level.
            ZStack(alignment: .bottomLeading) {
                Color.clear
                if let note {
                    Text(verbatim: note).font(.caption).monospacedDigit().foregroundStyle(Color.fg2)
                } else if on {
                    Slider(value: volume).controlSize(.mini).labelsHidden().accessibilityLabel(Text("Âm lượng \(name)"))
                }
            }
            .frame(height: 20)
        }
        .padding(12)
        .background(on ? Color.accent.opacity(0.14) : Color.fg.opacity(0.05), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accent.opacity(on ? 0.6 : 0), lineWidth: 1))
        .moves(with: on)
    }
}

private struct PresetPicker: View {
    @ObservedObject var mixer: Mixer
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
