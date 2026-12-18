import Foundation
import Metal
import SillageCore
import Testing

@testable import SillageRender

/// The star clusters drawn (#591): a globular cluster is drawn as its particle would be with the
/// clusters' light and kernel, its stars with it, and the particle's own are left alone; a frame
/// that does not ask for them is the frame without them, to the bit.
@Suite("The bound clusters, drawn")
struct BoundClustersDrawnTests {
    typealias Stage = StarGroupsDrawnTests.Stage

    static let globular = DrawnParticle(centre: .zero, kernel: 0, particle: 7, kernelAdd: 0.005, light: 8)

    @Test func clustersNotAskedForAreTheFrameWithout() throws {
        let stage = try Stage()
        let without = try stage.light(groups: false)
        stage.renderer.globulars = [Self.globular]
        // Chosen for the take, and the frame does not ask for them.
        #expect(try stage.light(groups: false) == without)
        #expect(stage.renderer.globularsDrawn == 0)
        // Asked for, with none chosen.
        stage.renderer.globulars = []
        #expect(try stage.light(groups: false) { $0.globulars = 100 } == without)
        #expect(stage.renderer.globularsDrawn == 0)
    }

    /// The cluster is drawn as its particle would be with eight times its light and a kernel
    /// 5 pc long, its glow alike and its light shared among the stars of the eight particles it
    /// stands for, each drawing its own; the light and the kernel the particles keep are their
    /// own.
    @Test func aGlobularIsDrawnAsBrightAndAsTightAsItsLawSays() throws {
        let stage = try Stage()
        stage.renderer.globulars = [Self.globular]
        let held = stage.lengths.contents().bindMemory(to: Float.self, capacity: stage.positions.count)
        let reference = try Stage(light: [7: 8])
        let referenceHeld = reference.lengths.contents().bindMemory(
            to: Float.self, capacity: reference.positions.count)
        referenceHeld[7] = 0.005
        for stars in [0, 128] {
            let drawn = try stage.light(groups: false, stars: stars) { $0.globulars = 100 }
            #expect(stage.renderer.globularsDrawn == 1)
            let listed = stage.renderer.starsDrawn
            let expected = try reference.light(groups: false, stars: stars)
            #expect(Stage.apart(expected, try reference.light(groups: false, stars: stars) { _ in }) == 0)
            let plain = try stage.light(groups: false, stars: stars)
            #expect(Stage.apart(plain, drawn) > 0.01)
            guard stars > 0 else {
                let apart = Stage.apart(expected, drawn)
                #expect(apart < 1e-3, "against its particle drawn so: \(apart)")
                continue
            }
            // Eight times the stars, as much light: each star an eighth of the reference's.
            let more = listed - reference.renderer.starsDrawn
            #expect(more > 0 && more % 7 == 0, "\(listed) stars against \(reference.renderer.starsDrawn)")
            let sum = { (frame: [SIMD3<Float>]) in frame.reduce(Float(0)) { $0 + $1.sum() } }
            let (total, reached) = (sum(drawn), sum(expected))
            #expect(abs(total / reached - 1) < 0.02, "the frame's light \(total) against \(reached)")
        }
        #expect(held[7] == 0.03)
        let light = try #require(
            stage.renderer.particleTargets()?.particles.first { $0.name == "luminosity.f32" })
        let values = light.bytes.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(values[7] == 1)
    }

    /// A particle young enough to be drawn in its groups is drawn there and not as a globular
    /// cluster too, and an open cluster's founder is drawn with its kernel the cluster's.
    @Test func groupsAndClustersDrawnTogether() throws {
        let stage = try Stage()
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Particle 9 founded an association of eight members.
        let records =
            [
                StarGroupsTests.Written(anchor: stage.positions[7], formed: 0, particle: 7),
                StarGroupsTests.Written(
                    anchor: stage.positions[9], formed: 0, particle: 9, founder: 2, associationFounder: 9),
            ]
            + (20..<28).map {
                StarGroupsTests.Written(
                    anchor: stage.positions[$0], formed: 0, particle: UInt32($0), associationFounder: 9)
            }
        try StarGroupsTests.write(records, frame: 0, time: 0, into: folder)
        stage.renderer.groups = try StarGroups(folder: folder)
        stage.renderer.globulars = [
            Self.globular, DrawnParticle(centre: .zero, kernel: 0, particle: 11, kernelAdd: 0.005, light: 8),
        ]
        _ = try stage.light(groups: true) {
            $0.globulars = 100
            $0.openClusters = 1
        }
        #expect(stage.renderer.groupsFailure == nil)
        #expect(stage.renderer.groupsDrawn == 9 && stage.renderer.clustersDrawn == 1)
        #expect(stage.renderer.globularsDrawn == 1)
    }
}
