#if os(macOS)
import MetalKit
import SwiftUI

/// A round dot or one point of a strip. `soft` 0 has a crisp edge, 1 a gentle one, 2 falls off like a halo.
struct Mark {
    var at: SIMD2<Float>
    var half: Float
    var soft: Float = 0
    var color: SIMD4<Float>
}

/// What the shader needs to find a planet's trail by itself.
struct Trail {
    static let step: Float = 5

    var color: SIMD4<Float>
    /// Radius of the orbit, where the planet is on it now, and how far it turns per point of trail.
    var radius, angle, turn: Float
    /// Phase of the ripple a lapse leaves.
    var wave: Float
    var speed, start, tail, size, sun: Float
    var isNear = false
    /// Seconds since each lapse.
    var ages: [Float]

    var count: Int { Int((isNear ? min(tail, size * 0.6 + Self.step) : tail) / Self.step) + 1 }
}

/// A trail as the shader reads it.
struct Wake {
    var color: SIMD4<Float>
    var radius, angle, turn, wave, speed, start, tail, size, sun, step: Float
    var near, lapses: UInt32

    init(_ t: Trail, alpha: Float = 1) {
        color = t.color * SIMD4(1, 1, 1, alpha)
        (radius, angle, turn, wave, speed) = (t.radius, t.angle, t.turn, t.wave, t.speed)
        (start, tail, size, sun, step) = (t.start, t.tail, t.size, t.sun, Trail.step)
        (near, lapses) = (t.isNear ? 1 : 0, UInt32(t.ages.count))
    }
}

struct Rock: BitwiseCopyable {
    var color: SIMD4<Float>
    var orbit, angle, rate, off, half: Float
}

struct Globe {
    var at: SIMD2<Float>
    var radius: Float
    /// Turns the globe's own up, its north, into the scene.
    var angle: Float
    var light: SIMD4<Float>
    /// Atmosphere: colour and strength.
    var air: SIMD4<Float>
    var map: Float
    var spin: Float
    var rings: Float
    var alpha: Float = 1
}

struct SunLook {
    var radius: Float
    var angle: Float
    var spin: Float
    var time: Float
    var energy: Float
    var alpha: Float = 1
}

/// One step of a frame; a frame is drawn back to front.
enum SkyCall {
    case dots([Mark]), strip([Mark]), trail(Trail), rocks(near: Bool), globe(Globe), sun(SunLook), hole(HoleLook), crumbs(HoleLook, near: Bool), ship(ShipLook)
}

extension SIMD4<Float> {
    static func sky(_ hex: UInt32, _ alpha: Double = 1) -> SIMD4<Float> {
        SIMD4(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255, Float(alpha))
    }
}

/// Device, pipelines and planet maps, shared by every sky.
@MainActor final class SkyKit {
    static let shared = try? SkyKit()

    let queue: MTLCommandQueue
    let galaxy, dots, strip, trail, rocks, stars, globe, sun, hole, crumbs, ship: MTLRenderPipelineState
    private let gasMap: MTLComputePipelineState
    /// How light bends around a black hole; a couple of milliseconds to work out, once.
    lazy var paths = bend()
    /// The gas around a black hole, unrolled.
    lazy var gas = brew()
    private(set) var maps: MTLTexture?
    private var loading: Task<Void, Never>?

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        self.queue = queue
        let library = try device.makeLibrary(source: SkyShader.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        galaxy = try pipeline("galaxyVertex", "galaxyFragment")
        dots = try pipeline("dotVertex", "inkFragment")
        strip = try pipeline("stripVertex", "inkFragment")
        trail = try pipeline("trailVertex", "inkFragment")
        rocks = try pipeline("rockVertex", "inkFragment")
        stars = try pipeline("starVertex", "inkFragment")
        globe = try pipeline("globeVertex", "globeFragment")
        sun = try pipeline("sunVertex", "sunFragment")
        hole = try pipeline("holeVertex", "holeFragment")
        crumbs = try pipeline("crumbVertex", "inkFragment")
        ship = try pipeline("shipVertex", "shipFragment")
        guard let brew = library.makeFunction(name: "gasMap") else { throw CocoaError(.featureUnsupported) }
        gasMap = try device.makeComputePipelineState(function: brew)
    }

    private func brew() -> MTLTexture? {
        let side = 2048, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let texture = queue.device.makeTexture(descriptor: d), let buffer = queue.makeCommandBuffer(), let compute = buffer.makeComputeCommandEncoder() else { return nil }
        compute.setComputePipelineState(gasMap)
        compute.setTexture(texture, index: 0)
        compute.dispatchThreads(MTLSize(width: side, height: side, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        compute.endEncoding()
        guard let blit = buffer.makeBlitCommandEncoder() else { return nil }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()
        return texture
    }

    private func bend() -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: BlackHole.columns, height: BlackHole.rows, mipmapped: false)
        let texture = queue.device.makeTexture(descriptor: d)
        texture?.replace(region: MTLRegionMake2D(0, 0, d.width, d.height), mipmapLevel: 0, withBytes: BlackHole.paths(), bytesPerRow: d.width * 4)
        return texture
    }

    func loadMaps() async {
        if loading == nil {
            loading = Task {
                let skins = await Task.detached(priority: .userInitiated) { Surface.allCases.map { $0.paint() } }.value
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Surface.width, height: Surface.height, mipmapped: true)
                d.textureType = .type2DArray
                d.arrayLength = skins.count
                guard let texture = queue.device.makeTexture(descriptor: d), let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return }
                for (i, skin) in skins.enumerated() {
                    texture.replace(region: MTLRegionMake2D(0, 0, Surface.width, Surface.height), mipmapLevel: 0, slice: i, withBytes: skin,
                                    bytesPerRow: Surface.width * 4, bytesPerImage: skin.count)
                }
                blit.generateMipmaps(for: texture)
                blit.endEncoding()
                buffer.commit()
                maps = texture
            }
        }
        await loading?.value
    }

    func texture(_ image: CGImage) -> MTLTexture? {
        try? MTKTextureLoader(device: queue.device).newTexture(cgImage: image, options: [.SRGB: false, .textureStorageMode: MTLStorageMode.private.rawValue])
    }
}

/// The moving sky. Drawn by Metal in one pass: as SwiftUI canvases it kept a third of a core busy on three displays.
struct SkyView: NSViewRepresentable {
    struct Parts: OptionSet {
        let rawValue: Int
        /// The galaxy and the stars.
        static let sky = Parts(rawValue: 1)
        /// The sun and everything around it.
        static let system = Parts(rawValue: 2)
        /// Things that start and stop: comets and twinkling. A sudden start draws the eye, so attention training leaves them out.
        static let events = Parts(rawValue: 4)
    }

    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.displayScale) private var displayScale
    var parts: Parts
    /// Side of the square the planets' orbits roughly fill.
    var size: CGFloat = 0
    var lapses: [Date] = []
    var paused = false
    /// Brightness of the galaxy.
    var galaxy = 1.0
    /// How active the sun looks, 0...1, asked for on every frame.
    var energy: @MainActor () -> Double = { 0.5 }
    /// A black hole in the sun's place; one fades into the other.
    var hole = false
    /// How far the ship above the hole has come, 0...1; none while it waits. Asked for on every frame, and flown only with `events`.
    var ship: @MainActor () -> Double? = { nil }
    /// Size of the hole next to what suits the space the solar system takes.
    var holeZoom = 1.0
    /// Drawn by the screen saver: through `SkySurfaces`, and smoother.
    var inSaver = false

    func makeCoordinator() -> SkyRenderer { SkyRenderer() }

    func makeNSView(context: Context) -> MTKView {
        let view = ClickThrough(frame: .zero, device: SkyKit.shared?.queue.device)
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.layer?.isOpaque = parts.contains(.sky)
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: parts.contains(.sky) ? 1 : 0)
        // MTKView's own timer wakes at the display's full rate whatever rate it draws at.
        view.isPaused = true
        view.delegate = context.coordinator
        context.coordinator.start(view)
        context.coordinator.load(view, galaxy: parts.contains(.sky) ? (displayScale > 1 ? 8 : 4) : nil)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.look = self
        context.coordinator.still = still
        context.coordinator.link?.isPaused = paused || still
        view.enableSetNeedsDisplay = still
        if still { view.needsDisplay = true }
    }

    static func dismantleNSView(_ view: MTKView, coordinator: SkyRenderer) { coordinator.link?.invalidate() }

    private final class ClickThrough: MTKView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Things the shader moves by itself from a moment they were laid out at. Laid out again now and then: its 32-bit time gets coarse.
struct Laid<Thing: BitwiseCopyable> {
    private var since = 0.0, span = 0.0
    private(set) var things: MTLBuffer?
    private(set) var count = 0

    /// Seconds since they were laid out.
    mutating func age(at t: Double, span: Double = 0, _ device: MTLDevice, lay: () -> [Thing]) -> Float {
        if things == nil || span != self.span || t - since > 600 {
            let all = lay()
            things = device.makeBuffer(bytes: all, length: all.count * MemoryLayout<Thing>.stride)
            (since, self.span, count) = (t, span, all.count)
        }
        return Float(t - since)
    }
}

/// Puts frames on screen without drawables: in the full-screen screen saver macOS holds on to those, and each wait for one blocks the main thread for a second.
@MainActor final class SkySurfaces {
    typealias Canvas = (surface: IOSurface, pass: MTLRenderPassDescriptor)
    private var canvases: [Canvas] = [], turn = 0, drawing = 0
    private let layer = CALayer()

    /// None while the GPU is behind: of the three, one is on screen and one may be about to be.
    func next(size: CGSize, _ device: MTLDevice) -> Canvas? {
        guard drawing < 2 else { return nil }
        let width = Int(size.width), height = Int(size.height)
        if canvases.first?.surface.width != width || canvases.first?.surface.height != height {
            canvases = (0..<3).compactMap { _ in canvas(width, height, device) }
        }
        guard canvases.count == 3 else { return nil }
        turn = (turn + 1) % 3
        return canvases[turn]
    }

    private func canvas(_ width: Int, _ height: Int, _ device: MTLDevice) -> Canvas? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]),
              let texture = device.makeTexture(descriptor: d, iosurface: surface, plane: 0) else { return nil }
        if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() { IOSurfaceSetValue(surface, kIOSurfaceColorSpace, space) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        return (surface, pass)
    }

    func show(_ canvas: Canvas, in view: NSView, after buffer: MTLCommandBuffer) {
        drawing += 1
        let surface = canvas.surface
        buffer.addCompletedHandler { [weak self, weak view] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let view else { return }
                    self.drawing -= 1
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if self.layer.superlayer == nil { view.layer?.addSublayer(self.layer) }
                    self.layer.frame = view.bounds
                    self.layer.contents = surface
                    CATransaction.commit()
                }
            }
        }
    }
}

@MainActor final class SkyRenderer: NSObject, MTKViewDelegate {
    private struct Scene {
        var size: SIMD2<Float>
        var course: SIMD2<Float>
        var drift: SIMD2<Float>
        var scale: Float
        var galaxy: Float
        var mapSize: SIMD2<Float>
        var lens: Float
    }

    /// Same layout as in the shader.
    private struct Drift {
        var time: Float, span: Float = 0, size: Float = 0, alpha: Float = 1
        var twinkling: UInt32 = 0, part: UInt32 = 0
    }

    var look: SkyView?
    var still = false
    private(set) var link: CADisplayLink?
    private weak var view: MTKView?
    private let surfaces = SkySurfaces()
    private var image: MTLTexture?
    private var stars = Laid<Star>(), rocks = Laid<Rock>(), crumbs = Laid<Crumb>()
    /// Seconds shown so far; stands still while paused, so nothing jumps on the way back.
    private var clock = ProcessInfo.processInfo.environment["FOCUS_SKY"].flatMap(Double.init) ?? 0
    private var last: CFTimeInterval?
    private var systemAlpha = 0.0, imageAlpha = 0.0, galaxy: Double?, energy: Double?, hole: Double?, shipAlpha: Double?, shipWay: Double?, shipNear: Double?, shipSpin = 0.0

    func start(_ view: MTKView) {
        self.view = view
        link = view.displayLink(target: self, selector: #selector(tick))
        pace(30)
        link?.add(to: .main, forMode: .common)
    }

    /// The motion is slow, and it runs for hours.
    private func pace(_ rate: Float) {
        guard let link, link.preferredFrameRateRange.preferred != rate else { return }
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    @objc private func tick() { view?.draw() }

    func load(_ view: MTKView, galaxy scale: Int?) {
        Task { [weak self, weak view] in
            await SkyKit.shared?.loadMaps()
            view?.needsDisplay = true
            guard let scale else { return }
            let course = SolarSystem.course.radians
            let painted = await Task.detached(priority: .userInitiated) { MilkyWay.paint(course: course, scale: scale) }.value
            self?.image = painted.flatMap { SkyKit.shared?.texture($0) }
            view?.needsDisplay = true
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let kit = SkyKit.shared, let look, view.bounds.width > 0 else { return }
        let canvas = look.inSaver ? surfaces.next(size: view.drawableSize, kit.queue.device) : nil
        guard let pass = look.inSaver ? canvas?.pass : view.currentRenderPassDescriptor,
              let buffer = kit.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let now = CACurrentMediaTime()
        // The cap swallows the time spent paused.
        let dt = still ? 0 : min(0.1, now - (last ?? now))
        last = now
        clock += dt
        func ease(_ value: Double?, _ target: Double, _ seconds: Double) -> Double {
            guard !still, let value else { return target }
            return value + (target - value) * min(1, dt / seconds)
        }
        galaxy = ease(galaxy, look.galaxy, 0.5)
        energy = ease(energy, look.energy(), 4)
        let sailing = look.ship(), way = sailing ?? 0
        // Back to where it waits: it fades out here and in again there.
        let jumps = !still && abs(way - (shipWay ?? way)) > 0.02 && (shipAlpha ?? 0) > 0.02
        if !jumps {
            if abs(way - (shipWay ?? way)) > 0.02 { shipNear = nil }
            shipWay = way
            shipNear = ease(shipNear, sailing == nil ? 0 : 1, 3)
        }
        shipAlpha = ease(shipAlpha, jumps ? 0 : 1, 0.8)
        shipSpin += dt / 40 * shipNear!
        let step = dt / 4, target = look.hole ? 1.0 : 0
        hole = still ? target : hole.map { $0 + min(step, max(-step, target - $0)) } ?? target
        let turned = hole! * hole! * (3 - 2 * hole!)
        // The hole costs the GPU more than the solar system, and the wallpaper runs for hours.
        pace(look.inSaver ? 60 : turned == 1 ? 20 : 30)
        imageAlpha = still ? 1 : min(1, imageAlpha + (image == nil ? 0 : dt / 1.5))
        systemAlpha = still ? 1 : min(1, systemAlpha + (kit.maps == nil ? 0 : dt / 0.6))

        let scale = view.drawableSize.width / view.bounds.width
        let course = SolarSystem.course.radians
        // The sun circles the galaxy too slowly to see; this much sway only gives the band some depth.
        let drift = still ? .zero : SIMD2(Float(sin(clock / 190) * 0.018), Float(sin(clock / 260) * 0.010))
        var scene = Scene(size: SIMD2(Float(view.bounds.width), Float(view.bounds.height)), course: SIMD2(Float(cos(course)), Float(sin(course))), drift: drift,
                          scale: Float(scale), galaxy: Float(galaxy! * imageAlpha * (1 - 0.55 * turned)), mapSize: image.map { SIMD2(Float($0.width), Float($0.height)) } ?? .one,
                          lens: Float(BlackHole(size: look.size * look.holeZoom).lens * turned))
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)

        if look.parts.contains(.sky) {
            if let image {
                encoder.setRenderPipelineState(kit.galaxy)
                encoder.setFragmentTexture(image, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            let span = hypot(view.bounds.width, view.bounds.height) + 8, twinkling = look.parts.contains(.events) && !still
            let age = stars.age(at: clock, span: span, kit.queue.device) { Star.all(span: span, at: clock) }
            // Halos under the stars.
            for part: UInt32 in twinkling ? [1, 0] : [0] {
                draw(stars, Drift(time: age, span: Float(span), twinkling: twinkling ? 1 : 0, part: part), kit.stars, encoder)
            }
        }
        if look.parts.contains(.system), let maps = kit.maps {
            encoder.setFragmentTexture(maps, index: 0)
            let wall = Date.now
            let shakes = still ? [] : look.lapses.map { clock - wall.timeIntervalSince($0) }
            let energy = energy!, alpha = Float(systemAlpha)
            if turned < 1 {
                let system = SolarSystem(size: look.size, width: view.bounds.width, shakes: shakes, energy: energy, events: look.parts.contains(.events) && !still)
                for call in system.draw(at: clock) { encode(call, alpha * Float(1 - turned), encoder, kit) }
            }
            if turned > 0 {
                encoder.setFragmentTexture(kit.paths, index: 1)
                encoder.setFragmentTexture(kit.gas, index: 2)
                let black = BlackHole(size: look.size * look.holeZoom, shakes: shakes, energy: energy)
                for call in black.draw(at: clock) { encode(call, alpha * Float(turned), encoder, kit) }
                if look.parts.contains(.events) {
                    encode(.ship(black.ship(way: shipWay!, near: shipNear!, spin: shipSpin, at: clock, width: view.bounds.width)), alpha * Float(turned * shipAlpha!), encoder, kit)
                }
            }
        }
        encoder.endEncoding()
        if let canvas { surfaces.show(canvas, in: view, after: buffer) } else if let drawable = view.currentDrawable { buffer.present(drawable) }
        buffer.commit()
    }

    private func draw<Thing: BitwiseCopyable>(_ laid: Laid<Thing>, _ drift: Drift, _ pipeline: MTLRenderPipelineState, _ encoder: MTLRenderCommandEncoder) {
        var drift = drift
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(laid.things, offset: 0, index: 1)
        encoder.setVertexBytes(&drift, length: MemoryLayout<Drift>.stride, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: laid.count)
    }

    /// The system appears gently once its maps are ready, so everything takes an alpha.
    private func encode(_ call: SkyCall, _ alpha: Float, _ encoder: MTLRenderCommandEncoder, _ kit: SkyKit) {
        func use(_ marks: [Mark]) {
            let marks = alpha < 1 ? marks.map { var m = $0; m.color.w *= alpha; return m } : marks
            encoder.setVertexBytes(marks, length: marks.count * MemoryLayout<Mark>.stride, index: 1)
        }
        switch call {
        case .dots(let marks):
            use(marks)
            encoder.setRenderPipelineState(kit.dots)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: marks.count)
        case .strip(let marks):
            use(marks)
            var count = UInt32(marks.count)
            encoder.setVertexBytes(&count, length: 4, index: 2)
            encoder.setRenderPipelineState(kit.strip)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: marks.count * 2)
        case .trail(let t):
            let ages = t.ages.isEmpty ? [0] : t.ages
            var wake = Wake(t, alpha: alpha)
            encoder.setVertexBytes(&wake, length: MemoryLayout<Wake>.stride, index: 1)
            encoder.setVertexBytes(ages, length: ages.count * 4, index: 2)
            encoder.setRenderPipelineState(kit.trail)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: t.count * 2)
        case .rocks(let near):
            let age = rocks.age(at: clock, kit.queue.device) { SolarSystem.rocks(at: clock) }
            draw(rocks, Drift(time: age, size: Float(look?.size ?? 0), alpha: alpha, part: near ? 1 : 0), kit.rocks, encoder)
        case .globe(var globe):
            globe.alpha = alpha
            encoder.setVertexBytes(&globe, length: MemoryLayout<Globe>.stride, index: 1)
            encoder.setFragmentBytes(&globe, length: MemoryLayout<Globe>.stride, index: 1)
            encoder.setRenderPipelineState(kit.globe)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case .sun(var sun):
            sun.alpha = alpha
            encoder.setVertexBytes(&sun, length: MemoryLayout<SunLook>.stride, index: 1)
            encoder.setFragmentBytes(&sun, length: MemoryLayout<SunLook>.stride, index: 1)
            encoder.setRenderPipelineState(kit.sun)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case .hole(var hole):
            hole.alpha = alpha
            encoder.setVertexBytes(&hole, length: MemoryLayout<HoleLook>.stride, index: 1)
            encoder.setFragmentBytes(&hole, length: MemoryLayout<HoleLook>.stride, index: 1)
            encoder.setRenderPipelineState(kit.hole)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case .ship(var ship):
            ship.alpha *= alpha
            encoder.setVertexBytes(&ship, length: MemoryLayout<ShipLook>.stride, index: 1)
            encoder.setFragmentBytes(&ship, length: MemoryLayout<ShipLook>.stride, index: 1)
            encoder.setRenderPipelineState(kit.ship)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case .crumbs(var hole, let near):
            hole.alpha = alpha
            var drift = Drift(time: crumbs.age(at: clock, kit.queue.device) { Crumb.all(at: clock) }, part: near ? 1 : 0)
            encoder.setVertexBuffer(crumbs.things, offset: 0, index: 1)
            encoder.setVertexBytes(&hole, length: MemoryLayout<HoleLook>.stride, index: 2)
            encoder.setVertexBytes(&drift, length: MemoryLayout<Drift>.stride, index: 3)
            encoder.setRenderPipelineState(kit.crumbs)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Crumb.points * 2, instanceCount: crumbs.count)
        }
    }
}
#endif
