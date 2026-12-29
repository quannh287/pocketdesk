#if os(macOS)
import SwiftUI

/// The band of the galaxy seen from inside, toward its centre: that way the Sun's path runs along the band
/// and the bulge sits behind it. It is too far away to move, so it is painted once.
struct MilkyWay: View {
    /// Image pixels per computed cloud pixel; 4 makes 1920 x 1200.
    var scale = 4
    @State private var image: CGImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().transition(.opacity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                let course = SolarSystem.course.radians, scale = scale
                let painted = await Task.detached(priority: .userInitiated) { Self.paint(course: course, scale: scale) }.value
                withAnimation(.easeIn(duration: 1.5)) { image = painted }
            }
    }

    private typealias RGB = SIMD3<Double>

    /// Clouds are soft, so they are computed small and scaled up; the unresolved stars are drawn at full size.
    nonisolated private static func paint(course: Double, scale: Int) -> CGImage? {
        let w = 480, h = 300
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info),
              let large = CGContext(data: nil, width: w * scale, height: h * scale, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info),
              let pixels = small.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var light = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                // Unit: the image height, from its centre.
                let u = (Double(x) - Double(w) / 2) / Double(h), v = (Double(y) - Double(h) / 2) / Double(h)
                let color = glow(along: u * cos(course) + v * sin(course), across: v * cos(course) - u * sin(course))
                light[y * w + x] = color.max()
                for c in 0..<3 {
                    // Noise under one step hides the bands 8 bits leave in a dark gradient.
                    pixels[(y * w + x) * 4 + c] = UInt8(min(255, max(0, color[c] * 255 + Noise.hash(x + c * 977, y))))
                }
            }
        }
        guard let clouds = small.makeImage() else { return nil }
        large.interpolationQuality = .high
        large.draw(clouds, in: CGRect(x: 0, y: 0, width: w * scale, height: h * scale))
        for i in 0..<160_000 {
            let x = Noise.hash(i, 11) * Double(w), y = Noise.hash(i, 12) * Double(h)
            guard Noise.hash(i, 13) < light[Int(y) * w + Int(x)] * 0.9 else { continue }
            let size = (1 + Noise.hash(i, 15)) * max(1, Double(scale) / 6)
            large.setFillColor(red: 1, green: 0.96, blue: 0.9, alpha: 0.08 + 0.4 * pow(Noise.hash(i, 14), 4))
            large.fillEllipse(in: CGRect(x: x * Double(scale), y: (Double(h) - y) * Double(scale), width: size, height: size))
        }
        return large.makeImage()
    }

    /// Ionised hydrogen along the band: where, how far off the middle, how wide.
    nonisolated private static let nebulae: [(along: Double, across: Double, radius: Double)] = [
        (-0.62, 0.035, 0.018), (-0.36, -0.06, 0.010), (0.21, 0.075, 0.014), (0.40, -0.03, 0.008), (0.66, 0.04, 0.019),
    ]

    nonisolated private static func glow(along: Double, across: Double) -> RGB {
        let b = across + 0.09 * (Noise.clouds(along * 2, 3.1) - 0.5)
        let bulge = exp(-pow(along / 0.38, 2) - pow(b / 0.17, 2))
        let disk = exp(-pow(b / 0.13, 2))
        // The Great Rift: dust in front of the middle of the band, splitting it in two.
        let lane = b - 0.02 - 0.07 * (Noise.clouds(along * 3, 8.7) - 0.5)
        let patches = min(1, max(0, (Noise.clouds(along * 6 + 20, b * 14) - 0.34) / 0.22))
        let dust = exp(-pow(lane / 0.045, 2)) * patches
        let texture = 0.35 + 1.3 * Noise.clouds(along * 5 + 40, b * 9 + 5)
        // Old yellow stars in the bulge, young blue ones out in the arms; dust reddens what gets through.
        let warm = min(1, bulge * 1.1 + dust * 0.4)
        let tint = RGB(0.74, 0.82, 1) * (1 - warm) + RGB(1, 0.83, 0.60) * warm
        var color = tint * ((0.17 * disk + 0.2 * bulge) * texture * (1 - 0.85 * dust))
        for n in nebulae {
            let far = (pow(along - n.along, 2) + pow(across - n.across, 2)) / (n.radius * n.radius)
            if far < 9 { color += RGB(0.85, 0.27, 0.38) * (0.5 * exp(-far) * pow(Noise.clouds(along * 60, across * 60), 1.5)) }
        }
        return color
    }
}
#endif
