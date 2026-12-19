import AVFoundation

public enum TickKind: String, CaseIterable, Identifiable, Sendable {
    case wall, desk, alarm
    public var id: String { rawValue }
}

/// Clock tick, a sound of its own beside the mixer: plays while on, and during a focus session
/// follows the clock. From bundled recordings; its engine runs only while ticking.
@MainActor
public final class Ticker: ObservableObject {
    @Published public var enabled = UserDefaults.standard.bool(forKey: "tick") {
        didSet { UserDefaults.standard.set(enabled, forKey: "tick"); refresh() }
    }
    @Published public var kind = TickKind(rawValue: UserDefaults.standard.string(forKey: "tickKind") ?? "") ?? .wall {
        didSet { UserDefaults.standard.set(kind.rawValue, forKey: "tickKind"); sounds = nil }
    }
    @Published public var volume: Float = UserDefaults.standard.object(forKey: "tickVolume") as? Float ?? 0.35 {
        didSet { UserDefaults.standard.set(volume, forKey: "tickVolume"); player.volume = volume }
    }
    /// Breaks stay quiet unless the user asks otherwise.
    @Published public var focusOnly = UserDefaults.standard.object(forKey: "tickFocusOnly") as? Bool ?? true {
        didSet { UserDefaults.standard.set(focusOnly, forKey: "tickFocusOnly"); refresh() }
    }
    /// Double time in the last minute of a Pomodoro phase.
    @Published public var rush = UserDefaults.standard.bool(forKey: "tickRush") {
        didSet { UserDefaults.standard.set(rush, forKey: "tickRush") }
    }
    private var session = false
    private var running = false
    private var focusPhase = true
    private var endsAt: Date?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!  // the bundled WAVs' format; scheduleBuffer rejects any other
    private var sounds: [AVAudioPCMBuffer]?
    private var timer: Timer?
    private var halfBeats = 0

    public init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.volume = volume
    }

    /// Mirrors the focus snapshot; `endsAt` is nil when the clock counts up.
    public func follow(session: Bool, running: Bool, focusPhase: Bool, endsAt: Date?) {
        self.session = session
        self.running = running
        self.focusPhase = focusPhase
        self.endsAt = endsAt
        refresh()
    }

    private func refresh() {
        let on = enabled && (!session || running && (focusPhase || !focusOnly))
        if on, timer == nil { start() } else if !on, timer != nil { stop() }
    }

    private func start() {
        guard (try? engine.start()) != nil else { return }
        player.play()
        halfBeats = 0
        beat()
        // Half-second grain so the last-minute double time needs no second timer.
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.halfBeat() }
        }
        // .common, or the tick stalls while a menu or popover tracks events.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        player.stop()
        engine.stop()
    }

    private func halfBeat() {
        halfBeats += 1
        let left = endsAt?.timeIntervalSinceNow ?? .infinity
        if halfBeats.isMultiple(of: 2) || (rush && left > 0 && left <= 60) { beat() }
    }

    private var beatIndex = 0

    private func beat() {
        let clips = sounds ?? Self.clips(kind)
        sounds = clips
        guard !clips.isEmpty else { return }
        player.scheduleBuffer(clips[beatIndex % clips.count])
        beatIndex += 1
    }

    /// Length of one beat in the bundled files; see Resources/ticks-credits.txt.
    nonisolated static let slot = 0.25

    /// A real clock's consecutive beats, played in turn: the tick/tock alternation and small
    /// irregularities are what make it read as a clock, and one repeated sample loses both.
    nonisolated static func clips(_ kind: TickKind) -> [AVAudioPCMBuffer] {
        guard let url = Bundle.module.url(forResource: "tick-\(kind.rawValue)", withExtension: "wav", subdirectory: "Resources"),
              let file = try? AVAudioFile(forReading: url),
              let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: all)) != nil else { return [] }
        let size = AVAudioFrameCount(file.processingFormat.sampleRate * slot)
        return stride(from: 0, to: all.frameLength, by: Int(size)).compactMap { start in
            let n = min(size, all.frameLength - start)
            guard let clip = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else { return nil }
            clip.frameLength = n
            clip.floatChannelData![0].update(from: all.floatChannelData![0] + Int(start), count: Int(n))
            return clip
        }
    }
}
