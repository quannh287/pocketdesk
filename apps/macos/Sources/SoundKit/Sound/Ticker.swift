import AVFoundation

public enum TickKind: String, CaseIterable, Identifiable, Sendable {
    case classic, soft, wood
    public var id: String { rawValue }
}

/// Clock tick for focus sessions. Synthesized, so it ships no asset, and its engine runs only while ticking.
@MainActor
public final class Ticker: ObservableObject {
    @Published public var enabled = UserDefaults.standard.bool(forKey: "tick") {
        didSet { UserDefaults.standard.set(enabled, forKey: "tick"); refresh() }
    }
    @Published public var kind = TickKind(rawValue: UserDefaults.standard.string(forKey: "tickKind") ?? "") ?? .classic {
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
    @Published public private(set) var previewing = false

    private var running = false
    private var focusPhase = true
    private var endsAt: Date?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var sounds: (tick: AVAudioPCMBuffer, tock: AVAudioPCMBuffer)?
    private var timer: Timer?
    private var halfBeats = 0

    public init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        player.volume = volume
    }

    /// Mirrors the focus snapshot; `endsAt` is nil when the clock counts up.
    public func follow(running: Bool, focusPhase: Bool, endsAt: Date?) {
        self.running = running
        self.focusPhase = focusPhase
        self.endsAt = endsAt
        refresh()
    }

    public func preview(_ on: Bool) {
        previewing = on
        refresh()
    }

    private func refresh() {
        let on = previewing || (enabled && running && (focusPhase || !focusOnly))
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

    private var tockNext = false

    private func beat() {
        let s = sounds ?? (Self.click(kind, high: true, format: format), Self.click(kind, high: false, format: format))
        sounds = s
        player.scheduleBuffer(tockNext ? s.tock : s.tick)
        tockNext.toggle()
    }

    /// A decaying tone with some noise on top; the noise is what reads as a mechanism rather than a beep.
    nonisolated static func click(_ kind: TickKind, high: Bool, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let (freq, decay, noise): (Double, Double, Double) = switch kind {
        case .classic: (high ? 2400 : 1800, 0.010, 0.35)
        case .soft: (high ? 900 : 700, 0.018, 0)
        case .wood: (high ? 1100 : 850, 0.025, 0.12)
        }
        let rate = format.sampleRate
        let count = Int(rate * 0.12)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        let out = buffer.floatChannelData![0]
        for i in 0 ..< count {
            let t = Double(i) / rate
            let tone = sin(2 * .pi * freq * t) * (1 - noise) + Double.random(in: -1 ... 1) * noise
            out[i] = Float(exp(-t / decay) * tone * 0.6)
        }
        return buffer
    }
}
