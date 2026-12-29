import Foundation
import Metal
import simd
import Testing
@testable import FocusDesk

@Suite("Bầu trời")
struct SkyTests {
    /// The shader is a string, so nothing else would notice a mistake in it before the sky stays black.
    @MainActor @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func shaderCompiles() throws {
        _ = try SkyKit()
    }

    @Test func cometIsNearestHalfway() {
        func away(_ u: Double) -> Double { let p = Comet.path(u, closest: 0.2); return hypot(p.x, p.y) }
        #expect(abs(away(0) - 0.2) < 1e-9)
        #expect(away(-1) > 1.5 && abs(away(-1) - away(1)) < 1e-6)
        #expect(Comet.at(0, size: 400) == nil)
        #expect(Comet.at(Comet.first + Comet.lasts / 2, size: 400) != nil)
        #expect(Comet.at(Comet.first + Comet.lasts + 1, size: 400) == nil)
    }

    /// The orbit is written twice, in Swift for the planets and in the shader for their trails: a trail has to run through where its planet was.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func trailsRunThroughWhereThePlanetsWere() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), t = 5000.0, size = 400.0
        let library = try device.makeLibrary(source: SkyShader.source + """
        kernel void probe(uint i [[thread_position_in_grid]], constant Trail &t [[buffer(0)]], constant float *ages [[buffer(1)]], device float2 *out [[buffer(2)]]) { out[i] = wake(i * t.step, t, ages).xy; }
        """, options: nil)
        let pipeline = try device.makeComputePipelineState(function: #require(library.makeFunction(name: "probe")))
        let queue = try #require(device.makeCommandQueue())
        func scene(_ t: Double, _ shakes: [Double]) -> (trails: [Trail], planets: [SIMD2<Float>]) {
            let calls = SolarSystem(size: size, width: 1000, shakes: shakes).draw(at: t)
            let globes = calls.compactMap { if case .globe(let g) = $0 { g } else { nil } }.sorted { $0.map < $1.map }
            return (calls.compactMap { if case .trail(let t) = $0, !t.isNear { t } else { nil } }, globes.map(\.at))
        }
        func points(_ trail: Trail) throws -> [SIMD2<Float>] {
            let out = try #require(device.makeBuffer(length: trail.count * 8)), buffer = try #require(queue.makeCommandBuffer()), encoder = try #require(buffer.makeComputeCommandEncoder())
            var wake = Wake(trail)
            encoder.setComputePipelineState(pipeline)
            encoder.setBytes(&wake, length: MemoryLayout<Wake>.stride, index: 0)
            encoder.setBytes(trail.ages.isEmpty ? [0] : trail.ages, length: max(1, trail.ages.count) * 4, index: 1)
            encoder.setBuffer(out, offset: 0, index: 2)
            encoder.dispatchThreads(MTLSize(width: trail.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: SIMD2<Float>.self), count: trail.count))
        }
        let shakes = [t - 6, t - 2, t - 1.5]
        let trails = try scene(t, shakes).trails.map(points), calm = try scene(t, []).trails.map(points)
        #expect(trails.count == 8 && trails != calm)
        for i in [0, 7, 30, 60, 100] {
            let behind = Double(i) * Double(Trail.step)
            for (trail, planet) in zip(trails, scene(t - behind / (size * 0.14), shakes).planets) {
                #expect(simd_distance(trail[i] + SIMD2(Float(behind), 0), planet) < 0.05)
            }
        }
        #expect(scene(t + 100, shakes).trails.allSatisfy { $0.ages.isEmpty })
    }

    @Test func lightBendsAroundTheHole() {
        // Far out it turns by twice the horizon's radius over the distance it passes at.
        let far = BlackHole.path(offset: 20)
        let out = Double(far.firstIndex { $0 < 0 }!) / Double(BlackHole.columns - 1) * 2 * .pi
        #expect(abs(out - .pi - 2 / 20) < 0.03)
        #expect(BlackHole.path(offset: BlackHole.shadow * 1.02).allSatisfy { $0 < 1 })
        #expect(BlackHole.path(offset: BlackHole.shadow * 0.98).last! > 1)
        #expect(BlackHole.paths().count == BlackHole.rows * BlackHole.columns)
    }

    @Test func shipCrossesTheHoleOverAFocusRound() {
        var f = FocusSnapshot.empty
        #expect(f.shipWay(now: 0) == nil)
        f.isFocusing = true
        f.remainingMs = f.totalMs
        #expect(f.shipWay(now: 0) == 0)
        f.remainingMs = f.totalMs / 2
        #expect(abs(f.shipWay(now: 0)! - 0.5) < 0.01)
        f.phase = "break"
        #expect(f.shipWay(now: 0) == nil)

        let hole = BlackHole(size: 600)
        func at(_ way: Double, width: Double = 1920) -> SIMD2<Float> { hole.ship(way: way, at: 0, width: width).at }
        #expect(at(0).x < 0 && abs(at(0.5).x) < 0.01 && at(1).x > 0)
        #expect(-at(0.5).y > Float(BlackHole.shadow * hole.unit * 2))
        #expect(hole.ship(way: 0, near: 0, at: 0, width: 1920).radius < hole.ship(way: 0, at: 0, width: 1920).radius)
        // On a narrow display it stays in view.
        #expect(abs(at(0, width: 1080).x) + hole.ship(way: 0, at: 0, width: 1080).radius < 540)
    }

    @Test func holeOpensOnlyDuringAFocusRound() {
        var f = FocusSnapshot.empty
        #expect(!f.isInFocusRound)
        f.isFocusing = true
        #expect(f.isInFocusRound)
        f.phase = "break"
        #expect(!f.isInFocusRound)
        #expect(WallpaperScene.allCases.map { $0.showsHole(focusing: true) } == [true, false, true])
        #expect(WallpaperScene.allCases.map { $0.showsHole(focusing: false) } == [false, false, true])
    }

    @Test func sunFollowsTheFocusSession() {
        var f = FocusSnapshot.empty
        let idle = f.sunEnergy(now: 0)
        f.isFocusing = true
        f.remainingMs = f.totalMs
        let start = f.sunEnergy(now: 0)
        f.remainingMs = 0
        #expect(f.sunEnergy(now: 0) == 1 && start > idle)
        f.phase = "break"
        #expect(f.sunEnergy(now: 0) < idle)
    }
}
