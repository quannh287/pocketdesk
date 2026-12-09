#if os(macOS)
import AppKit
import SwiftUI

// Only the running Dock icon follows this; Finder and a closed app keep the bundle's AppIcon.icns.
enum AppIconStyle: String, CaseIterable, Identifiable {
    case clay, flat

    static let key = "appIconStyle"
    static var current: AppIconStyle { UserDefaults.standard.string(forKey: key).flatMap(AppIconStyle.init) ?? .clay }

    var id: String { rawValue }
    var title: String { self == .clay ? "Clay 3D" : String(localized: "Phẳng") }

    var image: NSImage? {
        let name = self == .clay ? "AppIcon" : "AppIconFlat"
        return Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Resources").flatMap(NSImage.init(contentsOf:))
    }

    // Menu pickers ignore .frame on a resizable image and stretch it; a fixed-size bitmap stays square.
    var thumbnail: NSImage? {
        guard let image else { return nil }
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }

    @MainActor func apply() {
        if let image { NSApplication.shared.applicationIconImage = image }
    }
}

struct AppIconPicker: View {
    @AppStorage(AppIconStyle.key) private var style: AppIconStyle = .clay

    var body: some View {
        Picker("App icon", selection: $style) {
            ForEach(AppIconStyle.allCases) { s in
                Label {
                    Text(s.title)
                } icon: {
                    if let image = s.thumbnail { Image(nsImage: image) }
                }
                .tag(s)
            }
        }
        .onChange(of: style) { _, s in s.apply() }
    }
}
#endif
