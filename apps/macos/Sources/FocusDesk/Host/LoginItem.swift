#if os(macOS)
import ServiceManagement
import SwiftUI

/// Opens PocketDesk at login so a phone can reach the host without anyone starting it.
enum LoginItem {
    // `swift run` has no bundle id, and SMAppService only registers real app bundles.
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    /// Turns it on the first time the installed app runs; after that only the toggle or System Settings decide.
    static func registerOnce() {
        let key = "loginItemRegistered"
        guard isAvailable, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }
}

struct LoginItemToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        // Swift 6.3.3 crashes in IRGen on the thunk for a method reference passed as Binding.set; a closure avoids it.
        Toggle("Mở PocketDesk khi đăng nhập", isOn: Binding(get: { status == .enabled }, set: { set($0) }))
            .disabled(!LoginItem.isAvailable)
        if !LoginItem.isAvailable {
            Text("Chỉ có khi chạy bản cài trong /Applications (scripts/macos-app.sh).").foregroundStyle(.secondary)
        } else if status == .requiresApproval {
            Button("Cho phép trong Cài đặt hệ thống…") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error { Text(error).foregroundStyle(Color.accent) }
    }

    private func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
#endif
