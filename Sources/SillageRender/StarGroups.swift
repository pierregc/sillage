import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// Where the engine draws a young particle at a moment: what the gather pass reads, mirrors
/// `YoungGroup` in `StarGroupsMetal`.
public struct YoungGroup: Sendable, Equatable {
    /// Its groups' place, and in `w` how much it is drawn there rather than at its own.
    public var centre: SIMD4<Float>
    /// What its kernel is drawn at against its own: its light and its stars as tight.
    public var kernel: Float
    /// The particle's index.
    public var particle: UInt32
    var pad: SIMD2<Float> = .zero

    public init(centre: SIMD4<Float>, kernel: Float, particle: UInt32) {
        self.centre = centre
        self.kernel = kernel
        self.particle = particle
    }
}

/// The groups a take's young stars are born in (#589, docs/notes/star-groups.md): what
/// `scripts/star-groups.py` read off its gas, a file a stored frame in the scene's `groups`
/// folder, and what the engine makes of it at a moment. A file says, for each particle that
/// formed its star in the last `oldest` megayears, where it was born carried by the gas's mean
/// flow, how that flow has turned and stretched a small blob riding with it, and where the
/// founders of the complex and of the association it joined stood at its birth. The particle is
/// drawn there, pulled towards its groups' place as much as its age leaves of them, its light and
/// its point stars together, and it goes back to its own place as it ages: the particles of a run
/// cannot hold a group.
public final class StarGroups: @unchecked Sendable {
    /// How a young star's place and its stars' spread follow its age, from a flight's `inside`
    /// block.
    public struct Laws: Sendable, Equatable {
        /// How far a young star is pulled at birth towards its complex's place, then towards its
        /// association's, and the megayears over which each pull falls by e.
        public var pull: SIMD2<Float> = [0.85, 0.8]
        public var life: SIMD2<Float> = [60, 25]
        /// How tight its stars stand round their place at birth, against their spread without
        /// groups, and the megayears over which they loosen by e.
        public var tight: Float = 0.15
        public var loosen: Float = 30
        /// The megayears over which its stars, by e, leave their place for their particle.
        public var ride: Float = 60

        public init() {}

        public init(_ settings: InsideSettings) {
            pull = SIMD2(settings.groupPull[0], settings.groupPull[1])
            life = SIMD2(settings.groupLife[0], settings.groupLife[1])
            tight = settings.groupTight
            loosen = settings.groupLoosen
            ride = settings.groupRide
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case missing(String)
        case unreadable(String)
        case outside(myr: Double, prepared: String, folder: String)

        public var description: String {
            switch self {
            case .missing(let folder):
                "starGroups: no groups in \(folder); write them with scripts/star-groups.py <scene folder> --myr <first>:<last>"
            case .unreadable(let file): "starGroups: \(file) is not a groups file of this version"
            case .outside(let myr, let prepared, let folder):
                "starGroups: no groups at \(String(format: "%.2f", myr)) Myr in \(folder), which holds \(prepared); scripts/star-groups.py <scene folder> --myr <first>:<last> writes more"
            }
        }
    }

    /// One stored frame's file.
    struct Stored {
        let frame: Int
        let time: Float
        let count: Int
        let oldest: Float
        let url: URL
    }

    static let magic = Data("SILLAGEG".utf8)
    static let version: UInt32 = 1
    static let header = 32
    static let record = 72

    public let folder: URL
    private let stored: [Stored]
    private var loaded: [Int: Data] = [:]
    private var held: (time: Float, count: Int, laws: Laws, moment: Moment)?
    private let megayears: Float
    private var serial = 0

    /// The `groups` folder of a scene.
    public static func folder(ofScene scene: URL) -> URL {
        scene.appendingPathComponent("groups", isDirectory: true)
    }

    public init(folder: URL) throws {
        self.folder = folder
        let names =
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter {
                $0.hasPrefix("frame-") && $0.hasSuffix(".groups")
            } ?? []
        var stored: [Stored] = []
        var megayears = Float(Physics.megayearsPerTimeUnit)
        for name in names.sorted() {
            let url = folder.appendingPathComponent(name)
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            let head = handle.readData(ofLength: Self.header)
            guard head.count == Self.header, head.prefix(8) == Self.magic else {
                throw Failure.unreadable(url.path)
            }
            let (version, count, frame) = head.withUnsafeBytes {
                (
                    $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self),
                    $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self),
                    $0.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                )
            }
            let (time, perUnit, oldest) = head.withUnsafeBytes {
                (
                    $0.loadUnaligned(fromByteOffset: 20, as: Float.self),
                    $0.loadUnaligned(fromByteOffset: 24, as: Float.self),
                    $0.loadUnaligned(fromByteOffset: 28, as: Float.self)
                )
            }
            guard version == Self.version, oldest > 0 else { throw Failure.unreadable(url.path) }
            megayears = perUnit
            stored.append(Stored(frame: Int(frame), time: time, count: Int(count), oldest: oldest, url: url))
        }
        guard !stored.isEmpty else { throw Failure.missing(folder.path) }
        self.stored = stored.sorted { $0.time < $1.time }
        self.megayears = megayears
    }

    /// The moments the folder holds, in megayears, for a message.
    private var prepared: String {
        var runs: [String] = []
        var start = stored[0]
        var last = stored[0]
        func close() {
            let a = String(format: "%.2f", start.time * megayears)
            let b = String(format: "%.2f", last.time * megayears)
            runs.append(start.frame == last.frame ? "\(a) Myr" : "\(a) to \(b) Myr")
        }
        for file in stored.dropFirst() {
            if file.frame != last.frame + 1 {
                close()
                start = file
            }
            last = file
        }
        close()
        return runs.joined(separator: ", ")
    }

    private func bytes(of file: Stored) throws -> Data {
        if let data = loaded[file.frame] { return data }
        guard let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
            data.count >= Self.header + file.count * Self.record
        else { throw Failure.unreadable(file.url.path) }
        // The two frames a moment lies between, and the two before them while a film crosses.
        if loaded.count >= 4 { loaded.removeAll() }
        loaded[file.frame] = data
        return data
    }

    /// The groups of a moment: one for each young particle drawn that its groups still hold.
    public struct Moment: Sendable {
        public var time: Float
        public var groups: [YoungGroup]
        /// Another for each moment worked out, so that what is uploaded of one is known again.
        public var serial: Int
    }

    /// The groups at `time`, in the take's time units, for `count` particles drawn. Between two
    /// stored frames a young star's place is carried along the mean flow's velocity at both; one
    /// born between them is carried back from the frame that holds it.
    public func moment(time: Float, count: Int, laws: Laws) throws -> Moment {
        if let held, held.time == time, held.count == count, held.laws == laws { return held.moment }
        let slack = 1e-4 * max(abs(time), 1)
        var pair: (Stored, Stored?)?
        for (index, file) in stored.enumerated() {
            if abs(file.time - time) <= slack {
                pair = (file, nil)
                break
            }
            if index + 1 < stored.count, stored[index + 1].frame == file.frame + 1, file.time < time,
                time < stored[index + 1].time
            {
                pair = (file, stored[index + 1])
                break
            }
        }
        guard let pair else {
            throw Failure.outside(myr: Double(time * megayears), prepared: prepared, folder: folder.path)
        }
        let first = try bytes(of: pair.0)
        let second = try pair.1.map { try bytes(of: $0) }
        let records = Self.blended(
            time: time, first: (pair.0, first), second: second.map { (pair.1!, $0) })
        var groups: [YoungGroup] = []
        groups.reserveCapacity(records.count)
        for r in records where Int(r.particle) < count {
            if let group = Self.group(r, time: time, megayears: megayears, oldest: pair.0.oldest, laws: laws)
            {
                groups.append(group)
            }
        }
        serial += 1
        let moment = Moment(time: time, groups: groups, serial: serial)
        held = (time, count, laws, moment)
        return moment
    }

    // MARK: - A record

    struct Record {
        var anchor: SIMD3<Float>
        var velocity: SIMD3<Float>
        /// Row by row.
        var deformation: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
        /// Its complex's and its association's founders against its birth place, at its birth.
        var complex: SIMD3<Float>
        var association: SIMD3<Float>
        var formed: Float
        var particle: UInt32
    }

    static func record(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> Record {
        let at = header + index * record
        func f(_ offset: Int) -> Float { bytes.loadUnaligned(fromByteOffset: at + offset, as: Float.self) }
        func h(_ offset: Int) -> Float {
            DustClouds.half(bytes.loadUnaligned(fromByteOffset: at + offset, as: UInt16.self))
        }
        return Record(
            anchor: SIMD3(f(0), f(4), f(8)), velocity: SIMD3(f(12), f(16), f(20)),
            deformation: (
                SIMD3(h(24), h(26), h(28)), SIMD3(h(30), h(32), h(34)), SIMD3(h(36), h(38), h(40))
            ),
            complex: SIMD3(h(42), h(44), h(46)), association: SIMD3(h(48), h(50), h(52)), formed: f(54),
            particle: bytes.loadUnaligned(fromByteOffset: at + 58, as: UInt32.self))
    }

    static func particle(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> UInt32 {
        bytes.loadUnaligned(fromByteOffset: header + index * record + 58, as: UInt32.self)
    }

    /// The records of a moment between two stored frames, or of one: each young star born by
    /// then, its place on the cubic through both frames' places along both velocities.
    static func blended(time: Float, first: (file: Stored, data: Data), second: (file: Stored, data: Data)?)
        -> [Record]
    {
        first.data.withUnsafeBytes { a in
            guard let second else {
                return (0..<first.file.count).map { record(a, $0) }.filter { $0.formed <= time }
            }
            return second.data.withUnsafeBytes { b in
                let (ta, tb) = (first.file.time, second.file.time)
                let span = max(tb - ta, 1e-9)
                let s = min(max((time - ta) / span, 0), 1)
                let (s2, s3) = (s * s, s * s * s)
                let (h00, h10, h01, h11) = (2 * s3 - 3 * s2 + 1, s3 - 2 * s2 + s, -2 * s3 + 3 * s2, s3 - s2)
                var records: [Record] = []
                records.reserveCapacity(max(first.file.count, second.file.count))
                func alone(_ r: Record, from: Float) {
                    var r = r
                    r.anchor += r.velocity * (time - from)
                    records.append(r)
                }
                var (i, j) = (0, 0)
                while i < first.file.count || j < second.file.count {
                    let pa = i < first.file.count ? particle(a, i) : UInt32.max
                    let pb = j < second.file.count ? particle(b, j) : UInt32.max
                    if pa < pb {
                        // Too old to be written at the next frame: its groups are long let go.
                        alone(record(a, i), from: ta)
                        i += 1
                    } else if pb < pa {
                        // Born between the two frames.
                        let r = record(b, j)
                        if r.formed <= time { alone(r, from: tb) }
                        j += 1
                    } else {
                        let (ra, rb) = (record(a, i), record(b, j))
                        var r = rb
                        r.anchor =
                            ra.anchor * h00 + ra.velocity * (h10 * span) + rb.anchor * h01
                            + rb.velocity * (h11 * span)
                        r.velocity = ra.velocity + (rb.velocity - ra.velocity) * s
                        r.deformation = (
                            ra.deformation.0 + (rb.deformation.0 - ra.deformation.0) * s,
                            ra.deformation.1 + (rb.deformation.1 - ra.deformation.1) * s,
                            ra.deformation.2 + (rb.deformation.2 - ra.deformation.2) * s
                        )
                        records.append(r)
                        i += 1
                        j += 1
                    }
                }
                return records
            }
        }
    }

    static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Where the engine draws a young particle at `time` and how tight: nil once its age has let
    /// go of its groups, or before its birth.
    static func group(_ r: Record, time: Float, megayears: Float, oldest: Float, laws: Laws) -> YoungGroup? {
        let age = (time - r.formed) * megayears
        guard age >= 0, age < oldest else { return nil }
        // Let go of over the last quarter of the ages written, so that nothing jumps when the
        // file no longer holds it.
        let window = 1 - smoothstep(0.75 * oldest, oldest, age)
        let complexPull = laws.pull.x * exp(-age / laws.life.x) * window
        let associationPull = laws.pull.y * exp(-age / laws.life.y) * window
        // Towards its complex's founder, then from there towards its association's.
        var towards = r.complex * complexPull
        towards += (r.association - towards) * associationPull
        let f = r.deformation
        let centre = r.anchor + SIMD3((f.0 * towards).sum(), (f.1 * towards).sum(), (f.2 * towards).sum())
        let kernel = 1 - (1 - laws.tight) * exp(-age / laws.loosen) * window
        let ride = exp(-age / laws.ride) * window
        guard ride > 1e-4 || kernel < 1 - 1e-4 else { return nil }
        return YoungGroup(centre: SIMD4(centre, ride), kernel: kernel, particle: r.particle)
    }
}
