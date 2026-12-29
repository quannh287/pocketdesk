import SwiftUI

@main
struct FocusDeskApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientation
    #endif
    #if os(macOS)
    @State private var host = HostModel()
    @Environment(\.openWindow) private var openWindow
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
                .onOpenURL { SoundLinks.handle($0, host: host) }
        }
        .defaultSize(width: 1100, height: 700)
        .defaultLaunchBehavior(AppPresence.current == .menuBar ? .suppressed : .automatic)
        .commands {
            TaskCommands()
            CommandGroup(replacing: .appSettings) {
                Button("Cài đặt…") { host.page = .settings; openWindow(id: "main"); NSApp.activate() }.keyboardShortcut(",")
            }
        }

        Window("Focus", id: "focus") {
            FocusView().environment(host)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 440)
        .defaultLaunchBehavior(.suppressed)

        Window("Tập chú ý", id: "attention") {
            AttentionView().environment(host)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 680)
        .defaultLaunchBehavior(.suppressed)

        MenuBarExtra {
            PhoneMenu().environment(host)
        } label: {
            (host.menuBarStatus.symbol.map { Image(systemName: $0) } ?? Image(nsImage: .pocketMark))
                .accessibilityLabel(host.menuBarStatus.text)
                .task {
                    host.openWindow = { openWindow.toFront($0) }
                    LiveWallpaper.shared.energy = { host.focus.sunEnergy(now: Int64(HostModel.now().timeIntervalSince1970 * 1000)) }
                    LiveWallpaper.shared.ship = { host.focus.shipWay(now: Int64(HostModel.now().timeIntervalSince1970 * 1000)) }
                    LiveWallpaper.shared.focusing = { host.focus.isInFocusRound }
                    LiveWallpaper.shared.apply()
                }
        }
        #else
        // iPhone app: a thin client of the Mac (docs/adr/0002); it no longer talks to ADO itself
        WindowGroup { PocketRoot() }
        #endif
    }
}
