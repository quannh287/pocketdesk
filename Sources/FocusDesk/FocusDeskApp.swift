import SwiftUI

@main
struct FocusDeskApp: App {
    @State private var store = Store()

    // `swift run` binaries launch as background agents without a Dock icon or windows in front
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        Font.registerAppFont()
    }

    var body: some Scene {
        Window("Focus Desk", id: "tasks") {
            TaskListView().environment(store)
        }
        .defaultSize(width: 1040, height: 720)

        Window("Focus", id: "focus") {
            FocusView().environment(store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 440)

        Settings { SettingsView().environment(store) }
    }
}
