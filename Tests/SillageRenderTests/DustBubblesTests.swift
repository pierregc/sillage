import Foundation
import SillageCore
import Testing

@testable import SillageRender

@Suite("The bubbles round young stars")
struct DustBubblesTests {
    private func source(at x: Float = 0, age: Float = 9, mass: Float = 100_000) -> DustBubbles.Source {
        .init(centre: SIMD3(x, 0, 0), age: age, mass: mass)
    }

    private func cloud(_ x: Float) -> CloudPoint {
        CloudPoint(
            centre: SIMD4(x, 0, 0, 0.03), along: SIMD4(1, 0, 0, 0.7),
            across: SIMD4(0, 1, 0, 0.3), normal: SIMD4(0, 0, 1, 42), more: .zero)
    }

    @Test func aLookCanFadeSomeOrAllOfTheDust() throws {
        let text = #"{"version":1,"look":{"dustVolume":128,"dustClouds":2.5,"dustBubbles":1}}"#
        let look = try LookFile.decoded(from: Data(text.utf8))
        var settings = look.renderSettings(width: 8, height: 8)
        #expect(settings.dustBubbles == 1)
        #expect(RenderLook.mix(RenderLook(), look.look, 0.5).dustBubbles == 0.5)
        settings.apply(RenderLook())
        #expect(settings.dustBubbles == 0)
    }

    @Test func theFadeStartsGraduallyAndReleasesWithoutChangingItsReach() {
        #expect(source(age: 0).strength == 0)
        #expect(source(age: 0.01).strength < 0.001)
        #expect(source(age: 4.5).strength == 0.5)
        #expect(source(age: 9).strength == 1)
        #expect(source(age: 16).strength == 1)
        #expect(source(age: 28).strength == 0.5)
        #expect(source(age: 40).strength == 0)
        #expect(source(age: 3).radius == source(age: 21).radius)
        #expect(source(mass: 10_000).radius < source().radius)
    }

    @Test func gasGathersBeforeBirthAndKeepsItsDustThroughIgnition() throws {
        func fragment(_ age: Float) -> CloudPoint? {
            DustBubbles.envelope(
                particle: 17, galaxy: 0, age: age, gas: SIMD3(0, 0, 0.05), stars: .zero, dust: 1)
        }
        #expect(fragment(-10) == nil && fragment(10) == nil)
        let cold = try #require(fragment(-1))
        let born = try #require(fragment(0))
        let hot = try #require(fragment(6))
        #expect(cold == born && born.centre.z == 0.05)
        #expect(hot.centre.z == 0 && hot.normal == cold.normal)
        #expect(hot.more.y == cold.more.y)
        #expect(hot.along.w > 0 && hot.along.w < cold.along.w)
        var other = cloud(0.1)
        other.more.w = -1
        var clouds = [cloud(0), other]
        DustBubbles.gather([cold], into: &clouds)
        #expect(clouds.count == 3 && clouds[1] == other)
        let total = clouds.reduce(Float.zero) { $0 + $1.along.w + $1.across.w }
        #expect(abs(total - 2) < 1e-5)
    }

    @Test func bothWarmAndColdCloudsFadeInPlace() {
        var warm = cloud(-0.02)
        warm.more.y = 1
        var points = [warm, cloud(0.03)]
        let expected = points.map { point in
            var faded = point
            faded.along.w *= 0.5
            faded.across.w *= 0.5
            return faded
        }
        DustBubbles.fade(&points, by: [source(age: 4.5)], amount: 1)
        #expect(points == expected)
    }

    @Test func theFadeFallsOffInDepth() {
        let star = source()
        var edge = cloud(0)
        edge.centre.z = -0.7 * star.radius
        var background = cloud(0)
        background.centre.z = 0.55
        var points = [cloud(0), edge, background]
        DustBubbles.fade(&points, by: [star], amount: 1)
        #expect(points[0].along.w == 0 && points[0].across.w == 0)
        #expect(abs(points[1].along.w + points[1].across.w - 0.5) < 1e-5)
        #expect(points[2] == background)
    }

    @Test func overlappingRegionsClearOnceAndMakeNoNewClouds() {
        let original = [cloud(0), cloud(0.6)]
        let pair = [source(at: -0.07), source(at: 0.07)]
        func faded(_ amount: Float) -> [CloudPoint] {
            var points = original
            DustBubbles.fade(&points, by: pair, amount: amount)
            return points
        }
        #expect(faded(0) == original)
        let points = faded(0.75)
        #expect(points.count == original.count)
        #expect(abs(points[0].along.w + points[0].across.w - 0.25) < 1e-5)
        #expect(points[0].more.w == 0)
        #expect(points[1] == original[1])
        #expect(faded(0.75) == points)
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
