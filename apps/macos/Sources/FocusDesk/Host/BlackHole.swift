#if os(macOS)
import Foundation

/// A black hole that pulls in everything around it (ADR 0041), shaped like the one in Interstellar.
/// Lengths are in horizon radii, `unit` points each.
struct BlackHole {
    /// Points per horizon radius; its loose outer gas spans about twice `size`.
    let unit: Double
    var shakes: [Double] = []
    var energy = 0.5

    init(size: Double, shakes: [Double] = [], energy: Double = 0.5) {
        (unit, self.shakes, self.energy) = (size * 0.088, shakes, energy)
    }

    /// Rays that pass closer than this never come back out.
    static let shadow = 1.5 * 3.0.squareRoot()
    /// How far the stars behind are pushed aside, in points.
    var lens: Double { unit * 5 }

    func draw(at t: Double) -> [SkyCall] {
        guard unit > 0 else { return [] }
        let shake = min(1, shakes.reduce(0) { $0 + SolarSystem.stir(t - $1) })
        let turns = t / HoleLook.cycle
        func layer(_ x: Double) -> (seed: Float, share: Float) { (Float(Int(x.rounded(.down)) % 512), Float(x - x.rounded(.down))) }
        let a = layer(turns), b = layer(turns + 0.5)
        let look = HoleLook(seeds: SIMD2(a.seed, b.seed + 0.5), shares: SIMD2(a.share, b.share), unit: Float(unit), energy: Float(energy),
                            shake: Float(shake), wave: Float((t * 3).remainder(dividingBy: 2 * .pi)))
        return [.crumbs(look, near: false), .hole(look), .crumbs(look, near: true)]
    }

    /// The ship crosses over the hole from left to right, high enough to clear the bright arch. While it waits, `near` is 0: small, at the far end of the disk.
    func ship(way: Double, near: Double = 1, spin: Double = 0, at t: Double, width: Double) -> ShipLook {
        let radius = 0.85 * (0.6 + 0.4 * near), wide = min(11, width / 2 / unit - 1.5), turn = Double.pi * min(1, max(0, way))
        func wrap(_ x: Double) -> Float { Float(x.remainder(dividingBy: 2 * .pi)) }
        return ShipLook(at: SIMD2(Float(-cos(turn) * wide * unit), Float(-(2.1 + 4.7 * sin(turn)) * unit)), radius: Float(radius * unit),
                        spin: wrap(spin * 2 * .pi), sway: Float(sin(t / 23) * 2))
    }

    // MARK: - Bent light

    /// Height of the table and its width.
    static let rows = 512, columns = 512
    /// Widest ray in the table; the shader draws nothing further out.
    static let reach = 24.0

    /// Half the rows are inside the shadow, half outside, crowding toward its edge where the paths change most.
    static func offset(row: Int) -> Double {
        let half = rows / 2
        let s = Double(row < half ? half - 1 - row : row - half) / Double(half - 1)
        return row < half ? shadow * (1 - s * s) : shadow + (reach - shadow) * s * s
    }

    /// 1/distance along a ray that comes from far away and would miss the centre by `offset`, at even steps over one full turn around it.
    /// Below 0 it has escaped, above 1 it is inside. A hole that does not spin bends light the same way in every plane, so this is all the shader needs.
    static func path(offset: Double) -> [Float] {
        let steps = 6, h = 2 * Double.pi / Double((columns - 1) * steps)
        var u = 0.0, v = 1 / max(offset, 1e-3)
        func pull(_ u: Double) -> Double { 1.5 * u * u - u }
        return (0..<columns).map { column in
            for _ in 0..<(column == 0 ? 0 : steps) where u > -1 && u < 2 {
                let v1 = v + h / 2 * pull(u), v2 = v + h / 2 * pull(u + h / 2 * v), v3 = v + h * pull(u + h / 2 * v1)
                let du = h / 6 * (v + 2 * v1 + 2 * v2 + v3)
                v += h / 6 * (pull(u) + 2 * pull(u + h / 2 * v) + 2 * pull(u + h / 2 * v1) + pull(u + h * v2))
                u += du
            }
            return Float(min(2, max(-1, u)))
        }
    }

    static func paths() -> [Float] { (0..<rows).flatMap { path(offset: offset(row: $0)) } }
}

/// Same layout as `Hole` in the shader.
struct HoleLook: BitwiseCopyable {
    /// Seconds one layer of gas lives. Inner gas laps outer gas and would wind up into hairlines, so two layers take turns.
    static let cycle = 26.0

    var seeds, shares: SIMD2<Float>
    var unit, energy, shake, wave: Float
    var alpha: Float = 1
}

/// Same layout as `Ship` in the shader.
struct ShipLook: BitwiseCopyable {
    var at: SIMD2<Float>
    var radius, spin, sway: Float
    var alpha: Float = 1
}

/// A rock on its way in. Same layout as in the shader.
struct Crumb: BitwiseCopyable {
    var color: SIMD4<Float>
    /// How far along it is, 0...1, and how much further it gets per second.
    var way, rate: Float
    /// Where it starts: distance, angle, and how far its path leans out of the disk's plane, and toward where.
    var from, angle, lean, node: Float
    var half: Float

    /// Points along the thread each one is drawn as.
    static let points = 24

    /// A few at a time, spread evenly along the way in; more would pull the eyes off the hole. At time `t`; the shader takes them on from there.
    static func all(at t: Double) -> [Crumb] {
        let count = 7
        return (0..<count).map { i in
            let rate = 1 / (48 + 14 * Noise.hash(i, 41)), way = (Double(i) + Noise.hash(i, 42)) / Double(count) + t * rate
            return Crumb(color: .sky([0xD8CFC4, 0xB4C0D6, 0xE6CDA8][i % 3], 1), way: Float(way - way.rounded(.down)), rate: Float(rate),
                         from: Float(12 + 7 * Noise.hash(i, 44)), angle: Float(Noise.hash(i, 45) * 2 * .pi), lean: Float((Noise.hash(i, 46) - 0.5) * 1.7),
                         node: Float(Noise.hash(i, 47) * 2 * .pi), half: Float(1.7 + 1.1 * Noise.hash(i, 48)))
        }
    }
}
#endif
