#if os(macOS)
import AppKit
import SwiftUI

/// The attention training sky under the desktop icons of every display. macOS has no public API for
/// animated wallpaper, so it is a window per display that lives as long as the app does.
@MainActor final class LiveWallpaper {
    static let key = "liveWallpaper"
    static let shared = LiveWallpaper()

    private var windows: [NSWindow] = []
    private var screens: [NSRect] = []

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LiveWallpaper.shared.apply() }
        }
    }

    func apply() {
        let wanted = UserDefaults.standard.bool(forKey: Self.key) ? NSScreen.screens.map(\.frame) : []
        // Moving the Dock posts the same notification; rebuilding then would restart the sky.
        guard wanted != screens else { return }
        screens = wanted
        windows.forEach { $0.close() }
        windows = wanted.map(Self.window)
    }

    private static func window(_ frame: NSRect) -> NSWindow {
        // A plain window counts as open, so clicking the Dock icon would no longer bring the main window back.
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.canHide = false
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        window.backgroundColor = .black
        window.contentView = NSHostingView(rootView: WallpaperSky(window: window))
        window.setFrame(frame, display: true)
        window.orderFront(nil)
        return window
    }
}

private struct WallpaperSky: View {
    weak var window: NSWindow?
    @Environment(\.displayScale) private var displayScale
    @State private var covered = false
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width * 0.5, geo.size.height * 0.42)
            ZStack {
                MilkyWay(scale: displayScale > 1 ? 8 : 4)
                StarrySky(paused: covered || saving)
                Glow(size: size * 0.9, breathing: false)
                SolarSystem(size: size, lapses: [], paused: covered || saving)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(.black)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        // Also posted when the screen locks or the display sleeps.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window, note.object as? NSWindow === window else { return }
            covered = !window.occlusionState.contains(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            saving = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

struct LiveWallpaperToggle: View {
    @AppStorage(LiveWallpaper.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Text("Hình nền động")
            Text("Hệ Mặt Trời của bài tập chú ý trên mọi màn hình. Tạm dừng khi bị che kín hoặc ở Chế độ nguồn điện thấp.")
        }
        .onChange(of: on) { LiveWallpaper.shared.apply() }
    }
}
#endif
