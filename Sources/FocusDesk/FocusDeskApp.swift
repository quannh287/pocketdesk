import SwiftUI

@main
struct FocusDeskApp: App {
    @State private var store = Store()

    init() {
        #if os(macOS)
        // `swift run` binaries launch as background agents without a Dock icon or windows in front
        NSApplication.shared.setActivationPolicy(.regular)
        #endif
        Font.registerAppFont()
    }

    var body: some Scene {
        #if os(macOS)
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
        #else
        // iOS has one window: the focus screen covers the picker while a session runs
        WindowGroup {
            NavigationStack { TaskListView() }
                .fullScreenCover(isPresented: $store.isFocusing) { FocusView().environment(store) }
                .environment(store)
        }
        #endif
    }
}
