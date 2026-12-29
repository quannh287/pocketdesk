import Foundation
import Metal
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

    @Test func lapseShakesTheTrailsAndDriftsOff() {
        func points(_ shakes: [Double], at t: Double) -> [SIMD2<Float>] {
            SolarSystem(size: 400, width: 1000, shakes: shakes).draw(at: t).flatMap { call -> [SIMD2<Float>] in
                if case .strip(let marks) = call { marks.map(\.at) } else { [] }
            }
        }
        #expect(points([98], at: 100) != points([], at: 100))
        #expect(points([98], at: 200) == points([], at: 200))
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
