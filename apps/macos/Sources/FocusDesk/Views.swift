import OSLog
import SwiftUI

let log = Logger(subsystem: "FocusDesk", category: "ui")

enum Key {
    static let theme = "theme"
}

/// Color presets from DESIGN.md.
enum Theme: String, CaseIterable, Identifiable {
    case lumen, midnight, everforest, paper
    var id: Self { self }

    var tokens: [UInt32] {
        // ink, graphite, raise, fg, fg2, fg3, accent, positive, onAccent
        switch self {
        case .lumen: [0x000000, 0x0F1013, 0x1A1B20, 0xECE7DE, 0x8E8A82, 0x55524D, 0xFFB13B, 0x86B89D, 0x000000]
        case .midnight: [0x000000, 0x0B0F1A, 0x151B2B, 0xE6EAF5, 0x8A93AD, 0x525A73, 0x7AA2FF, 0x6FD3C0, 0x000000]
        case .everforest: [0x1E2326, 0x272E33, 0x2E383C, 0xD3C6AA, 0x9DA9A0, 0x7A8478, 0xA7C080, 0x83C092, 0x1E2326]
        case .paper: [0xF6F2E9, 0xFBF9F4, 0xEFEAE0, 0x1C1B18, 0x6B665D, 0xA39E94, 0xC26A00, 0x3F7D5E, 0xFFFFFF]
        }
    }
}

/// Views read `Color.fg` etc. in `body`, so Observation re-renders them when the theme changes.
@MainActor @Observable final class ThemeStore {
    static let shared = ThemeStore()
    var theme = Theme(rawValue: UserDefaults.standard.string(forKey: Key.theme) ?? "") ?? .lumen {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Key.theme) }
    }

    func color(_ i: Int) -> Color { theme.color(i) }
}

extension Theme {
    func color(_ i: Int) -> Color {
        let v = tokens[i]
        return Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

@MainActor extension Color {
    static var ink: Color { ThemeStore.shared.color(0) }
    static var graphite: Color { ThemeStore.shared.color(1) }
    static var raise: Color { ThemeStore.shared.color(2) }
    static var fg: Color { ThemeStore.shared.color(3) }
    static var fg2: Color { ThemeStore.shared.color(4) }
    static var fg3: Color { ThemeStore.shared.color(5) }
    static var accent: Color { ThemeStore.shared.color(6) }
    static var positive: Color { ThemeStore.shared.color(7) }
    static var onAccent: Color { ThemeStore.shared.color(8) }
}

private struct Wedge: Shape {
    let from: Double, to: Double

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: c)
        p.addArc(center: c, radius: rect.width / 2, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return p
    }
}

struct ThemePalettePreview: View {
    let theme: Theme

    var body: some View {
        ZStack {
            Circle().fill(theme.color(1))
            Wedge(from: -90, to: 90).fill(theme.color(6))
            Wedge(from: 90, to: 180).fill(theme.color(3))
        }
        .frame(width: 18, height: 18)
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
    }
}

struct ThemePicker: View {
    var body: some View {
        Picker("Chủ đề màu", selection: Bindable(ThemeStore.shared).theme) {
            ForEach(Theme.allCases) { theme in
                Label {
                    Text(theme.rawValue.capitalized)
                } icon: {
                    swatch(theme)
                }
                .tag(theme)
            }
        }
    }

    // Menu items drop custom views and keep only bitmaps, so the swatch is rasterized.
    @MainActor private func swatch(_ theme: Theme) -> Image {
        let r = ImageRenderer(content: ThemePalettePreview(theme: theme))
        r.scale = 3
        #if os(macOS)
        return r.nsImage.map { Image(nsImage: $0) } ?? Image(systemName: "circle.fill")
        #else
        return r.uiImage.map { Image(uiImage: $0) } ?? Image(systemName: "circle.fill")
        #endif
    }
}

@MainActor extension ColorScheme {
    static var app: ColorScheme { ThemeStore.shared.theme == .paper ? .light : .dark }
}

struct Check: View {
    enum Value { case off, on, mixed }
    let value: Value
    var size: CGFloat = 18

    var body: some View {
        let filled = value != .off
        Circle()
            .fill(filled ? Color.fg : .clear)
            .strokeBorder(filled ? Color.fg : Color.fg3, lineWidth: 1.5)
            .frame(width: size, height: size)
            .overlay {
                if filled {
                    Image(systemName: value == .on ? "checkmark" : "minus")
                        .font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(Color.ink)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.2), value: filled)
            .animation(.bouncy(duration: 0.35), value: value)
    }
}


extension Font {
    /// The app's only typeface; registered from the bundle at launch.
    static func app(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("JetBrains Mono", size: size).weight(weight)
    }

    static func registerAppFont() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "JetBrainsMono", withExtension: "ttf", subdirectory: "Resources")
            ?? bundle.url(forResource: "JetBrainsMono", withExtension: "ttf") else {
            return log.error("JetBrainsMono.ttf missing from bundle")
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

// MARK: - Adaptive layout

/// Layout metrics from the container's size. The Focus screen is mirrored to phones and panels, so
/// the window shape decides the layout — a size class would describe the Mac, not what you look at.
struct PaneLayout {
    let size: CGSize

    var short: CGFloat { min(size.width, size.height) }
    var long: CGFloat { max(size.width, size.height) }
    var landscape: Bool { size.width >= size.height }
    /// Below this a side list shrinks past reading size, so the main pane takes the whole container.
    var compact: Bool { short < 240 || long < 520 }
    /// Side by side in landscape, stacked in portrait.
    var stack: AnyLayout { landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0)) }
    /// What is left for the main pane once the side list takes its share of the long axis.
    var mainSize: CGSize {
        guard !compact else { return size }
        return landscape ? CGSize(width: size.width * (1 - Self.sideFraction), height: size.height)
                         : CGSize(width: size.width, height: size.height * (1 - Self.sideFraction))
    }

    /// Scale unit for content that is `ems` wide and `lines` tall in units — whichever axis binds.
    func unit(ems: CGFloat, lines: CGFloat) -> CGFloat { min(mainSize.width / ems, mainSize.height / lines) }

    /// Width in landscape, height in portrait — the side list's cross-axis size.
    var sideFrame: (width: CGFloat?, height: CGFloat?) {
        landscape ? (size.width * Self.sideFraction, nil) : (nil, size.height * Self.sideFraction)
    }

    private static let sideFraction: CGFloat = 0.38
}

extension GeometryProxy {
    var pane: PaneLayout { PaneLayout(size: size) }
}

struct TreeBranch: Shape {
    var isLast: Bool
    var trunkX: CGFloat
    var branchY: CGFloat
    var branchEnd: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: trunkX, y: 0))
        p.addLine(to: CGPoint(x: trunkX, y: isLast ? branchY : rect.maxY))
        p.move(to: CGPoint(x: trunkX, y: branchY))
        p.addLine(to: CGPoint(x: branchEnd, y: branchY))
        return p
    }
}


// MARK: - Liquid Glass fallbacks (iOS 18 has no glass APIs)

extension View {
    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26, macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.ultraThinMaterial, in: .capsule)
        }
    }

    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

struct GlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26, macOS 26, *) { GlassEffectContainer { content } } else { content }
    }
}
