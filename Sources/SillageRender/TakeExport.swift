import CoreGraphics
import Foundation
import Metal
import SillageCore
import simd

/// Draws a take with a look file into a video, frame by frame and as fast as the GPU goes,
/// at any size and frame rate. The camera is replayed from the first captured frame as the
/// look grid replays it, so the same frame of both is the same picture.
public final class TakeExport {
    public struct Report: Sendable {
        public var frames: Int
        public var seconds: Double
        public var framesPerSecond: Int

        /// The overlay's captions and what it could not do, for the log.
        public var overlay: [String] = []
        /// What the look measured and drew with when it takes its exposure from the frames (#340).
        public var exposure: ClipExposure?
        /// What a flight's frames took from inside a galaxy (#297).
        public var inside: InsideReport?

        public var renderedPerSecond: Double { Double(frames) / max(seconds, 1e-9) }
        public var speed: Double { renderedPerSecond / Double(max(framesPerSecond, 1)) }
    }

    /// What the frames of a flight took of the inside of a galaxy (#297), for the log.
    public struct InsideReport: Sendable, Equatable {
        /// The nearest the eye came to matter, in kiloparsecs (`Nearness`).
        public var nearest = Float.infinity
        /// The deepest trim the automatic exposure took, in stops.
        public var deepestTrim = 0.0
        /// The most renders a frame was averaged from, and all the renders drawn.
        public var mostRenders = 1
        public var renders = 0
        /// The most point stars a frame drew.
        public var mostStars = 0
        /// Within a kiloparsec of matter: the most the eye moved between two frames, in parsecs,
        /// and the fastest the take's time ran, against the speed it was captured at.
        public var fastestNear = 0.0
        public var fastestTimeNear = 0.0
        /// The share of the nearness the eye covers each second on each run paced by it (#406).
        public var paces: [Double] = []

        public var summary: String {
            let near =
                nearest.isFinite
                ? (nearest < 1
                    ? String(format: "%.0f pc", nearest * 1000) : String(format: "%.1f kpc", nearest))
                : "nothing"
            var text = "nearest matter \(near) from the eye"
            text += String(format: ", exposure down by up to %.1f stops", deepestTrim)
            if mostStars > 0 {
                text += String(format: ", up to %.1f M point stars a render", Double(mostStars) / 1e6)
            }
            if mostRenders > 1 { text += ", up to \(mostRenders) renders a frame (\(renders) in all)" }
            if fastestNear > 0 {
                text += String(
                    format: "; within 1 kpc of matter the eye moves up to %.1f pc a frame", fastestNear)
            }
            if !paces.isEmpty {
                let shares = paces.map { String(format: "%.2f", $0) }.joined(separator: ", ")
                text += "; paced at \(shares) of the nearness a second"
            }
            // Past a hundredth of its speed the nearest stars dart from their own motions.
            if fastestTimeNear > 0.0125 {
                text += String(
                    format: " and time runs at up to 1/%.0f of the take's speed: the nearest stars will dart",
                    1 / fastestTimeNear)
            }
            return text
        }
    }

    public let take: RecordingFile.Loaded
    /// Where the camera, the painted arms, the time and the exposure are read: `take` itself,
    /// or another take of the same run, the massive one a full pass is framed on (#239).
    public let framing: RecordingFile.Loaded
    public let look: LookFile
    /// Written over every frame after the post-processing (#317); nil draws the picture alone.
    public var overlay: OverlayRequest?
    /// The rate the run was captured at, which decides how long the take plays.
    public let capturedRate: Int
    /// From the video's time to the take's (#305): one captured frame per played one unless
    /// given.
    public let track: TimeTrack
    /// A camera path of its own (#295), over its own time track; nil follows the look's plan.
    public let flight: FlightFile?
    /// Where the take's frames stand in the framing take's run when the take holds only some
    /// of its moments, key frames or an extract (#379); nil when it holds them all.
    public let held: HeldFrames?
    private let device: MTLDevice
    private let positions: MTLBuffer
    private let expander: SnapshotExpander
    private let smoothing: SmoothingField
    private let stream: SnapshotStream
    /// The captured position `positions` holds, and the smoothing drawn from it: a frame at the
    /// same moment of the take, as a freeze or a slow track gives, draws from them again.
    private var expanded: Double?
    /// How many times the take was expanded, for the tests.
    private(set) var expansions = 0
    /// The exposure the last frames drawn were held to, when the look measures its own (#340).
    public private(set) var exposure: ClipExposure?
    /// The kernel lengths a flight's frames are drawn with (#297).
    private let eased: EasedSmoothing?
    /// The captured frame whose lengths `eased` holds for every frame, when the flight asks.
    private let lengthsHeld: Double?
    /// What the frames of the flight last drawn took of the inside of a galaxy.
    public private(set) var inside: InsideReport?
    /// The take's dust clouds (#583), for a look with `dustClouds`: given by whoever knows where
    /// the take's `clouds` folder is. Without them such a look is drawn with the grains' dust.
    public var clouds: DustClouds?
    /// The most clumps of them a render drew.
    public private(set) var mostClumps = 0
    /// The take's young stars' groups (#589), for a flight with `starGroups`: given by whoever
    /// knows where the take's `groups` folder is. Such a flight without them is refused.
    public var groups: StarGroups?
    /// The most young stars a render gathered in their groups.
    public private(set) var mostGathered = 0
    /// The take's globular clusters (#591), chosen once for a flight with `globulars`.
    public let globulars: [DrawnParticle]
    /// The most open clusters, and globular ones, a render drew.
    public private(set) var mostClusters = 0
    public private(set) var mostGlobulars = 0
    /// The frame of a video drawn before this one, for the speeds the report gives.
    private var before: (played: Double, captured: Double, eye: SIMD3<Float>)?
    /// When the knots that light HII regions formed, in megayears, sorted; and the take's usual
    /// count of them alive at once (#543), made on the first frame that asks.
    private var knotBirths: [Double]?
    private var usualYoung = 0.0

    public enum Failure: Error, CustomStringConvertible, Equatable {
        case trackForAnotherTake(track: Int, take: Int)
        case flightAndTrack
        case holeFlight
        case heldWithoutFlight(String)

        public var description: String {
            switch self {
            case .trackForAnotherTake(let track, let take):
                "a time track of \(track) captured frames for a take of \(take)"
            case .flightAndTrack: "a flight keeps its own time: it takes no other track"
            case .holeFlight: "a flight that gives the hole's time is for a black hole close up"
            case .heldWithoutFlight(let held):
                "the take holds only \(held) of its framing take's run: it is drawn along a flight (--flight)"
            }
        }
    }

    public init(
        take: RecordingFile.Loaded, look: LookFile, capturedRate: Int, device: MTLDevice? = nil,
        framing: RecordingFile.Loaded? = nil, track: TimeTrack? = nil, flight: FlightFile? = nil
    ) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else {
            throw RenderError.noDevice
        }
        self.take = take
        self.framing = framing ?? take
        self.look = look
        self.capturedRate = max(capturedRate, 1)
        // A take whose frames are not its framing take's holds some moments of that run: it is
        // played in the framing take's frames, and each frame drawn is placed among its own.
        var held: HeldFrames?
        if let framing, framing.recording !== take.recording,
            framing.recording.capturedFrames != take.recording.capturedFrames
        {
            held = try HeldFrames(
                times: take.recording.frames.map { Double($0.time) * Physics.megayearsPerTimeUnit },
                megayears: TimeTrack.megayears(of: framing.recording), interval: framing.recording.interval)
        }
        self.held = held
        // The captured frame whose kernel lengths every frame of the flight draws with (#510).
        if held == nil, let myr = flight?.inside?.heldLengths {
            lengthsHeld = try TimeTrack.position(
                of: Double(myr), in: TimeTrack.megayears(of: take.recording)
            ).rounded()
        } else {
            lengthsHeld = nil
        }
        let frames = (held != nil ? framing ?? take : take).recording.capturedFrames
        self.flight = flight
        globulars = Globulars.choose(take: take, inside: flight?.inside)
        if flight != nil, track != nil { throw Failure.flightAndTrack }
        if flight?.isBlackHole == true { throw Failure.holeFlight }
        if let held, flight == nil { throw Failure.heldWithoutFlight(held.description) }
        let track =
            try flight?.timeTrack(
                megayears: TimeTrack.megayears(of: (framing ?? take).recording),
                capturedRate: self.capturedRate)
            ?? track
        if let track, track.capturedFrames != frames || track.capturedRate != self.capturedRate {
            throw Failure.trackForAnotherTake(track: track.capturedFrames, take: frames)
        }
        self.track =
            try track ?? TimeTrack(capturedFrames: frames, capturedRate: self.capturedRate)
        // The whole flight, before anything is drawn: a time that leaves the frames held is
        // refused with what is there.
        if let held {
            for frame in self.track.frames(framesPerSecond: Self.heldCheckRate, start: 0, duration: nil) {
                _ = try held.place(atCaptured: frame.captured)
            }
        }
        self.device = device
        let count = take.recording.particleCount
        guard
            let positions = device.makeBuffer(
                length: count * MemoryLayout<SIMD3<Float>>.stride, options: .storageModeShared),
            let stream = SnapshotStream(device: device, recording: take.recording)
        else { throw RenderError.noDevice }
        self.positions = positions
        self.stream = stream
        expander = try SnapshotExpander(device: device, recording: take.recording)
        smoothing = try SmoothingField(device: device, particleCount: count)
        eased = try flight.map { _ in try EasedSmoothing(device: device, particleCount: count) }
    }

    /// Frames of the video's time checked against the frames held, a second.
    static let heldCheckRate = 120

    public var capturedFrames: Int { take.recording.capturedFrames }

    /// The take's positions at captured position `position` of the run, into `buffer`. A take of
    /// some moments places it among its own frames, leaning only on the run it falls in.
    private func expand(atCaptured position: Double, into buffer: MTLBuffer) throws -> Bool {
        let recording = take.recording
        if let held {
            let place = try held.place(atCaptured: position)
            guard let blend = recording.blend(atStored: place.stored, within: place.run) else { return false }
            return expander.expand(blend, of: recording, through: stream, into: buffer)
        }
        guard let blend = recording.blend(atCaptured: position) else { return false }
        return expander.expand(blend, of: recording, through: stream, into: buffer)
    }
    public var gpuName: String { device.name }
    public var takeSeconds: Double { Double(capturedFrames - 1) / Double(capturedRate) }
    /// The whole take's video along the track.
    public var videoSeconds: Double { track.seconds }

    /// Captured positions, fractional between captured frames, of every frame a video at
    /// `framesPerSecond` shows from `start` for `duration` seconds of video, cut at the end of
    /// the take.
    public func positions(framesPerSecond: Int, start: Double, duration: Double?) -> [Double] {
        videoFrames(framesPerSecond: framesPerSecond, start: start, duration: duration).map(\.captured)
    }

    /// The same frames, each with its moment in the video's time as well.
    public func videoFrames(framesPerSecond: Int, start: Double, duration: Double?) -> [TimeTrack.Frame] {
        track.frames(framesPerSecond: framesPerSecond, start: start, duration: duration)
    }

    /// `stills` are frames of the video, counted from its first, handed to `still` exactly as
    /// the encoder takes them. `dumps` are frames of the video too: once drawn, `dump` is handed
    /// what their particle passes left and drew from (#276).
    public func write(
        to url: URL, width: Int, height: Int, framesPerSecond: Int, start: Double = 0,
        duration: Double? = nil, codec: VideoCodec = .hevc, bitsPerSecond: Int? = nil,
        quality: Double? = nil, metadata: VideoMetadata? = nil, stills: Set<Int> = [],
        still: @escaping (_ frame: Int, _ image: CGImage) throws -> Void = { _, _ in },
        dumps: Set<Int> = [],
        dump: (_ frame: Int, _ capture: RenderTargetManifest.Capture) throws -> Void = { _, _ in },
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> Report {
        let wanted = videoFrames(framesPerSecond: framesPerSecond, start: start, duration: duration)
        let renderer = try makeRenderer(width: width, height: height)
        let cameras = try makeCameras(width: width, height: height)
        let plan = try overlayPlan(
            at: wanted, framesPerSecond: framesPerSecond, width: width, height: height, start: start)
        let painter = OverlayPainter()
        let scale = try measureExposure(wanted, width: width, height: height)
        let trims = try measureTrims(cameras, exposure: scale, width: width, height: height)
        let writer = try VideoWriter(
            width: width, height: height, framesPerSecond: Int32(framesPerSecond), codec: codec,
            bitsPerSecond: bitsPerSecond, quality: quality, metadata: metadata, to: url)
        let started = Date()
        let interval = 1 / Double(max(framesPerSecond, 1))
        for (index, frame) in wanted.enumerated() {
            let (shot, views) = try prepare(
                renderer, at: frame, cameras: cameras, exposure: scale, trims: trims, interval: interval)
            try writer.append(
                on: device,
                drawing: { target, buffer in
                    renderer.encode(cameras: views, into: buffer, present: target)
                },
                over: plan.map { plan in { painter.draw(plan.frames[index], into: $0) } },
                read: stills.contains(index)
                    ? { pixels in if let image = PNGWriter.image(bgra: pixels) { try still(index, image) } }
                    : nil)
            if dumps.contains(index), let capture = capture(renderer, at: frame, shot, cameras.plan) {
                try dump(index, capture)
            }
            try noteInside(renderer)
            progress(index + 1, wanted.count)
        }
        try writer.finish()
        return Report(
            frames: wanted.count, seconds: Date().timeIntervalSince(started),
            framesPerSecond: framesPerSecond,
            overlay: plan?.summary(framesPerSecond: framesPerSecond) ?? [], exposure: exposure,
            inside: inside)
    }

    /// The overlay of a video showing `positions`, laid out for every frame before the first is
    /// drawn; nil when none is asked. A flight is one film: a piece of it drawn from `start`
    /// wears the words the whole flight's video wears there, the fades, the cues and the speed
    /// held as they were, so pieces drawn apart join (#593). A take's clip keeps its own words.
    public func overlayPlan(
        at frames: [TimeTrack.Frame], framesPerSecond: Int, width: Int, height: Int, start: Double = 0
    ) throws -> OverlayPlan? {
        guard let overlay, !overlay.overlay.isEmpty else { return nil }
        let cameras = try makeCameras(width: width, height: height)
        var laid = frames
        var first = 0
        if case .flight = cameras, start > 0 {
            let whole = videoFrames(framesPerSecond: framesPerSecond, start: 0, duration: nil)
            let skipped = Int((start * Double(framesPerSecond)).rounded())
            if skipped + frames.count <= whole.count { (laid, first) = (whole, skipped) }
        }
        let plan = OverlayPlan(
            overlay, take: framing, positions: laid.map(\.captured), framesPerSecond: framesPerSecond,
            cameras: laid.map { cameras.shot(at: $0).camera }, width: width, height: height)
        return laid.count == frames.count ? plan : plan.frames(first..<(first + frames.count))
    }

    /// Every frame a video at `framesPerSecond` would show, drawn as the video draws them and
    /// read back as RGBA, for the animations that are not written through the encoder.
    public func frames(
        width: Int, height: Int, framesPerSecond: Int, start: Double = 0,
        duration: Double? = nil, progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> [[UInt8]] {
        let wanted = videoFrames(framesPerSecond: framesPerSecond, start: start, duration: duration)
        let renderer = try makeRenderer(width: width, height: height)
        let cameras = try makeCameras(width: width, height: height)
        let plan = try overlayPlan(
            at: wanted, framesPerSecond: framesPerSecond, width: width, height: height, start: start)
        let painter = OverlayPainter()
        let scale = try measureExposure(wanted, width: width, height: height)
        let trims = try measureTrims(cameras, exposure: scale, width: width, height: height)
        let interval = 1 / Double(max(framesPerSecond, 1))
        return try wanted.enumerated().map { index, frame in
            let (_, views) = try prepare(
                renderer, at: frame, cameras: cameras, exposure: scale, trims: trims, interval: interval)
            defer { progress(index + 1, wanted.count) }
            var pixels = renderer.render(cameras: views)
            try noteInside(renderer)
            if let plan {
                painter.draw(plan.frames[index], intoRGBA: &pixels, width: width, height: height)
            }
            return pixels
        }
    }

    public struct PreviewReport: Sendable {
        public var width: Int
        public var height: Int
        public var framesPerSecond: Int
        public var frames: Int
        public var bytes: Int
        public var seconds: Double
        /// Every size tried, the last one kept.
        public var attempts: [(width: Int, framesPerSecond: Int, bytes: Int)]
    }

    /// The smallest a preview gets while looking for a size under `maximumBytes`: below
    /// these the tails turn to a few pixels and the motion to steps.
    public static let previewFloor = (width: 320, framesPerSecond: 10)

    /// A looping animation of the take. Over `maximumBytes`, the width comes down first, to
    /// `previewFloor`, then the frame rate, each frame rendered again at the new size.
    public func writePreview(
        to url: URL, format: AnimatedImage.Format, width: Int, height: Int,
        framesPerSecond: Int, start: Double = 0, duration: Double? = nil,
        maximumBytes: Int? = nil, quality: Int = 80,
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> PreviewReport {
        let started = Date()
        let aspect = Double(height) / Double(width)
        var (currentWidth, rate) = (width, framesPerSecond)
        var attempts: [(width: Int, framesPerSecond: Int, bytes: Int)] = []
        while true {
            let currentHeight = max(Int((Double(currentWidth) * aspect).rounded()), 1)
            let frames = try self.frames(
                width: currentWidth, height: currentHeight, framesPerSecond: rate, start: start,
                duration: duration, progress: progress)
            try AnimatedImage.write(
                frames, width: currentWidth, height: currentHeight, framesPerSecond: rate,
                format: format, quality: quality, to: url)
            // Not through the URL's resource values, which keep the first size read.
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            attempts.append((currentWidth, rate, bytes))
            guard let maximumBytes, bytes > maximumBytes,
                let next = Self.smaller(
                    width: currentWidth, framesPerSecond: rate,
                    ratio: Double(maximumBytes) / Double(bytes))
            else {
                return PreviewReport(
                    width: currentWidth, height: currentHeight, framesPerSecond: rate,
                    frames: frames.count, bytes: bytes,
                    seconds: Date().timeIntervalSince(started), attempts: attempts)
            }
            (currentWidth, rate) = next
        }
    }

    /// The next size to try when a preview is `1 / ratio` times too big. The bytes go about
    /// as the pixels times the frames, aimed a little under, so most land in one more try.
    static func smaller(width: Int, framesPerSecond: Int, ratio: Double) -> (Int, Int)? {
        let floor = previewFloor
        if width > floor.width {
            return (max(Int(Double(width) * (ratio * 0.9).squareRoot()), floor.width), framesPerSecond)
        }
        if framesPerSecond > floor.framesPerSecond {
            return (width, max(Int(Double(framesPerSecond) * ratio * 0.9), floor.framesPerSecond))
        }
        return nil
    }

    /// The pictures' side of the visual pace (#309): the take drawn small with the export's
    /// camera at moments `spacingMyr` apart, and the change of the log luminance between each
    /// drawing and the next (`VisualPace.change`). `changes[i]` lies between `times[i]` and
    /// `times[i + 1]`. The cameras move on the track's time, so this is meant for an export
    /// without one.
    public func visualChanges(
        width: Int, height: Int, spacingMyr: Double = 1, only: ClosedRange<Double>? = nil,
        drawing: (_ megayears: Double, _ rgba: [UInt8]) throws -> Void = { _, _ in },
        progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> (times: [Double], changes: [VisualPace.Change]) {
        let megayears = TimeTrack.megayears(of: take.recording)
        guard let first = megayears.first, let last = megayears.last, spacingMyr > 0 else {
            return ([], [])
        }
        let times = Array(stride(from: first, through: last, by: spacingMyr)).filter {
            only?.contains($0) ?? true
        }
        let renderer = try makeRenderer(width: width, height: height)
        let replay = makeReplay(width: width, height: height)
        var changes: [VisualPace.Change] = []
        var previous: [UInt8]?
        for (index, time) in times.enumerated() {
            let position = try TimeTrack.position(of: time, in: megayears)
            let (shot, _) = try prepare(
                renderer, at: Self.untracked(position), cameras: .replay(replay), exposure: nil)
            let pixels = renderer.render(camera: shot.camera)
            try drawing(time, pixels)
            if let previous { changes.append(VisualPace.change(previous, pixels)) }
            previous = pixels
            progress(index + 1, times.count)
        }
        return (times, changes)
    }

    /// One frame as the export draws it, read back as RGBA. Captured and played are one
    /// without a track.
    func still(atCaptured frame: Int, width: Int, height: Int) throws -> [UInt8] {
        let renderer = try makeRenderer(width: width, height: height)
        let scale = try measureExposure([Self.untracked(frame)], width: width, height: height)
        let (shot, _) = try prepare(
            renderer, at: Self.untracked(frame), cameras: .replay(makeReplay(width: width, height: height)),
            exposure: scale)
        return renderer.render(camera: shot.camera)
    }

    /// One frame as the export draws it, and what its particle passes left and drew from (#276).
    func targets(atCaptured frame: Int, width: Int, height: Int) throws -> (
        pixels: [UInt8], capture: RenderTargetManifest.Capture
    ) {
        let renderer = try makeRenderer(width: width, height: height)
        let replay = makeReplay(width: width, height: height)
        let scale = try measureExposure([Self.untracked(frame)], width: width, height: height)
        let (shot, _) = try prepare(
            renderer, at: Self.untracked(frame), cameras: .replay(replay), exposure: scale)
        let pixels = renderer.render(camera: shot.camera)
        guard let capture = capture(renderer, at: Self.untracked(frame), shot, replay.plan) else {
            throw RenderError.textureAllocation
        }
        return (pixels, capture)
    }

    private static func untracked(_ frame: Int) -> TimeTrack.Frame {
        untracked(Double(frame))
    }

    private static func untracked(_ frame: Double) -> TimeTrack.Frame {
        TimeTrack.Frame(played: frame, captured: frame)
    }

    /// What the frame `renderer` has just drawn at `frame` left in its targets.
    private func capture(
        _ renderer: Renderer, at frame: TimeTrack.Frame, _ shot: ShotReplay.Shot, _ plan: ShotPlan?
    ) -> RenderTargetManifest.Capture? {
        renderer.particleTargets().map {
            RenderTargetManifest.Capture(
                captured: frame.captured, time: renderer.time,
                shot: plan?.shot(atCaptured: frame.played)?.subject.description,
                camera: shot.camera, targets: $0)
        }
    }

    /// The shot each of `positions`, in the order a video plays them, is drawn through at
    /// `width` by `height`: what a canvas showing the export's framing is checked against.
    public func shots(atCaptured positions: [Double], width: Int, height: Int) -> [ShotReplay.Shot] {
        let replay = makeReplay(width: width, height: height)
        return positions.map { replay.shot(atCaptured: $0) }
    }

    func makeReplay(width: Int, height: Int) -> ShotReplay {
        TakeFraming.replay(
            look: look, framing: framing, capturedRate: capturedRate, width: width, height: height,
            track: track)
    }

    /// Where every frame's camera comes from: the look's plan, or a flight.
    enum Cameras {
        case replay(ShotReplay)
        case flight(Flight, look: RenderLook, capturedRate: Int)

        func shot(at frame: TimeTrack.Frame) -> ShotReplay.Shot {
            switch self {
            case .replay(let replay): replay.shot(atPlayed: frame.played)
            case .flight(let flight, let look, let rate):
                flight.shot(atSeconds: frame.played / Double(rate), look: look)
            }
        }

        var plan: ShotPlan? {
            if case .replay(let replay) = self { replay.plan } else { nil }
        }
    }

    func makeCameras(width: Int, height: Int) throws -> Cameras {
        guard let flight = try makeFlight(width: width, height: height) else {
            return .replay(makeReplay(width: width, height: height))
        }
        return .flight(flight, look: look.look, capturedRate: capturedRate)
    }

    /// The flight resolved for frames of `width` by `height`, its `look` keys on the camera the
    /// export draws without it.
    public func makeFlight(width: Int, height: Int) throws -> Flight? {
        guard let flight else { return nil }
        var replay: ShotReplay?
        return try Flight(
            flight, take: FlightTake(take: framing, capturedRate: capturedRate),
            look: { [look, framing, capturedRate] position in
                let cameras =
                    replay
                    ?? TakeFraming.replay(
                        look: look, framing: framing, capturedRate: capturedRate, width: width, height: height
                    )
                replay = cameras
                return cameras.shot(atCaptured: position).camera
            })
    }

    /// The frame at every key of the flight, or at `moments` (its seconds), as RGBA: a flight
    /// seen in seconds, nothing encoded.
    /// Each is one render at its own exposure, with the time the GPU took to draw it.
    public func flightKeys(width: Int, height: Int, at moments: [Double]? = nil) throws -> [(
        seconds: Double, rgba: [UInt8], milliseconds: Double
    )] {
        guard let flight = try makeFlight(width: width, height: height) else { return [] }
        let renderer = try makeRenderer(width: width, height: height)
        let cameras = Cameras.flight(flight, look: look.look, capturedRate: capturedRate)
        let rate = Double(capturedRate)
        let moments = moments?.map { min(max($0, 0), flight.seconds) } ?? flight.keySeconds
        let frames = moments.map { seconds in
            TimeTrack.Frame(played: seconds * rate, captured: flight.captured(atSeconds: seconds))
        }
        let scale = try measureExposure(frames, width: width, height: height)
        let target = try trimTarget(renderer, cameras, exposure: scale)
        let spans = flight.lookSpans
        return try zip(moments, frames).map { seconds, frame in
            let (shot, _) = try prepare(renderer, at: frame, cameras: cameras, exposure: scale)
            // A still has no moments around it to ease its exposure over: it takes its own.
            let stops =
                spans.contains { $0.contains(seconds) }
                ? 0 : solveTrim(renderer, shot, exposure: scale, target: target, guess: 0)
            renderer.apply(Self.exposed(shot.look, stops: stops, scale))
            let pixels = renderer.render(camera: shot.camera)
            try noteInside(renderer, stops: stops)
            return (seconds, pixels, renderer.lastGPUTime * 1000)
        }
    }

    /// The frame `CUDATakeStills.flightStill` draws (#369): a moment of the flight at its own
    /// exposure, averaged from the renders of a frame `interval` seconds long, with the grain of
    /// the video's frame `index`. As RGBA.
    public func flightStill(
        atSeconds seconds: Double, frame index: Int, interval: Double, width: Int, height: Int
    ) throws -> [UInt8] {
        guard let flight = try makeFlight(width: width, height: height) else {
            throw RenderError.unsupported("a flight still without a flight")
        }
        let renderer = try makeRenderer(width: width, height: height)
        let cameras = Cameras.flight(flight, look: look.look, capturedRate: capturedRate)
        let frame = TimeTrack.Frame(
            played: seconds * Double(capturedRate), captured: flight.captured(atSeconds: seconds))
        let scale = try measureExposure([frame], width: width, height: height)
        let target = try trimTarget(renderer, cameras, exposure: scale)
        let (shot, views) = try prepare(
            renderer, at: frame, cameras: cameras, exposure: scale, interval: interval)
        let stops =
            target > 0 && !flight.lookSpans.contains(where: { $0.contains(seconds) })
            ? solveTrim(renderer, shot, exposure: scale, target: target, guess: 0) : 0
        renderer.apply(Self.exposed(shot.look, stops: stops, scale))
        renderer.setGrain(frame: index)
        let pixels = renderer.render(cameras: views)
        try noteInside(renderer, stops: stops)
        return pixels
    }

    /// Seconds of video between the moments a flight's automatic exposure is solved at.
    static let trimStep = 0.25

    /// The automatic exposure of a flight (#297): the trim that holds the frame under the
    /// settings' mean luminance, solved along the whole flight, whatever part of it is drawn, by a
    /// renderer of its own, and eased. Nil without a flight, or with the exposure turned off.
    func measureTrims(_ cameras: Cameras, exposure: ExposureScale?, width: Int, height: Int) throws
        -> InsideExposure.Track?
    {
        inside = nil
        before = nil
        guard case .flight(let flight, _, let rate) = cameras else { return nil }
        inside = InsideReport(paces: flight.pacings.map(\.share))
        guard flight.inside.exposure > 0 else { return nil }
        let renderer = try makeRenderer(width: width, height: height)
        let target = try trimTarget(renderer, cameras, exposure: exposure)
        let spans = flight.lookSpans
        var stops: [Double] = []
        for seconds in InsideExposure.Track.moments(seconds: flight.seconds, step: Self.trimStep) {
            guard !spans.contains(where: { $0.contains(seconds) }) else {
                stops.append(0)
                continue
            }
            let frame = TimeTrack.Frame(
                played: seconds * Double(rate), captured: flight.captured(atSeconds: seconds))
            let (shot, _) = try prepare(renderer, at: frame, cameras: cameras, exposure: exposure)
            stops.append(
                solveTrim(renderer, shot, exposure: exposure, target: target, guess: stops.last ?? 0))
        }
        return InsideExposure.Track(
            step: Self.trimStep, stops: stops, ease: flight.inside.exposureEase, still: spans)
    }

    /// The mean luminance a flight's frames are held under: the settings', or the brightest of
    /// the frames at its look keys when that is more, since the photograph is exposed as the
    /// export exposes it. 0 with the automatic exposure off.
    private func trimTarget(_ renderer: Renderer, _ cameras: Cameras, exposure: ExposureScale?) throws
        -> Float
    {
        guard case .flight(let flight, _, let rate) = cameras, flight.inside.exposure > 0 else { return 0 }
        var target = Double(flight.inside.exposure)
        for seconds in flight.file.keys.filter({ $0.look == true }).map(\.at) {
            let frame = TimeTrack.Frame(
                played: seconds * Double(rate), captured: flight.captured(atSeconds: seconds))
            let (shot, _) = try prepare(renderer, at: frame, cameras: cameras, exposure: exposure)
            target = max(target, InsideExposure.meanLuminance(rgba: renderer.render(camera: shot.camera)))
        }
        return Float(target)
    }

    private func solveTrim(
        _ renderer: Renderer, _ shot: ShotReplay.Shot, exposure: ExposureScale?, target: Float,
        guess: Double
    ) -> Double {
        InsideExposure.solve(target: Double(target), guess: guess) { stops in
            renderer.apply(Self.exposed(shot.look, stops: stops, exposure))
            return InsideExposure.meanLuminance(rgba: renderer.render(camera: shot.camera))
        }
    }

    private static func exposed(_ look: RenderLook, stops: Double, _ exposure: ExposureScale?)
        -> RenderLook
    {
        let trimmed = InsideExposure.trimmed(look, stops: stops)
        return exposure?.applied(to: trimmed) ?? trimmed
    }

    /// Keeps what the frame `renderer` has just drawn took of the inside of a galaxy, and
    /// refuses a flight this machine cannot draw it for.
    private func noteInside(_ renderer: Renderer, stops: Double? = nil) throws {
        if renderer.bubbles != nil, let failure = renderer.cloudsFailure ?? renderer.volumeFailure {
            throw RenderError.unsupported("dustBubbles: \(failure)")
        }
        mostClumps = max(mostClumps, renderer.cloudsDrawn)
        mostGathered = max(mostGathered, renderer.groupsDrawn)
        mostClusters = max(mostClusters, renderer.clustersDrawn)
        mostGlobulars = max(mostGlobulars, renderer.globularsDrawn)
        guard let frame = renderer.inside else { return }
        if let failure = renderer.insideFailure {
            throw RenderError.unsupported("the inside of a galaxy: \(failure)")
        }
        var report = inside ?? InsideReport()
        report.nearest = min(report.nearest, frame.nearness)
        report.mostStars = max(report.mostStars, renderer.starsDrawn)
        if let stops { report.deepestTrim = max(report.deepestTrim, stops) }
        inside = report
    }

    private func makeRenderer(width: Int, height: Int) throws -> Renderer {
        let renderer = try Renderer(
            device: device, particles: take.particles,
            settings: look.renderSettings(width: width, height: height),
            externalPositions: positions)
        renderer.setSmoothing(eased?.buffer ?? smoothing.buffer)
        renderer.clouds = clouds
        if look.look.dustBubbles > 0, !renderer.settings.plain {
            guard clouds != nil, look.look.dustClouds > 0,
                DustVolume.layers(look: look.look.dustVolume, inside: flight?.inside) > 0
            else { throw RenderError.unsupported("dustBubbles needs dustClouds and a dustVolume") }
            renderer.bubbles = DustBubbles(take)
        }
        renderer.groups = groups
        renderer.globulars = globulars
        if framing.recording !== take.recording {
            renderer.luminosityNormalisation = Renderer.luminosityNormalisation(
                formation: framing.particles.formation)
        }
        return renderer
    }

    /// One exposure for `frames`, measured on a few of them by a renderer of its own, so the
    /// grain of the one that draws them is not moved on. Nil when the look keeps its own.
    func measureExposure(_ frames: [TimeTrack.Frame], width: Int, height: Int) throws
        -> ExposureScale?
    {
        exposure = nil
        guard let target = look.exposure, !frames.isEmpty else { return nil }
        let renderer = try makeRenderer(width: width, height: height)
        let cameras = try makeCameras(width: width, height: height)
        var frames = frames
        // A flight is exposed as the photograph it leaves from (#297): on its look keys, or on
        // its first frame when it has none, whatever part of it is drawn. Measured over the
        // whole of it, the inside of a disk would darken the photograph.
        if case .flight(let flight, _, let rate) = cameras {
            let keys = flight.file.keys.filter { $0.look == true }.map(\.at)
            frames = (keys.isEmpty ? [0] : keys).map { seconds in
                TimeTrack.Frame(
                    played: seconds * Double(rate), captured: flight.captured(atSeconds: seconds))
            }
        }
        var samples: [ClipExposure.Sample] = []
        for index in ClipExposure.samples(of: frames.count) {
            let (shot, _) = try prepare(renderer, at: frames[index], cameras: cameras, exposure: nil)
            let solved = ExposureSolver.solve(
                target: target, stretches: shot.look.stretch > 0,
                draw: { scale in
                    renderer.apply(scale.applied(to: shot.look))
                    return ExposureMeter.read(
                        rgba: renderer.render(camera: shot.camera), width: width, height: height)
                })
            if let solved { samples.append(.init(captured: frames[index].captured, solution: solved)) }
        }
        guard !samples.isEmpty else { return nil }
        exposure = ClipExposure(scale: ExposureSolver.held(samples.map(\.solution)), samples: samples)
        return exposure?.scale
    }

    /// The shot of a frame, its look as drawn, and the cameras its renders go through: one, or
    /// the several a flight's frame is averaged from when `interval`, the seconds between two
    /// frames, is given (#297). `trims` is the flight's automatic exposure.
    private func prepare(
        _ renderer: Renderer, at frame: TimeTrack.Frame, cameras: Cameras, exposure: ExposureScale?,
        trims: InsideExposure.Track? = nil, interval: Double = 0
    ) throws -> (shot: ShotReplay.Shot, cameras: [Camera]) {
        if expanded != frame.captured {
            let recording = take.recording
            expanded = nil
            guard try expand(atCaptured: frame.captured, into: positions) else {
                throw RecordingFile.Failure.truncated
            }
            if let eased {
                // In the take's own frames: a take of some moments eases its lengths between
                // its frames, as a whole take does between its captured ones.
                let place = try held?.place(atCaptured: frame.captured)
                let kept = eased.update(
                    at: place?.stored ?? frame.captured, last: recording.capturedFrames - 1,
                    positions: positions, holding: lengthsHeld
                ) { [expander, stream] position, buffer in
                    let blend =
                        place.map { recording.blend(atStored: position, within: $0.run) }
                        ?? recording.blend(atCaptured: position)
                    return blend.map { expander.expand($0, of: recording, through: stream, into: buffer) }
                        ?? false
                }
                guard kept else { throw RecordingFile.Failure.truncated }
            } else {
                // Every frame, as the look grid does: a field refreshed every few frames would
                // leave a still of the grid and the same frame here a kernel apart.
                smoothing.update(from: positions)
            }
            expanded = frame.captured
            expansions += 1
        }
        guard
            var shot = TakeFraming.prepare(
                renderer, look: look, shot: cameras.shot(at: frame), framing: framing, at: frame)
        else { throw RecordingFile.Failure.truncated }
        // The clouds of this moment, or the reason there are none, before anything is drawn.
        if clouds != nil { try renderer.checkClouds() }
        var views = [shot.camera]
        var stops = 0.0
        var paced = false
        renderer.inside = nil
        renderer.skyTurn = .zero
        if case .flight(let flight, _, let rate) = cameras {
            let seconds = frame.played / Double(rate)
            let drawn = take.particles.visibleCount > 0 ? take.particles.visibleCount : take.particles.count
            let points = UnsafeRawPointer(positions.contents())
            let settings = renderer.settings
            var within = InsideFrame(
                settings: flight.inside,
                nearness: Nearness.distance(from: shot.camera.eye, to: points, count: drawn),
                matter: MatterDepth.knots(
                    camera: shot.camera, aspectRatio: Float(settings.width) / Float(max(settings.height, 1)),
                    points: points, count: drawn,
                    dust: flight.inside.dustSlabs > 0
                        ? (take.particles.component, flight.inside.dustSlabs) : nil) ?? [],
                look: flight.look(atSeconds: seconds))
            // The depths the dust's volume spans, round the grains in the frame (#582).
            if DustVolume.layers(look: settings.dustVolume, inside: flight.inside) > 0 {
                within.volume =
                    DustVolume.span(
                        camera: shot.camera,
                        aspectRatio: Float(settings.width) / Float(max(settings.height, 1)),
                        points: points, count: drawn, components: take.particles.component) ?? []
            }
            renderer.inside = within
            // The groups of this moment, or the reason there are none, before anything is drawn.
            try renderer.checkGroups()
            if interval > 0 {
                views = flight.cameras(
                    atSeconds: seconds, interval: interval, frame: within, height: renderer.settings.height)
                let half = interval * flight.inside.shutter / 2
                renderer.skyTurn = SkyParams.turn(
                    from: flight.camera(atSeconds: max(seconds - half, 0)).camera,
                    to: flight.camera(atSeconds: min(seconds + half, flight.seconds)).camera)
            }
            stops = trims?.stops(atSeconds: seconds) ?? 0
            shot.look = InsideExposure.trimmed(shot.look, stops: stops)
            let crowded = Self.crowded(
                &shot.look, young: young(atCaptured: frame.captured, within: Double(look.look.nebulaMyr)),
                usual: usualYoung)
            paced = Self.paced(&shot.look, megayearsPerSecond: pace(of: flight, atSeconds: seconds))
            paced = Self.inside(&shot.look, nearness: Double(within.nearness)) || paced || crowded
            if interval > 0, var report = inside {
                report.deepestTrim = max(report.deepestTrim, stops)
                report.mostRenders = max(report.mostRenders, views.count - 1)
                report.renders += max(views.count - 1, 1)
                // Against the frame before, when it is the one before in the video.
                let step = interval * Double(rate)
                if let before, within.nearness < 1, abs(frame.played - before.played - step) < 1e-6 * step {
                    report.fastestNear = max(
                        report.fastestNear, Double(simd_length(shot.camera.eye - before.eye)) * 1000)
                    report.fastestTimeNear = max(
                        report.fastestTimeNear, abs(frame.captured - before.captured) / step)
                }
                before = (frame.played, frame.captured, shot.camera.eye)
                inside = report
            }
        }
        if exposure != nil || stops > 0 || paced {
            renderer.apply(exposure?.applied(to: shot.look) ?? shot.look)
        }
        return (shot, views)
    }

    /// Megayears of the take a second of the flight runs through at `seconds`, over the second
    /// around it (#543).
    func pace(of flight: Flight, atSeconds seconds: Double) -> Double {
        let megayears = TimeTrack.megayears(of: take.recording)
        guard megayears.count > 1 else { return 0 }
        func myr(_ at: Double) -> Double {
            let position = flight.captured(atSeconds: min(max(at, 0), flight.seconds))
            let low = min(max(Int(position.rounded(.down)), 0), megayears.count - 1)
            let high = min(low + 1, megayears.count - 1)
            let share = min(max(position - Double(low), 0), 1)
            return megayears[low] + (megayears[high] - megayears[low]) * share
        }
        let low = max(seconds - 0.5, 0)
        let high = min(seconds + 0.5, flight.seconds)
        guard high > low else { return 0 }
        return abs(myr(high) - myr(low)) / (high - low)
    }

    /// An HII region's light held for `nebulaSeconds` of video at least (#543): its life widened
    /// to the megayears the video runs through in that time and its light lowered by as much, the
    /// glow in the web's with it, so as many regions glow as before and none comes and goes in a
    /// few frames. True when it moved.
    static func paced(_ look: inout RenderLook, megayearsPerSecond: Double) -> Bool {
        guard look.nebulae > 0 || look.nebulaWeb > 0, look.nebulaSeconds > 0 else { return false }
        let lasting = Float(megayearsPerSecond) * look.nebulaSeconds
        guard lasting > look.nebulaMyr else { return false }
        let share = look.nebulaMyr / lasting
        look.nebulae *= share
        look.nebulaWeb *= share
        look.nebulaMyr = lasting
        return true
    }

    /// The HII regions' light lowered while more knots are young than the take usually has
    /// (#543): by (usual / young)^`nebulaCrowd`, the puffs, the web's glow and its ceiling alike,
    /// so a burst does not flood the bodies while a quiet moment keeps its regions. True when
    /// it moved.
    static func crowded(_ look: inout RenderLook, young: Double, usual: Double) -> Bool {
        guard look.nebulaCrowd > 0, usual > 0, young > usual else { return false }
        let share = Float(pow(usual / young, Double(look.nebulaCrowd)))
        look.nebulae *= share
        look.nebulaWeb *= share
        look.nebulaCeiling *= share
        return true
    }

    /// The HII regions' glow in the web is a picture of a disk seen whole: from inside one, its
    /// coarse targets draw it as blotches a kiloparsec wide, so it fades as the eye comes within
    /// three kiloparsecs of the matter and is gone under half of one (#543). The puffs stay.
    /// With `nebulaNear`, the puffs fade too, from that distance to a quarter of it, so a dive
    /// into a disk leaves its regions behind before it reaches them.
    static func inside(_ look: inout RenderLook, nearness: Double) -> Bool {
        let near = Double(look.nebulaNear)
        let (far, gone) = near > 0 ? (near, near / 4) : (3.0, 0.5)
        guard look.nebulaWeb > 0 || (near > 0 && look.nebulae > 0), nearness < far else { return false }
        let u = Float(min(max((nearness - gone) / (far - gone), 0), 1))
        let share = u * u * (3 - 2 * u)
        look.nebulaWeb *= share
        if near > 0 { look.nebulae *= share }
        return true
    }

    /// Knots formed in the `within` megayears before the take's moment at `captured`.
    func young(atCaptured captured: Double, within: Double) -> Double {
        guard look.look.nebulaCrowd > 0 else { return 0 }
        let megayears = TimeTrack.megayears(of: take.recording)
        guard megayears.count > 1 else { return 0 }
        if knotBirths == nil {
            let particles = take.particles
            var births: [Double] = []
            for index in 0..<particles.count {
                let kind = particles.component[index]
                let born = particles.formation[index]
                if kind == 1 || kind == 2, born > -1e8, born < 1e8 {
                    births.append(Double(born) * Physics.megayearsPerTimeUnit)
                }
            }
            births.sort()
            knotBirths = births
            let counts = megayears.map { Self.count(births, from: $0 - within, to: $0) }.sorted()
            usualYoung = counts[counts.count / 2]
        }
        let low = min(max(Int(captured.rounded(.down)), 0), megayears.count - 1)
        let high = min(low + 1, megayears.count - 1)
        let share = min(max(captured - Double(low), 0), 1)
        let now = megayears[low] + (megayears[high] - megayears[low]) * share
        return Self.count(knotBirths ?? [], from: now - within, to: now)
    }

    private static func count(_ sorted: [Double], from: Double, to: Double) -> Double {
        func first(_ value: Double) -> Int {
            var (low, high) = (0, sorted.count)
            while low < high {
                let middle = (low + high) / 2
                if sorted[middle] < value { low = middle + 1 } else { high = middle }
            }
            return low
        }
        return Double(first(to) - first(from))
    }
}
