#if os(macOS)
import AppKit
import SwiftUI

/// Where the app shows up: the menu bar item is always there, only the Dock icon is optional.
enum AppPresence: String, CaseIterable, Identifiable {
    case dock, menuBar

    static let key = "appPresence"
    static var current: AppPresence { UserDefaults.standard.string(forKey: key).flatMap(AppPresence.init) ?? .dock }

    var id: String { rawValue }
    var title: String { self == .dock ? String(localized: "Dock và thanh menu") : String(localized: "Chỉ thanh menu") }

    @MainActor func apply() {
        // `swift run` binaries launch as background agents, so .regular must be set explicitly.
        NSApplication.shared.setActivationPolicy(self == .dock ? .regular : .accessory)
    }
}

struct AppPresencePicker: View {
    @AppStorage(AppPresence.key) private var presence: AppPresence = .dock

    var body: some View {
        Picker("Hiện app ở", selection: $presence) {
            ForEach(AppPresence.allCases) { Text($0.title).tag($0) }
        }
        // The policy switch deactivates the app; without this the window drops behind other windows.
        .onChange(of: presence) { _, p in
            p.apply()
            NSApp.activate()
        }
    }
}
#endif
