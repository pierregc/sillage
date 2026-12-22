import Foundation
import Testing

@testable import SillageRender

/// Metal's frames of the flight fixtures (#513, #586, #592), which the CUDA engine is held to on Linux
/// (`CUDASombreroTests`, `CUDAGalaxyInsideTests`, `CUDADustVolumeTests` and `sillage-cuda check`). With
/// `SILLAGE_WRITE_FIXTURE=<name>` it writes that fixture's (`FlightFixture.command`); once they
/// are there, it holds Metal to them to the bit, as `EngineFixtureTests` does its own.
@Suite("Flight fixtures, Metal")
struct FlightFixtureTests {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures")

    @Test(arguments: FlightFixture.names)
    func metalDrawsTheFixturesFrames(name: String) throws {
        let fixture = try FlightFixture.load(from: Self.fixtures.appendingPathComponent(name))
        #expect(fixture.width == EngineFixtures.insideWidth && fixture.height == EngineFixtures.insideHeight)
        #expect(fixture.framesPerSecond == EngineFixtures.insideRate)
        let writing = ProcessInfo.processInfo.environment["SILLAGE_WRITE_FIXTURE"] == name
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(name)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        for frame in fixture.frames {
            let drawn = try EngineFixtures.insideFrame(
                take: fixture.url(fixture.take), look: fixture.look(frame),
                flight: fixture.flight(frame.flight, into: work), seconds: frame.seconds,
                groups: fixture.starGroups(), clouds: fixture.dustClouds())
            #expect(drawn.count == fixture.width * fixture.height * 4)
            #expect(drawn.contains { $0 > 32 }, "\(frame.file): a black frame checks nothing")
            let white = drawn.enumerated().filter { $0.offset % 4 != 3 && $0.element == 255 }.count
            #expect(white < drawn.count * 3 / 40, "\(frame.file): a white frame checks nothing")
            let reference = fixture.url(frame.file)
            if writing {
                try drawn.write(to: reference)
                print("FIXTURE wrote \(reference.path)")
            } else if let expected = try? Data(contentsOf: reference) {
                let differing = zip(drawn, expected).filter { $0 != $1 }.count
                #expect(
                    drawn.count == expected.count && differing == 0,
                    "\(name) \(frame.file): \(differing) bytes differ; if the change is meant, \(fixture.command)"
                )
            } else {
                print("FIXTURE \(name) \(frame.file) is not written yet: \(fixture.command)")
            }
        }
    }
}
