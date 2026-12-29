#if os(macOS)
import AppKit
import ServiceManagement
import SoundKit

/// The `app` commands an agent sends (ADR 0033). The core has already checked the lease and asked
/// the person where it must; replies are codes for the agent, not text for the person.
@MainActor
enum AgentControl {
    private struct Refused: Error { let code: String }

    static func reply(_ action: String, _ json: String, host: HostModel) -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        var out: [String: Any]
        do { out = ["ok": try run(action, args, host)] } catch {
            out = ["error": (error as? Refused)?.code ?? error.localizedDescription]
        }
        if !JSONSerialization.isValidJSONObject(out) { out = ["error": "badReply"] }
        return (try? JSONSerialization.data(withJSONObject: out, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static func run(_ action: String, _ args: [String: Any], _ host: HostModel) throws -> Any {
        let mixer = host.mixer, pin = host.pin
        switch action {
        case "state": return state(host)
        case "open":
            let name = args["page"] as? String ?? ""
            if name == "focus" {
                guard host.focus.isFocusing else { throw Refused(code: "noSession") }
                host.openWindow("focus")
            } else {
                guard let page = Page(rawValue: name) else { throw bad("page") }
                host.page = page
                host.openWindow("main")
            }
        case "showPairing":
            host.page = .devices
            host.pairing = true
            host.openWindow("main")
        case "addKindle": host.addKindle()
        case "dismissError": host.error = nil
        case "set": try set(args, host)
        case "sound":
            guard let s = mixer.catalog.first(where: { $0.name == args["name"] as? String }) else { throw bad("name") }
            let volume = try args["volume"].map { try unit($0, "volume") }
            let on = try args["on"].map { try flag($0, "on") } ?? (volume != nil || !mixer.isOn(s.name))
            if on != mixer.isOn(s.name) { mixer.toggle(s) }
            // A sound still downloading joins the mix by itself, at its default volume.
            if on, let volume, mixer.isOn(s.name) { mixer.setVolume(s.name, Float(volume)) }
        case "applyPreset":
            guard let p = mixer.presets.first(where: { $0.name == args["name"] as? String }) else { throw bad("name") }
            mixer.apply(p)
        case "savePreset":
            guard !mixer.mix.isEmpty else { throw Refused(code: "nothingPlaying") }
            mixer.savePreset(try newPresetName(args["name"], mixer))
        case "renamePreset":
            mixer.renamePreset(try ownPreset(args["from"], "from", mixer), to: try newPresetName(args["to"], mixer))
        case "deletePreset": mixer.deletePreset(try ownPreset(args["name"], "name", mixer))
        case "shuffle":
            guard mixer.canAuto else { throw Refused(code: "nothingDownloaded") }
            mixer.shuffle()
        case "stopSounds": host.stopSounds()
        case "windows":
            pin.refreshCandidates()
            return pin.candidates.map { ["windowId": Int($0.id), "label": $0.label, "chosen": $0.id == pin.candidate?.id] as [String: Any] }
        case "pin":
            pin.refreshCandidates()
            guard let w = pin.candidates.first(where: { Int($0.id) == args["windowId"] as? Int })?.window else { throw bad("windowId") }
            pin.candidate = w
            pin.add(w)
        case "unpin":
            guard let w = pin.targets.first(where: { Int($0.id) == args["windowId"] as? Int }) else { throw bad("windowId") }
            guard pin.targets.count > 1 else { throw Refused(code: "lastPinnedWindow") }
            pin.drop(w.id)
        case "peek":
            guard pin.running, pin.working else { throw Refused(code: "notPinned") }
            pin.peek()
        default: throw Refused(code: "Unknown")
        }
        return [String: Any]()
    }

    // MARK: - State

    private static func state(_ host: HostModel) -> [String: Any] {
        let mixer = host.mixer, pin = host.pin
        return [
            "page": host.page.rawValue,
            "error": host.error ?? NSNull(),
            "connectedPhones": host.connected.sorted(),
            "adoSyncing": host.adoSyncing,
            "adoError": host.adoErrorDetail ?? NSNull(),
            "settings": settings(host),
            "sound": [
                "mix": mixer.mix.mapValues(Double.init),
                "preset": mixer.playingName ?? NSNull(),
                "hushed": mixer.hushed,
                "sounds": mixer.catalog.map { ["name": $0.name, "downloaded": mixer.downloaded.contains($0.name)] as [String: Any] },
                "presets": mixer.presets.map { ["name": $0.name, "mine": !Preset.builtin.contains($0)] as [String: Any] },
            ] as [String: Any],
            "pin": [
                "running": pin.running,
                "working": pin.working,
                "windowIds": pin.targets.map { Int($0.id) },
                "needsAccessibility": pin.fullScreenBlocked,
            ] as [String: Any],
        ]
    }

    static func settings(_ host: HostModel) -> [String: Any] {
        let mixer = host.mixer, tick = host.ticker, pin = host.pin
        return [
            "theme": ThemeStore.shared.theme.rawValue,
            "appIcon": AppIconStyle.current.rawValue,
            "appPresence": AppPresence.current.rawValue,
            "liveWallpaper": UserDefaults.standard.bool(forKey: LiveWallpaper.key),
            "wallpaperScene": WallpaperScene.current.rawValue,
            "attentionScene": AttentionScene.current.rawValue,
            "openAtLogin": SMAppService.mainApp.status == .enabled,
            "place": host.isPlaceAuto ? "auto" : host.place(at: HostModel.now())?.rawValue ?? "all",
            "boardWeekend": UserDefaults.standard.bool(forKey: boardWeekendKey),
            "pinOnFocus": host.pinOnFocus,
            "pinMode": pin.mode.rawValue,
            "pinIntensity": pin.intensity,
            "pinNudgeSeconds": pin.nudgeGrace,
            "pinWholeDisplay": pin.wholeDisplay,
            "pinFullScreen": pin.fullScreen,
            "soundOnFocus": host.soundOnFocus,
            "soundHushOnBreak": host.soundHushOnBreak,
            "soundStopOnEnd": host.soundStopOnEnd,
            "soundMaster": Double(mixer.master),
            "soundAutoEveryMinutes": mixer.autoEvery ?? NSNull(),
            "soundMuteAfterMinutes": mixer.muteAfter ?? NSNull(),
            "tick": tick.enabled,
            "tickKind": tick.kind.rawValue,
            "tickVolume": Double(tick.volume),
            "tickFocusOnly": tick.focusOnly,
            "tickRush": tick.rush,
        ]
    }

    // MARK: - Settings

    static let boardWeekendKey = "tasksBoardWeekend"

    /// Every value is checked before the first one is applied.
    private static func set(_ args: [String: Any], _ host: HostModel) throws {
        guard !args.isEmpty else { throw bad("settings") }
        let changes = try args.map { try change($0.key, $0.value, host) }
        for apply in changes { try apply() }
    }

    private static func change(_ key: String, _ v: Any, _ host: HostModel) throws -> () throws -> Void {
        let mixer = host.mixer, tick = host.ticker, pin = host.pin
        switch key {
        case "theme":
            let t: Theme = try choice(v, key)
            return { ThemeStore.shared.theme = t }
        case "appIcon":
            let s: AppIconStyle = try choice(v, key)
            return { UserDefaults.standard.set(s.rawValue, forKey: AppIconStyle.key); s.apply() }
        case "appPresence":
            let p: AppPresence = try choice(v, key)
            return { UserDefaults.standard.set(p.rawValue, forKey: AppPresence.key); p.apply() }
        case "liveWallpaper":
            let on = try flag(v, key)
            return { UserDefaults.standard.set(on, forKey: LiveWallpaper.key); LiveWallpaper.shared.apply() }
        case "wallpaperScene":
            let s: WallpaperScene = try choice(v, key)
            return { UserDefaults.standard.set(s.rawValue, forKey: WallpaperScene.key) }
        case "attentionScene":
            let s: AttentionScene = try choice(v, key)
            return { UserDefaults.standard.set(s.rawValue, forKey: AttentionScene.key) }
        case "openAtLogin":
            let on = try flag(v, key)
            guard LoginItem.isAvailable else { throw Refused(code: "notInstalled") }
            return { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        case "place":
            if v as? String == "auto" { return { host.autoPlace() } }
            if v as? String == "all" { return { host.pickPlace(nil, at: HostModel.now()) } }
            guard let p = (v as? String).flatMap(Place.init(rawValue:)) else { throw bad(key) }
            return { host.pickPlace(p, at: HostModel.now()) }
        case "boardWeekend":
            let on = try flag(v, key)
            return { UserDefaults.standard.set(on, forKey: boardWeekendKey) }
        case "pinOnFocus":
            let on = try flag(v, key)
            return { host.pinOnFocus = on }
        case "pinMode":
            let m: FocusMode = try choice(v, key)
            return { pin.mode = m; pin.applyAppearance() }
        case "pinIntensity":
            let n = try number(v, key, 0.2...1)
            return { pin.intensity = n; pin.applyIntensity() }
        case "pinNudgeSeconds":
            let n = try number(v, key, 0...600)
            return { pin.nudgeGrace = n; pin.persist() }
        case "pinWholeDisplay":
            let on = try flag(v, key)
            return { pin.wholeDisplay = on; pin.persist() }
        case "pinFullScreen":
            let on = try flag(v, key)
            return { pin.fullScreen = on; pin.persist(); pin.requestFullScreenAccess() }
        case "soundOnFocus":
            guard let name = v as? String, name.isEmpty || name == HostModel.lastMixTag || mixer.presets.contains(where: { $0.name == name })
            else { throw bad(key) }
            return { host.soundOnFocus = name }
        case "soundHushOnBreak":
            let on = try flag(v, key)
            return { host.soundHushOnBreak = on }
        case "soundStopOnEnd":
            let on = try flag(v, key)
            return { host.soundStopOnEnd = on }
        case "soundMaster":
            let n = try unit(v, key)
            return { mixer.setMaster(Float(n)) }
        case "soundAutoEveryMinutes":
            let n = try minutes(v, key)
            return { mixer.setAuto(n) }
        case "soundMuteAfterMinutes":
            let n = try minutes(v, key)
            return { mixer.mute(after: n) }
        case "tick":
            let on = try flag(v, key)
            return { tick.enabled = on }
        case "tickKind":
            let k: TickKind = try choice(v, key)
            return { tick.kind = k }
        case "tickVolume":
            let n = try unit(v, key)
            return { tick.volume = Float(n) }
        case "tickFocusOnly":
            let on = try flag(v, key)
            return { tick.focusOnly = on }
        case "tickRush":
            let on = try flag(v, key)
            return { tick.rush = on }
        default: throw bad(key)
        }
    }

    // MARK: - Arguments

    private static func bad(_ key: String) -> Refused { Refused(code: "badArgs: \(key)") }

    /// JSON `true` and `1` are both NSNumber; only the first one is a switch.
    private static func isBool(_ v: Any) -> Bool { CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID() }

    private static func flag(_ v: Any, _ key: String) throws -> Bool {
        guard isBool(v), let b = v as? Bool else { throw bad(key) }
        return b
    }

    private static func number(_ v: Any, _ key: String, _ range: ClosedRange<Double>) throws -> Double {
        guard !isBool(v), let n = v as? Double, range.contains(n) else { throw bad(key) }
        return n
    }

    private static func unit(_ v: Any, _ key: String) throws -> Double { try number(v, key, 0...1) }

    /// `null` turns it off.
    private static func minutes(_ v: Any, _ key: String) throws -> Int? {
        v is NSNull ? nil : Int(try number(v, key, 1...1440))
    }

    private static func choice<E: RawRepresentable>(_ v: Any, _ key: String) throws -> E where E.RawValue == String {
        guard let s = v as? String, let e = E(rawValue: s) else { throw bad(key) }
        return e
    }

    private static func ownPreset(_ v: Any?, _ key: String, _ mixer: Mixer) throws -> String {
        guard let name = v as? String, mixer.userPresets.contains(where: { $0.name == name }) else { throw bad(key) }
        return name
    }

    /// Never onto an existing name: saving or renaming over one would lose that mix silently.
    private static func newPresetName(_ v: Any?, _ mixer: Mixer) throws -> String {
        guard let name = (v as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name.count <= 100 else { throw bad("name") }
        guard !mixer.presets.contains(where: { $0.name == name }) else { throw Refused(code: "nameTaken") }
        return name
    }
}
#endif
