import Foundation
import Testing

@testable import SillageCUDA
@testable import SillageCore
@testable import SillageRender

/// The dust ordered along the view on CUDA (#586), on the CPU target at small sizes: the volume
/// (#582) filled with the clouds (#583), the web or the grains, the clouds faded by the bubbles
/// (#585), from above, edge on and from inside. The fixture's frames are held to Metal's once
/// the Mac has written them.
private let metalWritten = (try? FlightFixture.load(from: CUDADustVolumeTests.folder))?.written ?? false
private let waitingForMetal = Comment(
    rawValue: "waiting for Metal's frames: \(FlightFixture.command("dust-volume")) on the Mac writes them")

@Suite("CUDA engine, the dust's volume")
struct CUDADustVolumeTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/dust-volume")

    static func fixture() throws -> FlightFixture { try FlightFixture.load(from: folder) }

    /// The stills of the fixture's frame `index`, its look changed by `change`. The lace is baked
    /// small, which is most of a web frame's time here, unless the frame is held to Metal's.
    static func stills(
        _ index: Int, clouds: Bool = true, largeSplatPixels: Int = 0, laceTexels: Int = 1_024,
        _ change: (inout RenderLook) -> Void = { _ in }
    ) throws -> CUDATakeStills {
        let fixture = try fixture()
        let frame = fixture.frames[index]
        var look = try LookFile.decoded(from: Data(contentsOf: fixture.look(frame)))
        change(&look.look)
        let stills = try CUDATakeStills(
            context: CUDAContext(), take: RecordingFile.read(from: fixture.url(fixture.take)), look: look,
            capturedRate: fixture.framesPerSecond, width: fixture.width, height: fixture.height,
            laceTexels: laceTexels,
            flight: FlightFile.decoded(from: Data(contentsOf: fixture.url(frame.flight))),
            largeSplatPixels: largeSplatPixels)
        if clouds { stills.clouds = try fixture.dustClouds() }
        return stills
    }

    /// The fixture's frame `index` drawn by `stills`.
    static func picture(_ stills: CUDATakeStills, _ index: Int, threads: Int = 4) throws -> [UInt8] {
        let fixture = try fixture()
        let frame = fixture.frames[index]
        return try withExtendedLifetime(stills) {
            [UInt8](
                try stills.flightStill(
                    atSeconds: frame.seconds, frame: fixture.index(frame),
                    interval: 1 / Double(fixture.framesPerSecond), format: .rgb, threads: threads))
        }
    }

    static func changed(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { $0 != $1 }.count }

    static func refusal(_ stills: CUDATakeStills, _ index: Int) -> String {
        do {
            _ = try picture(stills, index)
            return "drawn"
        } catch {
            return "\(error)"
        }
    }

    /// The fixture's frames, neither black nor white, references or not, each through the volume.
    @Test(arguments: [0, 1, 2, 3, 4])
    func theFramesAreDrawn(index: Int) throws {
        let fixture = try Self.fixture()
        let stills = try Self.stills(index)
        let drawn = try Self.picture(stills, index)
        let file = fixture.frames[index].file
        #expect(drawn.count == fixture.width * fixture.height * 3)
        #expect(stills.renderer.volumeDrawn, "\(file): the slabs were drawn")
        #expect((stills.renderer.cloudsDrawn > 0) == (index < 3), "\(file)")
        #expect(drawn.contains { $0 > 32 }, "\(file): a black frame checks nothing")
        #expect(drawn.filter { $0 == 255 }.count < drawn.count / 10, "\(file): a white frame checks nothing")
    }

    /// The volume, the clouds and the bubbles each change the frame.
    @Test(arguments: [0, 1, 2])
    func eachPartChangesTheFrame(index: Int) throws {
        let whole = try Self.picture(Self.stills(index), index)
        let unfaded = try Self.picture(Self.stills(index) { $0.dustBubbles = 0 }, index)
        let web = try Self.stills(index) {
            $0.dustBubbles = 0
            $0.dustClouds = 0
        }
        let unclouded = try Self.picture(web, index)
        #expect(web.renderer.volumeDrawn && web.renderer.cloudsDrawn == 0)
        let slabs = try Self.stills(index) {
            $0.dustBubbles = 0
            $0.dustClouds = 0
            $0.dustVolume = 0
        }
        let flat = try Self.picture(slabs, index)
        #expect(!slabs.renderer.volumeDrawn)
        print(
            "CUDADUST frame \(index): of \(whole.count) values the bubbles change \(Self.changed(whole, unfaded)),"
                + " the clouds \(Self.changed(unfaded, unclouded)), the volume \(Self.changed(unclouded, flat))"
        )
        #expect(Self.changed(whole, unfaded) > whole.count / 100, "the bubbles change too little")
        #expect(Self.changed(unfaded, unclouded) > whole.count / 10, "the clouds change too little")
        #expect(Self.changed(unclouded, flat) > whole.count / 20, "the volume changes too little")
    }

    /// The large splats, clouds and layers set aside and drawn a block each, or the passes cut
    /// between host threads: the same bits.
    @Test(arguments: [0, 1, 2, 3, 4])
    func bothWaysAndAnyThreadsGiveTheSameBits(index: Int) throws {
        let one = try Self.picture(Self.stills(index), index, threads: 1)
        #expect(try Self.picture(Self.stills(index), index, threads: 4) == one, "the threads move bits")
        let aside = try Self.stills(index, largeSplatPixels: 8)
        #expect(try Self.picture(aside, index) == one, "the second way moves bits")
    }

    /// Clouds given for a look that does not ask for them change nothing.
    @Test func cloudsTheLookDoesNotAskForAreLeft() throws {
        #expect(
            try Self.picture(Self.stills(3), 3) == Self.picture(Self.stills(3, clouds: false), 3))
    }

    @Test func aLookTheEngineCannotDrawIsRefused() throws {
        let missing = Self.refusal(try Self.stills(0, clouds: false), 0)
        #expect(missing.contains("dustClouds: the look asks for clouds"), "\(missing)")
        let flat = Self.refusal(
            try Self.stills(0) {
                $0.dustBubbles = 0
                $0.dustVolume = 0
            }, 0)
        #expect(flat.contains("dustClouds without a dustVolume"), "\(flat)")
        let alone = Self.refusal(try Self.stills(0) { $0.dustClouds = 0 }, 0)
        #expect(alone.contains("dustBubbles needs dustClouds"), "\(alone)")
    }

    /// The fixture's frames, within the tolerance `sillage-cuda check` holds the inside frames to,
    /// at Metal's exposure. Skipped, and says it waits, until the Mac has written Metal's.
    @Test(.enabled(if: metalWritten, waitingForMetal), arguments: [0, 1, 2, 3, 4])
    func theFramesAreMetalsWithinTheTolerance(index: Int) throws {
        let fixture = try Self.fixture()
        let frame = fixture.frames[index]
        let stills = try Self.stills(index, laceTexels: DustWeb.laceTexels)
        let reference = [UInt8](try Data(contentsOf: fixture.url(frame.file)))
        let held = try withExtendedLifetime(stills) {
            try CUDAEngineCheck.atReferenceExposure(
                stills, seconds: frame.seconds, frame: fixture.index(frame),
                interval: 1 / Double(fixture.framesPerSecond), reference: reference, threads: 4)
        }
        let measure = held.measure
        let tolerance = CUDAEngineCheck.insideTolerance
        print("CUDADUST", frame.file, held.detail)
        #expect(measure.psnr >= tolerance.psnr, "\(measure)")
        #expect(measure.largest <= tolerance.largest, "\(measure)")
        #expect(measure.overEight <= tolerance.overEight, "\(measure)")
        #expect(abs(measure.meanA - measure.meanB) < tolerance.mean, "the exposure moved")
    }
}
