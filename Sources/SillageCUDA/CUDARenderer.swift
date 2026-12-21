internal import CSillageCUDA
import Foundation
import SillageCore
import SillageRender

/// The renderer's particle passes on CUDA (#276): what `Renderer` draws with Metal's rasteriser
/// into its supersampled light and dust, before any post-processing. It executes the same frame
/// plan (`FramePlan`), from the same attributes (`ParticleAttributes`), through kernels that
/// call the shared functions of `Shaders`; the light and the dust accumulate as 64-bit fixed
/// point, so a frame drawn twice is the same to the bit. #277 turns the targets into a picture.
public final class CUDARenderer: FrameStyling {
    /// Light tracers drawn beside the massive particles (#238), from the solver's own buffers:
    /// a float4 a state, four words a motion of which the last is the tracer's, and the spacing
    /// records of the massive tree with the frame they are read in. Without the records every
    /// tracer is drawn with one spacing, as before there is a tree.
    public struct Tracers {
        public var states: CUDABuffer
        public var motions: CUDABuffer
        public var count: Int
        public var cells: CUDABuffer?
        public var treeFrame: CUDABuffer?
        public var depth: Int

        public init(
            states: CUDABuffer, motions: CUDABuffer, count: Int, cells: CUDABuffer? = nil,
            treeFrame: CUDABuffer? = nil, depth: Int = 0
        ) {
            self.states = states
            self.motions = motions
            self.count = count
            self.cells = cells
            self.treeFrame = treeFrame
            self.depth = depth
        }
    }

    public enum Target: Sendable {
        /// Four floats a pixel, rows from the top: the light and its coverage.
        case light
        /// Four floats a pixel: the dust of the four depth slabs.
        case dust
        /// A float a cell: the emitting particles counted there.
        case column
        /// Four floats a coarse pixel: the dust handed to the web, and the galaxies' tags.
        case carrier, tags
    }

    public let context: CUDAContext
    public private(set) var settings: RenderSettings
    /// Strength multiplier on the density wave, 0 to disable it.
    public var armPersistence: Float = 1
    /// Simulated time of the frame being drawn, in code units.
    public var time: Float = 0
    /// Master fade, 1 for the picture and 0 for black, as `Renderer.fade`.
    public var fade: Float = 1
    /// Where the film grain stands in a run of frames: each picture moves it on.
    var grain = FrameGrain()
    private var post: CUDAPost?
    /// One over the mean light per unit mass across the scene: `Renderer.luminosityNormalisation`.
    public var luminosityNormalisation: Float
    public let drawnCount: Int
    /// The buffer holding the massive particles' positions, 16 bytes each from `positionOffset`.
    public let positions: CUDABuffer
    public let positionOffset: Int
    /// Positions laid out as `positions` that the next pictures are drawn from in its place: a
    /// full pass's copy drifted between two steps (#310).
    public var drawnPositions: CUDABuffer?
    /// Pixels of a splat's square past which it is set aside and drawn a block of threads, the
    /// second way for large splats; 0 draws every splat from its particle's thread.
    public var largeSplatPixels = 0 {
        didSet { largeSplatPixels = largeCapacity > 0 ? max(largeSplatPixels, 0) : 0 }
    }
    /// Accumulates as Metal's half float targets do in place of fixed point, to measure what
    /// they lose of the faint light (#283): the result depends on the order the threads run
    /// in, and `fixedTarget` then holds a half's bits a value.
    public var halfFloats = false
    /// Walks every pixel of a point star's square, as before #425, in place of the band its
    /// streak crosses: the same bits, slower. The measure's "before".
    public var wholeSquares = false
    /// Splats the last pass set aside.
    public var largeSplatCount: Int { Int(sc_render_large_count(handle)) }
    /// What a flight's frame is drawn with from inside a galaxy (#347), as `Renderer.inside`:
    /// the near plane's fade, the slabs from the eye, the capped kernels' law and the point
    /// stars. Nil, the default, draws as every frame did. Not for a frame drawn in parts, nor
    /// from a plan made without its camera.
    public var inside: InsideFrame?
    /// The point stars the last frame drew, to the eight.
    public private(set) var starsDrawn = 0
    /// The angle the view turns, and its roll about it, while the shutter is open: the deep sky
    /// fades by the streak it would leave (#512), as `Renderer.skyTurn`. Set by a flight's frames.
    public var skyTurn = SIMD2<Float>(0, 0)
    /// Where the time of each pass goes when the drawing is profiled: each pass then waits for
    /// the device, which changes nothing of what is drawn.
    public var phases: PhaseTimes?
    /// The take's young stars' groups (#589), which a frame from inside whose flight asks for
    /// `starGroups` draws its young particles in, as `Renderer.groups`. Such a frame without
    /// them, or at a moment they do not hold, is refused.
    public var groups: StarGroups? {
        didSet { drawnHeld = nil }
    }
    /// The take's globular clusters (#591), which a frame from inside whose flight asks for
    /// `globulars` draws, as `Renderer.globulars` (`Globulars.choose`).
    public var globulars: [DrawnParticle] = [] {
        didSet {
            drawnHeld = nil
            standing = nil
        }
    }
    /// The young particles in their groups, the open clusters and the globular clusters the last
    /// frame drew, 0 without them.
    public private(set) var groupsDrawn = 0
    public private(set) var clustersDrawn = 0
    public private(set) var globularsDrawn = 0
    /// What the gather pass moves of the last moment drawn, on the device.
    private var drawnHeld: (moment: Int?, globulars: Bool, drawn: DrawnParticles, buffer: CUDABuffer)?
    /// How many particles each stands for in the point stars, for the globulars it was made from.
    private var standing: CUDABuffer?
    /// The copies the gather pass writes, kept from frame to frame.
    private var copies: (positions: CUDABuffer?, smoothing: CUDABuffer?, luminosity: CUDABuffer?)
    /// What the frame being drawn reads in place of the particles' own (#589, #591).
    private var gathered: Gathered?
    private struct Gathered {
        var positions: CUDABuffer
        var smoothing: CUDABuffer
        var luminosity: CUDABuffer?
        var many: CUDABuffer?
    }

    private let handle: OpaquePointer
    private let largeCapacity: Int
    private let count: Int
    private let population: CUDABuffer
    private let formation: CUDABuffer
    private let luminosity: CUDABuffer
    private let component: CUDABuffer
    private let galaxy: CUDABuffer
    private let traits: CUDABuffer
    private let rampKeys: CUDABuffer
    private var smoothing: CUDABuffer
    private var tracers: Tracers?
    private let tracerScales: [Float]
    private let galaxySlots: Int
    private var diskFrames: [DiskFrame] = []
    private var palette: GalaxyPalette
    /// One over the lace's mean, once it is baked.
    private var laceScale: Float?
    private let screened: Bool
    /// What the web's resolve reads of the dust screen whose tile `setScreen` handed over.
    private var screen: ScreenUniforms?
    private var tracerCount: Int { tracers?.count ?? 0 }

    /// `externalPositions` and `externalFormation` are a solver's own buffers, read where they
    /// are. `laceTexels` is the side of the baked lace, `DustWeb.laceTexels` for a picture.
    /// `screened` draws the web's carrier at the frame's own resolution, as Metal does for a
    /// flight with a dust screen (#506), whose tile `setScreen` then hands over.
    public convenience init(
        context: CUDAContext, particles: ParticleSystem, settings: RenderSettings,
        externalPositions: CUDABuffer? = nil, externalFormation: CUDABuffer? = nil,
        externalPositionOffset: Int = 0, largeSplatCapacity: Int = 0,
        laceTexels: Int = DustWeb.laceTexels, screened: Bool = false
    ) throws {
        try self.init(
            context: context, attributes: ParticleAttributes(particles), settings: settings,
            externalPositions: externalPositions, externalFormation: externalFormation,
            externalPositionOffset: externalPositionOffset, largeSplatCapacity: largeSplatCapacity,
            laceTexels: laceTexels, screened: screened)
        if externalPositions == nil { try upload(positions: particles.positions) }
    }

    /// The same from attributes made elsewhere, as `ParticleAttributes` lays them out: another
    /// renderer's, read back from its buffers. The positions are uploaded afterwards.
    public init(
        context: CUDAContext, attributes: ParticleAttributes, settings: RenderSettings,
        externalPositions: CUDABuffer? = nil, externalFormation: CUDABuffer? = nil,
        externalPositionOffset: Int = 0, largeSplatCapacity: Int = 0,
        laceTexels: Int = DustWeb.laceTexels, screened: Bool = false
    ) throws {
        self.context = context
        self.settings = settings
        self.screened = screened
        count = attributes.count
        drawnCount = attributes.drawnCount
        luminosityNormalisation = attributes.luminosityNormalisation
        tracerScales = attributes.tracerScales
        galaxySlots = attributes.galaxySlots
        palette = GalaxyPalette(slots: attributes.galaxySlots)
        largeCapacity = max(largeSplatCapacity, 0)
        positionOffset = externalPositions == nil ? 0 : externalPositionOffset

        let frame = FramePlan.accumulationSize(settings)
        let column = FramePlan.columnSize(settings)
        let carrier = FramePlan.carrierSize(settings, screened: screened)
        var config = sc_render_config(
            width: UInt32(frame.width), height: UInt32(frame.height),
            column_width: UInt32(max(column.width, 1)), column_height: UInt32(max(column.height, 1)),
            carrier_width: settings.plain ? 0 : UInt32(carrier.width),
            carrier_height: settings.plain ? 0 : UInt32(carrier.height),
            lace_texels: settings.plain ? 0 : UInt32(max(laceTexels, 0)),
            large_capacity: UInt32(largeCapacity))
        var made: OpaquePointer?
        try check(
            sc_renderer_create(context.handle, &config, &made),
            "a renderer of \(frame.width) by \(frame.height)")
        guard let made else { throw CUDAError(.unknown, "no renderer") }
        handle = made

        do {
            positions =
                try externalPositions
                ?? context.makeBuffer(length: count * MemoryLayout<SIMD3<Float>>.stride)
            population = try context.makeBuffer(attributes.population)
            formation = try externalFormation ?? context.makeBuffer(attributes.formation)
            luminosity = try context.makeBuffer(attributes.luminosity)
            component = try context.makeBuffer(attributes.component)
            galaxy = try context.makeBuffer(attributes.galaxy)
            traits = try context.makeBuffer(attributes.traits)
            rampKeys = try context.makeBuffer(attributes.rampKeys)
            // Without lengths every particle is drawn with one spacing, as Metal's
            // `SmoothingField` starts.
            smoothing = try context.makeBuffer([Float](repeating: 0.05, count: count))
            try setStellar(StellarPopulation.table)
            try setStarfield(BackgroundStar.field(count: settings.starCount))
            try setGalaxies(BackgroundGalaxy.field(count: settings.galaxyCount))
        } catch {
            sc_renderer_destroy(made)
            throw error
        }
    }

    /// Colour temperature and light per unit mass against age: `StellarPopulation.table`
    /// unless another is given.
    public func setStellar(_ table: [SIMD2<Float>]) throws {
        try table.withUnsafeBytes { bytes in
            try check(
                sc_render_set_stellar(
                    handle, bytes.baseAddress?.assumingMemoryBound(to: Float.self), UInt32(table.count)),
                "the stellar population's table")
        }
    }

    /// The field stars: `BackgroundStar.field` of the settings' count unless others are given.
    public func setStarfield(_ stars: [BackgroundStar]) throws {
        try stars.withUnsafeBytes { bytes in
            try check(
                sc_render_set_starfield(handle, bytes.baseAddress, UInt32(stars.count)),
                "the field stars")
        }
    }

    /// The galaxies behind the field stars: `BackgroundGalaxy.field` of the settings' count
    /// unless others are given.
    public func setGalaxies(_ galaxies: [BackgroundGalaxy]) throws {
        try galaxies.withUnsafeBytes { bytes in
            try check(
                sc_render_set_galaxies(handle, bytes.baseAddress, UInt32(galaxies.count)),
                "the background galaxies")
        }
    }

    deinit { sc_renderer_destroy(handle) }

    public func upload(positions values: [SIMD3<Float>]) throws {
        guard !values.isEmpty else { return }
        try positions.upload(values, at: positionOffset)
    }

    /// The per-particle smoothing lengths, a float each: nil goes back to one spacing for all.
    public func setSmoothing(_ buffer: CUDABuffer?) throws {
        smoothing = try buffer ?? context.makeBuffer([Float](repeating: 0.05, count: count))
    }

    public func setTracers(_ source: Tracers?) { tracers = source }

    public func setDiskFrames(_ frames: [DiskFrame]) {
        guard !frames.isEmpty else { return }
        diskFrames = frames
    }

    /// Each galaxy's colours from a look file's palette, as `Renderer.setGalaxyColours`.
    public func setGalaxyColours(_ colours: [GalaxyColours]) { palette.set(colours) }

    /// One ramp a galaxy slot, as `GalaxyRamp.ramps` makes them from a palette.
    public func setRamps(_ ramps: [GalaxyRamp]) { palette.set(ramps: ramps) }

    /// `apply(_:)` and `prepare` are `FrameStyling`'s, which the Metal renderer shares.
    public func restyle(_ settings: RenderSettings, armPersistence: Float) {
        self.settings = settings
        self.armPersistence = armPersistence
    }

    /// Puts the grain where frame `index` of a video finds it, whatever was drawn before: the
    /// next picture is that frame's, as an `export` draws it.
    public func setGrain(frame index: Int) {
        grain = FrameGrain()
        skipFrames(index)
    }

    /// Moves the grain on as `count` frames drawn would, as `Renderer.skipFrames` does.
    public func skipFrames(_ count: Int) {
        guard !settings.plain else { return }
        grain.skip(count)
    }

    /// The plan `draw` executes for this camera, with the lace baked if the frame wants the web.
    public func plan(
        camera: Camera, stages: ClosedRange<UInt32> = 0...1, first: Bool = true
    ) throws -> FramePlan {
        if FramePlan.drawsWeb(settings, stages: stages) { try bakeLace() }
        return FramePlan(
            settings: settings, camera: camera, time: time, drawnCount: drawnCount,
            tracerCount: tracerCount, luminosityNormalisation: luminosityNormalisation,
            mapped: palette.mapped,
            laceScale: FramePlan.drawsWeb(settings, stages: stages) ? laceScale : nil,
            stages: stages, first: first)
    }

    /// The particle passes of a frame into the light and the dust. `particles`, counted over
    /// the massive ones drawn then the tracers, and `stages` draw part of the frame into what
    /// earlier parts left, as `Renderer.render(camera:slice:)` does. `threads` draws each pass
    /// from that many host threads at once, which only the CPU target gains from.
    public func draw(
        camera: Camera, particles: Range<Int>? = nil, stages: ClosedRange<UInt32> = 0...1,
        first: Bool = true, threads: Int = 1
    ) throws {
        try draw(
            plan(camera: camera, stages: stages, first: first), particles: particles,
            threads: threads, camera: camera)
    }

    /// One over the mean of the lace, baked the first time a frame draws the web.
    @discardableResult
    public func bakeLace() throws -> Float {
        if let laceScale { return laceScale }
        var mean: Float = 0
        try check(sc_render_bake_lace(handle, &mean), "baking the lace")
        let scale = 1 / max(mean, 1e-6)
        laceScale = scale
        return scale
    }

    /// The baked lace's first level, a float a texel, rows from the top.
    public func lace(level: Int = 0, side: Int) throws -> [Float] {
        try bakeLace()
        guard let buffer = sc_render_target_of(handle, SC_RENDER_LACE) else {
            throw CUDAError(.invalidArgument, "this renderer has no lace")
        }
        var offset = 0
        for above in 0..<level { offset += (side << (level - above)) * (side << (level - above)) }
        return try CUDABuffer(borrowing: buffer, of: self, context: context)
            .download(Float.self, count: side * side, from: offset * 4)
    }

    /// The same from a plan made elsewhere: another renderer's, or one read back from a file.
    /// `camera` is the plan's own, which a frame drawn from inside a galaxy needs, and `next`
    /// the camera a moment later, to where its point stars' streaks run.
    /// `beforeStars` and `beforeSky` run, from inside a galaxy, where `Renderer.encodeSplat` runs
    /// its own: before the point stars, and before a deep sky drawn last (#509, #510).
    public func draw(
        _ plan: FramePlan, particles: Range<Int>? = nil, threads: Int = 1, camera: Camera? = nil,
        next: Camera? = nil, beforeStars: (() throws -> Void)? = nil, beforeSky: (() throws -> Void)? = nil
    ) throws {
        if plan.web != nil { try bakeLace() }
        if plan.clears {
            try timed("clear") { try check(sc_render_clear(handle), "emptying the light and the dust") }
            starsDrawn = 0
        }
        // The dust's volume along the view is Metal's for now (#582): refused, not drawn with
        // the slabs as if it had not been asked for.
        if !settings.plain, DustVolume.layers(look: settings.dustVolume, inside: inside?.settings) > 0 {
            throw CUDAError(
                .invalidArgument,
                "dustVolume: the dust's volume is drawn on the Mac for now (#586); leave it out for the four slabs"
            )
        }
        if !settings.plain, settings.dustBubbles > 0 {
            throw CUDAError(.invalidArgument, "dustBubbles: bubbles are drawn on the Mac only")
        }
        if !settings.plain, settings.dustClouds > 0 {
            throw CUDAError(
                .invalidArgument,
                "dustClouds: the dust clouds are drawn on the Mac for now (#586); leave them out for the grains' dust"
            )
        }
        var deep: Deep?
        if let inside, let camera, !settings.plain, particles == nil {
            deep = Deep(frame: inside, camera: camera, next: next)
        }
        // The young stars' groups (#589) and the clusters (#591): every pass draws from copies
        // of the positions, the kernel lengths and the light with them gathered in, as
        // `Renderer.encodeSplat` does.
        groupsDrawn = 0
        clustersDrawn = 0
        globularsDrawn = 0
        gathered = try deep.flatMap { try gather($0.frame.settings) }
        defer { gathered = nil }
        try bind()
        try setScreen(for: plan, deep: deep != nil)
        // The dust's glow, after each pass that lays dust, as Metal draws it.
        let glows = settings.dustGlow > 0 && !settings.plain
        let everything = split(0..<(drawnCount + tracerCount))
        let parts = split(particles ?? 0..<(drawnCount + tracerCount))
        // Where its grains are spread over two slabs, each galaxy's dust is carried and
        // multiplied by its own web apart (#399): one carrier here, filled and resolved a
        // galaxy at a time, where Metal fills a carrier each before its frame's passes.
        let apart =
            deep.map {
                InsideUniforms(
                    $0.frame, camera: $0.camera, next: $0.next, settings: settings, splat: plan.splat
                ).websApart(galaxies: galaxySlots)
            } ?? 1
        for pass in plan.passes {
            switch pass {
            case .column:
                try draw(SC_RENDER_COLUMN, pass, plan, everything, threads, deep)
            case .webCarrier:
                if apart == 1 { try draw(SC_RENDER_WEB_CARRIER, pass, plan, parts, threads, deep) }
            case .volume, .clouds:
                // Metal's for now (#582, #583): this engine's plan never asks for them (#586).
                break
            case .starfield:
                try draw(SC_RENDER_STARFIELD, pass, plan, (0..<0, 0..<0), 1, deep)
            case .dust:
                try draw(SC_RENDER_DUST, pass, plan, parts, threads, deep)
                if glows { try draw(SC_RENDER_DUST_GLOW, pass, plan, (parts.massive, 0..<0), threads, deep) }
            case .paintedDust:
                try draw(SC_RENDER_PAINTED_DUST, pass, plan, parts, threads, deep)
                if glows {
                    try draw(SC_RENDER_PAINTED_GLOW, pass, plan, (parts.massive, 0..<0), threads, deep)
                }
            case .webResolve:
                for galaxy in 1...apart {
                    if apart > 1 {
                        try draw(SC_RENDER_WEB_CARRIER, .webCarrier, plan, parts, threads, deep, only: galaxy)
                    }
                    try draw(SC_RENDER_WEB_RESOLVE, pass, plan, (0..<0, 0..<0), 1, deep)
                    if glows { try draw(SC_RENDER_WEB_GLOW, pass, plan, (0..<0, 0..<0), 1, deep) }
                }
            case .stars:
                try setReddening()
                // The deep sky behind the dust of the first part of a frame (#512); one the bloom
                // sees only in part is drawn last, once the light before it is resolved (#509).
                let sky = plan.clears ? try skyParams(camera) : nil
                let skyLast = sky != nil && beforeSky != nil && deep != nil
                if let sky, !skyLast { try drawSky(sky) }
                try draw(SC_RENDER_STARS, pass, plan, parts, threads, deep)
                if settings.nebulae > 0 && !settings.plain {
                    try draw(SC_RENDER_NEBULAE, pass, plan, (parts.massive, 0..<0), threads, deep)
                }
                if let deep {
                    if let beforeStars { try beforeStars() }
                    // The near particles' point stars go with the stars, as Metal draws them.
                    if deep.frame.settings.stars > 0, drawnCount > 0 {
                        try draw(SC_RENDER_POINT_STARS, pass, plan, (0..<0, 0..<0), 1, deep)
                        starsDrawn = Int(sc_render_stars_listed(handle))
                    }
                    if skyLast, let sky, let beforeSky {
                        try beforeSky()
                        try drawSky(sky)
                    }
                }
            case .plain:
                try draw(SC_RENDER_PLAIN, pass, plan, everything, threads, deep)
            }
        }
    }

    /// A dust screen's tile (#506), for the frames drawn from inside whose flight names it.
    public func setScreen(_ texels: DustScreenTexels) throws {
        guard screened else {
            throw CUDAError(.invalidArgument, "a dust screen on a renderer not made for one (screened)")
        }
        try texels.tile.withUnsafeBufferPointer { tile in
            try texels.lut.withUnsafeBufferPointer { lut in
                try check(
                    sc_render_set_screen_tile(
                        handle, tile.baseAddress, UInt32(texels.width), UInt32(texels.height),
                        UInt32(texels.levels), texels.lut.isEmpty ? nil : lut.baseAddress,
                        UInt32(texels.lutWidth)),
                    "the dust screen's tile")
            }
        }
        screen = texels.uniforms
    }

    /// The screen the frame's resolve reads and the colour law its light passes take, as
    /// `Renderer.encodeSplat` binds them: from inside alone, the screen with the web alone.
    private func setScreen(for plan: FramePlan, deep: Bool) throws {
        let ref = deep ? inside?.settings.dustScreen : nil
        if ref != nil, screen == nil {
            throw CUDAError(.invalidArgument, "a flight's dust screen (#506) before its tile (setScreen)")
        }
        var uniforms = ref != nil && plan.web != nil ? screen : nil
        var law = ref?.law != nil ? ScreenLaw(ref, web: plan.web) : nil
        func set(_ screen: UnsafeRawBufferPointer?, _ law: UnsafeRawBufferPointer?) throws {
            try check(
                sc_render_set_screen(
                    handle, screen?.baseAddress, screen?.count ?? 0, law?.baseAddress, law?.count ?? 0),
                "the dust screen")
        }
        switch (uniforms != nil, law != nil) {
        case (true, true):
            try withUnsafeBytes(of: &uniforms!) { a in try withUnsafeBytes(of: &law!) { try set(a, $0) } }
        case (true, false): try withUnsafeBytes(of: &uniforms!) { try set($0, nil) }
        case (false, true): try withUnsafeBytes(of: &law!) { try set(nil, $0) }
        case (false, false): try set(nil, nil)
        }
    }

    /// What the dust takes of each colour in the light of the stars and of the sky: the look's
    /// `dustReddening`, as `Renderer.reddening` gives it to Metal (#478).
    private func setReddening() throws {
        let red = RenderSettings.reddening(settings.dustReddening)
        let channels = [red.x, red.y, red.z]
        try check(sc_render_set_reddening(handle, channels), "the dust's reddening")
    }

    /// The deep sky's parameters for a frame through `camera`, nil for a look without one.
    private func skyParams(_ camera: Camera?) throws -> SkyParams? {
        guard let sky = settings.sky, sky.brightness > 0 else { return nil }
        guard let camera else {
            throw CUDAError(.invalidArgument, "the deep sky (#512) needs the camera of the frame's plan")
        }
        return SkyParams(
            sky, camera: camera, width: settings.width, height: settings.height,
            supersample: settings.supersample, turn: skyTurn)
    }

    private func drawSky(_ params: SkyParams) throws {
        try timed("deep sky") {
            var params = params
            try withUnsafeBytes(of: &params) { bytes in
                try check(sc_render_sky(handle, bytes.baseAddress, bytes.count), "the deep sky")
            }
        }
    }

    /// Draws the frame and brings the targets up to date for reading.
    public func render(camera: Camera, threads: Int = 1) throws {
        try draw(camera: camera, threads: threads)
        try finish()
    }

    /// Brings the light and the dust up to date as floats, for `target` and for #277.
    public func finish() throws {
        try timed("finish") { try check(sc_render_finish(handle), "finishing the frame's targets") }
    }

    private func timed<T>(_ phase: String, _ work: () throws -> T) throws -> T {
        guard let phases else { return try work() }
        return try phases.time(phase, on: context, work)
    }

    /// The frame as a picture in 8-bit bytes: the particle passes, then the post-processing of
    /// `PostPlan` over the light they left, in pinned host memory, valid until the next frame
    /// (#277). The grain moves on one frame, as a frame drawn by `Renderer` does.
    public func picture(
        camera: Camera, format: CUDAPost.Format = .rgb, threads: Int = 1
    ) throws -> UnsafeRawBufferPointer {
        try picture(cameras: [camera], format: format, threads: threads)
    }

    /// One frame through the cameras its shutter passes (#347), as `Renderer.encode(cameras:)`
    /// draws it: with several, the mean of a render through each but the last, the light
    /// averaged before the tone curve, each render drawing the point stars as the streaks they
    /// leave on the way to the next camera. Only a frame drawn from inside is; any other draws
    /// through the middle camera. Between the matter's slabs and the eye's, each render is
    /// drawn with both and dissolved (#396).
    public func picture(
        cameras: [Camera], format: CUDAPost.Format = .rgb, threads: Int = 1
    ) throws -> UnsafeRawBufferPointer {
        guard !cameras.isEmpty else { throw CUDAError(.invalidArgument, "a picture through no camera") }
        guard let frame = inside, !settings.plain else {
            try render(camera: cameras[cameras.count / 2], threads: threads)
            return try develop(format: format)
        }
        defer { inside = frame }
        let post = try postProcessor(PostPlan.sizes(for: settings))
        let renders = max(cameras.count - 1, 1)
        // The share of the point stars' light the bloom sees (#510), and of the deep sky's
        // (#509): below one, what the bloom sees is resolved apart, as `Renderer.encode` does.
        let starBloom = frame.settings.starBloom
        let skyBloom = settings.sky.map { $0.brightness > 0 ? min(max($0.bloom, 0), 1) : 1 } ?? 1
        let apart = starBloom < 1 || skyBloom < 1
        func resolve(_ share: Float, adds: Bool, bloom: Bool = false) throws {
            try finish()
            guard let light = sc_render_target_of(handle, SC_RENDER_LIGHT) else {
                throw CUDAError(.invalidArgument, "this renderer has no light")
            }
            try timed("inside resolve") {
                try post.insideResolve(
                    light: CUDABuffer(borrowing: light, of: self, context: context),
                    factor: settings.supersample, share: share, adds: adds, bloom: bloom)
            }
        }
        for index in 0..<renders {
            let camera = cameras[index]
            for (layer, stack) in frame.stacks.enumerated() {
                inside?.eyeSlabs = stack.eyeSlabs
                let weight = stack.weight / Float(renders)
                let after = index > 0 || layer > 0
                // The bloom sees the light before the point stars whole, theirs in part, and the
                // sky's, drawn last, in its own part: (1 - s) before the stars, (s - k) before the
                // sky and k all of it, s the stars' share and k the sky's.
                var split = false
                var skySplit = false
                let stars = starBloom < 1 ? starBloom : 1
                try draw(
                    plan(camera: camera), threads: threads, camera: camera,
                    next: index + 1 < cameras.count ? cameras[index + 1] : nil,
                    beforeStars: apart && starBloom < 1
                        ? {
                            split = true
                            try resolve(weight * (1 - starBloom), adds: after, bloom: true)
                        } : nil,
                    beforeSky: apart && skyBloom < 1
                        ? {
                            try resolve(
                                weight * ((split ? stars : 1) - skyBloom), adds: after || split, bloom: true)
                            skySplit = true
                        } : nil)
                try resolve(weight, adds: after)
                if apart {
                    let last = skySplit ? skyBloom : (split ? starBloom : 1)
                    try resolve(weight * last, adds: after || split || skySplit, bloom: true)
                }
            }
        }
        return try develop(format: format, resolved: true, bloomFromSource: apart)
    }

    private func postProcessor(_ sizes: PostPlan.Sizes) throws -> CUDAPost {
        if let held = post, held.sizes == sizes { return held }
        let made = try CUDAPost(context: context, sizes: sizes)
        post = made
        return made
    }

    /// The post-processing of the light the last frame left, as bytes; or of `light`, four
    /// floats a supersampled pixel as `target(.light)` gives them, when another engine's is
    /// to be developed with this renderer's look and grain. `resolved` says the light is
    /// averaged down already, as a frame drawn from inside leaves it (#347).
    public func develop(
        format: CUDAPost.Format = .rgb, light external: CUDABuffer? = nil, resolved: Bool = false,
        bloomFromSource: Bool = false
    ) throws -> UnsafeRawBufferPointer {
        let plan = PostPlan(settings: settings, fade: fade, grain: &grain)
        let post = try postProcessor(plan.sizes)
        let dither = settings.dither
        return try timed("post-processing") {
            if let external {
                try post.run(
                    plan, light: external, resolved: resolved, bloomFromSource: bloomFromSource,
                    dither: dither)
            } else {
                guard let light = sc_render_target_of(handle, SC_RENDER_LIGHT) else {
                    throw CUDAError(.invalidArgument, "this renderer has no light")
                }
                try post.run(
                    plan, light: CUDABuffer(borrowing: light, of: self, context: context),
                    resolved: resolved, bloomFromSource: bloomFromSource, dither: dither)
            }
            return try post.pack(format)
        }
    }

    /// An image of the post-processing of the last frame, for the comparisons.
    public func postImage(_ which: PostPlan.Image) throws -> [Float] {
        guard let post else { throw CUDAError(.invalidArgument, "no frame has been developed") }
        return try post.image(which)
    }

    /// A target of the last frame, after `finish`.
    public func target(_ which: Target) throws -> [Float] {
        let frame = FramePlan.accumulationSize(settings)
        let column = FramePlan.columnSize(settings)
        let carrier = FramePlan.carrierSize(settings, screened: screened)
        let (name, values): (sc_render_target, Int) =
            switch which {
            case .light: (SC_RENDER_LIGHT, frame.width * frame.height * 4)
            case .dust: (SC_RENDER_DUST_TARGET, frame.width * frame.height * 4)
            case .column: (SC_RENDER_COLUMN_TARGET, max(column.width, 1) * max(column.height, 1))
            case .carrier: (SC_RENDER_CARRIER, carrier.width * carrier.height * 4)
            case .tags: (SC_RENDER_TAGS, carrier.width * carrier.height * 4)
            }
        guard let buffer = sc_render_target_of(handle, name) else {
            throw CUDAError(.invalidArgument, "this renderer has no \(which) target")
        }
        return try CUDABuffer(borrowing: buffer, of: self, context: context)
            .download(Float.self, count: values)
    }

    /// The light or the dust as it accumulated: four 64-bit fixed point values a pixel, of
    /// which `fixedUnit` is one unit.
    public func fixedTarget(_ which: Target) throws -> [UInt64] {
        let frame = FramePlan.accumulationSize(settings)
        let name: sc_render_target
        switch which {
        case .light: name = SC_RENDER_LIGHT_FIXED
        case .dust: name = SC_RENDER_DUST_FIXED
        case .column, .carrier, .tags:
            throw CUDAError(.invalidArgument, "only the light and the dust are read as fixed point")
        }
        guard let buffer = sc_render_target_of(handle, name) else {
            throw CUDAError(.invalidArgument, "this renderer has no \(which) target")
        }
        return try CUDABuffer(borrowing: buffer, of: self, context: context)
            .download(UInt64.self, count: frame.width * frame.height * 4)
    }

    public static var fixedUnit: UInt64 { sc_render_fixed_unit() }

    /// A value's bytes over its whole stride, as a Metal buffer holds it: its size alone
    /// leaves out the padding that ends a struct the MSL counts.
    private static func withStride<T, R>(of value: T, _ body: (UnsafeRawBufferPointer) -> R) -> R {
        withUnsafeTemporaryAllocation(
            byteCount: MemoryLayout<T>.stride, alignment: MemoryLayout<T>.alignment
        ) { bytes in
            bytes.initializeMemory(as: UInt8.self, repeating: 0)
            withUnsafeBytes(of: value) { bytes.copyMemory(from: $0) }
            return body(UnsafeRawBufferPointer(bytes))
        }
    }

    /// `particles`, counted over `[massive drawn | tracers]`, split into the two draws' ranges.
    private func split(_ particles: Range<Int>) -> (massive: Range<Int>, tracers: Range<Int>) {
        let massive = particles.clamped(to: 0..<drawnCount)
        let light = particles.clamped(to: drawnCount..<(drawnCount + tracerCount))
        return (massive, (light.lowerBound - drawnCount)..<(light.upperBound - drawnCount))
    }

    /// Hands the frame's buffers and tables to the renderer.
    private func bind() throws {
        var massive = sc_render_massive(
            positions: (gathered?.positions ?? drawnPositions ?? positions).handle,
            positions_offset: positionOffset,
            population: population.handle, formation: formation.handle,
            luminosity: (gathered?.luminosity ?? luminosity).handle, component: component.handle,
            galaxy: galaxy.handle, smoothing: (gathered?.smoothing ?? smoothing).handle,
            traits: traits.handle,
            ramp_keys: rampKeys.handle, count: UInt32(drawnCount), many: gathered?.many?.handle)
        if let tracers {
            var traced = sc_render_tracers()
            traced.states = tracers.states.handle
            traced.words = tracers.motions.handle
            traced.cells = tracers.cells?.handle
            traced.tree_frame = tracers.treeFrame?.handle
            traced.depth = UInt32(max(tracers.depth, 0))
            traced.count = UInt32(max(tracers.count, 0))
            withUnsafeMutableBytes(of: &traced.scales) { scales in
                for (index, scale) in tracerScales.prefix(16).enumerated() {
                    scales.storeBytes(of: scale, toByteOffset: index * 4, as: Float.self)
                }
            }
            try check(sc_render_set_particles(handle, &massive, &traced), "the particles' buffers")
        } else {
            try check(sc_render_set_particles(handle, &massive, nil), "the particles' buffers")
        }
        let status = diskFrames.withUnsafeBytes { frames in
            palette.ramps.withUnsafeBytes { ramps in
                sc_render_set_frame(
                    handle, frames.baseAddress, UInt32(diskFrames.count), ramps.baseAddress,
                    UInt32(self.palette.ramps.count))
            }
        }
        try check(status, "the disk frames and the ramps")
        try check(sc_render_set_large(handle, UInt32(largeSplatPixels)), "the large splats' size")
        try check(sc_render_set_half_floats(handle, halfFloats ? 1 : 0), "the accumulation")
        let glow = [
            settings.dustGlowColour.x, settings.dustGlowColour.y, settings.dustGlowColour.z,
            settings.dustGlow,
        ]
        try check(sc_render_set_glow(handle, glow), "the dust's glow")
        let nebula = [
            settings.nebulae, settings.nebulaSize, settings.nebulaMyr, settings.nebulaSizes,
            settings.nebulaColour.x, settings.nebulaColour.y, settings.nebulaColour.z, settings.nebulaStretch,
        ]
        try check(sc_render_set_nebulae(handle, nebula), "the HII regions")
        try check(sc_render_set_whole_squares(handle, wholeSquares ? 1 : 0), "the point stars' walk")
    }

    /// The copies of the positions, the kernel lengths and the light that a frame from inside
    /// draws from, its moment's young groups and open clusters and the take's globular clusters
    /// gathered in them (`DrawnParticles`), as `Renderer.encodeSplat` gathers them; nil when it
    /// draws none of them. A flight that asks for the groups without them, or at a moment they
    /// do not hold, is refused, as `TakeExport` refuses it on the Mac (`Renderer.checkGroups`).
    private func gather(_ settings: InsideSettings) throws -> Gathered? {
        var moment: StarGroups.Moment?
        if settings.starGroups {
            guard let groups else {
                throw CUDAError(
                    .invalidArgument,
                    "starGroups: the flight asks for the young stars' groups and none were given for the take"
                )
            }
            moment = try groups.moment(time: time, count: drawnCount, laws: StarGroups.Laws(settings))
        }
        let globular = settings.globulars > 0 && !globulars.isEmpty
        guard moment != nil || globular else { return nil }
        let held: (drawn: DrawnParticles, buffer: CUDABuffer)
        if let kept = drawnHeld, kept.moment == moment?.serial, kept.globulars == globular {
            held = (kept.drawn, kept.buffer)
        } else {
            let drawn = DrawnParticles(
                moment: moment, globulars: globular ? globulars : [], count: drawnCount)
            // The kernel writes where an entry says: one past the particles drawn would write
            // past the copies.
            if let wrong = drawn.entries.first(where: { Int($0.particle) >= drawnCount }) {
                throw CUDAError(
                    .invalidArgument,
                    "the particle \(wrong.particle) drawn in place of its own, of \(drawnCount) drawn")
            }
            held = (drawn, try context.makeBuffer(drawn.entries))
            drawnHeld = (moment?.serial, globular, held.drawn, held.buffer)
        }
        let drawn = held.drawn
        func store(_ kept: CUDABuffer?, _ length: Int) throws -> CUDABuffer {
            if let kept, kept.length >= length { return kept }
            return try context.makeBuffer(length: max(length, 16))
        }
        let source = drawnPositions ?? positions
        let span = positionOffset + drawnCount * MemoryLayout<SIMD3<Float>>.stride
        let moved = try store(copies.positions, span)
        let tightened = try store(copies.smoothing, smoothing.length)
        let lit = drawn.globulars > 0 ? try store(copies.luminosity, luminosity.length) : nil
        copies = (moved, tightened, lit ?? copies.luminosity)
        try timed("gather") {
            try moved.copy(span, from: source)
            try tightened.copy(smoothing.length, from: smoothing)
            if let lit { try lit.copy(luminosity.length, from: luminosity) }
            try check(
                sc_gather_drawn(
                    moved.handle, positionOffset, tightened.handle, lit?.handle, held.buffer.handle,
                    UInt32(drawn.entries.count), UInt32(drawnCount)),
                "the particles drawn in place of their own")
        }
        var many: CUDABuffer?
        if drawn.globulars > 0 {
            many = try standing ?? context.makeBuffer(Globulars.standing(globulars, count: drawnCount))
            standing = many
        }
        groupsDrawn = drawn.groups
        clustersDrawn = drawn.clusters
        globularsDrawn = drawn.globulars
        return Gathered(positions: moved, smoothing: tightened, luminosity: lit, many: many)
    }

    /// What a frame drawn from inside a galaxy hands every pass behind its uniforms.
    private struct Deep {
        var frame: InsideFrame
        var camera: Camera
        var next: Camera?
    }

    private func draw(
        _ name: sc_render_pass, _ pass: FramePlan.Pass, _ plan: FramePlan,
        _ parts: (massive: Range<Int>, tracers: Range<Int>), _ threads: Int, _ deep: Deep?,
        only: Int = 0
    ) throws {
        try timed(Self.phase(name, pass)) {
            try lay(name, pass, plan, parts, threads, deep, only: only)
        }
    }

    private static func phase(_ name: sc_render_pass, _ pass: FramePlan.Pass) -> String {
        switch name {
        case SC_RENDER_POINT_STARS: "pass pointStars"
        case SC_RENDER_NEBULAE: "pass nebulae"
        case SC_RENDER_DUST_GLOW, SC_RENDER_PAINTED_GLOW, SC_RENDER_WEB_GLOW: "pass \(pass) glow"
        default: "pass \(pass)"
        }
    }

    private func lay(
        _ name: sc_render_pass, _ pass: FramePlan.Pass, _ plan: FramePlan,
        _ parts: (massive: Range<Int>, tracers: Range<Int>), _ threads: Int, _ deep: Deep?,
        only: Int
    ) throws {
        try check(sc_render_begin(handle, name), "starting the \(pass) pass")
        var splat = plan.uniforms(for: pass)
        // From inside, the grains' glow has a pass of its own, which can spread a near grain
        // into a haze.
        if name == SC_RENDER_DUST_GLOW, deep != nil { splat.pass = 2 }
        // The engine's passes always hold the inside of a galaxy: a frame without it hands
        // them the values that leave their arithmetic as it was.
        var inside =
            deep.map {
                InsideUniforms(
                    $0.frame, camera: $0.camera, next: $0.next, settings: settings, splat: splat)
            } ?? InsideUniforms(outside: splat)
        inside.webOnly = Float(only)
        // Metal alone counts the grains apart and keeps the count's pyramid: pending #459.
        inside.neighbours = 0
        // A globular cluster's stars stand for as many particles as its light holds (#591).
        inside.manyStars = gathered?.many != nil ? Globulars.manyStars : 0
        let uniforms = InsideSplatUniforms(splat: splat, inside: inside)
        var web = plan.web
        // Near a disk the lace is carried through its dust layer's depth, within the radii the
        // settings give.
        if let deep {
            web?.carrier.z = deep.frame.settings.web[0]
            web?.carrier.w = deep.frame.settings.web[1]
        }
        if screened { web?.carrier.x = 1 }
        let handle = SendableHandle(handle)
        func part(_ massive: Range<Int>, _ tracers: Range<Int>) -> sc_status {
            Self.withStride(of: uniforms) { uniforms in
                func call(_ web: UnsafeRawBufferPointer?) -> sc_status {
                    sc_render_draw(
                        handle.pointer, name, uniforms.baseAddress, uniforms.count, web?.baseAddress,
                        web?.count ?? 0, UInt32(massive.lowerBound), UInt32(massive.count),
                        UInt32(tracers.lowerBound), UInt32(tracers.count))
                }
                guard let web else { return call(nil) }
                return Self.withStride(of: web) { call($0) }
            }
        }
        // The second way keeps one list of splats set aside: its passes are drawn in one go.
        let ways = largeSplatPixels > 0 ? 1 : max(threads, 1)
        guard ways > 1, parts.massive.count + parts.tracers.count > ways else {
            return try check(part(parts.massive, parts.tracers), "the \(pass) pass")
        }
        let failures = Failures()
        concurrentPerform(iterations: ways) { way in
            func share(_ range: Range<Int>) -> Range<Int> {
                let low = range.lowerBound + range.count * way / ways
                let high = range.lowerBound + range.count * (way + 1) / ways
                return low..<high
            }
            let status = part(share(parts.massive), share(parts.tracers))
            if status != SC_OK { failures.note(String(cString: sc_last_error())) }
        }
        if let message = failures.first {
            throw CUDAError(.unknown, "the \(pass) pass: \(message)")
        }
    }
}

private struct SendableHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
}

/// The first message of the parts of a pass that failed.
private final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var message: String?

    var first: String? {
        lock.lock()
        defer { lock.unlock() }
        return message
    }

    func note(_ text: String) {
        lock.lock()
        if message == nil { message = text }
        lock.unlock()
    }
}
