#if os(macOS)
import CoreGraphics
import Foundation

/// Maps of the Sun and planets, painted once: longitude across, height on the disk down. Features follow the
/// real bodies, the coastlines and swirls between them are noise.
enum Surface: CaseIterable {
    case sun, mercury, venus, earth, mars, jupiter, saturn, uranus, neptune

    private typealias RGB = SIMD3<Double>

    static func paintAll() -> [Surface: CGImage] {
        Dictionary(uniqueKeysWithValues: allCases.compactMap { s in s.paint().map { (s, $0) } })
    }

    private func paint() -> CGImage? {
        let w = 192, h = 96
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for y in 0..<h {
            for x in 0..<w {
                let color = color(Double(x) / Double(w), 1 - 2 * (Double(y) + 0.5) / Double(h))
                for c in 0..<3 { pixels[(y * w + x) * 4 + c] = UInt8(min(255, max(0, color[c] * 255))) }
            }
        }
        return context.makeImage()
    }

    /// `u` is longitude 0..<1, `v` the sine of the latitude, north at 1.
    private func color(_ u: Double, _ v: Double) -> RGB {
        switch self {
        case .sun:
            // Sunspots gather in groups 10 to 30 degrees either side of the equator.
            let grain = noise(u, v, 24, 6, 3)
            var spots = 0.0
            for (x, y, size) in [(0.06, 0.31, 1.0), (0.085, 0.27, 0.6), (0.10, 0.33, 0.45), (0.38, -0.36, 0.8), (0.41, -0.31, 0.5),
                                 (0.63, 0.21, 0.55), (0.65, 0.24, 0.35), (0.84, -0.22, 0.7), (0.87, -0.25, 0.45)] {
                spots = max(spots, spot(u, v, x, y, 0.02 * size, 0.07 * size))
            }
            return mix(mix(rgb(0xFFE0A6), rgb(0xFFFFF6), step(grain, 0.36, 0.56)), rgb(0x8A4A1C), spots * 0.75)
        case .mercury:
            let rough = noise(u, v, 14, 7, 11)
            return mix(rgb(0x5E5955), rgb(0xC2BBB2), step(rough, 0.3, 0.7))
        case .venus:
            // Cloud all over, drawn out into a sideways V by the wind.
            let streak = noise(u + 0.12 * abs(v), v, 4, 9, 23)
            return mix(rgb(0xC9A968), rgb(0xFBF1D4), step(streak, 0.3, 0.65))
        case .earth:
            let land = step(noise(u, v, 5, 2.6, 37), 0.51, 0.55)
            let dry = step(abs(abs(v) - 0.4), 0.22, 0.05)
            let ground = mix(rgb(0x3F7A3A), rgb(0xC2A468), dry)
            let ice = step(abs(v) + 0.1 * noise(u, v, 8, 4, 5), 0.93, 0.98)
            let cloud = step(noise(u + 0.1 * v, v, 7, 8, 61), 0.52, 0.68)
            return mix(mix(mix(rgb(0x1B4F9C), ground, land), rgb(0xF4F8FC), ice), rgb(0xFFFFFF), cloud * 0.85)
        case .mars:
            let dark = step(noise(u, v, 5, 3, 71), 0.5, 0.62)
            let cap = step(abs(v) + 0.06 * noise(u, v, 9, 3, 7), 0.93, 0.97)
            return mix(mix(rgb(0xD0703F), rgb(0x6E3A28), dark * 0.8), rgb(0xF7EDE6), cap)
        case .jupiter:
            let wave = 0.10 * (noise(u, v, 12, 10, 83) - 0.5)
            let belt = belts(v + wave, [(0.17, 0.07, 1), (-0.19, 0.08, 0.95), (0.46, 0.04, 0.6), (-0.50, 0.05, 0.55), (0.72, 0.06, 0.5), (-0.76, 0.08, 0.5)])
            let base = mix(rgb(0xF0E2C8), rgb(0x9C6440), belt)
            let poles = mix(base, rgb(0x9A8C7E), step(abs(v), 0.75, 1) * 0.6)
            // The Great Red Spot, 22 degrees south, in its pale hollow.
            let hollow = mix(poles, rgb(0xF6EAD6), spot(u, v, 0.3, -0.37, 0.075, 0.19))
            return mix(hollow, rgb(0xC4472A), min(1, 1.3 * spot(u, v, 0.3, -0.37, 0.05, 0.12)))
        case .saturn:
            let belt = belts(v + 0.03 * noise(u, v, 6, 6, 97), [(0.2, 0.08, 0.8), (-0.22, 0.08, 0.8), (0.52, 0.07, 0.6), (-0.55, 0.07, 0.6)])
            return mix(mix(rgb(0xF3E2B4), rgb(0xC7A469), belt), rgb(0xA39A78), step(v, 0.75, 0.95) * 0.6)
        case .uranus:
            // Almost featureless, with a brighter cap over the pole.
            return mix(rgb(0x9AD3DB), rgb(0xE2F6F6), step(v, 0.2, 0.9))
        case .neptune:
            let belt = belts(v, [(0.35, 0.15, 0.5), (-0.65, 0.12, 0.6)])
            let storm = spot(u, v, 0.4, -0.34, 0.06, 0.14)
            let cirrus = step(noise(u, v, 5, 22, 113), 0.56, 0.68) * step(abs(v), 0.75, 0.3)
            return mix(mix(mix(rgb(0x7FB2EA), rgb(0x4F86CC), belt), rgb(0x2C5596), storm), rgb(0xFFFFFF), cirrus * 0.7)
        }
    }

    // MARK: - Paint

    private func rgb(_ hex: UInt32) -> RGB { RGB(Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)) / 255 }
    private func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * t }

    /// 0 at `from`, 1 at `to`, smooth between; `from` may be the larger.
    private func step(_ x: Double, _ from: Double, _ to: Double) -> Double {
        let t = min(1, max(0, (x - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    private func spot(_ u: Double, _ v: Double, _ x: Double, _ y: Double, _ wide: Double, _ tall: Double) -> Double {
        exp(-pow((u - x) / wide, 4) - pow((v - y) / tall, 4))
    }

    private func belts(_ v: Double, _ all: [(at: Double, half: Double, depth: Double)]) -> Double {
        all.reduce(0) { max($0, $1.depth * exp(-pow((v - $1.at) / $1.half, 4))) }
    }

    /// Noise that meets itself where the map wraps around.
    private func noise(_ u: Double, _ v: Double, _ fine: Double, _ tall: Double, _ seed: Double) -> Double {
        let u = u - u.rounded(.down)
        let here = Noise.clouds(u * fine + seed, v * tall + seed)
        let seam = step(u, 0.8, 1)
        return seam == 0 ? here : here * (1 - seam) + Noise.clouds((u - 1) * fine + seed, v * tall + seed) * seam
    }
}

/// The same on every run, so nothing in the sky changes shape.
enum Noise {
    /// Five octaves of value noise, 0...1.
    static func clouds(_ x: Double, _ y: Double) -> Double {
        var sum = 0.0, weight = 0.5, x = x, y = y
        for _ in 0..<5 {
            let xi = x.rounded(.down), yi = y.rounded(.down)
            let fx = x - xi, fy = y - yi
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let i = Int(xi), j = Int(yi)
            let top = hash(i, j) * (1 - sx) + hash(i + 1, j) * sx
            let bottom = hash(i, j + 1) * (1 - sx) + hash(i + 1, j + 1) * sx
            sum += weight * (top * (1 - sy) + bottom * sy)
            weight /= 2; x = x * 2 + 17.3; y = y * 2 + 9.1
        }
        return sum / 0.96875
    }

    /// 0..<1.
    static func hash(_ a: Int, _ b: Int) -> Double {
        var n = UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F
        n = (n ^ n >> 31) &* 0xBF58_476D_1CE4_E5B9
        n = (n ^ n >> 29) &* 0x94D0_49BB_1331_11EB
        return Double((n ^ n >> 32) >> 11) / Double(1 << 53)
    }
}
#endif
