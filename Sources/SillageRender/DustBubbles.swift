import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// What the young stars do to the drawing of the clouds (#585, docs/notes/dust-bubbles.md).
/// Positions in kpc, the ionisation and pressure integrals in pc.
struct DustBubbles {
    struct Source {
        let centre: SIMD3<Float>
        let age: Float
        let mass: Float

        var strength: Float {
            StarGroups.smoothstep(0, 3, age) * (1 - StarGroups.smoothstep(16, 40, age))
        }

        // Q / (4 pi alpha_B / 3), in pc^3 cm^-6. The fraction reaching the
        // resolved gas includes losses in the unresolved birth cloud.
        var budget: Float {
            let photons = Double(mass) * 5e46 * 0.30
            return Float(photons / (4 * Double.pi / 3 * 2.6e-13 * pow(3.086e18, 3)))
        }

        // Sound travel in pc, weighted by (Q(t)/Q(0))^1/4 for the pressure-driven
        // phase. Q falls exponentially after 3 Myr with an e-folding time of 1.5 Myr.
        var travel: Float {
            10.2 * (min(age, 3) + 6 * (1 - exp(-max(age - 3, 0) / 6)))
        }

        // Wind-driven expansion in uniform gas gives n R^5 = 27^5 L36 t_Myr^3.
        // Adopt an effective mechanical power of 2e33 erg/s per solar mass
        // and ease the driving clock towards a stall as the population ages.
        var windBudget: Float {
            let t = 12 * (1 - exp(-age / 12))
            return 14_348_907 * (0.002 * mass) * t * t * t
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
    let gasMass: [Float]

    init(_ take: RecordingFile.Loaded) {
        let p = take.particles
        let masses = take.scene.galaxies.map { g in
            let mean = g.potential.mass * g.diskMassFraction * 1e10 / Float(max(g.particleCount, 1))
            guard let fraction = g.dustMassFraction, g.dustFraction > 0, g.dustFraction < 0.8 else {
                return SIMD2(mean, mean)
            }
            let gas = min(max(fraction, 0), 0.8)
            return SIMD2(mean * (gas / g.dustFraction), mean * ((1 - gas) / (1 - g.dustFraction)))
        }
        gasMass = masses.map { $0.x }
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

    /// A forming particle stops carrying a cloud in the gas files. Keep the unresolved
    /// envelope with the infalling gas, then let it ride the young group. Each fragment
    /// keeps the same seed across birth and throughout the sweep.
    static func envelope(
        particle: UInt32, galaxy: UInt8, age: Float, gas: SIMD3<Float>, stars: SIMD3<Float>, dust: Float
    ) -> CloudPoint? {
        let gathered = StarGroups.smoothstep(-10, -1, age)
        let remaining = 1 - StarGroups.smoothstep(14, 24, age)
        let weight = dust * 12 * gathered * remaining
        guard weight > 0 else { return nil }
        let centre = gas + (stars - gas) * StarGroups.smoothstep(0, 3, age)
        let seed = DustClouds.seed(particle: particle, cycle: .max)
        let phase = DustClouds.unit(DustClouds.hash(seed)) * (2 * Float.pi)
        let z = 2 * DustClouds.unit(DustClouds.hash(seed ^ 0xcc9e_2d51)) - 1
        let xy = max(0, 1 - z * z).squareRoot()
        let size = 0.045 + 0.055 * DustClouds.unit(DustClouds.hash(seed ^ 0x2545_f491))
        let warm = StarGroups.smoothstep(0, 6, age)
        return CloudPoint(
            centre: SIMD4(centre, size),
            along: SIMD4(xy * cos(phase), xy * sin(phase), z, weight * 0.8),
            across: SIMD4(-sin(phase), cos(phase), 0, weight * 0.2),
            normal: SIMD4(-z * cos(phase), -z * sin(phase), xy, Float(seed)),
            more: SIMD4(0, 0.12 + 0.88 * warm, 0.2 * warm, -Float(galaxy)))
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
            if let galaxy = birth.gasGalaxy, age < 24,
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

    /// A source's local density in hydrogen nuclei per cubic centimetre. Deposit the
    /// centre and three pairs of samples along the cloud's deformed axes. The lattice
    /// moves with the source, so a moving star never crosses a grid boundary.
    struct Gas {
        static let step: Float = 50  // pc
        static let side = 21
        var density = [Float](repeating: 0, count: side * side * side)

        // Offsets in kpc from the cluster. Linear weights for both deposition and sampling.
        private static func corners(_ d: SIMD3<Float>, _ visit: (Int, Float) -> Void) {
            let p = d * (1000 / step) + Float(side / 2)
            let base = p.rounded(.down)
            guard base.min() >= 0, base.max() < Float(side - 1) else { return }
            let start = Int(base.x) + side * (Int(base.y) + side * Int(base.z))
            let f = p - base
            for z in 0...1 {
                for y in 0...1 {
                    let i = start + side * (y + side * z)
                    let w = (y == 0 ? 1 - f.y : f.y) * (z == 0 ? 1 - f.z : f.z)
                    visit(i, w * (1 - f.x))
                    visit(i + 1, w * f.x)
                }
            }
        }

        mutating func deposit(_ d: SIMD3<Float>, cloud: CloudPoint, mass: Float) {
            // 1 solar mass per pc^3 is about 29 H nuclei/cm^3 including helium.
            let n = 29 * mass / (Self.step * Self.step * Self.step)
            Self.corners(d) { density[$0] += 0.4 * n * $1 }
            for axis in [cloud.along, cloud.across, cloud.normal] {
                let v = SIMD3(axis.x, axis.y, axis.z) * cloud.centre.w
                Self.corners(d + v) { density[$0] += 0.1 * n * $1 }
                Self.corners(d - v) { density[$0] += 0.1 * n * $1 }
            }
        }

        func sample(_ d: SIMD3<Float>) -> Float {
            var n: Float = 0
            Self.corners(d) { n += density[$0] * $1 }
            return n
        }

        /// Balance the wind against the gas swept up along this ray. Substituting
        /// the volume-weighted density for n gives r² ∫ n d(r³) = windBudget.
        /// Direction is a unit vector. Distances are in pc.
        func windRadius(along direction: SIMD3<Float>, budget: Float) -> Float {
            guard budget > 0 else { return 0 }
            var swept: Float = 0
            var a: Float = 0
            while a < 350 {
                let b = a + Self.step / 2
                let n = max(sample(direction * (0.0005 * (a + b))), 0.1)
                let added = n * (b * b * b - a * a * a)
                if (swept + added) * b * b >= budget {
                    var lo = a
                    var hi = b
                    for _ in 0..<10 {
                        let r = (lo + hi) / 2
                        let cost = (swept + n * (r * r * r - a * a * a)) * r * r
                        if cost < budget { lo = r } else { hi = r }
                    }
                    return (lo + hi) / 2
                }
                swept += added
                a = b
            }
            return a
        }

        /// Integrate one radial sector to the cloud. First balance photons against
        /// recombinations. Beyond that front integrate the sound travel needed for
        /// the overpressured gas to reach it, using the local ambient density.
        func path(to d: SIMD3<Float>, budget: Float) -> Float {
            let end = (d * d).sum().squareRoot() * 1000
            let direction = d / max(end, 1e-6)
            var left = budget
            var cost: Float = 0
            var a: Float = 0
            while a < end {
                let b = min(a + Self.step / 2, end)
                let n = max(sample(direction * ((a + b) * 0.5)), 0.1)
                let used = n * n * (b * b * b - a * a * a)
                if used > left {
                    // In uniform gas this integrates (r / R_Stromgren)^(3/4).
                    let start = left > 0 ? cbrtf(a * a * a + left / (n * n)) : a
                    let r = (start + b) / 2
                    cost += (b - start) * (n * n * r * r * r / budget).squareRoot().squareRoot()
                }
                left = max(left - used, 0)
                a = b
            }
            return cost
        }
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

    /// The same clouds feed every source before any is changed.
    static func sweep(
        _ points: inout [CloudPoint], by sources: [Source], amount: Float,
        gasMass: [Float], dustPerParticle: Float, life: Float, firstEnvelope: Int = .max
    ) {
        guard amount > 0, dustPerParticle > 0, !sources.isEmpty else { return }
        typealias Cell = SIMD3<Int32>
        func cell(_ p: SIMD3<Float>) -> Cell { Cell((p / 0.4).rounded(.down)) }
        var cells: [Cell: [Int]] = [:]
        for (i, cloud) in points.enumerated() {
            cells[cell(cloud.position), default: []].append(i)
        }
        struct Hit {
            var index: Int
            var clear: Float
            var edge: Float
        }
        var open = [Float](repeating: 0, count: points.count)
        var push = [SIMD3<Float>](repeating: .zero, count: max(0, points.count - firstEnvelope))
        var hits = [[Hit]]()
        for source in sources {
            let lo = cell(source.centre - 0.8)
            let hi = cell(source.centre + 0.8)
            var gas = Gas()
            var candidates: [Int] = []
            for z in lo.z...hi.z {
                for y in lo.y...hi.y {
                    for x in lo.x...hi.x {
                        guard let indices = cells[Cell(x, y, z)] else { continue }
                        for i in indices {
                            let p = points[i]
                            let d = p.position - source.centre
                            let distance = d.magnitudeSquared
                            guard distance < 0.8 * 0.8 else { continue }
                            let galaxy = Int(-p.more.w)
                            guard gasMass.indices.contains(galaxy) else { continue }
                            let mass = gasMass[galaxy] * (p.along.w + p.across.w) / dustPerParticle
                            let taper = 1 - StarGroups.smoothstep(0.7 * 0.7, 0.8 * 0.8, distance)
                            gas.deposit(d, cloud: p, mass: mass * taper)
                            if distance < 0.4 * 0.4 { candidates.append(i) }
                        }
                    }
                }
            }
            let strength = source.strength
            let budget = source.budget
            let travel = source.travel
            let wind = source.windBudget
            var rays: [Hit] = []
            for i in candidates {
                let d = points[i].position - source.centre
                let radius = d.magnitudeSquared.squareRoot()
                let range = 1 - StarGroups.smoothstep(0.30, 0.40, radius)
                let front = gas.windRadius(along: d / max(radius, 1e-6), budget: wind)
                let delta = min(gas.path(to: d, budget: budget) - travel, radius * 1000 - front)
                let clear = 1 - StarGroups.smoothstep(-25, 30, delta)
                let edge = StarGroups.smoothstep(-35, 10, delta) * (1 - StarGroups.smoothstep(10, 95, delta))
                guard clear > 0 || edge > 0 else { continue }
                let weight = strength * range
                open[i] += clear * weight
                if i >= firstEnvelope {
                    // Travel left after the front reaches the fragment, in kpc.
                    // A cloud shared by two sources receives their vector sum.
                    let length = max(radius, 0.01)
                    push[i - firstEnvelope] += d * (max(-delta, 0) * 0.001 * weight / length)
                }
                rays.append(Hit(index: i, clear: clear * weight, edge: edge * weight))
            }
            hits.append(rays)
        }
        // Split the cleared mass between overlapping sources, then carry it to
        // the surviving edges. A front that breaks out loses dust to the diffuse
        // medium. Limit the compression when only a few dense knots survive.
        // A fragment moving with the front keeps up to 85% of the swept dust.
        // At the source itself there is no outward direction, so all of it
        // goes to the surrounding clouds instead of lingering on the star.
        let carried = push.map { 0.85 * StarGroups.smoothstep(0, 0.015, $0.magnitudeSquared.squareRoot()) }
        var extra = [Float](repeating: 0, count: points.count)
        let share = min(amount, 1)
        for i in points.indices { points[i].more.w = 0 }
        for (source, rays) in zip(sources, hits) {
            var swept: Float = 0
            var wall: Float = 0
            for hit in rays {
                let i = hit.index
                let dust = points[i].along.w + points[i].across.w
                let deposited: Float = i >= firstEnvelope ? 1 - carried[i - firstEnvelope] : 1
                swept += deposited * dust * hit.clear / max(open[i], 1)
                wall += dust * hit.edge * max(1 - open[i], 0)
            }
            let compression = swept / max(wall + 0.6 * swept, 1e-12)
            let light = exp(-source.age / max(life, 0.001))
            for hit in rays {
                let i = hit.index
                let edge = hit.edge * max(1 - open[i], 0)
                extra[i] += edge * compression
                points[i].more.w = max(points[i].more.w, edge * light * share)
            }
        }
        for i in points.indices {
            var cleared = min(open[i], 1)
            if i >= firstEnvelope {
                let shift = push[i - firstEnvelope] * (share / max(open[i], 1))
                points[i].centre += SIMD4(shift, 0)
                // Squeeze each clump across the front and stretch it along the wall.
                // Only transform the three axes. Their fourth components carry mass and seed.
                let length = shift.magnitudeSquared.squareRoot()
                let compressed = StarGroups.smoothstep(0, 0.075, length)
                let normal = SIMD4(shift / max(length, 1e-6), 0)
                func flatten(_ axis: SIMD4<Float>) -> SIMD4<Float> {
                    let radial = normal * (normal * axis).sum()
                    let tangent = SIMD4(axis.x, axis.y, axis.z, 0) - radial
                    return axis + (tangent * 0.4 - radial * 0.75) * compressed
                }
                points[i].along = flatten(points[i].along)
                points[i].across = flatten(points[i].across)
                points[i].normal = flatten(points[i].normal)
                points[i].more.w = max(points[i].more.w, 0.85 * compressed * share)
                cleared *= 1 - carried[i - firstEnvelope]
            }
            let fraction = 1 + share * (min(extra[i], 2) - cleared)
            points[i].along.w *= fraction
            points[i].across.w *= fraction
        }
    }
}

extension CloudPoint {
    fileprivate var position: SIMD3<Float> { SIMD3(centre.x, centre.y, centre.z) }
}

extension SIMD3 where Scalar == Float {
    fileprivate var magnitudeSquared: Float { (self * self).sum() }
}
