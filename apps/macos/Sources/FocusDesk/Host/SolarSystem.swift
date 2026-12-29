#if os(macOS)
import SwiftUI

/// The dot as the sun crossing the galaxy: planets circle it and their trails wind out behind.
/// A lapse shakes the orbits, and the ripple stays in the trails until it drifts out of sight.
struct SolarSystem: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let size: CGFloat
    let lapses: [Date]
    var paused = false
    @State private var born = Date.now
    @State private var skins: [Surface: CGImage] = [:]

    // Real figures. At true scale Neptune is 77 times as far out as Mercury and the Sun 287 times as wide,
    // so each kind of figure is squeezed by one power: the order and the big gaps survive.
    private struct Planet {
        let surface: Surface
        /// Distance in AU, year in Earth years, radius in Earth radii, day in Earth days, tilt of the axis in degrees.
        let au, year, earths, day, axis: Double
        /// Starting angle.
        let phase: Double
        let color: Color

        /// Share of `size`.
        var orbit: Double { 0.137 * pow(au, 0.35) }
        /// Seconds per turn around the sun.
        var period: Double { 6.9 * pow(year, 0.3) }
        /// Counter-clockwise seen from the north, like every planet.
        func angle(_ t: Double) -> Double { phase - t / period * 2 * .pi }
        /// On the viewer's side of the sun.
        func isNear(_ t: Double) -> Bool { sin(angle(t)) > 0 }
    }

    private static let planets = [
        Planet(surface: .mercury, au: 0.39, year: 0.24, earths: 0.38, day: 58.6, axis: 0, phase: 0.6, color: .sky(0x9C9590)),
        Planet(surface: .venus, au: 0.72, year: 0.62, earths: 0.95, day: 243, axis: 177, phase: 2.9, color: .sky(0xE9D8AE)),
        Planet(surface: .earth, au: 1, year: 1, earths: 1, day: 1, axis: 23, phase: 4.6, color: .sky(0x5A8FD6)),
        Planet(surface: .mars, au: 1.52, year: 1.88, earths: 0.53, day: 1.03, axis: 25, phase: 1.5, color: .sky(0xC8653F)),
        Planet(surface: .jupiter, au: 5.2, year: 11.9, earths: 11.2, day: 0.41, axis: 3, phase: 5.6, color: .sky(0xD2AE86)),
        Planet(surface: .saturn, au: 9.58, year: 29.4, earths: 9.45, day: 0.44, axis: 27, phase: 3.6, color: .sky(0xE4CB95)),
        Planet(surface: .uranus, au: 19.2, year: 84, earths: 4, day: 0.72, axis: 98, phase: 0.2, color: .sky(0xA9DDE2)),
        Planet(surface: .neptune, au: 30.1, year: 165, earths: 3.9, day: 0.67, axis: 28, phase: 2.2, color: .sky(0x86B4E6)),
    ]

    /// The way the sun travels; drawing code turns the canvas so that it is +x.
    static let course = Angle.degrees(-13)
    /// The planets' plane is about 60° off the galaxy's, so each one runs ahead of the sun for half its turn.
    private static let tilt = Angle.degrees(30).radians
    /// How far the orbits lean out of side view.
    private static let lean = 0.36
    private static let upright = (1 - lean * lean).squareRoot()

    private func radius(earths: Double) -> Double { size * 0.012 * pow(earths, 0.33) }
    /// Turns made by `t`; Earth takes 16 s, Jupiter 12.
    private static func spin(_ t: Double, day: Double) -> Double { t / (16 * pow(day, 0.3)) }

    var body: some View {
        // 30 fps: the motion is slow, and a session runs for minutes on battery.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || paused)) { ctx in
            let t = still ? 0 : ctx.date.timeIntervalSince(born)
            let shakes = still ? [] : lapses.map { $0.timeIntervalSince(born) }
            Canvas { gc, canvas in
                gc.translateBy(x: canvas.width / 2, y: canvas.height / 2)
                gc.rotate(by: Self.course)
                for planet in Self.planets { trail(planet, t, shakes, gc, canvas.width * 0.5) }
                for planet in Self.planets where !planet.isNear(t) { ball(planet, t, shakes, gc) }
                sun(t, gc)
                for planet in Self.planets where planet.isNear(t) { ball(planet, t, shakes, gc) }
            }
        }
        // Outside the timeline, so the blur is drawn once instead of 30 times a second.
        .background { Canvas { gc, canvas in heliotail(gc, canvas) } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { skins = await Task.detached(priority: .userInitiated) { Surface.paintAll() }.value }
    }

    /// Solar wind swept back by the gas the sun ploughs through. Invisible in reality; kept faint, or the sun reads as a comet.
    private func heliotail(_ gc: GraphicsContext, _ canvas: CGSize) {
        let r = radius(earths: 109), end = -canvas.width * 0.45
        var gc = gc
        gc.translateBy(x: canvas.width / 2, y: canvas.height / 2)
        gc.rotate(by: Self.course)
        gc.addFilter(.blur(radius: r * 0.3))
        let fade = Gradient(stops: [.init(color: .sun.opacity(0.13), location: 0), .init(color: .sun.opacity(0.07), location: 0.45), .init(color: .sun.opacity(0), location: 1)])
        // Nested fans, so the light thins out evenly towards the sides.
        for share in [0.25, 0.5, 0.75, 1] {
            let wide = r * 3.6 * share
            let fan = Path { p in
                p.move(to: .zero)
                p.addQuadCurve(to: CGPoint(x: end, y: -wide), control: CGPoint(x: end * 0.5, y: -wide * 0.25))
                p.addLine(to: CGPoint(x: end, y: wide))
                p.addQuadCurve(to: .zero, control: CGPoint(x: end * 0.5, y: wide * 0.25))
            }
            gc.fill(fan, with: .linearGradient(fade, startPoint: .zero, endPoint: CGPoint(x: end, y: 0)))
        }
    }

    /// Swells within about a second, then dies away over about five; starts flat, so the trail bends instead of breaking.
    private static func stir(_ s: Double) -> Double { s < 0 ? 0 : (1 - exp(-s * s * 2)) * exp(-s / 1.6) }

    /// Where the planet was when the sun was `behind` points back.
    private func place(_ p: Planet, _ t: Double, _ behind: Double, _ shakes: [Double]) -> CGPoint {
        let at = t - behind / (size * 0.14)
        let shake = min(1, shakes.reduce(0) { $0 + Self.stir(at - $1) })
        let radius = size * p.orbit * (1 + 0.3 * shake * sin(at * 3 + p.phase))
        let side = radius * cos(p.angle(at)), deep = radius * Self.lean * sin(p.angle(at))
        return CGPoint(x: side * sin(Self.tilt) + deep * cos(Self.tilt) - behind, y: side * cos(Self.tilt) - deep * sin(Self.tilt))
    }

    private func trail(_ p: Planet, _ t: Double, _ shakes: [Double], _ gc: GraphicsContext, _ tail: Double) {
        let recent = shakes.filter { t - $0 < tail / (size * 0.14) + 8 }
        var path = Path()
        path.move(to: place(p, t, 0, recent))
        for behind in stride(from: 5, through: tail, by: 5) { path.addLine(to: place(p, t, behind, recent)) }
        gc.stroke(path, with: .linearGradient(Gradient(colors: [p.color.opacity(0.7), p.color.opacity(0.22), p.color.opacity(0)]),
                                              startPoint: CGPoint(x: size * p.orbit * 0.6, y: 0), endPoint: CGPoint(x: -tail, y: 0)),
                  lineWidth: 1.2)
    }

    private func ball(_ p: Planet, _ t: Double, _ shakes: [Double], _ gc: GraphicsContext) {
        let c = place(p, t, 0, shakes)
        let r = radius(earths: p.earths) * (1 + 0.12 * sin(p.angle(t)))
        var gc = gc
        gc.translateBy(x: c.x, y: c.y)
        let disk = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        // Canvas "up" is the planet's north.
        var globe = gc
        globe.rotate(by: .radians(.pi / 2 - Self.tilt) + .degrees(p.axis))
        if p.surface == .saturn { rings(r, globe, front: false) }
        if p.surface == .earth { moon(r, t, gc, front: false) }
        skin(p.surface, p.color, disk, r, Self.spin(t, day: p.day), globe)

        // Lambert shading along the line to the sun. Light from behind the planet is mostly
        // ignored and the night side stays visible: true to life, half of each orbit would be a black disk.
        let z = -Self.upright * sin(p.angle(t)) * (p.isNear(t) ? 0.2 : 0.6)
        let across = max(0.15, hypot(c.x, c.y) / (size * p.orbit))
        let length = hypot(across, z)
        let stops = stride(from: -1.0, through: 1, by: 0.2).map { x in
            let light = max(0, x * across / length + max(0, 1 - x * x).squareRoot() * z / length)
            return Gradient.Stop(color: .black.opacity(0.62 * (1 - pow(light, 0.6))), location: (x + 1) / 2)
        }
        let away = max(0.001, hypot(c.x, c.y))
        let toSun = CGPoint(x: -c.x / away * r, y: -c.y / away * r)
        gc.fill(disk, with: .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: -toSun.x, y: -toSun.y), endPoint: toSun))
        if p.surface == .earth { gc.stroke(disk, with: .color(.sky(0x9CCBFF).opacity(0.45)), lineWidth: 0.8) }
        if p.surface == .saturn { rings(r, globe, front: true) }
        if p.surface == .earth { moon(r, t, gc, front: true) }
    }

    /// At its real share of Earth's width but far closer than the real 60 radii, which would reach past Neptune.
    private func moon(_ earth: Double, _ t: Double, _ gc: GraphicsContext, front: Bool) {
        let angle = -Self.spin(t, day: 27.3) * 2 * .pi
        guard (sin(angle) > 0) == front else { return }
        let side = 2.4 * earth * cos(angle), deep = 2.4 * earth * Self.lean * sin(angle), r = 0.27 * earth
        let c = CGPoint(x: side * sin(Self.tilt) + deep * cos(Self.tilt), y: side * cos(Self.tilt) - deep * sin(Self.tilt))
        gc.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.sky(0xBDB9B2)))
    }

    /// The surface slides across the disk: half of it shows at a time.
    private func skin(_ surface: Surface, _ plain: Color, _ disk: Path, _ r: Double, _ spin: Double, _ gc: GraphicsContext) {
        gc.fill(disk, with: .color(plain))
        guard let image = skins[surface] else { return }
        var gc = gc
        gc.clip(to: disk)
        let shift = (spin - spin.rounded(.down)) * 4 * r
        let map = gc.resolve(Image(decorative: image, scale: 1))
        for x in [shift - 5 * r, shift - r] { gc.draw(map, in: CGRect(x: x, y: -r, width: 4 * r, height: 2 * r)) }
    }

    /// C, B and A rings with the Cassini gap, at their real widths; the far half goes behind the ball.
    private func rings(_ r: Double, _ gc: GraphicsContext, front: Bool) {
        var gc = gc
        gc.clip(to: Path(CGRect(x: -3 * r, y: front ? 0 : -3 * r, width: 6 * r, height: 3 * r)))
        for (inner, outer, color, opacity) in [(1.24, 1.52, 0x8C7E68, 0.45), (1.53, 1.95, 0xE6D3AC, 0.9), (2.03, 2.27, 0xBFAE8C, 0.75)] as [(Double, Double, UInt32, Double)] {
            var ring = Path()
            for edge in [inner, outer] {
                ring.addEllipse(in: CGRect(x: -edge * r, y: -edge * r * Self.lean, width: 2 * edge * r, height: 2 * edge * r * Self.lean))
            }
            gc.fill(ring, with: .color(.sky(color).opacity(opacity)), style: FillStyle(eoFill: true))
        }
    }

    /// White with a warmer, darker rim, as the real disk looks.
    private func sun(_ t: Double, _ gc: GraphicsContext) {
        let r = radius(earths: 109)
        let disk = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        var globe = gc
        globe.rotate(by: .radians(.pi / 2 - Self.tilt) + .degrees(7))
        // Its 25 days would squeeze to 42 s, too slow to notice.
        skin(.sun, .sun, disk, r, t / 15, globe)
        gc.fill(disk, with: .radialGradient(Gradient(stops: [.init(color: .sky(0xFFD08A).opacity(0), location: 0.45), .init(color: .sky(0xFFC878).opacity(0.55), location: 0.88),
                                                             .init(color: .sky(0xF0A550).opacity(0.9), location: 1)]),
                                            center: .zero, startRadius: 0, endRadius: r))
    }
}

/// Stars over the whole window, sliding back past the sun; bright ones are rare, near and faster.
struct StarrySky: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var paused = false
    @State private var born = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || paused)) { ctx in
            let t = still ? 0 : ctx.date.timeIntervalSince(born)
            Canvas { gc, canvas in
                gc.translateBy(x: canvas.width / 2, y: canvas.height / 2)
                gc.rotate(by: SolarSystem.course)
                // The diagonal covers the turned canvas, so stars wrap around out of sight.
                let span = hypot(canvas.width, canvas.height) + 8
                for i in 1...Int(max(1, span * span / 4500)) {
                    let near = pow(Self.noise(i, 3), 5)
                    let along = (Self.noise(i, 1) * span - t * (4 + 22 * near)).truncatingRemainder(dividingBy: span)
                    let x = (along < 0 ? along + span : along) - span / 2
                    let y = (Self.noise(i, 2) - 0.5) * span
                    let r = 0.5 + 0.9 * near
                    gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                            with: .color(Self.colors[i % Self.colors.count].opacity(0.3 + 0.7 * near)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Blue-white, white, yellow and orange, as hot to cool stars look.
    private static let colors: [Color] = [.sky(0xBFD2FF), .sky(0xF6F5FF), .sky(0xDCE5FF), .sky(0xFFF1D6), .sky(0xFFD0A1)]

    /// 0..<1, the same for the same star on every frame.
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

extension Color {
    static let sun = sky(0xFFF3DC)
    /// Real colours of things in the sky, the one place that does not follow the theme.
    static func sky(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
#endif
