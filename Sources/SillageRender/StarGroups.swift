import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// How the engine draws a particle in place of its own at a moment: a young one in its groups
/// (#589), an open cluster or a globular one (#591). What the gather pass reads; mirrors
/// `DrawnParticle` in `StarGroupsShaders`.
public struct DrawnParticle: Sendable, Equatable {
    /// The place it is drawn towards, and in `w` how much it is drawn there rather than at its own.
    public var centre: SIMD4<Float>
    /// Its kernel is drawn `kernel` times its own plus `kernelAdd` kiloparsecs: its light and its
    /// stars as tight.
    public var kernel: Float
    /// The particle's index.
    public var particle: UInt32
    public var kernelAdd: Float
    /// Its light against its own.
    public var light: Float

    public init(
        centre: SIMD4<Float>, kernel: Float, particle: UInt32, kernelAdd: Float = 0, light: Float = 1
    ) {
        self.centre = centre
        self.kernel = kernel
        self.particle = particle
        self.kernelAdd = kernelAdd
        self.light = light
    }
}

/// The groups a take's young stars are born in (#589, docs/notes/star-groups.md): what
/// `scripts/star-groups.sh` read off its gas, a file a stored frame in the scene's `groups`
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
        public var hold: Float = 0
        /// The share of the associations drawn as open clusters, and their kernels' length
        /// then, in kiloparsecs: the association's stars gathered at its founder's place, bound,
        /// until its founder's groups let go of it. Only an association its young stars crowd is
        /// held so: one of a single star not at all, one of five or more wholly, and as its
        /// members are born between two stored frames it becomes one by degrees.
        public var openClusters: Float = 0
        public var openClusterSize: Float = 0.004

        public init() {}

        public init(_ settings: InsideSettings) {
            pull = SIMD2(settings.groupPull[0], settings.groupPull[1])
            life = SIMD2(settings.groupLife[0], settings.groupLife[1])
            tight = settings.groupTight
            loosen = settings.groupLoosen
            ride = settings.groupRide
            hold = settings.groupHold
            openClusters = settings.openClusters
            openClusterSize = settings.openClusterSize / 1000
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case missing(String)
        case unreadable(String)
        case outside(myr: Double, prepared: String, folder: String)

        public var description: String {
            switch self {
            case .missing(let folder):
                "starGroups: no groups in \(folder); write them with scripts/star-groups.sh <scene folder> --myr <first>:<last>"
            case .unreadable(let file): "starGroups: \(file) is not a groups file of this version"
            case .outside(let myr, let prepared, let folder):
                "starGroups: no groups at \(String(format: "%.2f", myr)) Myr in \(folder), which holds \(prepared); scripts/star-groups.sh <scene folder> --myr <first>:<last> writes more"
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
    /// The members each association founder of a loaded frame has, itself counted.
    private var counted: [Int: [UInt32: Int32]] = [:]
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
        if loaded.count >= 4 {
            loaded.removeAll()
            counted.removeAll()
        }
        loaded[file.frame] = data
        return data
    }

    private func members(_ file: Stored, _ data: Data) -> [UInt32: Int32] {
        if let held = counted[file.frame] { return held }
        var members: [UInt32: Int32] = [:]
        data.withUnsafeBytes { bytes in
            for index in 0..<file.count {
                let founder = bytes.loadUnaligned(
                    fromByteOffset: Self.header + index * Self.record + 66, as: UInt32.self)
                members[founder, default: 0] += 1
            }
        }
        counted[file.frame] = members
        return members
    }

    /// The groups of a moment: one for each young particle drawn that its groups still hold.
    public struct Moment: Sendable {
        public var time: Float
        public var groups: [DrawnParticle]
        /// Complex founders in the same order, for coeval stars sharing a cavity (#585).
        var complexes: [UInt32] = []
        /// How many open clusters it draws: associations gathered at their founders' places.
        public var clusters = 0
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
        // How many members an association founder has at this moment: between the counts of the
        // two frames, as its stars' places are.
        var crowd: (UInt32) -> Float = { _ in 0 }
        if laws.openClusters > 0 {
            let a = members(pair.0, first)
            let b = pair.1.flatMap { file in second.map { members(file, $0) } }
            let s =
                pair.1.map { min(max((time - pair.0.time) / max($0.time - pair.0.time, 1e-9), 0), 1) } ?? 0
            crowd = { particle in
                switch (a[particle], b?[particle]) {
                case (let x?, let y?): Float(x) + (Float(y) - Float(x)) * s
                case (let x?, nil): Float(x)
                case (nil, let y?): Float(y)
                case (nil, nil): 0
                }
            }
        }
        // The open clusters (#591): each picked founder's place and how bound its association is.
        var bound: [UInt32: Cluster] = [:]
        if laws.openClusters > 0 {
            for r in records where r.founder && Int(r.particle) < count {
                if let cluster = Self.cluster(
                    r, members: crowd(r.particle), time: time, megayears: megayears, oldest: pair.0.oldest,
                    laws: laws)
                {
                    bound[r.particle] = cluster
                }
            }
        }
        // A later generation in the same complex must never move the older one.
        var cohorts: [UInt64: Cohort] = [:]
        if laws.hold > 0 {
            for r in records where Int(r.particle) < count {
                let age = (time - r.formed) * megayears
                if age < pair.0.oldest {
                    cohorts[r.cohort, default: Cohort()].add(r, laws: laws)
                }
            }
        }
        var groups: [DrawnParticle] = []
        groups.reserveCapacity(records.count)
        var complexes: [UInt32] = []
        complexes.reserveCapacity(records.count)
        for r in records where Int(r.particle) < count {
            if let group = Self.group(
                r, time: time, megayears: megayears, oldest: pair.0.oldest, laws: laws,
                cluster: bound[r.founder ? r.particle : r.associationFounder],
                cohort: laws.hold > 0 ? cohorts[r.cohort] : nil)
            {
                groups.append(group)
                complexes.append(r.complexFounder)
            }
        }
        let clusters = bound.count
        serial += 1
        let moment = Moment(
            time: time, groups: groups, complexes: complexes, clusters: clusters, serial: serial)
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
        /// The particle that founded the complex.
        var complexFounder: UInt32 = 0
        var cohort: UInt64 { UInt64(complexFounder) << 32 | UInt64(formed.bitPattern) }
        /// Whether it founded its association, and which particle did.
        var founder = false
        var associationFounder: UInt32 = 0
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
            particle: bytes.loadUnaligned(fromByteOffset: at + 58, as: UInt32.self),
            complexFounder: bytes.loadUnaligned(fromByteOffset: at + 62, as: UInt32.self),
            founder: bytes.load(fromByteOffset: at + 71, as: UInt8.self) & 2 != 0,
            associationFounder: bytes.loadUnaligned(fromByteOffset: at + 66, as: UInt32.self))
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

    /// An open cluster (#591): where its stars are gathered, its founder's groups' place, and
    /// how bound they are there, 0 to 1.
    struct Cluster {
        var centre: SIMD3<Float>
        var hold: Float
    }

    /// The cluster of an association's founder: nil unless the share picks it, its young stars
    /// crowd it and its groups still hold it. Bound wholly from five members, and let go of with
    /// the founder's groups over the last quarter of the ages written.
    static func cluster(
        _ r: Record, members: Float, time: Float, megayears: Float, oldest: Float, laws: Laws
    ) -> Cluster? {
        guard r.founder, unit(r.particle) < laws.openClusters else { return nil }
        let age = (time - r.formed) * megayears
        guard age >= 0, age < oldest else { return nil }
        let window = 1 - smoothstep(0.75 * oldest, oldest, age)
        let hold = smoothstep(1.5, 4.5, members) * window
        guard hold > 0 else { return nil }
        return Cluster(centre: place(r, age: age, laws: laws, window: window), hold: hold)
    }

    /// Its groups' place: from its anchor towards its complex's founder, then from there towards
    /// its association's, each as far as its age leaves of the pull.
    static func place(_ r: Record, age: Float, laws: Laws, window: Float) -> SIMD3<Float> {
        let complexPull = laws.pull.x * exp(-age / laws.life.x) * window
        let associationPull = laws.pull.y * exp(-age / laws.life.y) * window
        var towards = r.complex * complexPull
        towards += (r.association - towards) * associationPull
        let f = r.deformation
        return r.anchor + SIMD3((f.0 * towards).sum(), (f.1 * towards).sum(), (f.2 * towards).sum())
    }

    /// Members born together share an origin in the complex founder's frame. Carry their
    /// original offsets by one mean deformation so individual particle velocities cannot
    /// tear the group apart. Keep its irregular shape and allow some shear.
    struct Cohort {
        private var position = SIMD3<Float>.zero
        private var offset = SIMD3<Float>.zero
        private var x = SIMD3<Float>.zero
        private var y = SIMD3<Float>.zero
        private var z = SIMD3<Float>.zero
        private(set) var count: Float = 0

        private func birth(_ r: Record, _ laws: Laws) -> SIMD3<Float> {
            let pull = r.complex * laws.pull.x
            return pull + (r.association - pull) * laws.pull.y - r.complex
        }

        mutating func add(_ r: Record, laws: Laws) {
            position += StarGroups.place(r, age: 0, laws: laws, window: 1)
            offset += birth(r, laws)
            x += r.deformation.0
            y += r.deformation.1
            z += r.deformation.2
            count += 1
        }

        func carried(_ r: Record, laws: Laws) -> SIMD3<Float> {
            let d = birth(r, laws) - offset / count
            let moved = SIMD3((x * d).sum(), (y * d).sum(), (z * d).sum()) / count
            let radius = (d * d).sum().squareRoot()
            let length = (moved * moved).sum().squareRoot()
            let scale = min(max(length, 0.75 * radius), 1.25 * radius) / max(length, 1e-8)
            return position / count + moved * scale
        }
    }

    /// Where the engine draws a young particle at `time` and how tight: nil once its age has let
    /// go of its groups, or before its birth.
    static func group(
        _ r: Record, time: Float, megayears: Float, oldest: Float, laws: Laws, cluster: Cluster? = nil,
        cohort: Cohort? = nil
    ) -> DrawnParticle? {
        let age = (time - r.formed) * megayears
        guard age >= 0, age < oldest else { return nil }
        // Let go of over the last quarter of the ages written, so that nothing jumps when the
        // file no longer holds it.
        let window = 1 - smoothstep(0.75 * oldest, oldest, age)
        var centre = place(r, age: age, laws: laws, window: window)
        var ride = exp(-age / laws.ride) * window
        if let cohort, cohort.count > 1 {
            // Ease back to the usual motion before the sidecar drops this generation.
            let start = min(laws.hold, 0.75 * oldest)
            let held = 1 - smoothstep(start, oldest, age)
            let free = ride * (1 - held)
            ride = free + held
            if held > 0 {
                centre = (centre * free + cohort.carried(r, laws: laws) * held) / ride
            }
        }
        let kernel = 1 - (1 - laws.tight) * exp(-age / laws.loosen) * window
        // An open cluster (#591): its association's stars gathered at its founder's place, all
        // of the particle there and its kernel the cluster's, as far as the cluster holds; a
        // member joins it over its first few megayears, so that one born away from it glides
        // in, and it is let go of with its founder's groups.
        if let cluster {
            let held = cluster.hold * (r.founder ? 1 : smoothstep(0, 4, age))
            if held > 0 {
                return DrawnParticle(
                    centre: SIMD4(centre + (cluster.centre - centre) * held, ride + (1 - ride) * held),
                    kernel: kernel * (1 - held), particle: r.particle, kernelAdd: laws.openClusterSize * held)
            }
        }
        guard ride > 1e-4 || kernel < 1 - 1e-4 else { return nil }
        return DrawnParticle(centre: SIMD4(centre, ride), kernel: kernel, particle: r.particle)
    }

    /// A number in [0, 1) of a particle's index alone, the same on every frame.
    static func unit(_ particle: UInt32) -> Float {
        var x = (particle &* 0x9E37_79B9) ^ 0x5BD1_E995
        x ^= x >> 16
        x = x &* 0x7FEB_352D
        x ^= x >> 15
        x = x &* 0x846C_A68B
        x ^= x >> 16
        return Float(x >> 8) / Float(1 << 24)
    }
}

/// What a frame draws in place of the particles' own (#589, #591), the same on both engines: the
/// moment's young groups and open clusters, then the take's globular clusters that no group draws,
/// so that no particle has two entries, which would race in the gather pass.
public struct DrawnParticles: Sendable {
    public var entries: [DrawnParticle]
    /// The young particles drawn in their groups, the open clusters, and the globular clusters.
    public var groups: Int
    public var clusters: Int
    public var globulars: Int

    /// For `count` particles drawn: an entry of a globular past them is left out.
    public init(moment: StarGroups.Moment?, globulars: [DrawnParticle], count: Int) {
        var entries = moment?.groups ?? []
        var drawn = 0
        if !globulars.isEmpty {
            let grouped = Set(entries.map(\.particle))
            for cluster in globulars
            where Int(cluster.particle) < count && !grouped.contains(cluster.particle) {
                entries.append(cluster)
                drawn += 1
            }
        }
        self.entries = entries
        groups = (moment?.groups.count ?? 0) - (moment?.clusters ?? 0)
        clusters = moment?.clusters ?? 0
        self.globulars = drawn
    }
}
