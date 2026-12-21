import Foundation
import SillageCore
import Testing

@testable import SillageRender

@Suite("The bubbles round young stars")
struct DustBubblesTests {
    private func source(at x: Float = 0, age: Float = 8, mass: Float = 100_000) -> DustBubbles.Source {
        .init(centre: SIMD3(x, 0, 0), age: age, mass: mass)
    }

    private func cloud(_ x: Float) -> CloudPoint {
        CloudPoint(
            centre: SIMD4(x, 0, 0, 0.03), along: SIMD4(1, 0, 0, 0.7),
            across: SIMD4(0, 1, 0, 0.3), normal: SIMD4(0, 0, 1, 42), more: .zero)
    }

    @Test func aLookCanSweepSomeOrAllOfTheDust() throws {
        let text = #"{"version":1,"look":{"dustVolume":128,"dustClouds":2.5,"dustBubbles":1}}"#
        let look = try LookFile.decoded(from: Data(text.utf8))
        var settings = look.renderSettings(width: 8, height: 8)
        #expect(settings.dustBubbles == 1)
        #expect(RenderLook.mix(RenderLook(), look.look, 0.5).dustBubbles == 0.5)
        settings.apply(RenderLook())
        #expect(settings.dustBubbles == 0)
    }

    @Test func aCavityGrowsSlowsAndFades() {
        #expect(source(age: 0).strength == 0)
        #expect(source(age: 0.01).strength < 0.001)
        #expect(source(age: 4).travel > source(age: 3).travel)
        #expect(source(age: 36).travel - source(age: 35).travel < 0.1)
        #expect(source(mass: 10_000).budget < source().budget)
        #expect(source(age: 39.9).strength < 0.001)
        #expect(source(age: 40).strength == 0)
    }

    @Test func gasGathersBeforeBirthAndKeepsItsDustThroughIgnition() throws {
        func fragment(_ age: Float) -> CloudPoint? {
            DustBubbles.envelope(
                particle: 17, galaxy: 0, age: age, gas: SIMD3(0, 0, 0.05), stars: .zero, dust: 1)
        }
        #expect(fragment(-10) == nil && fragment(24) == nil)
        let cold = try #require(fragment(-1))
        let born = try #require(fragment(0))
        let hot = try #require(fragment(6))
        #expect(cold == born && born.centre.z == 0.05)
        #expect(hot.centre.z == 0 && hot.normal == cold.normal)
        #expect(hot.more.y > cold.more.y)
        #expect(hot.along.w == cold.along.w)
        var other = cloud(0.1)
        other.more.w = -1
        var clouds = [cloud(0), other]
        DustBubbles.gather([cold], into: &clouds)
        #expect(clouds.count == 3 && clouds[1] == other)
        let total = clouds.reduce(Float.zero) { $0 + $1.along.w + $1.across.w }
        #expect(abs(total - 2) < 1e-5)
    }

    @Test func theFrontMovesResidualDustOutwardInThreeDimensions() {
        func swept(_ age: Float) -> CloudPoint {
            var p = cloud(0)
            p.centre.z = -0.05
            var points = [p]
            DustBubbles.sweep(
                &points, by: [source(age: age)], amount: 1, gasMass: [100],
                dustPerParticle: 1, life: 10, firstEnvelope: 0)
            return points[0]
        }
        let born = swept(0)
        let early = swept(3)
        let late = swept(10)
        #expect(born.centre.z == -0.05)
        #expect(early.centre.z < born.centre.z && late.centre.z < early.centre.z)
        #expect(late.centre.x == 0 && late.centre.y == 0)
        #expect(late.along.w > 0 && late.along.w < born.along.w)
        var centred = [cloud(0)]
        DustBubbles.sweep(
            &centred, by: [source()], amount: 1, gasMass: [100],
            dustPerParticle: 1, life: 10, firstEnvelope: 0)
        #expect(centred[0].along.w == 0 && centred[0].across.w == 0)
    }

    @Test func theUniformMediumRecoversTheStromgrenRadiusAndSpitzerExpansion() {
        var gas = DustBubbles.Gas()
        gas.density = Array(repeating: 2, count: gas.density.count)
        // n = 2, radius 100 pc. To expand to 200 pc the sound must travel
        // (4/7) R_s [(200 / R_s)^(7/4) - 1] = 135.06 pc.
        let budget: Float = 4 * 100 * 100 * 100
        #expect(gas.path(to: SIMD3(0, 0, 0.099), budget: budget) == 0)
        #expect(gas.path(to: SIMD3(0, 0, 0.101), budget: budget) > 0)
        #expect(abs(gas.path(to: SIMD3(0.2, 0, 0), budget: budget) - 135.06) < 0.2)
    }

    @Test func aDenseCloudShieldsOnlyWhatLiesBehindIt() {
        var gas = DustBubbles.Gas()
        gas.deposit(SIMD3(0, 0, 0.1), cloud: cloud(0), mass: 500_000)
        let q = source().budget
        #expect(gas.path(to: SIMD3(0, 0, 0.25), budget: q) > source().travel)
        #expect(gas.path(to: SIMD3(0, 0, -0.25), budget: q) == 0)
        #expect(gas.path(to: SIMD3(0.25, 0, 0), budget: q) == 0)
    }

    @Test func theWindSweepsFurtherAlongTheLowDensitySide() {
        var gas = DustBubbles.Gas()
        gas.density = Array(repeating: 2, count: gas.density.count)
        // Uniform n = 2 with n R^5 set for R = 150 pc.
        let budget: Float = 2 * 150 * 150 * 150 * 150 * 150
        let along = SIMD3<Float>(0, 0, 1)
        #expect(gas.windRadius(along: along, budget: source(age: 0).windBudget) == 0)
        #expect(abs(gas.windRadius(along: along, budget: budget) - 150) < 0.05)
        gas.deposit(along * 0.10, cloud: cloud(0), mass: 500_000)
        #expect(gas.windRadius(along: along, budget: budget) < 120)
        #expect(abs(gas.windRadius(along: -along, budget: budget) - 150) < 0.05)
    }

    @Test func overlappingRegionsClearOnceAndMakeNoNewClouds() {
        let original = [cloud(0), cloud(0.6)]
        let pair = [source(at: -0.07), source(at: 0.07)]
        func swept(_ amount: Float) -> [CloudPoint] {
            var points = original
            DustBubbles.sweep(&points, by: pair, amount: amount, gasMass: [100], dustPerParticle: 1, life: 10)
            return points
        }
        #expect(swept(0) == original)
        let points = swept(0.75)
        #expect(points.count == original.count)
        #expect(abs(points[0].along.w + points[0].across.w - 0.25) < 1e-5)
        #expect(points[0].more.w == 0)
        #expect(points[1] == original[1])
        #expect(swept(0.75) == points)
    }

    @Test func coevalMembersFollowTheirDrawnCentre() {
        var particles = ParticleSystem()
        for i in 0..<4 {
            particles.append(
                position: SIMD3(Float(i), 0, 0), velocity: .zero, galaxy: 0, radius: 1,
                formation: i == 2 ? 0.5 : i == 3 ? 2 : 0, component: .dust)
        }
        let disk = GalaxyConfig(
            name: "disk", particleCount: 4,
            potential: GalaxyPotential(profile: .plummer, mass: 2e-5, scaleRadius: 3),
            diskScaleLength: 3, diskMassFraction: 1)
        let scene = SceneConfig(name: "disk", galaxies: [disk], solver: .barnesHut, timeStep: 0.01)
        let sources = DustBubbles(
            .init(scene: scene, recording: Recording(particleCount: 4), particles: particles))
        let groups = StarGroups.Moment(
            time: 1,
            groups: (0..<3).map {
                DrawnParticle(centre: SIMD4(0, 1, 0, 0.5), kernel: 1, particle: UInt32($0))
            }, complexes: [0, 0, 0], serial: 1)
        let result = particles.positions.withUnsafeBufferPointer {
            sources.populations(time: 1, positions: $0.baseAddress!, groups: groups, dust: 1).sources
        }
        #expect(result.count == 2)
        #expect(result.first?.centre == SIMD3(0.25, 0.5, 0))
        #expect(result.last?.centre == SIMD3(1, 0.5, 0))
    }
}
