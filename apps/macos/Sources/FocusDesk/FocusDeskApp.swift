import SwiftUI

@main
struct FocusDeskApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientation
    #endif
    #if os(macOS)
    @State private var host = HostModel()
    #endif

    init() {
        #if os(macOS)
        AppPresence.current.apply()
        LoginItem.registerOnce()
        AppIconStyle.current.apply()
        #endif
        Font.registerAppFont()
    }

    var body: some Scene {
        #if os(macOS)
        Window("PocketDesk", id: "main") {
            AdminView().environment(host)
        }
        .defaultSize(width: 1100, height: 700)
        .defaultLaunchBehavior(AppPresence.current == .menuBar ? .suppressed : .automatic)
        .commands { TaskCommands() }

        Window("Focus", id: "focus") {
            FocusView().environment(host)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 440)
        .defaultLaunchBehavior(.suppressed)

        MenuBarExtra {
            PhoneMenu().environment(host)
        } label: {
            Image(systemName: host.focus.isFocusing ? "timer" : host.isConnected ? "iphone.radiowaves.left.and.right" : "iphone")
        }

        Settings {
            Form {
                Section("Giao diện") {
                    ThemePicker()
                    AppIconPicker()
                }
                Section {
                    AppPresencePicker()
                } header: {
                    Text("Hiển thị")
                } footer: {
                    Text("Ở chế độ chỉ thanh menu, mở cửa sổ và Cài đặt từ icon PocketDesk trên thanh menu.")
                }
                Section("Khởi động") { LoginItemToggle() }
                AgentSection().environment(host)
            }
                .formStyle(.grouped)
                .frame(width: 420, height: 560)
                .preferredColorScheme(.app)
        }
        #else
        // iPhone app: a thin client of the Mac (docs/adr/0002); it no longer talks to ADO itself
        WindowGroup { PocketRoot() }
        #endif
    }
}
