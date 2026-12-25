import Foundation
import Testing

@testable import SillageCUDA
@testable import SillageCore
@testable import SillageRender

#if canImport(simd)
    import simd
#endif

/// The sticky gas and star formation on the gas's own density on CUDA (#447), with
/// `StickyGasTests`', `BarnesHutTests`' and `StarClusterTests`' checks of the Metal solver.
/// `cuda/tests/gas_passes.cu` holds one pass to the rule worked out another way.
@Suite("CUDA solver, the sticky gas", .serialized, .solverSettings)
struct CUDAStickyGasTests {
    private func box(_ name: String, count: Int) -> SceneConfig {
        var cloud = GalaxyConfig(
            name: name, particleCount: count,
            potential: GalaxyPotential(profile: .plummer, mass: 1e-6, scaleRadius: 3),
            diskScaleLength: 3, diskMassFraction: 1)
        cloud.dissipationTime = 0
        return SceneConfig(
            name: name, galaxies: [cloud],
            solver: .barnesHut, timeStep: 0.01, openingAngle: 0.7, softening: 0.25)
    }

    /// Two clouds on their way into each other, each of gas and of stars, too light to pull.
    private func streams(count: Int, speed: Float) -> ParticleSystem {
        var generator = SeededGenerator(seed: 11)
        var particles = ParticleSystem(capacity: count * 2)
        for index in 0..<count * 2 {
            let side: Float = index % 2 == 0 ? -1 : 1
            let place =
                SIMD3<Float>(generator.normal(), generator.normal(), generator.normal()) * 0.4
                + SIMD3(side, 0, 0)
            let gas = index < count
            particles.append(
                position: place, velocity: SIMD3(-side * speed, 0, 0), galaxy: 0,
                radius: 1, formation: gas ? ParticleSystem.unformed : ParticleSystem.ancient,
                component: gas ? .dust : .star, mass: 1e-9)
        }
        return particles
    }

    private func run(_ scene: SceneConfig, _ particles: ParticleSystem, steps: Int) throws -> ParticleSystem {
        let solver = try CUDABarnesHutSolver(context: CUDAContext(), scene: scene, massive: particles)
        try solver.advance(steps: steps)
        return solver.particles
    }

    private func count(_ formation: [Float]) -> Int { formation.count { $0 > -1e8 && $0 < 1e8 } }

    @Test func gasStreamsStopAgainstEachOtherAndStarsPassThrough() throws {
        let count = 4_000
        let unit = Float(Physics.kilometersPerSecondPerVelocityUnit)
        let speed = 100 / unit
        var scene = box("streams", count: count * 2)
        var gas = StickyGas()
        gas.rate = 20
        scene.stickyGas = gas
        let after = try run(scene, streams(count: count, speed: speed), steps: 300)
        var gasSpeed: Float = 0
        var starSpeed: Float = 0
        var momentum = SIMD3<Float>.zero
        for index in 0..<count * 2 {
            let velocity = after.velocities[index]
            if index < count {
                gasSpeed += simd_length(velocity)
                momentum += velocity
            } else {
                starSpeed += simd_length(velocity)
            }
        }
        gasSpeed *= unit / Float(count)
        starSpeed *= unit / Float(count)
        let drift = simd_length(momentum) / (Float(count) * speed)
        print("CUDASTICKY gas \(gasSpeed) km/s, stars \(starSpeed) km/s, momentum \(drift)")
        #expect(gasSpeed < 50, "gas still at \(gasSpeed) km/s")
        #expect(abs(starSpeed - 100) < 1, "stars at \(starSpeed) km/s")
        #expect(drift < 0.25)
    }

    @Test func gasNoFasterThanItsSoundSpeedIsLeftAlone() throws {
        let count = 3_000
        let speed = 100 / Float(Physics.kilometersPerSecondPerVelocityUnit)
        let particles = streams(count: count, speed: speed)
        let plain = box("streams", count: count * 2)
        var calm = plain
        calm.stickyGas = StickyGas()
        calm.stickyGas?.soundSpeed = 1e6
        let without = try run(plain, particles, steps: 5)
        let with = try run(calm, particles, steps: 5)
        #expect(without.positions == with.positions)
        #expect(without.velocities == with.velocities)
    }

    @Test func starsFormOnTheGassOwnDensity() throws {
        var scene = SceneConfig.isolatedDisk(particleCount: 10_000)
        scene.galaxies[0].kind = .spiral
        scene.timeStepScale = 8
        scene.retune()
        let sampled = RestrictedSolver.sampleParticles(for: scene)
        func formed(_ rule: StarFormationRule?) throws -> [Float] {
            var asked = scene
            asked.starFormationRule = rule
            return try run(asked, sampled, steps: 60).formation
        }
        let onGas = try formed(StarFormationRule(thresholdDensity: 0, gasCell: 16))
        #expect(count(onGas) > count(sampled.formation))
        #expect(try formed(StarFormationRule(thresholdDensity: 0, gasCell: 16)) == onGas)
        #expect(try formed(StarFormationRule(thresholdDensity: 0)) != onGas)
        let barred = try formed(StarFormationRule(thresholdDensity: 1e9, gasCell: 16))
        #expect(count(barred) == count(sampled.formation))
    }

    /// A step's clusters set on the gas's own density: as many stars as one by one, within what
    /// the clusters' own draw allows, and closer together.
    @Test func aClusterGathersTheBirthsOnTheGassOwnDensity() throws {
        let count = 20_000
        var generator = SeededGenerator(seed: 7)
        var cloud = ParticleSystem(capacity: count)
        for _ in 0..<count {
            let place = SIMD3<Float>(generator.uniform(), generator.uniform(), generator.uniform()) * 4
            cloud.append(
                position: place, velocity: .zero, galaxy: 0, radius: 1,
                formation: ParticleSystem.unformed, component: .dust, mass: 1e-9)
        }
        func stars(_ width: Float) throws -> [SIMD3<Float>] {
            var scene = box("cloud", count: count)
            scene.starFormation = 1e6
            scene.starFormationRule = StarFormationRule(thresholdDensity: 0, gasCell: 64, cluster: width)
            let formation = try run(scene, cloud, steps: 1).formation
            return formation.indices.filter { formation[$0] < 1e8 }.map { cloud.positions[$0] }
        }
        func nearest(_ stars: [SIMD3<Float>]) -> Float {
            let distances = stars.indices.map { a in
                stars.indices.reduce(Float.infinity) { least, b in
                    a == b ? least : min(least, simd_distance(stars[a], stars[b]))
                }
            }.sorted()
            return distances.isEmpty ? .infinity : distances[distances.count / 2]
        }
        let apart = try stars(0)
        let together = try stars(0.5)
        #expect(apart.count > 200 && apart.count < 1_000, "\(apart.count) stars in a step")
        #expect(abs(Double(together.count) / Double(max(apart.count, 1)) - 1) < 0.5, "\(together.count)")
        #expect(nearest(together) < 0.5 * nearest(apart))
    }

    /// The gas's sums are 36 bytes a node, made at the first pass that needs them.
    @Test func theGassSumsAreCountedInTheFootprint() throws {
        let particles = streams(count: 4_000, speed: 1)
        func held(_ gas: StickyGas?) throws -> (memory: Int, paper: Int) {
            var scene = box("streams", count: 8_000)
            scene.stickyGas = gas
            let context = try CUDAContext()
            let solver = try CUDABarnesHutSolver(context: context, scene: scene, massive: particles)
            try solver.advance(steps: 1)
            let paper = CUDABarnesHutSolver.footprint(
                tracers: 0, massive: solver.host.massive, galaxies: 1, dissipates: solver.host.dissipates,
                gas: gas != nil)
            return (context.memoryHeld.now, paper.total)
        }
        let plain = try held(nil)
        let sticky = try held(StickyGas())
        #expect(sticky.memory - plain.memory == sticky.paper - plain.paper)
    }
}
