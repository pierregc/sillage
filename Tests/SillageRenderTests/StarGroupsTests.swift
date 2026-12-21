import Foundation
import SillageCore
import Testing

@testable import SillageRender

/// The groups young stars are born in (#589, docs/notes/star-groups.md): off unless a flight asks;
/// what scripts/star-groups.py writes is read back; a young particle is drawn at its groups' place
/// at birth, tight, and goes back to its own place and kernel as it ages, nothing jumping when a
/// stored frame no longer holds it.
@Suite("The young stars' groups")
struct StarGroupsTests {
    @Test func aFlightAsksForTheGroupsAndItsSettingsGoThrough() throws {
        #expect(InsideSettings().starGroups == false)
        let json = #"{"starGroups": true, "groupPull": [0.9, 0.7], "groupLife": [50, 20], "groupRide": 40}"#
        let read = try JSONDecoder().decode(InsideSettings.self, from: Data(json.utf8))
        #expect(read.starGroups && read.groupPull == [0.9, 0.7] && read.groupLife == [50, 20])
        #expect(read.groupRide == 40 && read.fault == nil)
        let laws = StarGroups.Laws(read)
        #expect(laws.pull == SIMD2(0.9, 0.7) && laws.life == SIMD2(50, 20) && laws.ride == 40)
        var faulty = InsideSettings()
        faulty.groupPull = [1.2, 0.5]
        #expect(faulty.fault?.contains("groupPull") == true)
        faulty = InsideSettings()
        faulty.groupLife = [60]
        #expect(faulty.fault?.contains("groupLife") == true)
        faulty = InsideSettings()
        faulty.groupTight = 0
        #expect(faulty.fault?.contains("groupTight") == true)

        #expect(MemoryLayout<DrawnParticle>.stride == 32)
    }

    /// One record as scripts/star-groups.py writes it.
    struct Written {
        var anchor: SIMD3<Float>
        var velocity: SIMD3<Float> = .zero
        var deformation: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        var complex: SIMD3<Float> = .zero
        var association: SIMD3<Float> = .zero
        var formed: Float
        var particle: UInt32
        /// 1 when it founded its complex, 2 its association.
        var founder: UInt8 = 0
        /// The particle that founded its association.
        var associationFounder: UInt32 = 0
    }

    /// A half float of a value it holds exactly: what these records carry.
    static func half(_ value: Float) -> UInt16 {
        guard value != 0 else { return 0 }
        let sign: UInt16 = value < 0 ? 0x8000 : 0
        let magnitude = abs(value)
        let exponent = Int(magnitude.exponent)
        let mantissa = UInt16(
            ((magnitude / Float(sign: .plus, exponent: exponent, significand: 1)) - 1) * 1024)
        return sign | UInt16(exponent + 15) << 10 | mantissa
    }

    static func write(
        _ records: [Written], frame: Int, time: Float, oldest: Float = 150, megayears: Float = 4.71,
        into folder: URL
    ) throws {
        var data = Data("SILLAGEG".utf8)
        func put<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        put(UInt32(1))
        put(UInt32(records.count))
        put(UInt32(frame))
        put(time)
        put(megayears)
        put(oldest)
        for r in records.sorted(by: { $0.particle < $1.particle }) {
            for v in [r.anchor, r.velocity] {
                for x in [v.x, v.y, v.z] { put(x) }
            }
            for v in r.deformation { put(half(v)) }
            for v in [r.complex, r.association] {
                for x in [v.x, v.y, v.z] { put(half(x)) }
            }
            put(r.formed)
            put(r.particle)
            put(UInt32(0))
            put(r.associationFounder)
            put(UInt8(0))
            put(r.founder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(String(format: "frame-%04d.groups", frame)))
    }

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "star-groups-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func aCohortKeepsItsShapeAsTheFlowStretchesAndLaterStarsArrive() throws {
        let json = #"{"starGroups": true, "birthMyr": 10, "groupHold": 100, "groupPull": [0, 0]}"#
        var settings = try JSONDecoder().decode(InsideSettings.self, from: Data(json.utf8))
        #expect(settings.fault == nil && settings.birthMyr == 10)
        let laws = StarGroups.Laws(settings)
        settings.starGroups = false
        #expect(settings.fault?.contains("groupHold") == true)
        settings.birthMyr = -1
        #expect(settings.fault?.contains("birthMyr") == true)

        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let stretch: [Float] = [4, 0, 0, 0, 1, 0, 0, 0, 1]
        let records = [
            Written(anchor: .zero, deformation: stretch, formed: 0, particle: 0),
            Written(
                anchor: SIMD3(1, 0, 0), deformation: stretch, complex: SIMD3(-0.25, 0, 0),
                formed: 0, particle: 1),
            Written(anchor: SIMD3(8, 0, 0), formed: 60, particle: 2),
        ]
        for t in [80, 125, 150] {
            try Self.write(records, frame: t, time: Float(t), megayears: 1, into: folder)
        }
        let data = try StarGroups(folder: folder)
        let held = try data.moment(time: 80, count: 3, laws: laws).groups
        #expect(held[0].centre.w == 1 && held[1].centre.w == 1)
        #expect(held[0].centre.x + held[1].centre.x == 1)
        #expect(held[1].centre.x - held[0].centre.x == 0.25 * 1.25)
        #expect(held[2].centre.x == 8 && held[2].centre.w < 1)
        let released = try data.moment(time: 125, count: 3, laws: laws).groups
        #expect(released[0].centre.w > 0 && released[0].centre.w < 1)
        let old = try data.moment(time: 150, count: 3, laws: laws).groups
        #expect(old.map(\.particle) == [2])
    }

    /// A young particle is drawn where its groups stood at its birth, pulled there as much as its
    /// age leaves, and tight; older, at its own place and kernel again.
    @Test func aYoungStarGathersRoundItsGroupsAndLetsGoAsItAges() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let myr: Float = 4.71
        // Born now, 30 Myr ago and 140 Myr ago; its complex's founder 0.5 kpc off along x, its
        // association's 0.25 along y.
        let records = [0, 30, 140].enumerated().map { index, age in
            Written(
                anchor: SIMD3(Float(index), 0, 0), deformation: [2, 0, 0, 0, 1, 0, 0, 0, 1],
                complex: SIMD3(0.5, 0, 0), association: SIMD3(0, 0.25, 0), formed: -Float(age) / myr,
                particle: UInt32(index * 2))
        }
        try Self.write(records, frame: 7, time: 0, into: folder)
        let groups = try StarGroups(folder: folder)
        let laws = StarGroups.Laws()
        let moment = try groups.moment(time: 0, count: 6, laws: laws)
        #expect(moment.groups.map(\.particle) == [0, 2, 4])
        let born = moment.groups[0]
        // At birth: 0.85 of the way to the complex's founder, then 0.8 of the way from there to
        // the association's, mapped by the flow's doubling along x.
        let towards = SIMD3<Float>(0.5 * 0.85 * 0.2, 0.25 * 0.8, 0)
        #expect(abs(born.centre.x - 2 * towards.x) < 1e-3 && abs(born.centre.y - towards.y) < 1e-3)
        #expect(born.centre.w == 1 && abs(born.kernel - laws.tight) < 1e-6)
        let older = moment.groups[1]
        #expect(older.centre.w < born.centre.w && older.kernel > born.kernel)
        #expect(abs(older.centre.w - exp(-30 / 60)) < 1e-3)
        #expect(abs(older.kernel - (1 - (1 - laws.tight) * exp(-1))) < 1e-3)
        // In the last quarter of the ages written, the groups are let go of.
        #expect(moment.groups[2].centre.w < 0.05 && moment.groups[2].kernel > 0.99)
        // A moment the folder does not hold is refused, and says what it holds.
        #expect(throws: StarGroups.Failure.self) { _ = try groups.moment(time: 3, count: 6, laws: laws) }
    }

    /// Between two stored frames a star rides the cubic through both places, and one born between
    /// them comes in at its birth, carried back from the later frame.
    @Test func betweenTwoFramesAStarRidesTheFlowAndANewOneComesInAtItsBirth() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let velocity = SIMD3<Float>(1, 0, 0)
        let early = [Written(anchor: .zero, velocity: velocity, formed: -1, particle: 3)]
        let late = [
            Written(anchor: SIMD3(1, 0, 0), velocity: velocity, formed: -1, particle: 3),
            Written(anchor: SIMD3(5, 5, 0), velocity: SIMD3(0, 1, 0), formed: 0.5, particle: 1),
        ]
        try Self.write(early, frame: 10, time: 0, into: folder)
        try Self.write(late, frame: 11, time: 1, into: folder)
        let groups = try StarGroups(folder: folder)
        var laws = StarGroups.Laws()
        laws.pull = .zero
        func of(_ moment: StarGroups.Moment, _ particle: UInt32) -> DrawnParticle? {
            moment.groups.first { $0.particle == particle }
        }
        let quarter = try groups.moment(time: 0.25, count: 4, laws: laws)
        #expect(of(quarter, 1) == nil)
        #expect(abs((of(quarter, 3)?.centre.x ?? 9) - 0.25) < 1e-5)
        let after = try groups.moment(time: 0.75, count: 4, laws: laws)
        let new = try #require(of(after, 1))
        #expect(abs(new.centre.y - 4.75) < 1e-5 && new.centre.x == 5)
        #expect(abs((of(after, 3)?.centre.x ?? 9) - 0.75) < 1e-5)
        // A particle past the ones drawn is left out.
        #expect(try groups.moment(time: 0.75, count: 2, laws: laws).groups.count == 1)
    }

    @Test func aSceneWithoutGroupsSaysHowToWriteThem() {
        let folder = Self.folder()
        #expect(throws: StarGroups.Failure.self) { _ = try StarGroups(folder: folder) }
        do {
            _ = try StarGroups(folder: folder)
        } catch {
            #expect("\(error)".contains("scripts/star-groups.py"))
        }
    }
}
