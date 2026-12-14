import Metal
import Testing

@testable import SillageCore
@testable import SillageRender
#if canImport(simd)
    import simd
#else
    import Foundation
#endif

/// Stars born in clusters (#570): a rule's `cluster` gathers the births and keeps the rate.
@Suite("Star clusters")
struct StarClusterTests {
    static let side: Float = 4

    /// A still cloud of gas in a box, too light to move: every step reads the same leaves, so
    /// a particle's chance is the same at each step and under either way of drawing it.
    private func cloud(count: Int) -> ParticleSystem {
        var generator = SeededGenerator(seed: 7)
        var particles = ParticleSystem(capacity: count)
        for _ in 0..<count {
            let place =
                SIMD3<Float>(generator.uniform(), generator.uniform(), generator.uniform())
                * Self.side
            particles.append(
                position: place, velocity: .zero, galaxy: 0, radius: 1,
                formation: ParticleSystem.unformed, component: .dust, mass: 1e-9)
        }
        return particles
    }

    private func scene(count: Int, cluster: Float, stars: Int = 0) -> SceneConfig {
        var box = GalaxyConfig(
            name: "cloud", particleCount: count,
            potential: GalaxyPotential(profile: .plummer, mass: 1e-6, scaleRadius: 3),
            diskScaleLength: 3, diskMassFraction: 1)
        box.dissipationTime = 0
        var scene = SceneConfig(
            name: "cloud", galaxies: [box],
            solver: .barnesHut, timeStep: 0.01, openingAngle: 0.7, softening: 0.25)
        // A gas this light has almost no free-fall rate: the factor brings a particle's chance
        // to a few percent a step.
        scene.starFormation = Self.factor
        // The gas's own density, over cells of 64: smooth enough to set the cubes' size on.
        scene.starFormationRule = StarFormationRule(
            thresholdDensity: 0, gasCell: 64, cluster: cluster, clusterStars: stars)
        return scene
    }

    static let factor: Float = 1e6

    private func formed(_ particles: ParticleSystem) -> [Int] {
        (0..<particles.count).filter { particles.formation[$0] < 1e8 }
    }

    /// The median distance from a star to the nearest other star of `stars`.
    private func nearest(_ stars: [Int], in particles: ParticleSystem) -> Float {
        let distances = stars.map { a in
            stars.reduce(Float.infinity) { least, b in
                a == b ? least : min(least, simd_distance(particles.positions[a], particles.positions[b]))
            }
        }.sorted()
        return distances.isEmpty ? .infinity : distances[distances.count / 2]
    }

    @Test func aClusterGathersTheBirthsAndKeepsTheRate() throws {
        let count = 20_000
        let sampled = cloud(count: count)
        func run(cluster: Float, stars: Int = 0, steps: Int) throws -> ParticleSystem {
            let solver = try MetalBarnesHutSolver(
                scene: scene(count: count, cluster: cluster, stars: stars), particles: sampled)
            solver.step(count: steps)
            return solver.particles
        }
        // One step: as many stars either way, within what the clusters' own draw allows, and
        // those of a cluster stand together where the others are spread through the box.
        let apart = formed(try run(cluster: 0, steps: 1))
        let together = formed(try run(cluster: 0.5, steps: 1))
        #expect(apart.count > 200 && apart.count < 1_000, "\(apart.count) stars in a step")
        let spread = nearest(apart, in: sampled)
        let held = nearest(together, in: sampled)
        let ratio = Double(together.count) / Double(max(apart.count, 1))
        #expect(abs(ratio - 1) < 0.5, "\(together.count) in clusters, \(apart.count) one by one")
        #expect(held < 0.5 * spread, "\(held) kpc in clusters, \(spread) one by one")
        // Forty steps, the grid moved at each: every particle has had its chance, and the gas
        // formed is the same share.
        let slow = Double(formed(try run(cluster: 0, steps: 40)).count)
        let gathered = Double(formed(try run(cluster: 0.5, steps: 40)).count)
        #expect(slow > 0.2 * Double(count) && slow < 0.8 * Double(count))
        #expect(abs(gathered / slow - 1) < 0.1, "\(gathered) stars in clusters, \(slow) one by one")
        // The same clusters each run.
        #expect(formed(try run(cluster: 0.5, steps: 1)) == together)
        // A cluster a kiloparsec wide holds sixty-five of this cloud's particles. Held to ten,
        // its cubes are halved: a star has a few born around it and not dozens, and the gas
        // forms the same share.
        func company(_ stars: [Int]) -> Int {
            let counts = stars.map { a in
                stars.count { simd_distance(sampled.positions[a], sampled.positions[$0]) < 0.4 } - 1
            }.sorted()
            return counts.isEmpty ? 0 : counts[counts.count / 2]
        }
        let wide = company(formed(try run(cluster: 1, steps: 1)))
        let small = company(formed(try run(cluster: 1, stars: 10, steps: 1)))
        #expect(wide > 15 && small > 2 && small < wide / 2, "\(small) around a star, \(wide) uncapped")
        let capped = Double(formed(try run(cluster: 1, stars: 10, steps: 40)).count)
        #expect(abs(capped / slow - 1) < 0.1, "\(capped) stars in small clusters, \(slow) one by one")
    }

    /// A tracer's gas reads the cubes the massive gas reads, so it forms in the same clusters.
    @Test func tracerGasJoinsTheClusters() throws {
        let count = 20_000
        let tracers = count / 2
        let sampled = cloud(count: count)
        /// The median distance from a tracer born in the step to the nearest massive star born.
        func reach(cluster: Float, stars: Int = 0) throws -> Float {
            let solver = try MetalBarnesHutSolver(
                scene: scene(count: count - tracers, cluster: cluster, stars: stars),
                particles: sampled, tracers: tracers)
            solver.step(count: 1)
            let born = formed(solver.particles)
            let light = born.filter { $0 < tracers }
            let heavy = born.filter { $0 >= tracers }
            #expect(light.count > 50 && heavy.count > 50, "\(light.count) tracers, \(heavy.count) massive")
            let distances = light.map { a in
                heavy.reduce(Float.infinity) {
                    min($0, simd_distance(sampled.positions[a], sampled.positions[$1]))
                }
            }.sorted()
            return distances.isEmpty ? .infinity : distances[distances.count / 2]
        }
        let spread = try reach(cluster: 0)
        let held = try reach(cluster: 0.5)
        #expect(held < 0.5 * spread, "\(held) kpc in clusters, \(spread) one by one")
        // In halved cubes too: a tracer reads the level of the leaf it reads its chance from.
        let small = try reach(cluster: 1, stars: 10)
        #expect(small < 0.5 * spread, "\(small) kpc in small clusters, \(spread) one by one")
    }
}
