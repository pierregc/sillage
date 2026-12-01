import Foundation
import Metal
import SillageCore
import Testing

@testable import SillageRender

@Suite("HII regions around the young knots")
struct NebulaTests {
    static func light(_ change: (inout RenderSettings) -> Void) throws -> [SIMD3<Float>] {
        try PopulationWidthTests.light {
            $0.dustStrength = 0.3
            change(&$0)
        }
    }

    static func sum(_ light: [SIMD3<Float>], _ channel: Int) -> Double {
        light.reduce(0) { $0 + Double($1[channel]) }
    }

    @Test func noNebulaeDrawWhatTheFrameAlwaysDrew() throws {
        let plain = try Self.light { _ in }
        let off = try Self.light {
            $0.nebulae = 0
            $0.nebulaSize = 0.5
        }
        #expect(off == plain)
    }

    @Test func theRegionsGlowInTheirColourAroundTheKnots() throws {
        let plain = try Self.light { _ in }
        let lit = try Self.light {
            $0.nebulae = 30
            $0.nebulaMyr = 1000
            $0.nebulaColour = SIMD3(1, 0, 0)
        }
        let red = Self.sum(lit, 0) - Self.sum(plain, 0)
        let blue = Self.sum(lit, 2) - Self.sum(plain, 2)
        #expect(Self.sum(lit, 0) > 1.05 * Self.sum(plain, 0))
        #expect(blue < 0.9 * red)
    }

    @Test func aRegionFadesWithItsKnotsAge() throws {
        let plain = try Self.light { _ in }
        func added(_ megayears: Float) throws -> Double {
            let lit = try Self.light {
                $0.nebulae = 30
                $0.nebulaMyr = megayears
                $0.nebulaColour = SIMD3(1, 0, 0)
            }
            return Self.sum(lit, 0) - Self.sum(plain, 0)
        }
        #expect(try added(1000) > 2 * added(100))
    }

    /// Over a fast time track a region's life widens to `nebulaSeconds` of video and its light
    /// drops by as much (#543); frozen time, a slow track or the field at 0 leave the look alone,
    /// and a look file without the field reads it as 0.
    @Test func aRegionLastsItsSecondsWhileTimeRuns() throws {
        var look = RenderLook(nebulae: 10, nebulaMyr: 5, nebulaSeconds: 1.5)
        #expect(TakeExport.paced(&look, megayearsPerSecond: 27))
        #expect(abs(look.nebulaMyr - 40.5) < 1e-4)
        #expect(abs(look.nebulae * look.nebulaMyr - 50) < 1e-3)
        var frozen = RenderLook(nebulae: 10, nebulaMyr: 5, nebulaSeconds: 1.5)
        #expect(!TakeExport.paced(&frozen, megayearsPerSecond: 0))
        #expect(!TakeExport.paced(&frozen, megayearsPerSecond: 3))
        var off = RenderLook(nebulae: 10, nebulaMyr: 5)
        #expect(!TakeExport.paced(&off, megayearsPerSecond: 27))
        #expect(off == RenderLook(nebulae: 10, nebulaMyr: 5))
        let read = try JSONDecoder().decode(RenderLook.self, from: Data(#"{"nebulae": 10}"#.utf8))
        #expect(read.nebulaSeconds == 0)
        // The web's glow is paced with the puffs: as many knots carried, each lighter.
        var web = RenderLook(nebulaMyr: 5, nebulaSeconds: 1.5, nebulaWeb: 8)
        #expect(TakeExport.paced(&web, megayearsPerSecond: 27))
        #expect(abs(web.nebulaWeb * web.nebulaMyr - 40) < 1e-3)
    }

    @Test func aBurstOfYoungKnotsLowersTheirLight() {
        var look = RenderLook(nebulae: 2, nebulaCrowd: 1, nebulaWeb: 4, nebulaCeiling: 0.4)
        #expect(TakeExport.crowded(&look, young: 4000, usual: 1000))
        #expect(abs(look.nebulae - 0.5) < 1e-6 && abs(look.nebulaWeb - 1) < 1e-6)
        #expect(abs(look.nebulaCeiling - 0.1) < 1e-6)
        var quiet = RenderLook(nebulae: 2, nebulaCrowd: 1, nebulaWeb: 4)
        #expect(!TakeExport.crowded(&quiet, young: 800, usual: 1000), "a quiet moment keeps its regions")
        var off = RenderLook(nebulae: 2, nebulaWeb: 4)
        #expect(!TakeExport.crowded(&off, young: 4000, usual: 1000))
    }

    @Test func theWebsGlowFadesFromInsideTheMatter() {
        var near = RenderLook(nebulae: 2, nebulaWeb: 4)
        #expect(TakeExport.inside(&near, nearness: 0.3))
        #expect(near.nebulaWeb == 0 && near.nebulae == 2, "the puffs stay")
        var far = RenderLook(nebulaWeb: 4)
        #expect(!TakeExport.inside(&far, nearness: 5))
        var halfway = RenderLook(nebulaWeb: 4)
        #expect(TakeExport.inside(&halfway, nearness: 1.75))
        #expect(abs(halfway.nebulaWeb - 2) < 1e-6)
        var dive = RenderLook(nebulae: 2, nebulaNear: 8, nebulaWeb: 4)
        #expect(TakeExport.inside(&dive, nearness: 1.5))
        #expect(dive.nebulae == 0 && dive.nebulaWeb == 0, "gone under a quarter of nebulaNear")
        var away = RenderLook(nebulae: 2, nebulaNear: 8, nebulaWeb: 4)
        #expect(!TakeExport.inside(&away, nearness: 9))
    }
}
