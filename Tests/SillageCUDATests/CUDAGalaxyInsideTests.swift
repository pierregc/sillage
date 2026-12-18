import Foundation
import Testing

@testable import SillageCUDA
@testable import SillageCore
@testable import SillageRender

/// The inside of a galaxy on CUDA (#592), on the CPU target at small sizes: the young stars'
/// groups and the open clusters (#589, #591) gathered into copies of the particles' buffers by
/// the shared `gatherOne`, a real field's bright stars (#590), and a globular cluster up close
/// whose point stars stand for as many particles as its light holds (#591). The fixture's frames
/// are held to Metal's once the Mac has written them.
private let metalWritten = (try? FlightFixture.load(from: CUDAGalaxyInsideTests.folder))?.written ?? false
private let waitingForMetal = Comment(
    rawValue: "waiting for Metal's frames: \(FlightFixture.command("galaxy-inside")) on the Mac writes them")

@Suite("CUDA engine, the inside of a galaxy")
struct CUDAGalaxyInsideTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/galaxy-inside")

    static func fixture() throws -> FlightFixture { try FlightFixture.load(from: folder) }

    static func work() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("galaxy-inside-\(UUID().uuidString)")
    }

    /// The fixture's flight with `change` made to its inside block, in a file under `work`.
    static func flight(into work: URL, _ change: (inout InsideSettings) -> Void = { _ in }) throws -> URL {
        let fixture = try fixture()
        var flight = try FlightFile.decoded(
            from: Data(contentsOf: fixture.flight(fixture.frames[0].flight, into: work)))
        if var inside = flight.inside {
            change(&inside)
            flight.inside = inside
        }
        let url = work.appendingPathComponent("changed-\(UUID().uuidString).flight.json")
        try JSONEncoder().encode(flight).write(to: url)
        return url
    }

    /// The fixture's stills along `flight`, with the fixture's groups unless `groups` is false.
    static func stills(_ flight: URL, groups: Bool = true) throws -> CUDATakeStills {
        let fixture = try fixture()
        let stills = try CUDATakeStills(
            context: CUDAContext(), take: RecordingFile.read(from: fixture.url(fixture.take)),
            look: LookFile.decoded(from: Data(contentsOf: fixture.url(fixture.look))),
            capturedRate: fixture.framesPerSecond, width: fixture.width, height: fixture.height,
            flight: FlightFile.decoded(from: Data(contentsOf: flight)))
        if groups { stills.groups = try fixture.starGroups() }
        return stills
    }

    /// The fixture's frame `index` drawn by `stills`.
    static func picture(_ stills: CUDATakeStills, _ index: Int) throws -> [UInt8] {
        let fixture = try fixture()
        let frame = fixture.frames[index]
        return try withExtendedLifetime(stills) {
            [UInt8](
                try stills.flightStill(
                    atSeconds: frame.seconds, frame: fixture.index(frame),
                    interval: 1 / Double(fixture.framesPerSecond), format: .rgb, threads: 4))
        }
    }

    static func changed(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { $0 != $1 }.count }

    /// The fixture's frames, neither black nor white, references or not.
    @Test(arguments: [0, 1, 2])
    func theFramesAreDrawn(index: Int) throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let fixture = try Self.fixture()
        let drawn = try Self.picture(Self.stills(Self.flight(into: work)), index)
        #expect(drawn.count == fixture.width * fixture.height * 3)
        #expect(drawn.contains { $0 > 32 }, "\(fixture.frames[index].file): a black frame checks nothing")
        #expect(
            drawn.filter { $0 == 255 }.count < drawn.count / 10,
            "\(fixture.frames[index].file): a white frame checks nothing")
    }

    /// Near the largest association its young particles are drawn at their groups' place, and
    /// the crowded associations as open clusters: the frame is another without them, and again
    /// another without the clusters alone.
    @Test func theGroupsAndTheOpenClustersMoveTheYoungParticles() throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let stills = try Self.stills(Self.flight(into: work))
        let with = try Self.picture(stills, 0)
        #expect(stills.renderer.groupsDrawn > 0 && stills.renderer.clustersDrawn > 0)
        print(
            "CUDAINSIDE \(stills.renderer.groupsDrawn) young particles in their groups,"
                + " \(stills.renderer.clustersDrawn) in open clusters")
        let without = try Self.picture(
            Self.stills(
                Self.flight(into: work) {
                    $0.starGroups = false
                    $0.openClusters = 0
                }), 0)
        let unclustered = try Self.picture(Self.stills(Self.flight(into: work) { $0.openClusters = 0 }), 0)
        print("CUDAINSIDE the groups change \(Self.changed(with, without)) of \(with.count) values")
        #expect(Self.changed(with, without) > with.count / 50, "the groups change too little")
        #expect(unclustered != with, "the open clusters change nothing")
    }

    /// Up close the globular cluster's stars stand for its many particles: the one 40 pc away
    /// holds 42 particles' light, and each of the 41 it adds lists at least an entry of eight
    /// stars of its own. The frame is another.
    @Test func aGlobularsStarsStandForItsParticles() throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let stills = try Self.stills(Self.flight(into: work))
        let with = try Self.picture(stills, 2)
        let listed = stills.renderer.starsDrawn
        #expect(stills.renderer.globularsDrawn > 0)
        let plain = try Self.stills(Self.flight(into: work) { $0.globulars = 0 })
        let without = try Self.picture(plain, 2)
        print(
            "CUDAINSIDE \(stills.renderer.globularsDrawn) globular clusters; \(listed) point stars with them,"
                + " \(plain.renderer.starsDrawn) without")
        #expect(
            listed >= plain.renderer.starsDrawn + 41 * 8, "the cluster's stars do not stand for its particles"
        )
        #expect(Self.changed(with, without) > with.count / 20, "the globular cluster changes too little")
    }

    /// A real field (#590) changes the frame along the disk.
    @Test func theFieldsBrightStarsChangeTheFrame() throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let field = try Self.picture(Self.stills(Self.flight(into: work)), 1)
        let plain = try Self.picture(Self.stills(Self.flight(into: work) { $0.starField = false }), 1)
        #expect(Self.changed(field, plain) > field.count / 20, "the real field changes too little")
    }

    /// With the switches of #589 and #591 off, the frame is the one drawn by a flight that never
    /// named them.
    @Test func withThemOffTheFrameIsAsBefore() throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let off = try Self.picture(
            Self.stills(
                Self.flight(into: work) {
                    $0.starGroups = false
                    $0.openClusters = 0
                    $0.globulars = 0
                }, groups: false), 0)
        let fixture = try Self.fixture()
        let data = try Data(contentsOf: fixture.url(fixture.frames[0].flight))
        var flight = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var inside = try #require(flight["inside"] as? [String: Any])
        for key in ["starGroups", "groupLife", "groupRide", "groupLoosen", "openClusters", "globulars"] {
            #expect(inside.removeValue(forKey: key) != nil, "the fixture's flight has no \(key)")
        }
        flight["inside"] = inside
        let never = work.appendingPathComponent("never.flight.json")
        try JSONSerialization.data(withJSONObject: flight).write(to: never)
        #expect(
            try Self.picture(Self.stills(never, groups: false), 0) == off,
            "the switches left off change the frame")
    }

    @Test func aFlightThatAsksForGroupsWithoutThemIsRefused() throws {
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let stills = try Self.stills(Self.flight(into: work), groups: false)
        do {
            _ = try Self.picture(stills, 0)
            Issue.record("a flight with starGroups and no groups was drawn")
        } catch {
            #expect("\(error)".contains("starGroups"), "\(error)")
        }
    }

    /// The fixture's frames, within the tolerance `sillage-cuda check` holds the inside frames to,
    /// at Metal's exposure (`CUDAEngineCheck.atReferenceExposure`). Skipped, and says it waits,
    /// until the Mac has written Metal's.
    @Test(.enabled(if: metalWritten, waitingForMetal), arguments: [0, 1, 2])
    func theFramesAreMetalsWithinTheTolerance(index: Int) throws {
        let fixture = try Self.fixture()
        let frame = fixture.frames[index]
        let work = Self.work()
        defer { try? FileManager.default.removeItem(at: work) }
        let stills = try Self.stills(fixture.flight(frame.flight, into: work))
        let reference = [UInt8](try Data(contentsOf: fixture.url(frame.file)))
        let held = try withExtendedLifetime(stills) {
            try CUDAEngineCheck.atReferenceExposure(
                stills, seconds: frame.seconds, frame: fixture.index(frame),
                interval: 1 / Double(fixture.framesPerSecond), reference: reference, threads: 4)
        }
        let measure = held.measure
        let tolerance = CUDAEngineCheck.insideTolerance
        print("CUDAINSIDE", frame.file, held.detail)
        #expect(measure.psnr >= tolerance.psnr, "\(measure)")
        #expect(measure.largest <= tolerance.largest, "\(measure)")
        #expect(measure.overEight <= tolerance.overEight, "\(measure)")
        #expect(abs(measure.meanA - measure.meanB) < tolerance.mean, "the exposure moved")
    }
}
