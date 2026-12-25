import Foundation
import SillageCore

#if canImport(simd)
    import simd
#endif

/// What the vertex stage reads of a cloud; mirrors `CloudPoint` in `Shaders`.
public struct CloudPoint: Sendable, Equatable {
    /// The centre, and the cloud's half length.
    public var centre: SIMD4<Float>
    /// Its three axes as the flow has turned and stretched them: along, with the dust of its
    /// clumps; across, with the dust of its haze; and along the gas layer's normal, with its seed.
    public var along: SIMD4<Float>
    public var across: SIMD4<Float>
    public var normal: SIMD4<Float>
    /// HII light, warmth, heat, then the negated galaxy index for the birth cloud budget (#585).
    public var more: SIMD4<Float>
}

/// What the clouds' passes read of the frame; mirrors `CloudUniforms` in `Shaders`.
public struct CloudUniforms: Sendable {
    public var eye: SIMD4<Float>
    public var right: SIMD4<Float>
    public var up: SIMD4<Float>
    public var forward: SIMD4<Float>
    public var shape: SIMD4<Float>
    public var strew: SIMD4<Float>
    public var thin: SIMD4<Float>
    public var pass: SIMD4<Float>
    public var frame: SIMD4<Float>
    public var clump: SIMD4<Float>

    /// For a frame `width` by `height` output pixels drawn `scale` times finer through `camera`.
    /// `pass` is set by each draw.
    public init(camera: Camera, width: Int, height: Int, scale: Int, laws: DustClouds.Laws = .init()) {
        let forward = simd_normalize(camera.target - camera.eye)
        let right = simd_normalize(simd_cross(forward, camera.up))
        let up = simd_cross(right, forward)
        let half = tan(camera.fieldOfView / 2)
        let lines = Float(max(height * scale, 1))
        eye = SIMD4(camera.eye, 2 * half / lines)
        self.right = SIMD4(right, laws.keep)
        self.up = SIMD4(up, laws.least * Float(scale))
        self.forward = SIMD4(forward, max(camera.near, 1e-6))
        shape = SIMD4(laws.ratio, laws.spread, laws.uneven, laws.turn)
        strew = SIMD4(laws.across, laws.jitter, laws.hazeSize, laws.hazeFlat)
        thin = SIMD4(laws.thin.none, laws.thin.whole, laws.cut * laws.cut, laws.flat)
        pass = .zero
        frame = SIMD4(half * Float(width) / Float(max(height, 1)), half, laws.hazeGlow, laws.glowFar)
        clump = SIMD4(
            laws.wide.least, laws.wide.most - laws.wide.least, laws.high.least,
            laws.high.most - laws.high.least)
    }
}

/// The dust clouds of a take (#583, docs/notes/dust-clouds.md): what `scripts/dust-clouds.py`
/// read off its gas, a file a stored frame in the scene's `clouds` folder, and what the engine
/// makes of it at a moment and for a view. The file says where each cloud is, how the mean flow
/// has turned and stretched it since it was born, how much dust the gas round it gathers and how
/// long it lives; what a cloud looks like is drawn here from its seed, by `Laws`.
public final class DustClouds: @unchecked Sendable {
    /// What a cloud is made of. Set on the frozen moment of NGC 2207's take, by the spike's
    /// sheets (docs/notes/dust-clouds-spike.md) and then on the engine's own stills.
    public struct Laws: Sendable, Equatable {
        /// The optical depth, in green, of one gas particle's dust spread over a square
        /// kiloparsec when a million particles are drawn, at `dustClouds` 1: 6e-4 at 8 M.
        public var dust: Float = 4.8e-3
        /// Masses on a power law of this index over this range.
        public var alpha: Float = 1.8
        public var range: Float = 55
        /// A cloud's half length at the least mass, in kiloparsecs, and the power of its mass
        /// it grows as: 60 to 300 pc long over the range.
        public var size: Float = 0.030
        public var sizePower: Float = 0.4
        /// A cloud's height against its length, along the gas layer's normal.
        public var flat: Float = 0.4
        /// A clump's four sub-clumps: each this share of its length, strung over this share of
        /// it, their masses log-normal with this spread, each turned by about this angle; and
        /// the share of a clump's dust that stays its own haze.
        public var ratio: Float = 0.5
        public var spread: Float = 0.9
        public var uneven: Float = 0.9
        public var turn: Float = 0.8
        public var keep: Float = 0.25
        /// How far off its parent's axis a sub-clump is strewn, across it (in the parent's
        /// widths) and along it (in its lengths).
        public var across: Float = 0.7
        public var jitter: Float = 0.15
        /// The deepest sub-clumps drawn, and the size in output pixels under which a clump is
        /// drawn whole.
        public var levels = 6
        public var lod: Float = 1.2
        /// The least width a clump is drawn at, in output pixels.
        public var least: Float = 0.5
        /// The clumps' share of a cloud's dust at the median gas density, its rise per e-fold
        /// of density, and its bounds: thin gas is haze, dense gas is clouds.
        public var clouds: Float = 0.7
        public var cloudsGas: Float = 0.15
        public var cloudsLeast: Float = 0.25
        public var cloudsMost: Float = 0.9
        /// The haze's size against its cloud's, its height against its length, and how much it
        /// glows for its dust against a clump: the glow is the dense dust's.
        public var hazeSize: Float = 2.5
        public var hazeFlat: Float = 0.4
        public var hazeGlow: Float = 0.25
        /// The power of the gas density, over its median, a cloud's dust goes as, and its
        /// bounds: thin gas, in the outer disk and in the tails, bears less dust for its mass.
        public var dense: Float = 0.6
        public var denseLeast: Float = 0.05
        public var denseMost: Float = 1.5
        /// The distances from the eye, in a clump's own spreads, between which it thins from
        /// nothing to whole; and the spreads its column is cut at.
        public var thin: (none: Float, whole: Float) = (1.5, 3.0)
        public var cut: Float = 3
        /// How much of the flow's stretch a cloud's shape takes, its turning taken whole: at 1
        /// every cloud of an arm is combed along it.
        public var strain: Float = 0.4
        /// A sub-clump's width against its length, least and most, and its height.
        public var wide: (least: Float, most: Float) = (0.25, 0.55)
        public var high: (least: Float, most: Float) = (0.3, 0.5)
        /// The share of the clouds that do not settle with the rest, and how far the highest of
        /// them stands against its gas's own height: the dust above a lane.
        public var lifted: Float = 0.2
        public var lift: Float = 2.5
        /// The young stars round a cloud (`lit` of its record) between which its clumps go from
        /// dark to a whole HII region.
        public var litFrom: Float = 1
        public var litWhole: Float = 3
        /// The light a lit clump gives off in the HII regions' colour for a unit of its dust, at
        /// `nebulaWeb` 1.
        public var nebula: Float = 0.05
        /// How much of the dust follows the lace its matter carries, and the power of the lace it
        /// goes as: the pattern seen from far, wound by the shear.
        public var lace: Float = 0.85
        public var laceSharp: Float = 2
        /// The share of its dust a cloud wholly lit by young stars has lost: they clear a bubble.
        /// The old local dimming trial. Leave at zero for the local fade of dustBubbles.
        public var cleared: Float = 0
        /// The complexes: the share of the clouds that are one, how many times a cloud's size
        /// and dust each has, how much of the flow's stretch it takes and how flat it lies. They
        /// are the pattern seen from far, the spurs and feathers the shear draws out of an arm;
        /// their sub-clumps are the detail that shows nearer.
        public var giants: Float = 0
        public var giantSize: Float = 6
        public var giantDust: Float = 50
        public var giantStrain: Float = 0.3
        public var giantFlat: Float = 0.5
        /// A complex's length against its size, along a direction of its own in the layer, and
        /// its width: a filament that crosses an arm or juts out of it, not one more band along it.
        public var giantLong: Float = 2.2
        public var giantWide: Float = 0.5
        /// The power of the gas density, over its median and up to it, a cloud's glow goes as
        /// for its dust: dust glows where stars heat it, not in a tidal tail.
        public var glowDense: Float = 1
        /// The distance from the eye, in kiloparsecs, from which a clump glows whole; it glows
        /// nothing within an eighth of it. From inside a disk the dark dust is what shows.
        public var glowFar: Float = 6
        /// The most clumps a frame draws: past it every cloud is drawn a level less deep.
        public var most = 48_000_000
        /// The megayears, centred on each stored frame, a cloud's gas is averaged over: the density
        /// read on a few neighbours jumps from one frame to the next. Five frames of a take stored
        /// every 2.9 Myr; 0 takes each frame's own.
        public var steady: Float = 14

        public init() {}

        /// The laws a file may set, by name.
        nonisolated(unsafe) static let named: [(String, WritableKeyPath<Laws, Float>)] = [
            ("dust", \.dust), ("alpha", \.alpha), ("range", \.range), ("size", \.size),
            ("sizePower", \.sizePower), ("flat", \.flat), ("ratio", \.ratio), ("spread", \.spread),
            ("uneven", \.uneven), ("turn", \.turn), ("keep", \.keep), ("across", \.across),
            ("jitter", \.jitter), ("lod", \.lod), ("least", \.least), ("clouds", \.clouds),
            ("cloudsGas", \.cloudsGas), ("cloudsLeast", \.cloudsLeast), ("cloudsMost", \.cloudsMost),
            ("hazeSize", \.hazeSize), ("hazeFlat", \.hazeFlat), ("hazeGlow", \.hazeGlow),
            ("dense", \.dense), ("denseLeast", \.denseLeast), ("denseMost", \.denseMost),
            ("thinNone", \.thin.none), ("thinWhole", \.thin.whole), ("cut", \.cut),
            ("lifted", \.lifted), ("lift", \.lift), ("litFrom", \.litFrom), ("litWhole", \.litWhole),
            ("nebula", \.nebula), ("strain", \.strain), ("wideLeast", \.wide.least),
            ("wideMost", \.wide.most), ("highLeast", \.high.least), ("highMost", \.high.most),
            ("giants", \.giants), ("giantSize", \.giantSize), ("giantDust", \.giantDust),
            ("giantStrain", \.giantStrain), ("giantFlat", \.giantFlat), ("glowDense", \.glowDense),
            ("glowFar", \.glowFar), ("lace", \.lace), ("laceSharp", \.laceSharp), ("cleared", \.cleared),
            ("giantLong", \.giantLong), ("giantWide", \.giantWide), ("steady", \.steady),
        ]

        /// These laws with those `data` names changed: a JSON object of numbers, `levels` and
        /// `most` among them. A name that is no law is refused.
        public func changed(by data: Data) throws -> Laws {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure.unreadable("laws.json: not an object of numbers")
            }
            var laws = self
            for (name, value) in object {
                guard let number = (value as? NSNumber)?.doubleValue else {
                    throw Failure.unreadable("laws.json: \(name) is not a number")
                }
                if name == "levels" {
                    laws.levels = Int(number)
                } else if name == "most" {
                    laws.most = Int(number)
                } else if let law = Self.named.first(where: { $0.0 == name }) {
                    laws[keyPath: law.1] = Float(number)
                } else {
                    throw Failure.unreadable(
                        "laws.json: no law named \(name); they are levels, most, "
                            + Self.named.map(\.0).joined(separator: ", "))
                }
            }
            return laws
        }

        public static func == (a: Laws, b: Laws) -> Bool {
            a.dust == b.dust && a.alpha == b.alpha && a.range == b.range && a.size == b.size
                && a.sizePower == b.sizePower && a.flat == b.flat && a.ratio == b.ratio
                && a.spread == b.spread && a.uneven == b.uneven && a.turn == b.turn && a.keep == b.keep
                && a.across == b.across && a.jitter == b.jitter && a.levels == b.levels && a.lod == b.lod
                && a.least == b.least && a.clouds == b.clouds && a.cloudsGas == b.cloudsGas
                && a.cloudsLeast == b.cloudsLeast && a.cloudsMost == b.cloudsMost
                && a.hazeSize == b.hazeSize && a.hazeFlat == b.hazeFlat && a.thin == b.thin
                && a.cut == b.cut && a.most == b.most && a.lifted == b.lifted && a.lift == b.lift
                && a.steady == b.steady
                && a.litFrom == b.litFrom && a.litWhole == b.litWhole && a.hazeGlow == b.hazeGlow
                && a.dense == b.dense && a.denseLeast == b.denseLeast && a.denseMost == b.denseMost
                && a.nebula == b.nebula && a.strain == b.strain && a.wide == b.wide && a.high == b.high
                && a.giants == b.giants && a.giantSize == b.giantSize && a.giantDust == b.giantDust
                && a.giantStrain == b.giantStrain && a.giantFlat == b.giantFlat
                && a.glowDense == b.glowDense && a.glowFar == b.glowFar
                && a.giantLong == b.giantLong && a.giantWide == b.giantWide
                && a.lace == b.lace && a.laceSharp == b.laceSharp && a.cleared == b.cleared
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case missing(String)
        case unreadable(String)
        case outside(myr: Double, prepared: String, folder: String)

        public var description: String {
            switch self {
            case .missing(let folder):
                "dustClouds: no clouds in \(folder); write them with scripts/dust-clouds.py <scene folder> --myr <first>:<last>"
            case .unreadable(let file): "dustClouds: \(file) is not a clouds file of this version"
            case .outside(let myr, let prepared, let folder):
                "dustClouds: no clouds at \(String(format: "%.2f", myr)) Myr in \(folder), which holds \(prepared); scripts/dust-clouds.py <scene folder> --myr <first>:<last> writes more"
            }
        }
    }

    /// One stored frame's file.
    struct Stored {
        let frame: Int
        let time: Float
        let count: Int
        let every: Int
        let url: URL
    }

    static let magic = Data("SILLAGEC".utf8)
    static let version: UInt32 = 1
    static let header = 32
    static let record = 72

    public let folder: URL
    public var laws = Laws()
    private let stored: [Stored]
    private var loaded: [Int: Data] = [:]
    private var steadied: [Int: (over: Float, gas: [Gas])] = [:]
    private var held: (time: Float, amount: Float, laws: Laws, moment: Moment)?
    private let megayears: Float
    private var serial = 0

    /// The `clouds` folder of a scene.
    public static func folder(ofScene scene: URL) -> URL {
        scene.appendingPathComponent("clouds", isDirectory: true)
    }

    public init(folder: URL) throws {
        self.folder = folder
        let names =
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter {
                $0.hasPrefix("frame-") && $0.hasSuffix(".clouds")
            } ?? []
        var stored: [Stored] = []
        var megayears: Float = Float(Physics.megayearsPerTimeUnit)
        for name in names.sorted() {
            let url = folder.appendingPathComponent(name)
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            let head = handle.readData(ofLength: Self.header)
            guard head.count == Self.header, head.prefix(8) == Self.magic else {
                throw Failure.unreadable(url.path)
            }
            let (version, count, frame, every): (UInt32, UInt32, UInt32, UInt32) = head.withUnsafeBytes {
                (
                    $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self),
                    $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self),
                    $0.loadUnaligned(fromByteOffset: 16, as: UInt32.self),
                    $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
                )
            }
            let time = head.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: Float.self) }
            megayears = head.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: Float.self) }
            guard version == Self.version else { throw Failure.unreadable(url.path) }
            stored.append(
                Stored(frame: Int(frame), time: time, count: Int(count), every: Int(max(every, 1)), url: url))
        }
        guard !stored.isEmpty else { throw Failure.missing(folder.path) }
        self.stored = stored.sorted { $0.time < $1.time }
        self.megayears = megayears
        // The scene's own laws, where it changes some.
        if let data = try? Data(contentsOf: folder.appendingPathComponent("laws.json")) {
            laws = try laws.changed(by: data)
        }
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

    private func records(_ file: Stored) throws -> Data {
        if let data = loaded[file.frame] { return data }
        guard let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
            data.count >= Self.header + file.count * Self.record
        else { throw Failure.unreadable(file.url.path) }
        // The two frames a moment lies between and those their gas is averaged over.
        Self.makeRoom(in: &loaded, for: file.frame, most: near(file).count + 3)
        loaded[file.frame] = data
        return data
    }

    private static func makeRoom<T>(in held: inout [Int: T], for frame: Int, most: Int) {
        while held.count >= most, let far = held.keys.max(by: { abs($0 - frame) < abs($1 - frame) }) {
            held[far] = nil
        }
    }

    /// What the gas round a cloud gives it.
    struct Gas: Equatable {
        var gather: Float
        var density: Float
    }

    /// The gas of each cloud of `file`, averaged over the stored frames round it that hold the
    /// same cloud. The frames nearest the ends of what the folder holds have fewer.
    private func steady(_ file: Stored) throws -> [Gas] {
        if let held = steadied[file.frame], held.over == laws.steady { return held.gas }
        let gas = Self.steady(
            (file, try records(file)), over: try near(file).map { ($0, try records($0)) })
        Self.makeRoom(in: &steadied, for: file.frame, most: 4)
        steadied[file.frame] = (laws.steady, gas)
        return gas
    }

    private func near(_ file: Stored) -> [Stored] {
        stored.filter { $0.frame != file.frame && abs($0.time - file.time) * megayears <= laws.steady / 2 }
    }

    /// `steady` of stored frame `frame`.
    func gas(frame: Int) throws -> [Gas] {
        guard let file = stored.first(where: { $0.frame == frame }) else { return [] }
        return try steady(file)
    }

    static func steady(_ own: (file: Stored, data: Data), over near: [(file: Stored, data: Data)]) -> [Gas] {
        own.data.withUnsafeBytes { a in
            var gas = (0..<own.file.count).map { gasOf(a, $0) }
            var counts = [Float](repeating: 1, count: gas.count)
            for other in near {
                other.data.withUnsafeBytes { b in
                    var j = 0
                    for i in gas.indices {
                        let bearer = particle(a, i)
                        while j < other.file.count, particle(b, j) < bearer { j += 1 }
                        guard j < other.file.count else { break }
                        guard particle(b, j) == bearer, cycle(b, j) == cycle(a, i) else { continue }
                        let there = gasOf(b, j)
                        gas[i].gather += there.gather
                        gas[i].density += there.density
                        counts[i] += 1
                    }
                }
            }
            for i in gas.indices where counts[i] > 1 {
                gas[i].gather /= counts[i]
                gas[i].density /= counts[i]
            }
            return gas
        }
    }

    /// The clouds of a moment.
    public struct Moment: Sendable {
        public var time: Float
        public var points: [CloudPoint]
        /// Another for each moment worked out, so that what is drawn from one knows it again.
        public var serial: Int
    }

    /// The clouds at `time`, in the take's time units. `amount` is the look's `dustClouds` times
    /// a million over the particles drawn, as a grain's dust is normalised. Between two stored
    /// frames a cloud is carried along the mean flow's velocity at both; one born or gone
    /// between them is carried from the frame that holds it.
    public func moment(time: Float, amount: Float) throws -> Moment {
        if let held, held.time == time, held.amount == amount, held.laws == laws { return held.moment }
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
        let first = (pair.0, try records(pair.0), try steady(pair.0))
        let second = try pair.1.map { ($0, try records($0), try steady($0)) }
        var points = Self.points(
            time: time, first: first, second: second, amount: amount, megayears: megayears, laws: laws)
        // The whole of the dust is what `amount` says, however the laws share it out: one unit
        // a gas particle, times the look's amount.
        let whole = points.reduce(0.0) { $0 + Double($1.along.w + $1.across.w) }
        let asked = Double(amount * laws.dust) * Double(pair.0.every) * Double(pair.0.count)
        if whole > 0, asked > 0 {
            let scale = Float(asked / whole)
            for index in points.indices {
                points[index].along.w *= scale
                points[index].across.w *= scale
            }
        }
        serial += 1
        let moment = Moment(time: time, points: points, serial: serial)
        held = (time, amount, laws, moment)
        return moment
    }

    /// How bright the lit clumps shine in the HII regions' colour: what the regions give the web
    /// without bubbles, and what they give their puffs with them, `bubbles` the share of those.
    public func emission(_ settings: RenderSettings, bubbles: Float) -> Float {
        (1 - bubbles) * settings.nebulaWeb * laws.nebula + bubbles * settings.nebulae * 0.22
    }

    // MARK: - A record

    struct Record {
        var centre: SIMD3<Float>
        var velocity: SIMD3<Float>
        /// Row by row.
        var deformation: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
        var normal: SIMD3<Float>
        var gather: Float
        var density: Float
        var birth: Float
        var life: Float
        var particle: UInt32
        var cycle: UInt16
        var lit: Float
        var rise: Float
        var galaxy: UInt8 = 0
        /// 1 to 255, the lace its matter carries; 0 for a file without one.
        var lace: UInt8
    }

    static func half(_ bits: UInt16) -> Float {
        let sign: Float = bits & 0x8000 != 0 ? -1 : 1
        let exponent = Int((bits >> 10) & 0x1F)
        let mantissa = Float(bits & 0x3FF)
        if exponent == 0 { return sign * mantissa * Float(sign: .plus, exponent: -24, significand: 1) }
        if exponent == 31 { return mantissa == 0 ? sign * .infinity : .nan }
        return sign * (1 + mantissa / 1024) * Float(sign: .plus, exponent: exponent - 15, significand: 1)
    }

    static func record(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> Record {
        let at = header + index * record
        func f(_ offset: Int) -> Float { bytes.loadUnaligned(fromByteOffset: at + offset, as: Float.self) }
        func h(_ offset: Int) -> Float {
            half(bytes.loadUnaligned(fromByteOffset: at + offset, as: UInt16.self))
        }
        return Record(
            centre: SIMD3(f(0), f(4), f(8)), velocity: SIMD3(f(12), f(16), f(20)),
            deformation: (
                SIMD3(h(24), h(26), h(28)), SIMD3(h(30), h(32), h(34)), SIMD3(h(36), h(38), h(40))
            ),
            normal: SIMD3(h(42), h(44), h(46)), gather: h(48), density: h(50), birth: f(52), life: f(56),
            particle: bytes.loadUnaligned(fromByteOffset: at + 60, as: UInt32.self),
            cycle: bytes.loadUnaligned(fromByteOffset: at + 64, as: UInt16.self), lit: h(66), rise: h(68),
            galaxy: bytes.load(fromByteOffset: at + 70, as: UInt8.self),
            lace: bytes.loadUnaligned(fromByteOffset: at + 71, as: UInt8.self))
    }

    static func particle(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> UInt32 {
        bytes.loadUnaligned(fromByteOffset: header + index * record + 60, as: UInt32.self)
    }

    static func cycle(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> UInt16 {
        bytes.loadUnaligned(fromByteOffset: header + index * record + 64, as: UInt16.self)
    }

    static func gasOf(_ bytes: UnsafeRawBufferPointer, _ index: Int) -> Gas {
        let at = header + index * record
        return Gas(
            gather: half(bytes.loadUnaligned(fromByteOffset: at + 48, as: UInt16.self)),
            density: half(bytes.loadUnaligned(fromByteOffset: at + 50, as: UInt16.self)))
    }

    static func record(_ bytes: UnsafeRawBufferPointer, _ index: Int, gas: [Gas]) -> Record {
        var r = record(bytes, index)
        r.gather = gas[index].gather
        r.density = gas[index].density
        return r
    }

    // MARK: - A cloud's draw

    /// The engine's integer mix, as `cloudHash` in `Shaders`.
    static func hash(_ value: UInt32) -> UInt32 {
        var x = value
        x ^= x >> 16
        x = x &* 0x7feb_352d
        x ^= x >> 15
        x = x &* 0x846c_a68b
        x ^= x >> 16
        return x
    }

    static func unit(_ h: UInt32) -> Float { Float(h >> 8) * (1 / 16_777_216) }

    static func normal(_ h: UInt32) -> Float {
        let s = Float(h & 255) + Float((h >> 8) & 255) + Float((h >> 16) & 255) + Float(h >> 24)
        return (s - 510) * (1 / 147.8)
    }

    /// A cloud's seed, of its particle and of which of that particle's clouds it is: 24 bits,
    /// which a float carries whole.
    static func seed(particle: UInt32, cycle: UInt16) -> UInt32 {
        hash(particle &* 0x9e37_79b9 ^ (UInt32(cycle) &+ 1) &* 0x85eb_ca6b) & 0xFF_FFFF
    }

    /// A cloud's mass against the mean of the law, from its seed.
    static func mass(seed: UInt32, laws: Laws) -> (mass: Float, overMean: Float) {
        let u = unit(hash(seed ^ 0x2545_f491))
        let a = 1 - laws.alpha
        let m = pow(1 - u * (1 - pow(laws.range, a)), 1 / a)
        let mean = (a / (2 - laws.alpha)) * (pow(laws.range, 2 - laws.alpha) - 1) / (pow(laws.range, a) - 1)
        return (m, m / mean)
    }

    /// How much of its dust a cloud has at `age` of a `life`: it fades in and out, so nothing
    /// pops, and the mean over a life is one.
    static func lived(age: Float, life: Float) -> Float {
        guard life > 0, age >= 0, age < life else { return 0 }
        let s = sin(Float.pi * age / life)
        return 2 * s * s
    }

    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }

    private static func unit(_ a: SIMD3<Float>, or fallback: SIMD3<Float>) -> SIMD3<Float> {
        let length = dot(a, a).squareRoot()
        return length > 1e-12 ? a / length : fallback
    }

    /// A deformation with its turning kept and `share` of its stretch: the turning is the
    /// rotation nearest it, found by averaging it with its inverse transpose a few times.
    static func strained(
        _ f: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>), by share: Float
    ) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        guard share < 1 else { return f }
        var r = f
        for _ in 0..<6 {
            // The inverse transpose: the cofactors over the determinant.
            let c = (cross(r.1, r.2), cross(r.2, r.0), cross(r.0, r.1))
            let det = dot(r.0, c.0)
            guard abs(det) > 1e-12 else { return f }
            r = ((r.0 + c.0 / det) * 0.5, (r.1 + c.1 / det) * 0.5, (r.2 + c.2 / det) * 0.5)
        }
        let s = max(share, 0)
        return (r.0 + (f.0 - r.0) * s, r.1 + (f.1 - r.1) * s, r.2 + (f.2 - r.2) * s)
    }

    /// One cloud of the moment from what a stored frame, or two blended, say of it.
    static func point(_ r: Record, time: Float, weight: Float, amount: Float, every: Int, laws: Laws)
        -> CloudPoint?
    {
        let seed = seed(particle: r.particle, cycle: r.cycle)
        let (m, overMean) = mass(seed: seed, laws: laws)
        let giant = unit(hash(seed ^ 0x2545_f491)) < laws.giants
        let woven = Float(max(r.lace, 1) - 1) / 254
        let laced = r.lace == 0 ? 1 : 1 - laws.lace + laws.lace * 3 * pow(woven, laws.laceSharp)
        let litSpan = max(laws.litWhole - laws.litFrom, 1e-6)
        let litShare = min(max((r.lit - laws.litFrom) / litSpan, 0), 1)
        let shone = litShare * litShare * (3 - 2 * litShare)
        // Hot dust is pinker and brighter: dense gas, and each cloud a little its own way.
        let heat = min(
            max(0.6 * min(max(r.density / 2.5, 0), 1) + 0.4 * unit(hash(seed ^ 0x9e37_79b9)), 0), 1)
        // Less dust for its mass where the gas is thin.
        let dense = min(max(exp(laws.dense * r.density), laws.denseLeast), laws.denseMost)
        let total =
            amount * laws.dust * Float(every) * overMean * lived(age: time - r.birth, life: r.life)
            * max(r.gather, 0) * weight * dense * (giant ? laws.giantDust : 1) * laced
            * (1 - laws.cleared * shone)
        guard total > 0, total.isFinite else { return nil }
        let share =
            giant
            ? laws.cloudsMost
            : min(max(laws.clouds + laws.cloudsGas * r.density, laws.cloudsLeast), laws.cloudsMost)
        let f = strained(r.deformation, by: giant ? laws.giantStrain : laws.strain)
        let warm = min(exp(laws.glowDense * r.density), 1)
        // The layer's normal taken back to the cloud's birth: the axis it was born flat along.
        let back = f.0 * r.normal.x + f.1 * r.normal.y + f.2 * r.normal.z
        let nz = unit(back, or: SIMD3(0, 0, 1))
        // Along a direction of its own in the layer.
        let drawn = SIMD3(
            normal(hash(seed ^ 0x1b87_3593)), normal(hash(seed ^ 0xcc9e_2d51)),
            normal(hash(seed ^ 0xe654_6b64)))
        let fallback = abs(nz.z) < 0.9 ? cross(nz, SIMD3(0, 0, 1)) : cross(nz, SIMD3(1, 0, 0))
        let t = unit(drawn - nz * dot(drawn, nz), or: unit(fallback, or: SIMD3(1, 0, 0)))
        let b = cross(nz, t)
        func carried(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(dot(f.0, v), dot(f.1, v), dot(f.2, v)) }
        // Most clouds settle towards the gas layer's mid-plane; a share keeps its gas's height
        // or stands higher, the more the fewer.
        var centre = r.centre
        let high = unit(hash(seed ^ 0x7f4a_7c15))
        if laws.lifted > 0, high > 1 - laws.lifted {
            let s = (high - (1 - laws.lifted)) / laws.lifted
            centre += unit(r.normal, or: nz) * (r.rise * laws.lift * s * s)
        }
        return CloudPoint(
            centre: SIMD4(centre, laws.size * pow(m, laws.sizePower) * (giant ? laws.giantSize : 1)),
            along: SIMD4(carried(t) * (giant ? laws.giantLong : 1), total * share),
            across: SIMD4(carried(b) * (giant ? laws.giantWide : 1), total * (1 - share)),
            normal: SIMD4(carried(nz) * (giant ? laws.giantFlat : 1), Float(seed)),
            more: SIMD4(shone, warm, heat, -Float(r.galaxy)))
    }

    static func points(
        time: Float, first: (file: Stored, data: Data, gas: [Gas]),
        second: (file: Stored, data: Data, gas: [Gas])?, amount: Float, megayears: Float, laws: Laws
    ) -> [CloudPoint] {
        first.data.withUnsafeBytes { a in
            guard let second else {
                return (0..<first.file.count).compactMap {
                    point(
                        record(a, $0, gas: first.gas), time: time, weight: 1, amount: amount,
                        every: first.file.every, laws: laws)
                }
            }
            return second.data.withUnsafeBytes { b in
                let (ta, tb) = (first.file.time, second.file.time)
                let span = max(tb - ta, 1e-9)
                let s = min(max((time - ta) / span, 0), 1)
                // The cubic through both places along both velocities.
                let (s2, s3) = (s * s, s * s * s)
                let (h00, h10, h01, h11) = (2 * s3 - 3 * s2 + 1, s3 - 2 * s2 + s, -2 * s3 + 3 * s2, s3 - s2)
                var points: [CloudPoint] = []
                points.reserveCapacity(max(first.file.count, second.file.count))
                var (i, j) = (0, 0)
                func alone(_ r: Record, from: Float, weight: Float) {
                    var r = r
                    r.centre += r.velocity * (time - from)
                    if let p = point(
                        r, time: time, weight: weight, amount: amount, every: first.file.every, laws: laws)
                    {
                        points.append(p)
                    }
                }
                while i < first.file.count || j < second.file.count {
                    let pa = i < first.file.count ? particle(a, i) : UInt32.max
                    let pb = j < second.file.count ? particle(b, j) : UInt32.max
                    if pa < pb {
                        // Its gas forms its star before the next stored frame: gone by then.
                        let r = record(a, i, gas: first.gas)
                        if time < r.birth + r.life { alone(r, from: ta, weight: 1 - s) }
                        i += 1
                    } else if pb < pa {
                        let r = record(b, j, gas: second.gas)
                        if time >= r.birth { alone(r, from: tb, weight: s) }
                        j += 1
                    } else {
                        let (ra, rb) = (
                            record(a, i, gas: first.gas), record(b, j, gas: second.gas)
                        )
                        let (lives, born) = (time < ra.birth + ra.life, time >= rb.birth)
                        if lives, born, ra.cycle == rb.cycle {
                            var r = ra
                            r.centre =
                                ra.centre * h00 + ra.velocity * (h10 * span) + rb.centre * h01
                                + rb.velocity * (h11 * span)
                            r.deformation = (
                                ra.deformation.0 + (rb.deformation.0 - ra.deformation.0) * s,
                                ra.deformation.1 + (rb.deformation.1 - ra.deformation.1) * s,
                                ra.deformation.2 + (rb.deformation.2 - ra.deformation.2) * s
                            )
                            r.normal = ra.normal + (rb.normal - ra.normal) * s
                            r.gather = ra.gather + (rb.gather - ra.gather) * s
                            r.lit = ra.lit + (rb.lit - ra.lit) * s
                            r.rise = ra.rise + (rb.rise - ra.rise) * s
                            r.density = ra.density + (rb.density - ra.density) * s
                            if let p = point(
                                r, time: time, weight: 1, amount: amount, every: first.file.every, laws: laws)
                            {
                                points.append(p)
                            }
                        } else if lives {
                            alone(ra, from: ta, weight: 1)
                        } else if born {
                            alone(rb, from: tb, weight: 1)
                        }
                        i += 1
                        j += 1
                    }
                }
                return points
            }
        }
    }

    // MARK: - A view

    /// The clouds a view draws: `order` lists them, the deepest first, each entry a cloud's place
    /// among the moment's points, the level it is drawn down to in the frame (four bits from the
    /// 24th) and the level it is laid down to in the volume (from the 28th). `drawn[l]` clouds
    /// reach level `l` in the frame, `laid[l]` in the volume, and they are the first of `order`.
    public struct View: Sendable {
        public var order: [UInt32]
        public var drawn: [Int]
        public var laid: [Int]
        /// The clumps the frame's passes draw, the haze of each cloud included.
        public var clumps: Int {
            order.count + drawn.enumerated().reduce(0) { $0 + ($1.element << (2 * $1.offset)) }
        }
    }

    /// The levels of the volume a cloud is laid less deep by: its grid is coarser than the frame.
    static let volumeLevels = 2

    /// Which clouds `camera` sees in a frame `height` output pixels high, of aspect `aspect`, and
    /// how deep each is drawn: down to the level where a clump is `lod` pixels long.
    public static func view(
        _ points: [CloudPoint], camera: Camera, height: Int, aspect: Float, laws: Laws = .init()
    ) -> View {
        let forward = simd_normalize(camera.target - camera.eye)
        let half = tan(camera.fieldOfView / 2)
        let diagonal = half * (1 + aspect * aspect).squareRoot()
        let pixel = laws.lod * 2 * half / Float(max(height, 1))
        let near = max(camera.near, 1e-6)
        let levels = min(max(laws.levels, 0), 12)
        var depths = [UInt8](repeating: 255, count: points.count)
        points.withUnsafeBufferPointer { cloud in
            depths.withUnsafeMutableBufferPointer { depth in
                nonisolated(unsafe) let depth = depth
                let chunk = 16384
                concurrentPerform(iterations: (cloud.count + chunk - 1) / chunk) { part in
                    for index in (part * chunk)..<min((part + 1) * chunk, cloud.count) {
                        let p = cloud[index]
                        let centre = SIMD3(p.centre.x, p.centre.y, p.centre.z)
                        let stretch = max(
                            dot(p.along.xyz, p.along.xyz), dot(p.across.xyz, p.across.xyz),
                            dot(p.normal.xyz, p.normal.xyz)
                        ).squareRoot()
                        let longest = p.centre.w * stretch
                        let reach = 3 * max(laws.hazeSize, 2) * longest
                        let d = centre - camera.eye
                        let z = dot(d, forward)
                        guard z + reach > near else { continue }
                        let distance = dot(d, d).squareRoot()
                        let side = max(distance * distance - z * z, 0).squareRoot()
                        guard side - reach <= (max(z, 0) + reach) * diagonal else { continue }
                        let nearest = max(distance - 2 * longest, near)
                        var (level, length) = (0, longest)
                        while level < levels, length > pixel * nearest {
                            length *= laws.ratio
                            level += 1
                        }
                        depth[index] = UInt8(level)
                    }
                }
            }
        }
        var counts = [Int](repeating: 0, count: levels + 1)
        for depth in depths where depth != 255 { counts[Int(depth)] += 1 }
        // Past the most clumps a frame draws, every cloud a level less deep.
        var cap = levels
        func clumps(_ cap: Int) -> Int {
            var (total, reaching) = (0, 0)
            for level in stride(from: levels, through: 0, by: -1) {
                reaching += counts[level]
                if level <= cap { total += reaching << (2 * level) }
            }
            return total
        }
        while cap > 0, clumps(cap) > laws.most { cap -= 1 }
        var starts = [Int](repeating: 0, count: levels + 2)
        for level in stride(from: levels, through: 0, by: -1) {
            starts[level] = starts[level + 1] + counts[level]
        }
        // `starts[l + 1]` clouds are deeper than `l`: where those of depth `l` begin.
        var order = [UInt32](repeating: 0, count: starts[0])
        var next = Array(starts.dropFirst())
        for (index, depth) in depths.enumerated() where depth != 255 {
            let level = min(Int(depth), cap)
            let laid = max(level - volumeLevels, 0)
            order[next[Int(depth)]] = UInt32(index) | UInt32(level) << 24 | UInt32(laid) << 28
            next[Int(depth)] += 1
        }
        let drawn = (0...levels).map { $0 <= cap ? starts[$0] : 0 }
        let laid = (0...levels).map { level in
            level == 0 ? starts[0] : (level + volumeLevels <= cap ? starts[level + volumeLevels] : 0)
        }
        return View(order: order, drawn: drawn, laid: laid)
    }
}

extension SIMD4 where Scalar == Float {
    fileprivate var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
