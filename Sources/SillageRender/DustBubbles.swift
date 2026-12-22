import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// What the young stars do to the drawing of the clouds (#585, docs/notes/dust-bubbles.md).
/// Positions in kpc and ages in Myr.
public struct DustBubbles {
    struct Source {
        let centre: SIMD3<Float>
        let age: Float
        let mass: Float

        // A fixed soft reach for each population. Only the opacity changes with age.
        var radius: Float {
            min(0.42, max(0.08, 0.36 * pow(mass / 1e6, 0.22)))
        }

        var strength: Float {
            StarGroups.smoothstep(0, 9, age) * (1 - StarGroups.smoothstep(16, 40, age))
        }
    }

    /// The take keeps the formation times but drops the masses. Recover the sampling
    /// weights of the disk, in solar masses, from its recipe (DiskSampler.sampleDisk).
    private struct Birth {
        var index: Int
        var time: Float
        var mass: Float
        var gasGalaxy: UInt8?
    }
    private let births: [Birth]

    public init(_ take: RecordingFile.Loaded) {
        let p = take.particles
        let masses = take.scene.galaxies.map { g in
            let mean = g.potential.mass * g.diskMassFraction * 1e10 / Float(max(g.particleCount, 1))
            guard let fraction = g.dustMassFraction, g.dustFraction > 0, g.dustFraction < 0.8 else {
                return SIMD2(mean, mean)
            }
            let gas = min(max(fraction, 0), 0.8)
            return SIMD2(mean * (gas / g.dustFraction), mean * ((1 - gas) / (1 - g.dustFraction)))
        }
        let count = p.visibleCount > 0 ? p.visibleCount : p.count
        births = (0..<min(count, p.formation.count, p.component.count, p.galaxyIndex.count)).compactMap { i in
            let kind = p.component[i]
            let galaxy = Int(p.galaxyIndex[i])
            guard kind == 1 || kind == 2, abs(p.formation[i]) < 1e8, galaxy < masses.count else { return nil }
            return Birth(
                index: i, time: p.formation[i], mass: kind == 2 ? masses[galaxy].x : masses[galaxy].y,
                gasGalaxy: kind == 2 ? UInt8(exactly: galaxy) : nil)
        }
    }

    /// The share of the HII regions, and of the clouds near young clusters, a frame with bubbles
    /// draws in the clouds in place of the puffs.
    public static func share(_ settings: RenderSettings) -> Float { min(max(settings.dustBubbles, 0), 1) }

    /// A moment's clouds as a frame with bubbles draws them: the young gas's envelopes gathered in,
    /// then all of them faded near the young clusters. `positions` are the take's particles at
    /// `time`, and `dust` what a gas particle's clouds bear.
    public func drawn(
        _ clouds: [CloudPoint], time: Float, positions: UnsafePointer<SIMD3<Float>>,
        groups: StarGroups.Moment?, dust: Float, amount: Float
    ) -> [CloudPoint] {
        var points = clouds
        let young = populations(
            time: time, positions: positions, groups: groups, dust: dust * min(amount, 1))
        Self.gather(young.envelopes, into: &points)
        Self.fade(&points, by: young.sources, amount: amount)
        return points
    }

    /// A forming particle stops carrying a cloud in the gas files. Keep the unresolved
    /// envelope with the infalling gas, then let it ride the young group. Each fragment
    /// keeps the same seed across birth and while its dust fades.
    static func envelope(
        particle: UInt32, galaxy: UInt8, age: Float, gas: SIMD3<Float>, stars: SIMD3<Float>, dust: Float
    ) -> CloudPoint? {
        let gathered = StarGroups.smoothstep(-10, -1, age)
        let remaining = 1 - StarGroups.smoothstep(0, 10, age)
        let weight = dust * 12 * gathered * remaining
        guard weight > 0 else { return nil }
        let centre = gas + (stars - gas) * StarGroups.smoothstep(0, 3, age)
        let seed = DustClouds.seed(particle: particle, cycle: .max)
        let phase = DustClouds.unit(DustClouds.hash(seed)) * (2 * Float.pi)
        let z = 2 * DustClouds.unit(DustClouds.hash(seed ^ 0xcc9e_2d51)) - 1
        let xy = max(0, 1 - z * z).squareRoot()
        let size = 0.045 + 0.055 * DustClouds.unit(DustClouds.hash(seed ^ 0x2545_f491))
        return CloudPoint(
            centre: SIMD4(centre, size),
            along: SIMD4(xy * cos(phase), xy * sin(phase), z, weight * 0.8),
            across: SIMD4(-sin(phase), cos(phase), 0, weight * 0.2),
            normal: SIMD4(-z * cos(phase), -z * sin(phase), xy, Float(seed)),
            more: SIMD4(0, 0.12, 0, -Float(galaxy)))
    }

    /// Coeval particles of one complex share the mass and the centre of their drawn stars.
    /// Without groups each young particle represents its own population. Both lists are in
    /// particle order, including between stored frames.
    func populations(
        time: Float, positions: UnsafePointer<SIMD3<Float>>, groups: StarGroups.Moment?, dust: Float
    ) -> (sources: [Source], envelopes: [CloudPoint]) {
        struct Cluster {
            var sum: SIMD3<Float>
            var mass: Float
            let age: Float
        }
        var indices: [UInt64: Int] = [:]
        var clusters: [Cluster] = []
        var envelopes: [CloudPoint] = []
        var cursor = 0
        for birth in births {
            let age = (time - birth.time) * Float(Physics.megayearsPerTimeUnit)
            guard age > -10, age < 40, birth.mass > 0 else { continue }
            let i = birth.index
            var point = positions[i]
            var founder = UInt32(i)
            if let groups {
                while cursor < groups.groups.count, groups.groups[cursor].particle < i { cursor += 1 }
                if cursor < groups.groups.count, groups.groups[cursor].particle == i {
                    let c = groups.groups[cursor].centre
                    point += (SIMD3(c.x, c.y, c.z) - point) * c.w
                    if cursor < groups.complexes.count { founder = groups.complexes[cursor] }
                }
            }
            if let galaxy = birth.gasGalaxy, age < 10,
                let cloud = Self.envelope(
                    particle: UInt32(i), galaxy: galaxy, age: age, gas: positions[i], stars: point, dust: dust
                )
            {
                envelopes.append(cloud)
            }
            guard age > 0 else { continue }
            let key = UInt64(founder) << 32 | UInt64(birth.time.bitPattern)
            if let index = indices[key] {
                clusters[index].sum += point * birth.mass
                clusters[index].mass += birth.mass
            } else {
                indices[key] = clusters.count
                clusters.append(Cluster(sum: point * birth.mass, mass: birth.mass, age: age))
            }
        }
        let sources = clusters.map {
            Source(centre: $0.sum / $0.mass, age: $0.age, mass: $0.mass)
        }
        return (sources, envelopes)
    }

    /// Reserve dust for the dense gas from its own galaxy's existing budget.
    static func gather(_ envelopes: [CloudPoint], into points: inout [CloudPoint]) {
        guard !envelopes.isEmpty else { return }
        // The cloud files store the galaxy as a byte.
        var old = [Double](repeating: 0, count: 256)
        var added = old
        for p in points { old[Int(-p.more.w)] += Double(p.along.w + p.across.w) }
        for p in envelopes where old[Int(-p.more.w)] > 0 {
            added[Int(-p.more.w)] += Double(p.along.w + p.across.w)
            points.append(p)
        }
        let factors = old.indices.map { added[$0] > 0 ? Float(old[$0] / (old[$0] + added[$0])) : 1 }
        for i in points.indices {
            let scale = factors[Int(-points[i].more.w)]
            points[i].along.w *= scale
            points[i].across.w *= scale
        }
    }

    /// A cloud's clumps and haze contribute to both extinction and emission.
    /// Fade them together without moving any material or creating a bright shell.
    static func fade(_ points: inout [CloudPoint], by sources: [Source], amount: Float) {
        guard amount > 0, !sources.isEmpty else { return }
        typealias Cell = SIMD3<Int32>
        func cell(_ p: SIMD3<Float>) -> Cell { Cell((p / 0.4).rounded(.down)) }
        var cells: [Cell: [Int]] = [:]
        for (i, cloud) in points.enumerated() {
            cells[cell(cloud.position), default: []].append(i)
        }
        // Use the strongest influence at each cloud. Overlapping groups cannot
        // accelerate one another's fade or remove the same dust twice.
        var cleared = [Float](repeating: 0, count: points.count)
        for source in sources {
            let radius = source.radius
            let strength = source.strength
            let lo = cell(source.centre - radius)
            let hi = cell(source.centre + radius)
            for z in lo.z...hi.z {
                for y in lo.y...hi.y {
                    for x in lo.x...hi.x {
                        guard let indices = cells[Cell(x, y, z)] else { continue }
                        for i in indices {
                            let d = points[i].position - source.centre
                            let squared = (d * d).sum()
                            guard squared < radius * radius else { continue }
                            let falloff =
                                1 - StarGroups.smoothstep(0.4 * radius, radius, squared.squareRoot())
                            cleared[i] = max(cleared[i], strength * falloff)
                        }
                    }
                }
            }
        }
        let share = min(amount, 1)
        for i in points.indices where cleared[i] > 0 {
            let remaining = 1 - share * cleared[i]
            points[i].along.w *= remaining
            points[i].across.w *= remaining
        }
    }
}

extension CloudPoint {
    fileprivate var position: SIMD3<Float> { SIMD3(centre.x, centre.y, centre.z) }
}
