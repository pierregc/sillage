import Foundation
import SillageCore
import Testing

@testable import SillageRender

/// The star clusters (#591, docs/notes/star-clusters.md): off unless a flight asks; a share of
/// the associations' founders drawn as bound open clusters while their groups hold them; the
/// globular clusters chosen once on old particles, spread in radius as the Milky Way's are.
@Suite("The bound clusters, open and globular")
struct BoundClustersTests {
    typealias Written = StarGroupsTests.Written

    @Test func aFlightAsksForTheClustersAndItsSettingsGoThrough() throws {
        let plain = InsideSettings()
        #expect(plain.openClusters == 0 && plain.globulars == 0)
        let json = #"""
            {"starGroups": true, "openClusters": 0.3, "openClusterSize": 5, "globulars": 150,
             "globularSize": 4, "globularShare": 0.002}
            """#
        let read = try JSONDecoder().decode(InsideSettings.self, from: Data(json.utf8))
        #expect(read.openClusters == 0.3 && read.openClusterSize == 5 && read.fault == nil)
        #expect(read.globulars == 150 && read.globularSize == 4 && read.globularShare == 0.002)
        let laws = StarGroups.Laws(read)
        #expect(laws.openClusters == 0.3 && abs(laws.openClusterSize - 0.005) < 1e-7)
        // The open clusters are the associations' of the groups: without them, refused.
        var faulty = read
        faulty.starGroups = false
        #expect(faulty.fault?.contains("openClusters") == true)
        faulty = read
        faulty.globulars = 5000
        #expect(faulty.fault?.contains("globulars") == true)
        faulty = read
        faulty.globularSize = 0
        #expect(faulty.fault?.contains("globularSize") == true)
        faulty = read
        faulty.globularShare = 0
        #expect(faulty.fault?.contains("globularShare") == true)
    }

    /// An association's founder the share picks is drawn as a cluster once its stars crowd it:
    /// its kernel a few parsecs long whatever its own, riding with its association's stars, until
    /// its groups let go of it; the young particles it does not pick, and a founder alone, are
    /// drawn as the groups draw them.
    @Test func aCrowdedAssociationsFounderIsDrawnAsABoundCluster() throws {
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let myr: Float = 4.71
        // Founders born now and 140 Myr ago, each with seven members; one born now that founded
        // nothing; and a founder with no member.
        var records = [
            Written(
                anchor: .zero, complex: SIMD3(0.5, 0, 0), formed: 0, particle: 0, founder: 2,
                associationFounder: 0),
            Written(
                anchor: SIMD3(1, 0, 0), formed: -140 / myr, particle: 1, founder: 2, associationFounder: 1),
            Written(anchor: SIMD3(2, 0, 0), formed: 0, particle: 2, associationFounder: 2),
            Written(anchor: SIMD3(3, 0, 0), formed: 0, particle: 3, founder: 2, associationFounder: 3),
        ]
        for member in 0..<14 {
            records.append(
                Written(
                    anchor: SIMD3(Float(member), 1, 0), formed: member < 7 ? 0 : -130 / myr,
                    particle: UInt32(10 + member), associationFounder: member < 7 ? 0 : 1))
        }
        try StarGroupsTests.write(records, frame: 0, time: 0, into: folder)
        let groups = try StarGroups(folder: folder)
        func of(_ moment: StarGroups.Moment, _ particle: UInt32) throws -> DrawnParticle {
            try #require(moment.groups.first { $0.particle == particle })
        }
        var laws = StarGroups.Laws()
        let none = try groups.moment(time: 0, count: 30, laws: laws)
        #expect(none.clusters == 0 && none.groups.allSatisfy { $0.kernelAdd == 0 })
        laws.openClusters = 1
        let moment = try groups.moment(time: 0, count: 30, laws: laws)
        #expect(moment.clusters == 2)
        let born = try of(moment, 0)
        // Its whole kernel the cluster's, at its groups' place as its association's stars are.
        #expect(born.kernel == 0 && abs(born.kernelAdd - laws.openClusterSize) < 1e-7)
        #expect(try born.centre == of(none, 0).centre)
        // Over the last quarter of the ages written it comes apart, back to its particle's own.
        let old = try of(moment, 1)
        #expect(old.kernel > 0.8 && old.kernelAdd < 0.2 * laws.openClusterSize && old.centre.w < 0.25)
        #expect(try of(moment, 2) == of(none, 2) && of(moment, 3) == of(none, 3))
        // The share picks the same particles at every moment, and as many as it says.
        let picked = (0..<UInt32(20000)).filter { StarGroups.unit($0) < 0.3 }.count
        #expect(abs(Double(picked) / 20000 - 0.3) < 0.02)
        #expect(StarGroups.unit(1234) == StarGroups.unit(1234))
    }

    /// An open cluster's members are gathered at its founder's place, all of each particle
    /// there and its kernel the cluster's; one just born glides in over its first few
    /// megayears; an association the share does not pick keeps its members where its groups
    /// draw them.
    @Test func anAssociationsMembersGatherAtItsFoundersPlace() throws {
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let myr: Float = 4.71
        var records = [
            Written(
                anchor: .zero, complex: SIMD3(0.3, 0, 0), formed: -20 / myr, particle: 0, founder: 2,
                associationFounder: 0)
        ]
        for member in 1...7 {
            records.append(
                Written(
                    anchor: SIMD3(0.05 * Float(member), 0.2, 0),
                    association: SIMD3(-0.05 * Float(member), -0.2, 0),
                    formed: (member == 7 ? -1 : -10) / myr, particle: UInt32(member), associationFounder: 0))
        }
        try StarGroupsTests.write(records, frame: 0, time: 0, into: folder)
        let groups = try StarGroups(folder: folder)
        var laws = StarGroups.Laws()
        let apart = try groups.moment(time: 0, count: 10, laws: laws)
        laws.openClusters = 1
        let moment = try groups.moment(time: 0, count: 10, laws: laws)
        func of(_ moment: StarGroups.Moment, _ particle: UInt32) throws -> DrawnParticle {
            try #require(moment.groups.first { $0.particle == particle })
        }
        #expect(moment.clusters == 1 && apart.clusters == 0)
        let founder = try of(moment, 0)
        #expect(founder.centre.w == 1 && founder.kernel == 0 && founder.kernelAdd == laws.openClusterSize)
        #expect(
            try SIMD3(founder.centre.x, founder.centre.y, founder.centre.z)
                == SIMD3(
                    of(apart, 0).centre.x, of(apart, 0).centre.y, of(apart, 0).centre.z))
        for member in UInt32(1)...6 {
            let drawn = try of(moment, member)
            #expect(
                drawn.centre == founder.centre && drawn.kernel == 0 && drawn.kernelAdd == laws.openClusterSize
            )
            #expect(try of(apart, member).centre != founder.centre)
        }
        // A megayear old, a sixth of the way in.
        let newborn = try of(moment, 7)
        let own = try of(apart, 7)
        let way = (newborn.centre.y - own.centre.y) / (founder.centre.y - own.centre.y)
        #expect(abs(way - 0.156) < 0.01 && abs(newborn.kernelAdd / laws.openClusterSize - 0.156) < 0.01)
    }

    /// As its members are born between two stored frames an association's founder becomes a
    /// cluster by degrees, with nothing that jumps at either frame.
    @Test func aFounderBecomesAClusterByDegreesAsItsMembersAreBorn() throws {
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let founder = Written(anchor: .zero, formed: -0.5, particle: 0, founder: 2)
        func members(_ count: Int, born: Float) -> [Written] {
            (1...count).map {
                Written(
                    anchor: SIMD3(0, Float($0), 0), formed: born, particle: UInt32($0), associationFounder: 0)
            }
        }
        // Alone at the first frame, six members born by the second.
        try StarGroupsTests.write([founder], frame: 4, time: 0, into: folder)
        try StarGroupsTests.write([founder] + members(6, born: 0.5), frame: 5, time: 1, into: folder)
        let groups = try StarGroups(folder: folder)
        var laws = StarGroups.Laws()
        laws.openClusters = 1
        let added = try [0, 0.001, 0.5, 0.999, 1].map { time in
            try #require(
                groups.moment(time: Float(time), count: 20, laws: laws).groups.first { $0.particle == 0 }
            )
            .kernelAdd
        }
        #expect(added[0] < 0.05 * laws.openClusterSize && added[4] > 0.95 * laws.openClusterSize)
        #expect(abs(added[1] - added[0]) < 1e-4 && abs(added[4] - added[3]) < 1e-4)
        #expect(added[2] > added[1] && added[2] < added[3])
    }

    /// Two face-on galaxies of old particles out to 60 kpc from their centres, two in three of
    /// them in a thin disk, the first galaxy with a third more light.
    static func oldParticles() -> (SceneConfig, ParticleSystem) {
        var scene = SceneConfig.merger(particleCount: 20000)
        for galaxy in scene.galaxies.indices {
            scene.galaxies[galaxy].inclination = 0
            scene.galaxies[galaxy].positionAngle = 0
        }
        var system = ParticleSystem()
        var generator = SeededGenerator(seed: 3)
        for galaxy in 0..<2 {
            let centre = SIMD3<Float>(Float(galaxy) * 200, 0, 0)
            for _ in 0..<(galaxy == 0 ? 4000 : 2000) {
                system.append(
                    position: centre, velocity: .zero, galaxy: UInt32(galaxy), radius: 1, component: .star)
            }
            for index in 0..<9000 {
                let component: [ParticleComponent] = [.bulge, .outskirt, .halo]
                let radius = generator.uniform() * 60
                let azimuth = generator.uniform() * 2 * .pi
                let height = index % 3 == 0 ? generator.uniform() * 2 - 1 : (generator.uniform() - 0.5) * 0.1
                let flat = (1 - height * height).squareRoot()
                let direction = SIMD3<Float>(flat * cos(azimuth), flat * sin(azimuth), height)
                system.append(
                    position: centre + direction * radius, velocity: .zero, galaxy: UInt32(galaxy), radius: 1,
                    component: component[index / 3 % 3])
            }
        }
        return (scene, system)
    }

    /// The clusters go on old particles of the bulge and the thick disk, as many for each galaxy
    /// as its light, at the distances the Milky Way's stand at for its disk's size and as high
    /// over the disk as a sphere's, carrying `share` of its light together and as long as `size`
    /// parsecs; the same ones every time.
    @Test func theGlobularsAreChosenOnceOnOldParticlesSpreadAsTheMilkyWays() throws {
        let (scene, particles) = Self.oldParticles()
        #expect(Globulars.choose(scene: scene, particles: particles, count: 0, size: 6, share: 0.03).isEmpty)
        let chosen = Globulars.choose(scene: scene, particles: particles, count: 300, size: 6, share: 0.03)
        // The first galaxy's light is 10000 particles', the second's 8000.
        let first = chosen.filter { particles.galaxyIndex[Int($0.particle)] == 0 }
        #expect(first.count == 300 && chosen.count == 540)
        #expect(Set(chosen.map(\.particle)).count == chosen.count)
        #expect(chosen.map(\.particle) == chosen.map(\.particle).sorted())
        for cluster in chosen {
            let component = ParticleComponent(rawValue: particles.component[Int(cluster.particle)])
            #expect(component == .bulge || component == .outskirt)
            #expect(cluster.centre.w == 0 && cluster.kernel == 0)
            #expect(cluster.kernelAdd >= 0.006 / 3.2 && cluster.kernelAdd <= 0.006 * 3.2)
        }
        // Half of them within 5 kpc for a disk the Milky Way's size, scaled by the galaxy's; as
        // high over it as a sphere's, though most of the old particles lie in the disk.
        let scale = scene.galaxies[0].diskScaleLength / Globulars.milkyWayScale
        let places = first.map { particles.positions[Int($0.particle)] }
        let radii = places.map { ($0 * $0).sum().squareRoot() }.sorted()
        let median = radii[radii.count / 2]
        #expect(abs(median - 5 * scale) < scale, "median \(median) kpc")
        let height =
            places.map { abs($0.z) / max(($0 * $0).sum().squareRoot(), 1e-6) }.reduce(0, +)
            / Float(places.count)
        #expect(abs(height - 0.5) < 0.08, "mean height over the disk \(height) of the distance")
        // 0.03 of 10000 particles' light over 300 clusters, and of 8000 over 240: one each.
        let mean = chosen.map(\.light).reduce(0, +) / Float(chosen.count)
        #expect(abs(mean - 1) < 0.2, "mean light \(mean)")
        let again = Globulars.choose(scene: scene, particles: particles, count: 300, size: 6, share: 0.03)
        #expect(again == chosen)
    }

    @Test func theMilkyWaysSpreadIsReadBackAsItWasWritten() {
        #expect(Globulars.radius(at: 0) == 0)
        #expect(abs(Globulars.radius(at: 0.45) - 4) < 1e-4)
        #expect(abs(Globulars.radius(at: 0.5) - 4.77) < 0.01)
        #expect(Globulars.radius(at: 1) == 100)
    }
}
