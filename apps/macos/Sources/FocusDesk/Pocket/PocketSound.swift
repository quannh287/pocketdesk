#if os(iOS)
import SwiftUI

/// The `sound` module snapshot: a mirror of the host's player (ADR 0029).
struct SoundState: Decodable {
    var available = false
    var playing = false
    var preset: String?
    var presets: [String] = []
    var master = 0.7
    var hushed = false
    var tick = false
    var hushOnBreak = true
}

/// The Mac's sound player beside the Focus clock; hidden until the host reports one.
struct PocketSoundPill: View {
    @Environment(PocketModel.self) private var model
    @State private var open = ProcessInfo.processInfo.environment["POCKET_SHEET"] == "sound"

    var body: some View {
        let s = model.sound
        if s.available {
            Button { open = true } label: {
                HStack(spacing: 5) {
                    if s.playing {
                        Image(systemName: "waveform").foregroundStyle(Color.accent)
                            .symbolEffect(.variableColor.iterative, isActive: !s.hushed)
                        Text(verbatim: s.preset ?? String(localized: "Mix riêng"))
                    } else if s.tick {
                        Text("Tích tắc")
                    } else {
                        Image(systemName: "speaker.slash")
                        Text("Âm thanh")
                    }
                    if s.tick { Image(systemName: "metronome").foregroundStyle(Color.accent) }
                }
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(s.playing || s.tick ? Color.fg : Color.fg2)
                .overlay(Capsule().strokeBorder(Color.fg.opacity(0.1)))
                .opacity(s.hushed ? 0.55 : 1)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Âm thanh"))
            .accessibilityIdentifier("focus.sound")
            .popover(isPresented: $open) {
                PocketSoundPanel().presentationCompactAdaptation(.popover)
            }
        }
    }
}

private struct PocketSoundPanel: View {
    @Environment(PocketModel.self) private var model
    @State private var level: Double?

    var body: some View {
        let s = model.sound
        VStack(alignment: .leading, spacing: 12) {
            Text("Preset").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(s.presets, id: \.self) { name in
                        let on = name == s.preset
                        Button { model.sendSound("play", ["preset": name]) } label: {
                            Text(verbatim: name).font(.callout).lineLimit(1)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .foregroundStyle(on ? Color.accent : Color.primary)
                                .background(on ? Color.accent.opacity(0.18) : Color.primary.opacity(0.06), in: .capsule)
                                .overlay(Capsule().strokeBorder(Color.accent.opacity(on ? 0.7 : 0), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("sound.preset")
                    }
                }
            }
            .scrollIndicators(.never)
            HStack {
                Image(systemName: "speaker.wave.2").foregroundStyle(.secondary)
                // Local while dragging; the host gets one command on release.
                Slider(value: Binding(get: { level ?? s.master }, set: { level = $0 })) { editing in
                    if !editing, let level { model.sendSound("setMaster", ["level": level]); self.level = nil }
                }
                .accessibilityLabel(Text("Âm lượng chung"))
                .accessibilityIdentifier("sound.master")
            }
            Toggle(isOn: Binding(get: { s.tick }, set: { model.sendSound("setTick", ["on": $0]) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Tích tắc")
                    Text("Chỉ kêu khi đồng hồ chạy").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("sound.tick")
            Toggle("Tắt nhạc khi nghỉ", isOn: Binding(get: { s.hushOnBreak }, set: { model.sendSound("setHush", ["on": $0]) }))
                .accessibilityIdentifier("sound.hush")
            HStack {
                Button("Trộn ngẫu nhiên", systemImage: "shuffle") { model.sendSound("shuffle") }.accessibilityIdentifier("sound.shuffle")
                Spacer()
                if s.playing { Button("Dừng", systemImage: "stop.fill", role: .destructive) { model.sendSound("stop") }.accessibilityIdentifier("sound.stop") }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 340)
        .tint(Color.accent)
    }
}
#endif
