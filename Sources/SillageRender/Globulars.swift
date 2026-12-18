import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// The globular clusters round each galaxy (#591, docs/notes/star-clusters.md): old particles of
/// the bulge and of the thick disk and inner halo, chosen once for the take, each drawn as a ball
/// a few parsecs long that holds the light of several particles. Sillage does not simulate them:
/// it draws them on particles that move as the run moves them, so a collision scatters them into
/// the tails and the remnant's halo as it scatters their particles.
public enum Globulars {
    /// The Milky Way's globular clusters by galactocentric radius: the share within each radius in
    /// kpc, read off Harris's catalogue (2010 edition): half of them within 5 kpc, one in ten past
    /// 20.
    static let milkyWay: [(radius: Float, within: Float)] = [
        (0, 0), (0.5, 0.05), (1, 0.12), (2, 0.27), (4, 0.45), (6, 0.58), (8, 0.67), (12, 0.77),
        (20, 0.88), (40, 0.96), (100, 1),
    ]
    /// The Milky Way's disk scale length, kpc, which the radii above are scaled by.
    static let milkyWayScale: Float = 2.6

    /// One galaxy's old particles where the take starts: how far each stands from the galaxy's
    /// centre, in log, and how high over its disk against that distance, sorted by distance.
    struct Pool {
        var logRadius: [Float] = []
        var latitude: [Float] = []
        var particle: [UInt32] = []
        var taken: [Bool] = []

        init(_ members: [UInt32], positions: [SIMD3<Float>], axis: SIMD3<Float>) {
            // The centre: the median of their places, which a few flung far do not move.
            let step = max(members.count / 20000, 1)
            var centre = SIMD3<Float>.zero
            for k in 0..<3 {
                var values = stride(from: 0, to: members.count, by: step).map {
                    positions[Int(members[$0])][k]
                }
                values.sort()
                centre[k] = values.isEmpty ? 0 : values[values.count / 2]
            }
            var rows = members.map { index -> (Float, Float, UInt32) in
                let offset = positions[Int(index)] - centre
                let radius = max((offset * offset).sum().squareRoot(), 1e-4)
                return (log(radius), abs((offset * axis).sum()) / radius, index)
            }
            rows.sort { $0.0 < $1.0 }
            logRadius = rows.map(\.0)
            latitude = rows.map(\.1)
            particle = rows.map(\.2)
            taken = [Bool](repeating: false, count: rows.count)
        }

        /// The first entry at or past `value` in log radius.
        func first(from value: Float) -> Int {
            var (low, high) = (0, logRadius.count)
            while low < high {
                let middle = (low + high) / 2
                if logRadius[middle] < value { low = middle + 1 } else { high = middle }
            }
            return low
        }

        /// The untaken particle nearest a distance and a height over the disk, in tenths of a
        /// log and of the height's share, taken out of the pool; nil once it is empty.
        mutating func take(logRadius target: Float, latitude height: Float) -> UInt32? {
            var reach: Float = 0.3
            while true {
                let (low, high) = (first(from: target - reach), first(from: target + reach))
                var best: (cost: Float, at: Int)?
                for k in low..<high where !taken[k] {
                    let (dr, dl) = ((logRadius[k] - target) / 0.1, (latitude[k] - height) / 0.1)
                    let cost = dr * dr + dl * dl
                    if cost < best?.cost ?? .infinity { best = (cost, k) }
                }
                if let best, best.cost <= (reach / 0.1) * (reach / 0.1) {
                    taken[best.at] = true
                    return particle[best.at]
                }
                if low == 0 && high == logRadius.count {
                    guard let best else { return nil }
                    taken[best.at] = true
                    return particle[best.at]
                }
                reach *= 2
            }
        }
    }

    /// The clusters of a take: `count` for the galaxy with the most light, the others in
    /// proportion. Each one's distance from its galaxy's centre is drawn from the Milky Way's
    /// spread, scaled by the galaxy's disk, and its height over the disk as a sphere's, and the
    /// old particle that stands nearest both where the take starts takes it. Together they carry
    /// `share` of their galaxy's light, each its part spread as the clusters' luminosity function
    /// is (a Gaussian of 1.2 magnitudes), and their kernels are `size` parsecs long, spread by a
    /// quarter of a dex as their sizes are. The number of particles does not change them. The
    /// light is the engine's at `time`, where the take starts: an old particle has far less of
    /// it per unit mass than the young ones that carry most of a disk's.
    public static func choose(
        scene: SceneConfig, particles: ParticleSystem, count: Int, size: Float, share: Float,
        time: Float = 0, seed: UInt64 = 591
    ) -> [DrawnParticle] {
        guard count > 0 else { return [] }
        let drawn = particles.visibleCount > 0 ? particles.visibleCount : particles.count
        let galaxies = max(scene.galaxies.count, Int((particles.galaxyIndex.prefix(drawn).max() ?? 0)) + 1)
        var members = [[UInt32]](repeating: [], count: galaxies)
        var shine = [Double](repeating: 0, count: galaxies)
        // Read on a few hundred thousand particles: a sum, which they give to a part in a
        // thousand.
        let step = max(drawn / 400_000, 1)
        for index in 0..<drawn {
            let component = ParticleComponent(rawValue: particles.component[index]) ?? .halo
            let galaxy = Int(particles.galaxyIndex[index])
            guard galaxy < galaxies else { continue }
            if index % step == 0 {
                shine[galaxy] += Double(Self.light(of: index, in: particles, at: time)) * Double(step)
            }
            if component == .bulge || component == .outskirt { members[galaxy].append(UInt32(index)) }
        }
        let most = shine.max() ?? 0
        guard most > 0 else { return [] }
        var generator = SeededGenerator(seed: seed)
        // The luminosity function's spread in natural log, and the factor that keeps its mean.
        let spread = Float(0.4 * 1.2 * log(10.0))
        let mean = exp(spread * spread / 2)
        var chosen: [DrawnParticle] = []
        for galaxy in 0..<galaxies {
            let wanted = min(Int((Double(count) * shine[galaxy] / most).rounded()), members[galaxy].count)
            guard wanted > 0 else { continue }
            let config = galaxy < scene.galaxies.count ? scene.galaxies[galaxy] : nil
            let scale = max(config?.diskScaleLength ?? milkyWayScale, 0.1) / milkyWayScale
            // The disk's axis: its orientation's z.
            let (i, p) = (config?.inclination ?? 0, config?.positionAngle ?? 0)
            let axis = SIMD3<Float>(sin(i) * sin(p), -sin(i) * cos(p), cos(i))
            var pool = Pool(members[galaxy], positions: particles.positions, axis: axis)
            // Each one's light on average, in the light the galaxy's particles carry.
            let each = share * Float(shine[galaxy]) / Float(wanted)
            for _ in 0..<wanted {
                let radius = max(Self.radius(at: Float.random(in: 0..<1, using: &generator)), 0.05) * scale
                let height = Float.random(in: 0..<1, using: &generator)
                guard let particle = pool.take(logRadius: log(radius), latitude: height) else { break }
                let z = max(min(Self.normal(&generator), 2.5), -2.5)
                let length = size * pow(10, 0.25 * max(min(Self.normal(&generator), 2), -2)) / 1000
                chosen.append(
                    DrawnParticle(
                        centre: .zero, kernel: 0, particle: particle, kernelAdd: length,
                        light: each / max(Self.light(of: Int(particle), in: particles, at: time), 1e-12)
                            * exp(spread * z) / mean))
            }
        }
        return chosen.sorted { $0.particle < $1.particle }
    }

    /// The most point stars a cluster draws: a few hundred particles' at a typical count of
    /// stars a particle, and no more however near the camera comes (#591).
    public static let manyStars: Float = 65536

    /// How many particles a cluster stands for, for its point stars: as many as its light
    /// holds, each drawing its own stars as a particle of its size on the screen does, so that
    /// a cluster seen close resolves into thousands of faint stars and a few bright ones, as
    /// the field round it does, and not into a few hundred stars each as bright as many.
    /// The list of stars to draw holds the count in twelve bits.
    /// How many particles each of `count` particles stands for in the point stars: a globular
    /// cluster as many as `standsFor` says, every other particle itself.
    public static func standing(_ globulars: [DrawnParticle], count: Int) -> [Float] {
        var many = [Float](repeating: 1, count: max(count, 1))
        for cluster in globulars where Int(cluster.particle) < count {
            many[Int(cluster.particle)] = standsFor(cluster)
        }
        return many
    }

    /// The globular clusters a flight's `inside` block asks of a take, chosen where the take
    /// starts: none when it asks for none.
    public static func choose(take: RecordingFile.Loaded, inside: InsideSettings?) -> [DrawnParticle] {
        guard let inside, inside.globulars > 0 else { return [] }
        return choose(
            scene: take.scene, particles: take.particles, count: inside.globulars, size: inside.globularSize,
            share: inside.globularShare, time: take.recording.frames.first?.time ?? 0)
    }

    public static func standsFor(_ cluster: DrawnParticle) -> Float {
        min(max(cluster.light.rounded(), 1), 4095)
    }

    /// A particle's light as the engine draws it at `time`, but for the normalisation all share:
    /// its luminosity times its population's light per unit mass at its age (`splatSkips` and
    /// the splat in `Shaders`); 0 for one that does not shine.
    static func light(of index: Int, in particles: ParticleSystem, at time: Float) -> Float {
        let kind = ParticleComponent(rawValue: particles.component[index]) ?? .halo
        let born = particles.formation[index]
        let nursery = kind == .hiiRegion || kind == .dust
        let age = (nursery || born >= 0 ? time - born : -born) * Float(Physics.megayearsPerTimeUnit)
        let formed = born > -1e8 && born < 1e8 && age >= 0
        guard kind.emits || (kind == .dust && formed), age >= 0 else { return 0 }
        return particles.luminosity[index] * StellarPopulation.sampled(ageMyr: age).lightPerMass
    }

    /// The galactocentric radius under which a share `u` of the Milky Way's clusters lie.
    static func radius(at u: Float) -> Float {
        for index in 1..<milkyWay.count where u <= milkyWay[index].within {
            let (a, b) = (milkyWay[index - 1], milkyWay[index])
            return a.radius + (b.radius - a.radius) * (u - a.within) / max(b.within - a.within, 1e-6)
        }
        return milkyWay[milkyWay.count - 1].radius
    }

    static func normal(_ generator: inout SeededGenerator) -> Float {
        let u = Float.random(in: Float.ulpOfOne..<1, using: &generator)
        let v = Float.random(in: 0..<1, using: &generator)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}
