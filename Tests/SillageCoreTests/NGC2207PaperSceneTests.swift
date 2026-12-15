import Foundation
import Testing

@testable import SillageCore

#if canImport(simd)
    import simd
#endif

/// NGC 2207 and IC 2163 as Struck et al. 2005 (Table 3) and Poitras et al. 2026 (Tables 2 and 3)
/// start them, written by `references/ngc2207/tools/paper_scene.py` in the sky's frame: x west,
/// y north, z towards Earth (#556). Each table is worked again here by hand and held against what
/// the engine reads from the scene file, then both scenes against what the sky shows: IC 2163 goes
/// round NGC 2207 counter-clockwise, from in front; NGC 2207 turns clockwise, against the orbit,
/// IC 2163 counter-clockwise, with it.
@Suite("NGC 2207 and IC 2163 from the papers, in the sky's frame")
struct NGC2207PaperSceneTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func scene(_ model: String) throws -> SceneConfig {
        let url = root.appendingPathComponent("references/ngc2207/\(model)/scene.json")
        return try SceneFile.decoded(from: Data(contentsOf: url)).scene(particleCount: 20_000)
    }

    /// The axis a disk turns about, counter-clockwise seen from its tip.
    static func momentum(_ galaxy: GalaxyConfig) -> SIMD3<Float> {
        galaxy.orientation.columns.2 * galaxy.spin.sign
    }

    /// A turn counter-clockwise seen from the positive axis, as Struck's table counts them.
    static func turn(_ v: SIMD3<Double>, about axis: Character, degrees: Double) -> SIMD3<Double> {
        let (c, s) = (cos(degrees * .pi / 180), sin(degrees * .pi / 180))
        switch axis {
        case "x": return SIMD3(v.x, c * v.y - s * v.z, s * v.y + c * v.z)
        case "y": return SIMD3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z)
        default: return SIMD3(c * v.x - s * v.y, s * v.x + c * v.y, v.z)
        }
    }

    static func spherical(_ theta: Double, _ phi: Double) -> SIMD3<Double> {
        let (t, p) = (theta * .pi / 180, phi * .pi / 180)
        return SIMD3(sin(t) * cos(p), sin(t) * sin(p), cos(t))
    }

    static func float(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    /// IC 2163 from NGC 2207, in kpc and in km/s.
    static func relative(_ scene: SceneConfig) -> (position: SIMD3<Float>, velocity: SIMD3<Float>) {
        let (a, b) = (scene.galaxies[0], scene.galaxies[1])
        return (
            b.position - a.position,
            (b.velocity - a.velocity) * Float(Physics.kilometersPerSecondPerVelocityUnit)
        )
    }

    /// Position angle of the disk's side nearest Earth, degrees from north through east, and its
    /// inclination to the sky.
    static func nearSide(_ galaxy: GalaxyConfig) -> (angle: Float, inclination: Float) {
        var n = momentum(galaxy)
        if n.z < 0 { n = -n }
        var angle = atan2(n.x, -n.y) * 180 / .pi
        if angle < 0 { angle += 360 }
        return (angle, acos(n.z) * 180 / .pi)
    }

    @Test func theScenesRunAsWritten() throws {
        for model in ["struck", "poitras"] {
            let scene = try Self.scene(model)
            #expect(scene.encounters.isEmpty, "\(model): nothing places the galaxies again")
            #expect(scene.solver == .barnesHut)
            #expect(scene.galaxies.map(\.name) == ["NGC 2207", "IC 2163"])
            var (centre, drift, mass) = (SIMD3<Float>.zero, SIMD3<Float>.zero, Float(0))
            for galaxy in scene.galaxies {
                centre += galaxy.position * galaxy.potential.mass
                drift += galaxy.velocity * galaxy.potential.mass
                mass += galaxy.potential.mass
            }
            #expect(simd_length(centre) / mass < 1e-3, "\(model): the centre of mass at the origin")
            #expect(simd_length(drift) / mass < 1e-4, "\(model): and at rest")
        }
    }

    /// Table 3: A's disk 25 degrees about x then 70 about z, B's 55 about y then -40 about z, B
    /// at (23, 0, 4) kpc moving at (-25, 210, -25) km/s. The encounter is retrograde for A.
    @Test func struckIsTheTable() throws {
        let scene = try Self.scene("struck")
        let z = SIMD3<Double>(0, 0, 1)
        let a = -Self.turn(Self.turn(z, about: "x", degrees: 25), about: "z", degrees: 70)
        let b = Self.turn(Self.turn(z, about: "y", degrees: 55), about: "z", degrees: -40)
        #expect(simd_length(Self.momentum(scene.galaxies[0]) - Self.float(a)) < 1e-3)
        #expect(simd_length(Self.momentum(scene.galaxies[1]) - Self.float(b)) < 1e-3)
        // By hand: sin 25 = 0.4226 leans A's pole to -y, the turn of 70 takes it to (0.397, -0.145).
        #expect(simd_length(Self.float(a) - SIMD3(-0.3971, 0.1445, -0.9063)) < 1e-3)
        let (position, velocity) = Self.relative(scene)
        #expect(simd_length(position - SIMD3(23, 0, 4)) < 1e-2)
        #expect(simd_length(velocity - SIMD3(-25, 210, -25)) < 0.1)
    }

    /// `aim=-8` (#558) turns Struck's start velocity by -8 degrees about the orbit's normal (the right
    /// hand's rule about x cross v), the speed, the separation and the disks as the table has them:
    /// the scene the clock's grid chose, `references/ngc2207/struck-clock`.
    @Test func aimTurnsTheStartVelocityInTheOrbitPlane() throws {
        let table = try Self.scene("struck")
        let aimed = try Self.scene("struck-clock")
        let (position, v0) = Self.relative(table)
        let (position1, v1) = Self.relative(aimed)
        #expect(simd_length(position1 - position) < 1e-2, "the start separation is the table's")
        #expect(abs(simd_length(v1) - simd_length(v0)) < 0.1, "so is the speed")
        let cosine = Double(simd_dot(v0, v1) / (simd_length(v0) * simd_length(v1)))
        #expect(abs(acos(cosine) * 180 / .pi - 8) < 0.1, "turned by 8 degrees")
        let normal = simd_cross(position, v0)
        #expect(simd_dot(simd_cross(v0, v1), normal) < 0, "-8 turns it clockwise about x cross v")
        let outOfPlane = abs(simd_dot(v1, normal)) / simd_length(normal)
        #expect(outOfPlane < 0.05 * simd_length(v1), "inside the orbit's plane")
        for k in 0..<2 {
            let off = Self.momentum(aimed.galaxies[k]) - Self.momentum(table.galaxies[k])
            #expect(simd_length(off) < 1e-3, "the disks are the table's")
        }
    }

    /// Table 3: the angular momenta at (theta, phi) = (195, 15) and (305, 230), B at (85, -25, 4)
    /// kpc moving at (-25, 185, 4) km/s, the whole turned 85 degrees clockwise about z.
    @Test func poitrasIsTheTable() throws {
        let scene = try Self.scene("poitras")
        let a = Self.turn(Self.spherical(195, 15), about: "z", degrees: -85)
        let b = Self.turn(Self.spherical(305, 230), about: "z", degrees: -85)
        #expect(simd_length(Self.momentum(scene.galaxies[0]) - Self.float(a)) < 1e-3)
        #expect(simd_length(Self.momentum(scene.galaxies[1]) - Self.float(b)) < 1e-3)
        let (position, velocity) = Self.relative(scene)
        #expect(
            simd_length(position - Self.float(Self.turn(SIMD3(85, -25, 4), about: "z", degrees: -85))) < 1e-2)
        #expect(
            simd_length(velocity - Self.float(Self.turn(SIMD3(-25, 185, 4), about: "z", degrees: -85))) < 0.1)
        // The turn brings B to the south of A, moving west: it comes up from the south-west.
        #expect(position.y < -80 && velocity.x > 150)
    }

    @Test func seenFromEarth() throws {
        for model in ["struck", "poitras"] {
            let scene = try Self.scene(model)
            let (position, velocity) = Self.relative(scene)
            let orbit = simd_normalize(simd_cross(position, velocity))
            // x is west and y north, so from Earth, on +z, with east to the left, a positive z
            // is a counter-clockwise turn on the sky: west, north, east.
            #expect(orbit.z > 0.96, "\(model): the orbit near the sky's plane, counter-clockwise")
            #expect(position.z > 0, "\(model): IC 2163 starts in front")
            let (a, b) = (Self.momentum(scene.galaxies[0]), Self.momentum(scene.galaxies[1]))
            #expect(a.z < 0, "\(model): NGC 2207 turns clockwise")
            #expect(b.z > 0, "\(model): IC 2163 turns counter-clockwise")
            #expect(simd_dot(a, orbit) < -0.8, "\(model): retrograde for NGC 2207")
            #expect(simd_dot(b, orbit) > 0.3, "\(model): prograde for IC 2163, its disk tilted 55 degrees")
            // NGC 2207's near side lies between north and east (Struck's Table 1, item 5).
            let first = Self.nearSide(scene.galaxies[0])
            #expect(first.angle > 0 && first.angle < 90, "\(model): \(first.angle)")
            #expect(first.inclination > 10 && first.inclination < 40)
            // IC 2163's, as both tables are written, lies north-east at 55 degrees.
            let second = Self.nearSide(scene.galaxies[1])
            #expect(second.angle > 45 && second.angle < 60, "\(model): \(second.angle)")
            #expect(abs(second.inclination - 55) < 0.5)
        }
        // The two papers give the same IC 2163 within a few degrees.
        let (s, p) = (try Self.scene("struck").galaxies[1], try Self.scene("poitras").galaxies[1])
        #expect(simd_dot(Self.momentum(s), Self.momentum(p)) > cos(Float(8 * Double.pi / 180)))
    }

    /// The scene of #572 is the take of #561 with IC 2163's bulge wider and its disk steadier, nothing else, and the
    /// engine reads it with both senses kept.
    @Test func theEyeSceneChangesOnlyIC2163sBulgeAndDisk() throws {
        func json(_ path: String) throws -> [String: Any] {
            let url = Self.root.appendingPathComponent("references/ngc2207/take/\(path)/scene.json")
            return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        }
        var (eye, base) = (try json("r4-572-eye"), try json("r3-561-three-arms"))
        var (g, h) = (eye["galaxies"] as! [[String: Any]], base["galaxies"] as! [[String: Any]])
        #expect(g[1]["bulgeExtent"] as? Double == 0.5)
        #expect(g[1]["toomreQ"] as? Double == 2)
        for key in ["bulgeExtent", "toomreQ", "effectiveToomreQ"] {
            g[1][key] = nil
            h[1][key] = nil
        }
        (eye["galaxies"], base["galaxies"]) = (g, h)
        #expect(NSDictionary(dictionary: eye).isEqual(to: base), "the rest is the take of #561's")
        let url = Self.root.appendingPathComponent("references/ngc2207/take/r4-572-eye/scene.json")
        let scene = try SceneFile.decoded(from: Data(contentsOf: url)).scene(particleCount: 20_000)
        #expect(Self.momentum(scene.galaxies[0]).z < 0, "NGC 2207 turns clockwise")
        #expect(Self.momentum(scene.galaxies[1]).z > 0, "IC 2163 turns counter-clockwise")
    }
}
