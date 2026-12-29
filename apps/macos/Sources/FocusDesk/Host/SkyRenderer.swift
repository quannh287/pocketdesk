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
    case dots([Mark]), strip([Mark]), globe(Globe), sun(SunLook)

    var marks: [Mark] {
        switch self {
        case .dots(let marks), .strip(let marks): marks
        case .globe, .sun: []
        }
    }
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
    let galaxy, dots, strip, globe, sun: MTLRenderPipelineState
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
        globe = try pipeline("globeVertex", "globeFragment")
        sun = try pipeline("sunVertex", "sunFragment")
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

    func makeCoordinator() -> SkyRenderer { SkyRenderer() }

    func makeNSView(context: Context) -> MTKView {
        let view = ClickThrough(frame: .zero, device: SkyKit.shared?.queue.device)
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.layer?.isOpaque = parts.contains(.sky)
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: parts.contains(.sky) ? 1 : 0)
        // The motion is slow, and it runs for hours.
        view.preferredFramesPerSecond = 30
        view.delegate = context.coordinator
        context.coordinator.load(view, galaxy: parts.contains(.sky) ? (displayScale > 1 ? 8 : 4) : nil)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.look = self
        context.coordinator.still = still
        view.isPaused = paused || still
        view.enableSetNeedsDisplay = still
        if still { view.needsDisplay = true }
    }

    private final class ClickThrough: MTKView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
    }

    var look: SkyView?
    var still = false
    private var image: MTLTexture?
    private var stars = Stars()
    /// Seconds shown so far; stands still while paused, so nothing jumps on the way back.
    private var clock = ProcessInfo.processInfo.environment["FOCUS_SKY"].flatMap(Double.init) ?? 0
    private var last: CFTimeInterval?
    private var systemAlpha = 0.0, imageAlpha = 0.0, galaxy: Double?, energy: Double?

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
        guard let kit = SkyKit.shared, let look, view.bounds.width > 0, let pass = view.currentRenderPassDescriptor,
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
        imageAlpha = still ? 1 : min(1, imageAlpha + (image == nil ? 0 : dt / 1.5))
        systemAlpha = still ? 1 : min(1, systemAlpha + (kit.maps == nil ? 0 : dt / 0.6))

        let scale = view.drawableSize.width / view.bounds.width
        let course = SolarSystem.course.radians
        // The sun circles the galaxy too slowly to see; this much sway only gives the band some depth.
        let drift = still ? .zero : SIMD2(Float(sin(clock / 190) * 0.018), Float(sin(clock / 260) * 0.010))
        var scene = Scene(size: SIMD2(Float(view.bounds.width), Float(view.bounds.height)), course: SIMD2(Float(cos(course)), Float(sin(course))), drift: drift,
                          scale: Float(scale), galaxy: Float(galaxy! * imageAlpha), mapSize: image.map { SIMD2(Float($0.width), Float($0.height)) } ?? .one)
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)

        var calls: [SkyCall] = []
        if look.parts.contains(.sky) {
            if let image {
                encoder.setRenderPipelineState(kit.galaxy)
                encoder.setFragmentTexture(image, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            calls += stars.draw(in: view.bounds.size, at: clock, twinkling: look.parts.contains(.events) && !still)
        }
        if look.parts.contains(.system), let maps = kit.maps {
            encoder.setFragmentTexture(maps, index: 0)
            let wall = Date.now
            let shakes = still ? [] : look.lapses.map { clock - wall.timeIntervalSince($0) }
            let system = SolarSystem(size: look.size, width: view.bounds.width, shakes: shakes, energy: energy!, events: look.parts.contains(.events) && !still)
            calls += system.draw(at: clock).map(faded)
        }
        // One buffer for every dot and strip: allocating one each took a quarter of the frame.
        var marks: [Mark] = []
        for call in calls { marks += call.marks }
        if let ink = marks.isEmpty ? nil : kit.queue.device.makeBuffer(bytes: marks, length: marks.count * MemoryLayout<Mark>.stride) {
            var from = 0
            for call in calls { encode(call, encoder, kit, ink, &from) }
        }
        encoder.endEncoding()
        if let drawable = view.currentDrawable { buffer.present(drawable) }
        buffer.commit()
    }

    private func encode(_ call: SkyCall, _ encoder: MTLRenderCommandEncoder, _ kit: SkyKit, _ ink: MTLBuffer, _ from: inout Int) {
        func use(_ marks: [Mark]) {
            encoder.setVertexBuffer(ink, offset: from * MemoryLayout<Mark>.stride, index: 1)
            from += marks.count
        }
        switch call {
        case .dots(let marks):
            guard !marks.isEmpty else { return }
            use(marks)
            encoder.setRenderPipelineState(kit.dots)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: marks.count)
        case .strip(let marks):
            use(marks)
            guard marks.count > 1 else { return }
            var count = UInt32(marks.count)
            encoder.setVertexBytes(&count, length: 4, index: 2)
            encoder.setRenderPipelineState(kit.strip)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: marks.count * 2)
        case .globe(var globe):
            encoder.setVertexBytes(&globe, length: MemoryLayout<Globe>.stride, index: 1)
            encoder.setFragmentBytes(&globe, length: MemoryLayout<Globe>.stride, index: 1)
            encoder.setRenderPipelineState(kit.globe)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        case .sun(var sun):
            encoder.setVertexBytes(&sun, length: MemoryLayout<SunLook>.stride, index: 1)
            encoder.setFragmentBytes(&sun, length: MemoryLayout<SunLook>.stride, index: 1)
            encoder.setRenderPipelineState(kit.sun)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// The system appears gently once its maps are ready.
    private func faded(_ call: SkyCall) -> SkyCall {
        guard systemAlpha < 1 else { return call }
        let alpha = Float(systemAlpha)
        func fade(_ marks: [Mark]) -> [Mark] { marks.map { var m = $0; m.color.w *= alpha; return m } }
        switch call {
        case .dots(let marks): return .dots(fade(marks))
        case .strip(let marks): return .strip(fade(marks))
        case .globe(var globe): globe.alpha = alpha; return .globe(globe)
        case .sun(var sun): sun.alpha = alpha; return .sun(sun)
        }
    }
}
#endif
