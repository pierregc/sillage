import Foundation
import SillageCore
import SillageRender

/// Whether this build of the CUDA engine gives the reference outputs (#281), checked by the
/// engine itself before a full pass may run on it (#278). `sillage-cuda check` builds the
/// fixture's tree and draws the reference frames of `Tests/Fixtures/engines` with the
/// libraries it was linked with, on the GPU or on the CPU target, and records the outcome
/// beside them with a digest of those libraries; `sillage-cuda hires` refuses to start without
/// a record that passed for the same libraries and the same engine. The walk fixture is held
/// by `cuda/tests/solver_fixture.cu`, which `scripts/linux.sh engine-check` runs first.
public enum CUDAEngineCheck {
    public struct Item: Codable, Sendable {
        public var name: String
        public var passed: Bool
        public var detail: String
    }

    public struct Record: Codable, Sendable {
        public var engine: String
        public var device: String
        /// The libraries the check ran with (`buildDigest`).
        public var build: String
        public var date: Date
        public var items: [Item]
        public var passed: Bool { !items.isEmpty && items.allSatisfy(\.passed) }
    }

    public struct Refusal: Error, CustomStringConvertible {
        public let description: String
    }

    /// `cuda-gpu` with the GPU library, `cuda-cpu` on the CPU target.
    public static var engine: String { CUDAContext.target == .gpu ? "cuda-gpu" : "cuda-cpu" }

    /// The folder of the running binary, where `scripts/linux.sh` puts the libraries too.
    public static var folder: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent()
    }

    public static var defaultRecord: URL { folder.appendingPathComponent("engine-check.json") }

    /// A digest of the three libraries the engine runs on, in `folder`: the same for the command
    /// and the tests of one build.
    public static func buildDigest(in folder: URL = folder) -> String {
        var hash = PortableSHA256()
        for name in ["libSillageCore.so", "libSillageRender.so", "libSillageCUDA.so"] {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name), options: .alwaysMapped) {
                hash.update(data: data)
            }
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The reference frames' tolerances against Metal's, with room over what #277 measured: the
    /// look without grain agrees to rounding, the two with it but for the pixels whose grain
    /// hash lands the other side of a rounding.
    public static let frameTolerances: [(look: String, psnr: Double, largest: Int, overEight: Double)] = [
        ("red-vs-cyan", 60, 6, 0.0001),
        ("ember", 48, 40, 0.003),
        ("webb", 48, 40, 0.003),
        ("widths", 60, 6, 0.0001),
        ("glow", 48, 40, 0.003),
    ]

    /// What a frame whose reference Metal has not written yet says in place of its measure.
    public static let awaitingMetal = "no Metal reference yet: ./scripts/dev.sh fixtures on the Mac writes it"
    /// The same for a frame of a flight fixture (#513, #586, #592).
    public static func awaitingFixture(_ fixture: FlightFixture) -> String {
        "no Metal reference yet: \(fixture.command) on the Mac writes it"
    }

    /// Runs every comparison the engine can run here.
    public static func run(
        context: CUDAContext, fixtures: URL, threads: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> Record {
        var items: [Item] = []
        func attempt(_ name: String, _ body: () throws -> (Bool, String)) {
            do {
                let (passed, detail) = try body()
                items.append(Item(name: name, passed: passed, detail: detail))
            } catch {
                items.append(Item(name: name, passed: false, detail: "\(error)"))
            }
        }
        attempt("tree") { try tree(context: context, fixtures: fixtures.appendingPathComponent("tree")) }
        for tolerance in frameTolerances {
            attempt("frame \(tolerance.look)") {
                let frames = fixtures.appendingPathComponent("frames")
                let file = frames.appendingPathComponent("\(tolerance.look).rgba")
                guard FileManager.default.fileExists(atPath: file.path) else { return (true, awaitingMetal) }
                let reference = [UInt8](try Data(contentsOf: file))
                let drawn = try CUDAStillChecks.fixtureFrame(
                    context: context, take: frames.appendingPathComponent("take.sillage"),
                    look: frames.appendingPathComponent("\(tolerance.look).look.json"), threads: threads)
                let measure = CUDAStillChecks.measure(drawn, channels: 3, reference, channels: 4)
                let passed =
                    measure.psnr >= tolerance.psnr && measure.largest <= tolerance.largest
                    && measure.overEight <= tolerance.overEight && abs(measure.meanA - measure.meanB) < 0.1
                return (passed, "\(measure)")
            }
        }
        do {
            for image in try insideImages(fixtures) {
                attempt(String(format: "inside %.2f s", image.seconds)) {
                    try inside(image, context: context, fixtures: fixtures, threads: threads)
                }
            }
        } catch {
            items.append(Item(name: "inside", passed: false, detail: "\(error)"))
        }
        // The flight fixtures beside it, the Sombrero film's (#513), the inside of a galaxy's
        // (#592) and the dust's volume (#586); a frame Metal has not written yet says it waits.
        for name in FlightFixture.names {
            let folder = fixtures.deletingLastPathComponent().appendingPathComponent(name)
            guard let fixture = try? FlightFixture.load(from: folder) else { continue }
            for frame in fixture.frames {
                attempt("\(name) \(frame.file)") {
                    guard FileManager.default.fileExists(atPath: fixture.url(frame.file).path) else {
                        return (true, awaitingFixture(fixture))
                    }
                    return try Self.flightFixture(frame, of: fixture, context: context, threads: threads)
                }
            }
        }
        return Record(
            engine: engine, device: context.name, build: buildDigest(), date: Date(), items: items)
    }

    /// The frames of a flight drawn from inside the take's disk (#369), held as `webb`, the look
    /// they are drawn in: the CPU target gives 52 to 58 dB, 12 levels at most, and the margin is
    /// the GPU's own roundings. The mean is held to half a level: since #357 a near particle has
    /// thousands of faint stars, too faint for Metal's half floats to add to a lit pixel, which
    /// CUDA's fixed point keeps (docs/notes/one-kernel-source.md).
    public static let insideTolerance = (psnr: 48.0, largest: 40, overEight: 0.003, mean: 0.5)

    struct InsideImage: Decodable {
        var seconds: Double
        var frame: Int
        var file: String
    }

    struct InsideSection: Decodable {
        var flight: String
        var look: String
        var framesPerSecond: Int
        var width: Int
        var height: Int
        var images: [InsideImage]
    }

    private struct Manifest: Decodable {
        struct Frames: Decodable {
            var take: String
            var inside: InsideSection
        }

        var frames: Frames
    }

    static func insideSection(_ fixtures: URL) throws -> (take: String, inside: InsideSection) {
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: fixtures.appendingPathComponent("manifest.json")))
        return (manifest.frames.take, manifest.frames.inside)
    }

    static func insideImages(_ fixtures: URL) throws -> [InsideImage] {
        try insideSection(fixtures).inside.images
    }

    /// One frame of the flight drawn by this engine and measured against Metal's.
    public static func insideMeasure(
        seconds: Double, context: CUDAContext, fixtures: URL,
        threads: Int = ProcessInfo.processInfo.activeProcessorCount
    ) throws -> (drawn: [UInt8], measure: CUDAStillChecks.Measure) {
        let (take, section) = try insideSection(fixtures)
        guard let image = section.images.first(where: { $0.seconds == seconds }) else {
            throw Refusal(description: "no inside frame at \(seconds) s in the fixtures")
        }
        func url(_ path: String) -> URL { fixtures.appendingPathComponent(path) }
        let drawing = try CUDATakeStills(
            context: context, take: RecordingFile.read(from: url(take)),
            look: LookFile.decoded(from: Data(contentsOf: url(section.look))),
            capturedRate: section.framesPerSecond, width: section.width, height: section.height,
            flight: FlightFile.decoded(from: Data(contentsOf: url(section.flight))))
        let drawn = [UInt8](
            try drawing.flightStill(
                atSeconds: image.seconds, frame: image.frame,
                interval: 1 / Double(section.framesPerSecond), format: .rgb, threads: threads))
        let reference = [UInt8](try Data(contentsOf: url(image.file)))
        return (drawn, CUDAStillChecks.measure(drawn, channels: 3, reference, channels: 4))
    }

    static func inside(_ image: InsideImage, context: CUDAContext, fixtures: URL, threads: Int) throws -> (
        Bool, String
    ) {
        let measure = try insideMeasure(
            seconds: image.seconds, context: context, fixtures: fixtures, threads: threads
        ).measure
        return (withinInside(measure), "\(measure)")
    }

    static func withinInside(_ measure: CUDAStillChecks.Measure) -> Bool {
        let tolerance = insideTolerance
        return measure.psnr >= tolerance.psnr && measure.largest <= tolerance.largest
            && measure.overEight <= tolerance.overEight && abs(measure.meanA - measure.meanB) < tolerance.mean
    }

    /// A frame of a flight fixture against Metal's, held as the inside frames are.
    static func flightFixture(
        _ frame: FlightFixture.Frame, of fixture: FlightFixture, context: CUDAContext, threads: Int
    ) throws -> (Bool, String) {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(fixture.name)-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let drawing = try CUDATakeStills(
            context: context, take: RecordingFile.read(from: fixture.url(fixture.take)),
            look: LookFile.decoded(from: Data(contentsOf: fixture.look(frame))),
            capturedRate: fixture.framesPerSecond, width: fixture.width, height: fixture.height,
            flight: FlightFile.decoded(from: Data(contentsOf: fixture.flight(frame.flight, into: work))))
        drawing.groups = try fixture.starGroups()
        drawing.clouds = try fixture.dustClouds()
        let reference = [UInt8](try Data(contentsOf: fixture.url(frame.file)))
        let held = try atReferenceExposure(
            drawing, seconds: frame.seconds, frame: fixture.index(frame),
            interval: 1 / Double(fixture.framesPerSecond), reference: reference, threads: threads)
        return (withinInside(held.measure), held.detail)
    }

    /// How far apart two engines' trims of one frame may end (#592). The automatic exposure's
    /// solve stops anywhere within `InsideExposure.tolerance` of its target, and each engine's
    /// renders, a little apart, may stop it at another point of that band: a tenth of the mean
    /// luminance, which the tone curve spreads over more than a seventh of a stop.
    public static let trimSlack = 0.2

    /// A flight still held to Metal's `reference` (RGBA) at Metal's exposure: drawn at the trim
    /// solved for its moment, then, when it misses the tolerance and was trimmed, again at the
    /// trim within `trimSlack` of it that gives the reference's mean, found by secant. The
    /// galaxy-inside fixture's arm and globular frames end their solves 0.04 and 0.03 stops apart
    /// on the two engines, a level of mean, and match to 61 and 52 dB at one trim.
    public static func atReferenceExposure(
        _ drawing: CUDATakeStills, seconds: Double, frame: Int, interval: Double, reference: [UInt8],
        threads: Int
    ) throws -> (drawn: [UInt8], measure: CUDAStillChecks.Measure, detail: String) {
        func draw(_ stops: Double?) throws -> (drawn: [UInt8], measure: CUDAStillChecks.Measure) {
            let drawn = [UInt8](
                try drawing.flightStill(
                    atSeconds: seconds, frame: frame, interval: interval, format: .rgb, threads: threads,
                    stops: stops))
            return (drawn, CUDAStillChecks.measure(drawn, channels: 3, reference, channels: 4))
        }
        let first = try draw(nil)
        let solved = drawing.lastFlightFrame?.stops ?? 0
        guard !withinInside(first.measure), solved > 0 else {
            return (first.drawn, first.measure, "\(first.measure)")
        }
        func miss(_ measure: CUDAStillChecks.Measure) -> Double { measure.meanA - measure.meanB }
        var a = (stops: solved, miss: miss(first.measure))
        var b = (stops: solved + (a.miss > 0 ? 0.01 : -0.01), miss: 0.0)
        var best = (stops: solved, drawn: first.drawn, measure: first.measure)
        for _ in 0..<4 {
            b.stops = min(max(b.stops, solved - trimSlack, 0), solved + trimSlack)
            let next = try draw(b.stops)
            b.miss = miss(next.measure)
            if abs(b.miss) < abs(miss(best.measure)) { best = (b.stops, next.drawn, next.measure) }
            if abs(b.miss) < 0.05 || b.miss == a.miss { break }
            let stops = b.stops - b.miss * (b.stops - a.stops) / (b.miss - a.miss)
            a = b
            b.stops = stops
        }
        let detail = String(
            format: "%@ at a trim of %.3f stops, %.3f solved", "\(best.measure)", best.stops, solved)
        return (best.drawn, best.measure, detail)
    }

    /// The fixture's tree built by this engine: its order, cells, masses, moments, frame and
    /// levels to the bit, its smoothing lengths within 1e-6 and its spacing links to the bit.
    static func tree(context: CUDAContext, fixtures: URL) throws -> (Bool, String) {
        func file(_ name: String) throws -> Data {
            try Data(contentsOf: fixtures.appendingPathComponent(name))
        }
        func values<T>(_ data: Data, _ type: T.Type) -> [T] {
            data.withUnsafeBytes { Array($0.bindMemory(to: T.self)) }
        }
        func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBytes { Data($0) } }
        func far(_ mine: [Float], _ theirs: [Float]) -> Int {
            guard mine.count == theirs.count else { return max(mine.count, theirs.count) }
            var count = 0
            for (a, b) in zip(mine, theirs) where a != b {
                let gap: Float = abs(a - b) / max(abs(b), 1e-30)
                if gap > 1e-6 { count += 1 }
            }
            return count
        }
        let points = values(try file("positions.bin"), SIMD4<Float>.self).map {
            SIMD3<Float>($0.x, $0.y, $0.z)
        }
        let mass = values(try file("mass.bin"), Float.self)
        let builder = try CUDATreeBuilder(context: context, count: points.count, quadrupole: true)
        let positions = try context.makeBuffer(points)
        let masses = try context.makeBuffer(mass)
        let sorted = try context.makeBuffer(length: points.count * 16)
        var grown = 0
        repeat {
            if try builder.overflowed {
                try builder.grow()
                grown += 1
            }
            try builder.build(positions: positions, mass: masses, sorted: sorted)
            try context.synchronize()
        } while try builder.overflowed && grown < 20
        let drawn = 16_000
        let lengths = try context.makeBuffer(length: drawn * 4)
        try builder.buildSmoothing(into: lengths, drawn: drawn, ratio: 4)
        try builder.buildSpacing(drawn: drawn, ratio: 4)
        let count = try builder.nodeCount
        let nodes = try builder.nodes.download(BHNode.self, count: count)
        let moments = try builder.moments.download(SIMD4<Float>.self, count: count * 2)
        guard let sources = BarnesHutTree.levelOrder(of: nodes),
            let level = BarnesHutTree.levelOrdered(nodes, moments: moments)
        else { return (false, "the cells do not make a tree") }
        let records = try builder.spacing?.download(SIMD2<UInt32>.self, count: count) ?? []
        let spacing = BarnesHutTree.levelOrdered(spacing: records, sources: sources, ordered: level.nodes)
        let expected = values(try file("spacing.bin"), SIMD2<UInt32>.self)
        var differ: [String] = []
        if bytes(try builder.order.download(UInt32.self, count: points.count)) != (try file("order.bin")) {
            differ.append("order")
        }
        if bytes(level.nodes) != (try file("nodes.bin")) { differ.append("cells") }
        if bytes(level.moments) != (try file("moments.bin")) { differ.append("moments") }
        if bytes(try builder.frame.download(Float.self, count: 8)) != (try file("frame.bin")) {
            differ.append("frame")
        }
        if bytes(try builder.levelStarts.map { UInt32($0) }) != (try file("levels.bin")) {
            differ.append("levels")
        }
        let lengthsFar = far(
            try lengths.download(Float.self, count: drawn), values(try file("smoothing.bin"), Float.self))
        if lengthsFar > 0 { differ.append("\(lengthsFar) lengths past 1e-6") }
        if spacing.map(\.y) != expected.map(\.y)
            || far(spacing.map { Float(bitPattern: $0.x) }, expected.map { Float(bitPattern: $0.x) }) > 0
        {
            differ.append("spacing records")
        }
        return (
            differ.isEmpty,
            differ.isEmpty
                ? "\(points.count) particles, \(count) cells, as the fixture"
                : "differ: " + differ.joined(separator: ", ")
        )
    }

    public static func write(_ record: Record, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) -> Record? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(Record.self, from: $0) }
    }

    /// Throws unless a check of these libraries on this engine passed.
    public static func require(at url: URL, context: CUDAContext) throws {
        let how = "run scripts/linux.sh engine-check (sillage-cuda check) first"
        guard let record = read(from: url) else {
            throw Refusal(description: "the engine was never checked against the reference outputs: \(how)")
        }
        guard record.engine == engine else {
            throw Refusal(
                description: "the check at \(url.path) is of \(record.engine), not \(engine): \(how)")
        }
        guard record.device == context.name else {
            throw Refusal(
                description: "the check at \(url.path) ran on \(record.device), not \(context.name): \(how)")
        }
        guard record.build == buildDigest() else {
            throw Refusal(description: "the engine was rebuilt since its check: \(how)")
        }
        guard record.passed else {
            let failed = record.items.filter { !$0.passed }.map { "\($0.name) (\($0.detail))" }
            throw Refusal(
                description: "this build does not give the reference outputs: "
                    + failed.joined(separator: "; "))
        }
    }
}
