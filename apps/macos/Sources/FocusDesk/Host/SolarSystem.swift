#if os(macOS)
import simd
import SwiftUI

/// One frame of the sun crossing the galaxy: planets circle it and their trails wind out behind.
/// A lapse shakes the orbits, and the ripple stays in the trails until it drifts out of sight.
struct SolarSystem {
    /// Side of the square the orbits roughly fill, and the width there is for the trails.
    let size: Double, width: Double
    /// When the lapses happened.
    var shakes: [Double] = []
    var energy = 0.5
    /// Comets.
    var events = false

    // Real figures. At true scale Neptune is 77 times as far out as Mercury and the Sun 287 times as wide,
    // so each kind of figure is squeezed by one power: the order and the big gaps survive.
    private struct Planet {
        let surface: Surface
        /// Distance in AU, year in Earth years, radius in Earth radii, day in Earth days, tilt of the axis in degrees.
        let au, year, earths, day, axis: Double
        /// Starting angle.
        let phase: Double
        let color: UInt32
        /// What the air scatters, and how strongly.
        var air = SIMD4<Float>.zero

        /// Share of `size`.
        var orbit: Double { 0.137 * pow(au, 0.35) }
        /// Seconds per turn around the sun.
        var period: Double { 6.9 * pow(year, 0.3) }
        /// Counter-clockwise seen from the north, like every planet.
        func angle(_ t: Double) -> Double { phase - t / period * 2 * .pi }
    }

    private static let planets = [
        Planet(surface: .mercury, au: 0.39, year: 0.24, earths: 0.38, day: 58.6, axis: 0, phase: 0.6, color: 0x9C9590),
        Planet(surface: .venus, au: 0.72, year: 0.62, earths: 0.95, day: 243, axis: 177, phase: 2.9, color: 0xE9D8AE, air: .sky(0xFFF0CC, 0.45)),
        Planet(surface: .earth, au: 1, year: 1, earths: 1, day: 1, axis: 23, phase: 4.6, color: 0x5A8FD6, air: .sky(0x7DB8FF, 0.95)),
        Planet(surface: .mars, au: 1.52, year: 1.88, earths: 0.53, day: 1.03, axis: 25, phase: 1.5, color: 0xC8653F, air: .sky(0xE8A27C, 0.2)),
        Planet(surface: .jupiter, au: 5.2, year: 11.9, earths: 11.2, day: 0.41, axis: 3, phase: 5.6, color: 0xD2AE86),
        Planet(surface: .saturn, au: 9.58, year: 29.4, earths: 9.45, day: 0.44, axis: 27, phase: 3.6, color: 0xE4CB95),
        Planet(surface: .uranus, au: 19.2, year: 84, earths: 4, day: 0.72, axis: 98, phase: 0.2, color: 0xA9DDE2, air: .sky(0xBFF0F2, 0.35)),
        Planet(surface: .neptune, au: 30.1, year: 165, earths: 3.9, day: 0.67, axis: 28, phase: 2.2, color: 0x86B4E6, air: .sky(0x7FB2FF, 0.4)),
    ]

    /// Distance in planet radii, days per turn, width in Earth radii. Io, Europa, Ganymede, Callisto; Titan. Distances are squeezed.
    private static let jupiterMoons = [(1.7, 1.77, 0.29, 0xE3D27A), (2.15, 3.55, 0.25, 0xD9D2C4), (2.7, 7.15, 0.41, 0xA89F92), (3.4, 16.7, 0.38, 0x877D72)] as [(Double, Double, Double, UInt32)]

    /// The way the sun travels; the scene is turned so that it is +x.
    static let course = Angle.degrees(-13)
    /// The planets' plane is about 60° off the galaxy's, so each one runs ahead of the sun for half its turn.
    private static let tilt = Angle.degrees(30).radians
    /// How far the orbits lean out of side view.
    private static let lean = 0.36
    private static let upright = (1 - lean * lean).squareRoot()

    private func radius(earths: Double) -> Double { size * 0.012 * pow(earths, 0.33) }
    /// Turns made by `t`; Earth takes 16 s, Jupiter 12.
    private static func spin(_ t: Double, day: Double) -> Double { t / (16 * pow(day, 0.3)) }
    /// Swells within about a second, then dies away over about five; starts flat, so the trail bends instead of breaking.
    private static func stir(_ s: Double) -> Double { s < 0 ? 0 : (1 - exp(-s * s * 2)) * exp(-s / 1.6) }

    /// Where something is around the sun, z toward the viewer.
    private struct Spot {
        var x, y, z: Double
        /// Nearer things look larger.
        var zoom: Double
        var mark: SIMD2<Float> { SIMD2(Float(x), Float(y)) }
    }

    private func spot(_ radius: Double, _ angle: Double) -> Spot {
        let side = radius * cos(angle), deep = radius * sin(angle), z = deep * Self.upright
        let zoom = 1 / (1 - z / (size * 1.5))
        return Spot(x: (side * sin(Self.tilt) + deep * Self.lean * cos(Self.tilt)) * zoom,
                    y: (side * cos(Self.tilt) - deep * Self.lean * sin(Self.tilt)) * zoom, z: z, zoom: zoom)
    }

    /// Where the planet was when the sun was `behind` points back.
    private func place(_ p: Planet, _ t: Double, _ behind: Double, _ shakes: [Double]) -> Spot {
        let at = t - behind / (size * 0.14)
        let shake = shakes.isEmpty ? 0 : min(1, shakes.reduce(0) { $0 + Self.stir(at - $1) })
        var s = spot(size * p.orbit * (1 + 0.3 * shake * sin(at * 3 + p.phase)), p.angle(at))
        s.x -= behind
        return s
    }

    func draw(at t: Double) -> [SkyCall] {
        guard size > 0 else { return [] }
        let tail = width * 0.5, sun = radius(earths: 109)
        let recent = shakes.filter { t - $0 < tail / (size * 0.14) + 8 }
        var back: [SkyCall] = [heliotail(sun)], front: [SkyCall] = []
        for planet in Self.planets {
            let (far, near) = trail(planet, t, recent, tail, sun)
            back.append(.strip(far))
            front.append(.strip(near))
        }
        let (farRocks, nearRocks) = belt(t)
        back.append(.dots(farRocks))
        front.append(.dots(nearRocks))

        var bodies: [(z: Double, call: SkyCall)] = Self.planets.flatMap { globe($0, t, recent) }
        if events, let comet = Comet.at(t, size: size) { comet.isNear ? front.append(contentsOf: comet.calls) : back.append(contentsOf: comet.calls) }
        bodies.sort { $0.z < $1.z }
        // Its 25 days would squeeze to 42 s, too slow to notice. The wrap keeps the shader's 32-bit time smooth, at one jump every few hours.
        let look = SunLook(radius: Float(sun), angle: Float(.pi / 2 - Self.tilt + Angle.degrees(7).radians), spin: Self.wrap(t / 40),
                           time: Float(t.truncatingRemainder(dividingBy: 20_000)), energy: Float(energy))
        return back + bodies.filter { $0.z < 0 }.map(\.call) + [.sun(look)] + front + bodies.filter { $0.z >= 0 }.map(\.call)
    }

    private static func wrap(_ turns: Double) -> Float { Float(turns - turns.rounded(.down)) }

    /// Solar wind swept back by the gas the sun ploughs through. Invisible in reality; kept faint, or the sun reads as a comet.
    private func heliotail(_ sun: Double) -> SkyCall {
        .strip((0...24).map { i in
            let s = Double(i) / 24
            return Mark(at: SIMD2(Float(-s * width * 0.45), 0), half: Float(sun * (0.5 + 3.4 * s * s)), soft: 1, color: .sky(0xFFF3DC, 0.15 * pow(1 - s, 1.3)))
        })
    }

    /// The part of the trail behind the sun, and the part in front of it.
    private func trail(_ p: Planet, _ t: Double, _ shakes: [Double], _ tail: Double, _ sun: Double) -> (far: [Mark], near: [Mark]) {
        var far: [Mark] = [], near: [Mark] = []
        let start = size * p.orbit * 0.6
        for behind in stride(from: 0, through: tail, by: 5) {
            let s = place(p, t, behind, shakes)
            let gone = min(1, max(0, (start - s.x) / (start + tail)))
            let fade = gone < 0.5 ? 0.7 - 0.96 * gone : 0.44 * (1 - gone)
            var mark = Mark(at: s.mark, half: Float(0.6 * pow(s.zoom, 1.6)), color: .sky(p.color, min(1, fade * pow(s.zoom, 1.5))))
            // Only the stretch around the sun can pass in front of it.
            let front = behind > size * 0.6 ? 0 : min(1, max(0, 0.5 + s.z / (sun * 0.6)))
            let whole = mark.color.w
            mark.color.w = whole * Float(1 - front)
            far.append(mark)
            if behind <= size * 0.6 + 5 {
                mark.color.w = whole * Float(front)
                near.append(mark)
            }
        }
        return (far, near)
    }

    private func globe(_ p: Planet, _ t: Double, _ shakes: [Double]) -> [(z: Double, call: SkyCall)] {
        let c = place(p, t, 0, shakes)
        let r = radius(earths: p.earths) * c.zoom
        let turn = .pi / 2 - Self.tilt + Angle.degrees(p.axis).radians
        // Light from behind the planet is mostly ignored: true to life, half of each orbit would be a black disk.
        let away = max(0.001, hypot(c.x, c.y)), across = max(0.15, away / (size * p.orbit))
        let deep = -c.z / (size * p.orbit) * (c.z > 0 ? 0.2 : 0.6)
        let (x, y) = (-c.x / away * across, -c.y / away * across)
        let light = simd_normalize(SIMD3(x * cos(turn) + y * sin(turn), y * cos(turn) - x * sin(turn), deep))
        let globe = Globe(at: c.mark, radius: Float(r), angle: Float(turn), light: SIMD4(Float(light.x), Float(light.y), Float(light.z), 0), air: p.air,
                          map: Float(Surface.allCases.firstIndex(of: p.surface)!), spin: Self.wrap(Self.spin(t, day: p.day)), rings: p.surface == .saturn ? 1 : 0)
        var all: [(z: Double, call: SkyCall)] = [(c.z, .globe(globe))]

        // Their real share of the planet's width, but far closer than real: the Moon's 60 radii would reach past Neptune.
        func moon(_ far: Double, _ day: Double, _ half: Double, _ color: UInt32) {
            let s = spot(far * r, -Self.spin(t, day: day) * 2 * .pi + far)
            // Inside a planet's own neighbourhood the zoom is the planet's.
            let at = SIMD2(Float(c.x + s.x / s.zoom), Float(c.y + s.y / s.zoom))
            all.append((c.z + s.z, .dots([Mark(at: at, half: Float(half), color: .sky(color))])))
        }
        switch p.surface {
        case .earth: moon(2.4, 27.3, 0.27 * r, 0xBDB9B2)
        case .jupiter: for m in Self.jupiterMoons { moon(m.0, m.1, m.2 * radius(earths: 1) * c.zoom * 0.7, m.3) }
        case .saturn: moon(3, 15.9, 0.4 * radius(earths: 1) * c.zoom * 0.7, 0xD9A758)
        default: break
        }
        // On both sides of z = 0 the planet and its moons would be split by the sun; keep the family together.
        return all.map { (z: c.z < 0 ? min($0.z, -0.001) : max($0.z, 0), call: $0.call) }
    }

    // MARK: - Rocks between Mars and Jupiter

    private struct Rock { let au, phase, year: Double; let off, half: Double; let color: SIMD4<Float> }
    private static let rocks: [Rock] = (0..<420).map { i in
        let au = 2.15 + 1.1 * (Noise.hash(i, 21) + Noise.hash(i, 22)) / 2
        return Rock(au: au, phase: Noise.hash(i, 23) * 2 * .pi, year: pow(au, 1.5), off: (Noise.hash(i, 24) - 0.5) * 0.02, half: 0.35 + 0.4 * pow(Noise.hash(i, 25), 3),
                    color: .sky(Noise.hash(i, 26) < 0.7 ? 0xA79C8E : 0x8E8A88, 0.22 + 0.4 * Noise.hash(i, 27)))
    }

    private func belt(_ t: Double) -> (far: [Mark], near: [Mark]) {
        var far: [Mark] = [], near: [Mark] = []
        for rock in Self.rocks {
            let s = spot(size * 0.137 * pow(rock.au, 0.35), rock.phase - t / (6.9 * pow(rock.year, 0.3)) * 2 * .pi)
            // Off the plane, along its normal.
            let mark = Mark(at: SIMD2(Float(s.x + rock.off * size * cos(Self.tilt)), Float(s.y - rock.off * size * sin(Self.tilt))),
                            half: Float(rock.half * s.zoom), color: rock.color * SIMD4(1, 1, 1, Float(min(1.3, s.zoom * s.zoom))))
            if s.z < 0 { far.append(mark) } else { near.append(mark) }
        }
        return (far, near)
    }
}

/// A comet falls past the sun every few minutes, never the same way twice.
struct Comet {
    static let every = 240.0, first = 75.0, lasts = 64.0

    let isNear: Bool
    let calls: [SkyCall]

    /// Along a parabola in its own plane, from Barker's equation: slow far out, fast around the sun. `u` runs -1...1, closest at 0.
    static func path(_ u: Double, closest q: Double) -> (x: Double, y: Double) {
        let m = u * 16
        let w = cbrt(1.5 * m + (2.25 * m * m + 1).squareRoot())
        let s = w - 1 / w
        return (q * (1 - s * s), 2 * q * s)
    }

    static func at(_ t: Double, size: Double) -> Comet? {
        let since = t - first
        guard since >= 0 else { return nil }
        let n = Int(since / every), u = since.truncatingRemainder(dividingBy: every) / lasts * 2 - 1
        guard u < 1 else { return nil }
        let q = 0.13 + 0.1 * Noise.hash(n, 31), aim = Noise.hash(n, 32) * 2 * .pi, squash = 0.45 + 0.4 * Noise.hash(n, 33), flip = Noise.hash(n, 34) < 0.5 ? -1.0 : 1.0
        func point(_ u: Double) -> SIMD2<Double> {
            let p = path(u, closest: q)
            let y = p.y * squash * flip
            return SIMD2(p.x * cos(aim) - y * sin(aim), p.x * sin(aim) + y * cos(aim)) * size
        }
        let head = point(u), away = simd_length(head) / size, out = simd_normalize(head)
        // It comes and goes gently, and wakes up as the sun warms it.
        let shown = min(1, (1 - abs(u)) / 0.12), warm = min(1, pow(q / away, 0.8)) * shown
        guard warm > 0.001 else { return nil }

        // Gas: straight away from the sun on the solar wind.
        let gas = size * (0.08 + 0.5 * warm)
        let ion = (0...24).map { i in
            let s = Double(i) / 24
            let p = head + out * gas * s
            return Mark(at: SIMD2(Float(p.x), Float(p.y)), half: Float(size * (0.0035 + 0.009 * s)), soft: 1, color: .sky(0x86BEFF, 0.6 * warm * pow(1 - s, 1.8)))
        }
        // Dust: each grain leaves the head and is pushed out more slowly, so the tail lags behind in a curve.
        let dust = (0...32).map { i in
            let s = Double(i) / 32, age = s * 0.075
            let from = point(max(-1.2, u - age)), p = from + simd_normalize(from) * size * (0.10 * s + 0.26 * s * s) * warm
            return Mark(at: SIMD2(Float(p.x), Float(p.y)), half: Float(size * (0.005 + 0.045 * s)), soft: 1, color: .sky(0xFFEFD2, 0.5 * warm * pow(1 - s, 1.7)))
        }
        let at = SIMD2(Float(head.x), Float(head.y))
        let coma = [Mark(at: at, half: Float(size * (0.012 + 0.022 * warm)), soft: 2, color: .sky(0xD5FFF0, 0.8 * shown)),
                    Mark(at: at, half: Float(size * 0.0028), color: .sky(0xFFFFFF, shown))]
        return Comet(isNear: Noise.hash(n, 35) < 0.5, calls: [.strip(dust), .strip(ion), .dots(coma)])
    }
}

/// Stars over the whole view, sliding back past the sun; bright ones are rare, near and faster.
struct Stars {
    private struct Star { let along, across, near, beat: Double; let color: SIMD4<Float> }
    private var all: [Star] = []

    mutating func draw(in size: CGSize, at t: Double, twinkling: Bool) -> [SkyCall] {
        // The diagonal covers the turned view, so stars wrap around out of sight.
        let span = hypot(size.width, size.height) + 8
        let count = Int(max(1, span * span / 4500))
        if all.count != count {
            all = (1...count).map { i in
                Star(along: Self.noise(i, 1), across: Self.noise(i, 2) - 0.5, near: pow(Self.noise(i, 3), 5), beat: Self.noise(i, 4), color: Self.colors[i % Self.colors.count])
            }
        }
        var halos: [Mark] = []
        let dots = all.map { star in
            let along = (star.along * span - t * (4 + 22 * star.near)).truncatingRemainder(dividingBy: span)
            var mark = Mark(at: SIMD2(Float((along < 0 ? along + span : along) - span / 2), Float(star.across * span)), half: Float(0.5 + 0.9 * star.near), color: star.color)
            mark.color.w = Float(0.3 + 0.7 * star.near)
            if twinkling, star.near > 0.6 {
                // Two beats that never line up read as shimmer rather than blinking.
                let light = 0.72 + 0.16 * sin(t * (1.1 + star.beat) + star.beat * 40) + 0.12 * sin(t * (2.3 + 1.7 * star.beat) + star.beat * 90)
                mark.color.w *= Float(light)
                halos.append(Mark(at: mark.at, half: mark.half * 6, soft: 2, color: star.color * SIMD4(1, 1, 1, Float(0.42 * light * star.near))))
            }
            return mark
        }
        return [.dots(halos), .dots(dots)]
    }

    /// Blue-white, white, yellow and orange, as hot to cool stars look.
    private static let colors: [SIMD4<Float>] = [.sky(0xBFD2FF), .sky(0xF6F5FF), .sky(0xDCE5FF), .sky(0xFFF1D6), .sky(0xFFD0A1)]

    /// 0..<1, the same for the same star on every frame.
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

extension Color {
    /// Real colours of things in the sky, the one place that does not follow the theme.
    static let sun = Color(red: 1, green: 243 / 255, blue: 220 / 255)
}
#endif
