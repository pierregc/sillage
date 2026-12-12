import Foundation
import SillageCore
import Testing

@testable import SillageRender

#if canImport(simd)
    import simd
#endif

/// Earth's view of NGC 2207 and IC 2163 (#556): the papers' scenes have the sky's axes, x west,
/// y north, z towards Earth, and heic2414a has north 11.9 degrees right of vertical, east to the
/// left, 49.0 kpc across. `view.json` is that view for `match`, `flights/earth.flight.json` the
/// camera that holds it; both must draw the sky as the picture does.
@Suite("Earth's view of NGC 2207")
struct EarthViewTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let turn = 11.9 * Double.pi / 180
    static let aspect = 2983.0 / 6353.0

    static func json(_ path: String) throws -> [String: Any] {
        let url = root.appendingPathComponent("references/ngc2207/\(path)")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    }

    static func view(_ model: String) throws -> PhotoMatch.View {
        let file = try json("\(model)/view.json")
        let v = file["view"] as? [String: Any] ?? [:]
        let origin = v["origin"] as? [Double] ?? [.nan, .nan]
        func number(_ key: String) -> Double { (v[key] as? NSNumber)?.doubleValue ?? .nan }
        return PhotoMatch.View(
            elevation: number("elevation"), azimuth: number("azimuth"), roll: number("roll"),
            kpcPerWidth: number("kpcPerWidth"), origin: SIMD2(origin[0], origin[1]))
    }

    /// A kiloparsec west goes right and a little down, one north up and a little right, one
    /// towards Earth nowhere.
    @Test func theViewDrawsTheSky() throws {
        for model in ["struck", "poitras"] {
            let view = try Self.view(model)
            let origin = view.place(.zero)
            let west = (view.place(SIMD3(1, 0, 0)) - origin) * 49
            let north = (view.place(SIMD3(0, 1, 0)) - origin) * 49
            let near = (view.place(SIMD3(0, 0, 1)) - origin) * 49
            #expect(simd_length(west - SIMD2(cos(Self.turn), sin(Self.turn))) < 1e-6, "\(model): west")
            #expect(simd_length(north - SIMD2(sin(Self.turn), -cos(Self.turn))) < 1e-6, "\(model): north")
            #expect(simd_length(near) < 1e-6, "\(model): the line of sight")
        }
    }

    /// With the two nuclei 14.1 kpc apart as on the picture, the scene's origin, the pair's
    /// centre of mass, lands between the two marks.
    @Test func theOriginLiesBetweenTheNuclei() throws {
        let nuclei = try Self.json("picture/frame.json")["nuclei"] as? [String: [Double]] ?? [:]
        let (a, b) = (nuclei["ngc2207"] ?? [], nuclei["ic2163"] ?? [])
        #expect(a.count == 2 && b.count == 2)
        guard a.count == 2, b.count == 2 else { return }
        for model in ["struck", "poitras"] {
            let origin = try Self.view(model).origin
            let share = (origin.x - a[0]) / (b[0] - a[0])
            #expect(share > 0.25 && share < 0.4, "\(model): nearer the heavier galaxy, \(share)")
            #expect(abs(origin.y - (a[1] + share * (b[1] - a[1]))) < 1e-3)
        }
    }

    /// The flight's camera, looking straight down the line of sight with the picture's up as its
    /// own, puts points of the sky where the view does, within the perspective of an eye 1 150 kpc
    /// away.
    @Test func theFlightHoldsThePicture() throws {
        for model in ["struck", "poitras"] {
            let url = Self.root.appendingPathComponent(
                "references/ngc2207/\(model)/flights/earth.flight.json")
            let file = try FlightFile.decoded(from: Data(contentsOf: url))
            let myr = file.keys[0].myr ?? .nan
            let take = FlightTake(
                megayears: (0...10).map { myr - 5 + Double($0) }, capturedRate: 10, galaxies: 2,
                centres: { _ in [.zero, .zero] },
                disks: { _ in Array(repeating: [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)], count: 2) })
            let camera = try Flight(file, take: take).camera(atSeconds: 0.5).camera
            let forward = simd_normalize(camera.target - camera.eye)
            let right = simd_normalize(simd_cross(forward, camera.up))
            let up = simd_cross(right, forward)
            let half = Double(tan(camera.fieldOfView / 2))
            let view = try Self.view(model)
            for point in [SIMD3<Float>(0, 0, 0), SIMD3(12, 3, 0), SIMD3(-20, -4, 1), SIMD3(3, 9, -2)] {
                let d = point - camera.eye
                let depth = Double(simd_dot(d, forward))
                let x = Double(simd_dot(d, right)) / depth / half
                let y = Double(simd_dot(d, up)) / depth / half
                let drawn = SIMD2(0.5 + x * Self.aspect / 2, Self.aspect / 2 - y * Self.aspect / 2)
                #expect(simd_length(drawn - view.place(point)) < 1e-3, "\(model): \(point)")
            }
        }
    }
}
