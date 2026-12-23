import SwiftUI

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif

/// Drawn from docs/brand by scripts/app-icons.sh.
enum AppIconStyle: String, CaseIterable, Identifiable {
    case clay, flat, pocket, dial, desk

    var id: String { rawValue }
    /// Clay is the bundle icon, so it carries the plain name.
    var asset: String { self == .clay ? "AppIcon" : "AppIcon-\(rawValue)" }

    var title: String {
        switch self {
        case .clay: "Clay 3D"
        case .flat: String(localized: "Vòng giờ")
        case .pocket: String(localized: "Túi")
        case .dial: String(localized: "Mặt số")
        case .desk: String(localized: "Bàn")
        }
    }

    var image: PlatformImage? {
        #if SWIFT_PACKAGE
        let url = Bundle.module.url(forResource: asset, withExtension: "png", subdirectory: "Resources")
        #else
        let url = Bundle.main.url(forResource: asset, withExtension: "png")
        #endif
        return url.flatMap { PlatformImage(contentsOfFile: $0.path) }
    }

    #if os(macOS)
    static let key = "appIconStyle"
    static var current: AppIconStyle { UserDefaults.standard.string(forKey: key).flatMap(AppIconStyle.init) ?? .clay }

    // Only the running Dock icon follows this; Finder and a closed app keep the bundle's AppIcon.icns.
    @MainActor func apply() {
        if let image { NSApplication.shared.applicationIconImage = image }
    }
    #else
    @MainActor static var current: AppIconStyle {
        allCases.first { $0.asset == UIApplication.shared.alternateIconName } ?? .clay
    }

    @MainActor func apply() async throws {
        try await UIApplication.shared.setAlternateIconName(self == .clay ? nil : asset)
    }
    #endif
}

#if os(macOS)
extension NSImage {
    /// docs/brand/pocket.svg simplified for the 18 pt menu bar: phone with its ring, pocket with its seam.
    @MainActor static let pocketMark: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()

            // Solid, not outlined: an outlined phone over the pocket reads as a padlock.
            let phone = NSBezierPath()
            phone.move(to: NSPoint(x: 4.5, y: 7.8))
            phone.line(to: NSPoint(x: 4.5, y: 2.5))
            phone.curve(to: NSPoint(x: 6.5, y: 0.5), controlPoint1: NSPoint(x: 4.5, y: 1.4), controlPoint2: NSPoint(x: 5.4, y: 0.5))
            phone.line(to: NSPoint(x: 11.5, y: 0.5))
            phone.curve(to: NSPoint(x: 13.5, y: 2.5), controlPoint1: NSPoint(x: 12.6, y: 0.5), controlPoint2: NSPoint(x: 13.5, y: 1.4))
            phone.line(to: NSPoint(x: 13.5, y: 7.8))
            phone.close()
            for r in [2.4, 1.2] { phone.appendOval(in: NSRect(x: 9 - r, y: 4.4 - r, width: 2 * r, height: 2 * r)) }
            phone.windingRule = .evenOdd
            phone.fill()

            let pocket = NSBezierPath()
            pocket.move(to: NSPoint(x: 2.5, y: 9.3))
            pocket.line(to: NSPoint(x: 15.5, y: 9.3))
            pocket.line(to: NSPoint(x: 15.5, y: 14))
            pocket.curve(to: NSPoint(x: 14.3, y: 15.6), controlPoint1: NSPoint(x: 15.5, y: 14.9), controlPoint2: NSPoint(x: 15.1, y: 15.3))
            pocket.line(to: NSPoint(x: 9, y: 17.2))
            pocket.line(to: NSPoint(x: 3.7, y: 15.6))
            pocket.curve(to: NSPoint(x: 2.5, y: 14), controlPoint1: NSPoint(x: 2.9, y: 15.3), controlPoint2: NSPoint(x: 2.5, y: 14.9))
            pocket.close()
            pocket.lineWidth = 1
            pocket.lineJoinStyle = .round
            pocket.stroke()
            pocket.appendRect(NSRect(x: 4, y: 11, width: 10, height: 1))
            pocket.windingRule = .evenOdd
            pocket.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
#endif

struct AppIconPicker: View {
    #if os(macOS)
    @AppStorage(AppIconStyle.key) private var style: AppIconStyle = .clay
    #else
    @State private var style = AppIconStyle.current
    @State private var failed = false
    #endif

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 8)], spacing: 12) {
            ForEach(AppIconStyle.allCases) { s in
                let on = s == style
                Button { pick(s) } label: {
                    VStack(spacing: 6) {
                        icon(s)
                        Text(verbatim: s.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                            .fontWeight(on ? .semibold : .regular).foregroundStyle(on ? Color.fg : Color.fg2)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: s.title))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("settings.icon.\(s.rawValue)")
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Biểu tượng app")
        #if os(iOS)
        .alert("Không đổi được biểu tượng", isPresented: $failed) {}
        #endif
    }

    private func icon(_ s: AppIconStyle) -> some View {
        image(s).resizable().interpolation(.high).frame(width: 64, height: 64)
            // The tile fills 824/1024 of the bitmap, so 64 pt shows a 51.5 pt tile.
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(s == style ? Color.accent : .clear, lineWidth: 2).padding(2)
            }
    }

    private func image(_ s: AppIconStyle) -> Image {
        guard let i = s.image else { return Image(systemName: "app.dashed") }
        #if os(macOS)
        return Image(nsImage: i)
        #else
        return Image(uiImage: i)
        #endif
    }

    private func pick(_ s: AppIconStyle) {
        guard s != style else { return }
        #if os(macOS)
        style = s
        s.apply()
        #else
        Task {
            do { try await s.apply() } catch {
                log.error("setAlternateIconName \(s.asset) failed: \(error)")
                failed = true
            }
            style = .current
        }
        #endif
    }
}
