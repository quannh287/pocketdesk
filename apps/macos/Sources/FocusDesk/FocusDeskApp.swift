import SwiftUI

@main
struct FocusDeskApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientation
    #endif
    @State private var store = Store()
    #if os(macOS)
    @State private var host = HostModel()
    #endif

    init() {
        #if os(macOS)
        // `swift run` binaries launch as background agents without a Dock icon or windows in front
        NSApplication.shared.setActivationPolicy(.regular)
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Resources"), let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
        #endif
        Font.registerAppFont()
    }

    var body: some Scene {
        #if os(macOS)
        Window("PocketDesk", id: "tasks") {
            TaskListView().environment(store)
        }
        .defaultSize(width: 1040, height: 720)

        Window("Focus", id: "focus") {
            FocusView().environment(store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 440)

        Window("Điện thoại", id: "phone") {
            PhoneView().environment(host)
        }
        .defaultSize(width: 500, height: 600)

        MenuBarExtra {
            PhoneMenu().environment(host)
        } label: {
            Image(systemName: host.isConnected ? "iphone.radiowaves.left.and.right" : "iphone")
        }

        Settings { SettingsView().environment(store) }
        #else
        // iPhone app: a thin client of the Mac (docs/adr/0002); it no longer talks to ADO itself
        WindowGroup { PocketRoot() }
        #endif
    }
}
