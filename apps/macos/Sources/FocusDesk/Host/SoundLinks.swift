#if os(macOS)
import Foundation
import SoundKit

/// `pocketdesk://sound/preset/Power%20Nap`, `…/shuffle`, `…/stop`; `soundbar://preset/…` keeps old Shortcuts working.
enum SoundLinks {
    @MainActor static func handle(_ url: URL, host: HostModel) {
        let mixer = host.mixer
        var parts = url.pathComponents.filter { $0 != "/" }
        var verb = url.host
        if url.scheme == "pocketdesk" {
            guard verb == "sound", let v = parts.first else { return }
            verb = v
            parts.removeFirst()
        }
        switch verb {
        case "preset":
            guard let name = parts.first, let preset = mixer.presets.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) else { return }
            mixer.apply(preset)
        case "shuffle": mixer.shuffle()
        case "stop": host.stopSounds()
        default: break
        }
    }
}
#endif
