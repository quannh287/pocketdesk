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
