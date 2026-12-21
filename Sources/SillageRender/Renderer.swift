import Foundation
import Metal
import QuartzCore
import SillageCore
import simd

public enum RenderError: Error, CustomStringConvertible {
    case noDevice
    case shaderCompilation(String)
    case pipelineCreation(String)
    case textureAllocation
    case unsupported(String)
    /// The GPU did not complete a command buffer, or Metal gave none (#301).
    case commandBuffer(String)

    public var description: String {
        switch self {
        case .noDevice: "No Metal device available"
        case .shaderCompilation(let message): "Shader compilation failed: \(message)"
        case .pipelineCreation(let message): "Pipeline creation failed: \(message)"
        case .textureAllocation: "Could not allocate a render texture"
        case .unsupported(let message): "Not supported: \(message)"
        case .commandBuffer(let message): "GPU work lost: \(message)"
        }
    }
}

/// Accumulates particles additively into a supersampled HDR target, builds a Kawase
/// dual-filter bloom pyramid from it, then tone maps the sum to 8-bit sRGB.
public final class Renderer {
    public let device: MTLDevice
    public private(set) var settings: RenderSettings
    public private(set) var lastGPUTime: Double = 0
    /// The first command buffer of a frame read back that the GPU did not complete (#301): the
    /// picture read after it is not the frame's.
    public private(set) var failure: (any Error)?
    private var grain = FrameGrain()

    private let queue: MTLCommandQueue
    private let dustPipeline: MTLRenderPipelineState
    private let dustGlowPipeline: MTLRenderPipelineState
    private let splatPipeline: MTLRenderPipelineState
    private let starfieldPipeline: MTLRenderPipelineState
    private let galaxyFieldPipeline: MTLRenderPipelineState
    private var skyPipeline: MTLRenderPipelineState?
    private let plainPipeline: MTLRenderPipelineState
    private let plainCompositePipeline: MTLComputePipelineState
    private let resolvePipeline: MTLComputePipelineState
    private let brightPassPipeline: MTLComputePipelineState
    private let downsamplePipeline: MTLComputePipelineState
    private let upsamplePipeline: MTLComputePipelineState
    private let compositePipeline: MTLComputePipelineState
    private let spikePipeline: MTLComputePipelineState
    private let compactPipeline: MTLComputePipelineState
    private let countPipeline: MTLRenderPipelineState
    private let library: MTLLibrary
    /// What a frame with the dust web draws with, built the first time one is drawn.
    private var webPass: DustWeb.Pass?
    private var webUnavailable = false
    /// What a torn web draws with (#571), from this library and from the inside's.
    private var tornPasses: [String: DustWeb.Torn] = [:]
    private var tornUnavailable = false
    /// The stars' pipelines of a look that widens some population (#339), from a library of
    /// their own, built the first time one is drawn.
    private var widened: (library: MTLLibrary, massive: MTLRenderPipelineState)?
    private var widenedTracers: MTLRenderPipelineState?
    /// The dust pass of a look that widens the dust's kernels (#478).
    private var widenedDust: MTLRenderPipelineState?
    private var widenedUnavailable = false
    /// The young knots' HII regions (#529), from and to the outside and from inside a galaxy,
    /// each from a library of its own, built the first time a look asks for them.
    private var nebulaPipelines: [String: MTLRenderPipelineState] = [:]
    private var nebulaeUnavailable = false
    /// What a flight's frame is drawn with from inside a galaxy (#297), and through which a
    /// frame set to it is drawn wherever the camera is; nil, the default, draws as every frame
    /// did.
    public var inside: InsideFrame?
    /// How far the view turns while the shutter is open, in radians, and how far it rolls: the
    /// deep sky fades by the streak it would leave (#512). Set by a flight's export.
    public var skyTurn = SIMD2<Float>(0, 0)
    private var insidePass: InsidePass?
    /// The same with the dust's volume along the view (#582), for a frame whose look or flight
    /// asks for it: a library of its own again, so that every other frame keeps its bits.
    private var volumePass: InsidePass?
    /// Why a frame that asked for the dust's volume was drawn with the slabs, when it was.
    public private(set) var volumeFailure: String?
    /// Whether the last frame was drawn with the volume, and what its two images take.
    public private(set) var volumeDrawn = false
    public private(set) var volumeBytes = 0
    /// The take's dust clouds (#583), which a look with `dustClouds` draws into the volume; set
    /// by whoever knows the scene's folder.
    public var clouds: DustClouds?
    /// Why a frame that asked for the clouds was drawn without them, when it was.
    public private(set) var cloudsFailure: String?
    /// The clumps the last frame drew, 0 without clouds.
    public private(set) var cloudsDrawn = 0
    var bubbles: DustBubbles?
    private struct CloudKey: Equatable {
        var serial: Int
        var groups: Int
        var amount: Float
        var life: Float
    }
    private var cloudPoints: (key: CloudKey, points: [CloudPoint], buffer: MTLBuffer)?
    /// The take's young stars' groups (#589), which a flight with `starGroups` draws its young
    /// particles in; set by whoever knows the scene's folder.
    public var groups: StarGroups? {
        didSet {
            drawnParticles = nil
            groupsFailure = nil
        }
    }
    /// The take's globular clusters (#591), which a flight with `globulars` draws; set by
    /// whoever chose them for the take (`Globulars.choose`).
    public var globulars: [DrawnParticle] = [] {
        didSet {
            drawnParticles = nil
            globularSerial &+= 1
        }
    }
    private var globularSerial = 0
    /// How many particles each particle stands for, for the point stars (#591): a globular
    /// cluster as many as its light holds, every other one itself. Made for the globulars it
    /// was made from, which do not change over a take.
    private var standing: (globulars: Int, count: Int, buffer: MTLBuffer)?
    /// Why a frame that asked for the groups was drawn without them, when it was.
    public private(set) var groupsFailure: String?
    /// The young particles the last frame drew in their groups, 0 without them.
    public private(set) var groupsDrawn = 0
    /// The open clusters the last frame drew, 0 without them (#591).
    public private(set) var clustersDrawn = 0
    /// The globular clusters the last frame drew, 0 without them (#591).
    public private(set) var globularsDrawn = 0
    /// What the gather pass draws in place of the particles' own, for the moment and the
    /// globulars they were made for.
    private var drawnParticles: HeldDrawn?
    private struct HeldDrawn {
        let moment: Int?
        let globulars: Int?
        let buffer: MTLBuffer
        let drawn: DrawnParticles
    }
    private var youngGather: YoungGather?
    /// Why a frame asked for from inside was drawn without it, when it was.
    public private(set) var insideFailure: String?
    /// The point stars the last frame drew, to the eight, once it has run.
    public var starsDrawn: Int { (volumeDrawn ? volumePass : insidePass)?.listed ?? 0 }

    private let accumulation: MTLTexture
    private let dustAccumulation: MTLTexture
    /// Emitting particles per cell of `columnCell` accumulation pixels, for the projected
    /// kernel.
    private let columnDensity: MTLTexture
    /// The same with the grains of dust counted apart and a pyramid over it, for a frame from
    /// inside that widens its lone kernels; made by the first that does.
    private var kindDensity: MTLTexture?
    /// What the bloom of a frame drawn from inside reads when its point stars bloom less than
    /// the rest (#510): `resolved` with only that share of the stars in it.
    private var bloomSource: MTLTexture?
    static let columnCell = FramePlan.columnCell
    private let resolved: MTLTexture
    private let bloomDown: [MTLTexture]
    private let bloomUp: [MTLTexture]
    private let spikeTexture: MTLTexture
    /// Source and result of sharp spikes, at a quarter of the output size: their source is
    /// no finer than that, and gathering at half size cost a millisecond a frame on Webb.
    private let sharpSource: MTLTexture
    private let sharpSpikes: MTLTexture
    public let output: MTLTexture

    private let positionBuffer: MTLBuffer
    private let populationBuffer: MTLBuffer
    private let formationBuffer: MTLBuffer
    /// Colour temperature and light per unit mass against age, computed once by
    /// `StellarPopulation` and read by every star in every frame.
    private let stellarBuffer: MTLBuffer
    /// Two things a particle carries that never change: how much cooler its composition makes
    /// it read, and how wide its kernel is drawn. Packed together because both are one float
    /// per particle written once, and a second buffer of twenty megabytes for one of them is
    /// not worth the tidiness.
    ///
    /// The composition is taken from `birthRadius` and not from where the particle stands now:
    /// a star flung out of a nucleus by an encounter keeps the composition of the nucleus.
    private let traitBuffer: MTLBuffer
    /// Each particle's birth radius in its galaxy's scale lengths, where the colour ramps
    /// look it up (#119).
    private let rampKeyBuffer: MTLBuffer
    /// One `GalaxyRamp` per galaxy; none of them mapped until a look gives ramps.
    private let rampBuffer: MTLBuffer
    private let galaxySlots: Int
    private var palette: GalaxyPalette
    private let luminositySource: MTLBuffer
    /// The light the frame's passes read: the globular clusters' copy while a frame that has
    /// them is encoded (#591).
    private var luminosityBuffer: MTLBuffer { gatheredLuminosity ?? luminositySource }
    private var gatheredLuminosity: MTLBuffer?
    private let componentBuffer: MTLBuffer
    private let galaxyBuffer: MTLBuffer
    private var frameBuffer: MTLBuffer?
    private var smoothingSource: MTLBuffer?
    /// The kernel lengths the frame's passes read: the young groups' copy while a frame that
    /// has them is encoded.
    private var smoothingBuffer: MTLBuffer? { gatheredSmoothing ?? smoothingSource }
    private var gatheredSmoothing: MTLBuffer?
    private var frameCount = 1
    private let starBuffer: MTLBuffer?
    private let backgroundGalaxyBuffer: MTLBuffer?
    private let particleCount: Int
    private let drawnCount: Int
    /// Where the massive particles start in `positionBuffer`, behind the light tracers.
    private let positionOffset: Int
    /// Light tracers drawn beside the massive particles, from the solver's own buffers (#238).
    private var tracers: TracerDrawing?
    private var tracerPipelines: TracerPipelines?
    /// A spacing for tracers drawn before there is a tree to read one off.
    private var tracerFallback: MTLBuffer?
    /// Each galaxy's scale length, in which a tracer's composition and ramp key are read.
    private let tracerScales: [Float]
    private var tracerCount: Int { tracers?.tracerCount ?? 0 }
    /// The plan the particle passes last drew, kept for `particleTargets` (#276).
    private var drawn: FramePlan?

    private struct TracerPipelines {
        let dust: MTLRenderPipelineState
        let splat: MTLRenderPipelineState
        let plain: MTLRenderPipelineState
        let count: MTLRenderPipelineState
    }
    /// One over the mean light per unit mass across this scene at t = 0.
    ///
    /// The exposure divides by the *number* of particles that reach a pixel, so a law that
    /// makes some of them twenty times brighter than others would move the whole frame unless
    /// its mean is held at one. Taken once, from the ages the scene was sampled with; the
    /// drift as a run ages its stars is a part in a thousand over any run worth watching, and
    /// recomputing it per frame would make the exposure breathe. Set from another set of
    /// particles when a run is drawn as a take of it would be (#239).
    public var luminosityNormalisation: Float

    /// The buffer holding particle positions, so a GPU solver can write into it directly.
    public var positions: MTLBuffer { positionBuffer }
    /// Positions laid out as `positions`, light tracers included, that the next frames are
    /// drawn from in its place: a full pass's copy drifted between two steps (#310).
    public var drawnPositions: MTLBuffer?
    private var drawnBuffer: MTLBuffer { gatheredPositions ?? drawnPositions ?? positionBuffer }
    /// The positions a frame with the young stars' groups draws from while it is encoded (#589).
    private var gatheredPositions: MTLBuffer?

    /// `externalPositions` lets a GPU solver own the position buffer, so particle state
    /// never crosses the bus between the integrator and the rasteriser.
    /// Strength multiplier on the density wave, 0 to disable it.
    public var armPersistence: Float = 1
    /// Master fade, 1 for the picture and 0 for black. Contemplation crossfades scenes
    /// through it; nothing else uses it.
    public var fade: Float = 1
    /// Simulated time of the frame being drawn, in code units. A knot's colour and brightness
    /// are read off its age, so the renderer has to know when now is.
    public var time: Float = 0

    /// `sharing` reads the particles of another renderer from its own buffers, `particles`
    /// left empty: see `init(sharing:settings:)`.
    public init(
        device: MTLDevice? = nil,
        particles: ParticleSystem,
        settings: RenderSettings,
        externalPositions: MTLBuffer? = nil,
        externalFormation: MTLBuffer? = nil,
        externalPositionOffset: Int = 0,
        sharing other: Renderer? = nil
    ) throws {
        guard let device = other?.device ?? device ?? MTLCreateSystemDefaultDevice() else {
            throw RenderError.noDevice
        }
        self.device = device
        self.settings = settings
        self.positionOffset =
            other?.positionOffset ?? (externalPositions == nil ? 0 : externalPositionOffset)
        // Only what is drawn. Dark matter is discarded in the vertex shader anyway, so the
        // draw call stops before it: at three million stars with live halos that is four and a
        // half million vertices a frame that existed only to be thrown away.
        let attributes = ParticleAttributes(particles)
        self.drawnCount = other?.drawnCount ?? attributes.drawnCount
        self.particleCount = other?.particleCount ?? particles.count
        self.luminosityNormalisation =
            other?.luminosityNormalisation ?? attributes.luminosityNormalisation

        let library: MTLLibrary
        do {
            library = try ShaderCache.library(Shaders.source, on: device)
        } catch {
            throw RenderError.shaderCompilation("\(error)")
        }
        self.library = library

        func compute(_ name: String) throws -> MTLComputePipelineState {
            guard let function = library.makeFunction(name: name) else {
                throw RenderError.pipelineCreation("missing kernel \(name)")
            }
            do {
                return try device.makeComputePipelineState(function: function)
            } catch {
                throw RenderError.pipelineCreation("\(name): \(error)")
            }
        }

        func additive(
            _ vertexFunction: String, _ fragmentFunction: String, writing target: Int,
            attachments: Int = 2, format: MTLPixelFormat = .rgba16Float
        ) throws -> MTLRenderPipelineState {
            try Renderer.additive(
                vertexFunction, fragmentFunction, writing: target, attachments: attachments,
                format: format, library: library, device: device, dustRed: settings.dustReddening != 1)
        }
        dustPipeline = try additive("splatVertex", "dustFragment", writing: 1)
        dustGlowPipeline = try additive("splatVertex", "dustGlowFragment", writing: 0)
        splatPipeline = try additive("splatVertex", "splatFragment", writing: 0)
        starfieldPipeline = try additive("starfieldVertex", "starfieldFragment", writing: 0)
        galaxyFieldPipeline = try additive("galaxyFieldVertex", "galaxyFieldFragment", writing: 0)
        plainPipeline = try additive(
            "plainVertex", "plainFragment", writing: 0, attachments: 1)
        plainCompositePipeline = try compute("plainComposite")
        countPipeline = try additive(
            "countVertex", "countFragment", writing: 0, attachments: 1, format: .r32Float)

        resolvePipeline = try compute("resolve")
        brightPassPipeline = try compute("brightPass")
        downsamplePipeline = try compute("downsample")
        upsamplePipeline = try compute("upsampleAdd")
        compositePipeline = try compute("composite")
        spikePipeline = try compute("diffractionSpikes")
        compactPipeline = try compute("compactLight")

        guard let queue = device.makeCommandQueue() else { throw RenderError.noDevice }
        self.queue = queue

        func texture(
            _ width: Int, _ height: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage,
            shared: Bool = false
        ) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: max(width, 1), height: max(height, 1), mipmapped: false)
            descriptor.usage = usage
            descriptor.storageMode = shared ? .shared : .private
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw RenderError.textureAllocation
            }
            return texture
        }

        let scale = settings.supersample
        accumulation = try texture(
            settings.width * scale, settings.height * scale, .rgba16Float,
            [.renderTarget, .shaderRead])
        // Four channels, and they are four slabs of view depth rather than four colours: a
        // grain of dust writes into the slab it stands in, and a star reads back the ones in
        // front of it. That is the whole of what makes a lane pass in front of a bright
        // region rather than grey the picture down evenly.
        dustAccumulation = try texture(
            settings.plain ? 1 : settings.width * scale, settings.plain ? 1 : settings.height * scale,
            .rgba16Float, [.renderTarget, .shaderRead])
        resolved = try texture(
            settings.width, settings.height, .rgba16Float, [.shaderRead, .shaderWrite])
        columnDensity = try texture(
            settings.plain ? 1 : settings.width * scale / Self.columnCell,
            settings.plain ? 1 : settings.height * scale / Self.columnCell,
            .r32Float, [.renderTarget, .shaderRead])

        // The images of the post-processing, of the sizes its plan gives (#277).
        let post = PostPlan.sizes(for: settings)
        var down: [MTLTexture] = []
        var up: [MTLTexture] = []
        for level in post.levels {
            down.append(
                try texture(level.width, level.height, .rgba16Float, [.shaderRead, .shaderWrite]))
            up.append(
                try texture(level.width, level.height, .rgba16Float, [.shaderRead, .shaderWrite]))
        }
        bloomDown = down
        bloomUp = up

        spikeTexture = try texture(
            post.spikes.width, post.spikes.height, .rgba16Float, [.shaderRead, .shaderWrite])
        sharpSource = try texture(
            post.sharp.width, post.sharp.height, .rgba16Float, [.shaderRead, .shaderWrite])
        sharpSpikes = try texture(
            post.sharp.width, post.sharp.height, .rgba16Float, [.shaderRead, .shaderWrite])
        output = try texture(
            settings.width, settings.height, .rgba8Unorm, [.shaderRead, .shaderWrite], shared: true)

        let stride = MemoryLayout<SIMD3<Float>>.stride
        // Every array of `attributes` holds `count` values: makeBuffer(bytes:length:) copies
        // `length` bytes from the pointer it is given, so a one-element stand-in would have it
        // read off the end of the array.
        let count = attributes.count
        tracerScales = other?.tracerScales ?? attributes.tracerScales
        guard
            let positionBuffer = other?.positionBuffer ?? externalPositions
                ?? device.makeBuffer(length: count * stride, options: .storageModeShared),
            let populationBuffer = other?.populationBuffer
                ?? device.makeBuffer(
                    bytes: attributes.population,
                    length: count * 4, options: .storageModeShared),
            let formationBuffer = other?.formationBuffer ?? externalFormation
                ?? device.makeBuffer(
                    bytes: attributes.formation,
                    length: count * 4, options: .storageModeShared),
            let luminosityBuffer = other?.luminositySource
                ?? device.makeBuffer(
                    bytes: attributes.luminosity,
                    length: count * 4, options: .storageModeShared),
            let componentBuffer = other?.componentBuffer
                ?? device.makeBuffer(
                    bytes: attributes.component,
                    length: count * 4, options: .storageModeShared),
            let traitBuffer = other?.traitBuffer
                ?? device.makeBuffer(
                    bytes: attributes.traits,
                    length: count * MemoryLayout<SIMD2<Float>>.stride,
                    options: .storageModeShared),
            let rampKeyBuffer = other?.rampKeyBuffer
                ?? device.makeBuffer(
                    bytes: attributes.rampKeys,
                    length: count * 4,
                    options: .storageModeShared),
            let stellarBuffer = other?.stellarBuffer
                ?? device.makeBuffer(
                    bytes: StellarPopulation.table,
                    length: StellarPopulation.samples * MemoryLayout<SIMD2<Float>>.stride,
                    options: .storageModeShared),
            let galaxyBuffer = other?.galaxyBuffer
                ?? device.makeBuffer(
                    bytes: attributes.galaxy,
                    length: count * 4, options: .storageModeShared)
        else {
            throw RenderError.textureAllocation
        }
        self.galaxyBuffer = galaxyBuffer
        self.positionBuffer = positionBuffer
        self.populationBuffer = populationBuffer
        self.formationBuffer = formationBuffer
        self.luminositySource = luminosityBuffer
        self.componentBuffer = componentBuffer
        self.stellarBuffer = stellarBuffer
        self.traitBuffer = traitBuffer
        self.rampKeyBuffer = rampKeyBuffer
        galaxySlots = other?.galaxySlots ?? attributes.galaxySlots
        palette = GalaxyPalette(slots: galaxySlots)
        guard
            let rampBuffer = device.makeBuffer(
                bytes: [GalaxyRamp](repeating: .none, count: galaxySlots),
                length: galaxySlots * MemoryLayout<GalaxyRamp>.stride,
                options: .storageModeShared)
        else { throw RenderError.textureAllocation }
        self.rampBuffer = rampBuffer
        self.starBuffer = Renderer.makeStarfield(device: device, count: settings.starCount)
        let galaxies = BackgroundGalaxy.field(count: settings.galaxyCount)
        self.backgroundGalaxyBuffer =
            galaxies.isEmpty
            ? nil
            : device.makeBuffer(
                bytes: galaxies, length: galaxies.count * MemoryLayout<BackgroundGalaxy>.stride,
                options: .storageModeShared)
        if externalPositions == nil, other == nil {
            upload(positions: particles.positions)
        }
        if let source = other?.tracers { try setTracers(source) }
    }

    /// A renderer of its own size and look over the particles `other` draws: the buffers that
    /// hold a value a particle are `other`'s, so a run drawn in several formats pays for them
    /// once (#239). Its colours, arms and smoothing are set on it as on any other.
    public convenience init(sharing other: Renderer, settings: RenderSettings) throws {
        try self.init(particles: ParticleSystem(), settings: settings, sharing: other)
    }

    /// One over the mean light per unit mass of particles formed at `formation`, read on about
    /// fifty thousand of them.
    /// The dust's extinction per channel against its red (#478): `RenderSettings.reddening`.
    public static func reddening(_ scale: Float) -> SIMD4<Float> { RenderSettings.reddening(scale) }

    public static func luminosityNormalisation(formation: [Float]) -> Float {
        ParticleAttributes.luminosityNormalisation(formation: formation)
    }

    /// The deep sky behind the dust of the first render of a frame (#512), before the stars
    /// bind what they read.
    private func drawSky(_ encoder: MTLRenderCommandEncoder, camera: Camera, red: SIMD4<Float>) {
        guard let sky = settings.sky, sky.brightness > 0 else { return }
        if skyPipeline == nil {
            skyPipeline = try? Renderer.additive(
                "skyVertex", "skyFragment", writing: 0, attachments: 2, format: .rgba16Float,
                library: library, device: device)
        }
        guard let skyPipeline else { return }
        var params = SkyParams(
            sky, camera: camera, width: settings.width, height: settings.height,
            supersample: settings.supersample, turn: skyTurn)
        var red = red
        encoder.setRenderPipelineState(skyPipeline)
        encoder.setFragmentBytes(&params, length: MemoryLayout<SkyParams>.stride, index: 20)
        encoder.setFragmentBytes(&red, length: MemoryLayout<SIMD4<Float>>.stride, index: 21)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// The field stars `BackgroundStar.field` draws, in a buffer.
    private static func makeStarfield(device: MTLDevice, count: Int) -> MTLBuffer? {
        let stars = BackgroundStar.field(count: count)
        guard !stars.isEmpty else { return nil }
        return device.makeBuffer(
            bytes: stars, length: stars.count * MemoryLayout<BackgroundStar>.stride,
            options: .storageModeShared)
    }

    /// Binds the per-particle smoothing lengths. Without them every particle covers the same
    /// fixed number of pixels and the image resolves the sampling rather than the galaxy.
    public func setSmoothing(_ buffer: MTLBuffer?) { smoothingSource = buffer }

    /// Moves the grain on as `count` frames drawn would, for a run that resumes (#240).
    public func skipFrames(_ count: Int) {
        guard !settings.plain else { return }
        grain.skip(count)
    }

    /// Puts the grain where the video's frame `index` finds it, as `CUDARenderer.setGrain` does.
    public func setGrain(frame index: Int) {
        grain = FrameGrain()
        skipFrames(index)
    }

    /// Draws the light tracers `source` holds beside the massive particles (#238), each with
    /// the kernel the massive tree around it gives; nil draws none.
    public func setTracers(_ source: TracerDrawing?) throws {
        tracers = source
        guard source != nil, tracerPipelines == nil else { return }
        func additive(
            _ vertexFunction: String, _ fragmentFunction: String, writing target: Int,
            attachments: Int = 2, format: MTLPixelFormat = .rgba16Float
        ) throws -> MTLRenderPipelineState {
            try Renderer.additive(
                vertexFunction, fragmentFunction, writing: target, attachments: attachments,
                format: format, library: library, device: device, dustRed: settings.dustReddening != 1)
        }
        tracerPipelines = TracerPipelines(
            dust: try additive("splatTracerVertex", "dustFragment", writing: 1),
            splat: try additive("splatTracerVertex", "splatFragment", writing: 0),
            plain: try additive("plainTracerVertex", "plainFragment", writing: 0, attachments: 1),
            count: try additive(
                "countTracerVertex", "countFragment", writing: 0, attachments: 1, format: .r32Float))
        var fallback = SIMD4<UInt32>(Float(0.05).bitPattern, 0, 0, 0)
        tracerFallback = device.makeBuffer(bytes: &fallback, length: 16, options: .storageModeShared)
    }

    static func additive(
        _ vertexFunction: String, _ fragmentFunction: String, writing target: Int,
        attachments: Int, format: MTLPixelFormat, library: MTLLibrary, device: MTLDevice,
        dustRed: Bool = false, screenLaw: Bool = false
    ) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertexFunction)
        // The light fragments take a look's dust reddening only when it sets one (#478).
        let constants = MTLFunctionConstantValues()
        var red = dustRed
        constants.setConstantValue(&red, type: .bool, index: 20)
        // And a dust screen's colour law only in the inside library of a flight that has one (#506).
        if screenLaw {
            var law = true
            constants.setConstantValue(&law, type: .bool, index: 21)
        }
        descriptor.fragmentFunction = try library.makeFunction(
            name: fragmentFunction, constantValues: constants)
        for (index, format) in [format, format].prefix(attachments).enumerated() {
            guard let attachment = descriptor.colorAttachments[index] else { continue }
            attachment.pixelFormat = format
            attachment.writeMask = index == target ? .all : []
            attachment.isBlendingEnabled = index == target
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .one
        }
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw RenderError.pipelineCreation("\(fragmentFunction): \(error)")
        }
    }

    /// The tracers' buffers, at indices no massive draw binds, so one encoder serves both.
    private func bindTracers(_ encoder: MTLRenderCommandEncoder, _ source: TracerDrawing) {
        encoder.setVertexBuffer(drawnPositions ?? source.positions, offset: 0, index: 18)
        encoder.setVertexBuffer(source.velocities, offset: 0, index: 19)
        var scales = tracerScales
        encoder.setVertexBytes(&scales, length: scales.count * 4, index: 17)
        let spacing = source.tracerSpacing
        var depth = UInt32(spacing?.depth ?? 0)
        encoder.setVertexBuffer(spacing?.cells ?? tracerFallback, offset: 0, index: 14)
        encoder.setVertexBuffer(spacing?.frame ?? tracerFallback, offset: 0, index: 15)
        encoder.setVertexBytes(&depth, length: 4, index: 16)
    }

    /// `particles`, counted over `[massive drawn | tracers]`, split into the two draws' ranges.
    private func split(_ particles: Range<Int>) -> (massive: Range<Int>, tracers: Range<Int>) {
        let massive = particles.clamped(to: 0..<drawnCount)
        let light = particles.clamped(to: drawnCount..<(drawnCount + tracerCount))
        return (massive, (light.lowerBound - drawnCount)..<(light.upperBound - drawnCount))
    }

    /// Updates the spiral pattern for each galaxy. Called once per frame with the current
    /// galaxy centres and elapsed time, so the arms turn as a density wave.
    public func setDiskFrames(_ frames: [DiskFrame]) {
        guard !frames.isEmpty else { return }
        let length = frames.count * MemoryLayout<DiskFrame>.stride
        if frameBuffer == nil || frameCount != frames.count {
            frameBuffer = device.makeBuffer(length: length, options: .storageModeShared)
            frameCount = frames.count
        }
        frames.withUnsafeBytes { source in
            frameBuffer?.contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
        }
    }

    /// Each galaxy's colours from a look file's palette; a galaxy with no ramp, or past the
    /// palette's end, keeps the one-colour shading.
    public func setGalaxyColours(_ colours: [GalaxyColours]) {
        guard palette.set(colours) else { return }
        palette.ramps.withUnsafeBytes { source in
            rampBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
        }
    }

    /// Unified memory means this is a plain memcpy into a buffer the GPU already sees.
    public func upload(positions: [SIMD3<Float>]) {
        guard !positions.isEmpty else { return }
        positions.withUnsafeBytes { source in
            positionBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
        }
    }

    /// `apply(_:)` and `prepare` are `FrameStyling`'s, which the CUDA renderer shares.
    public func restyle(_ settings: RenderSettings, armPersistence: Float) {
        self.settings = settings
        self.armPersistence = armPersistence
    }

    /// Encodes the whole frame. Pass a drawable texture to present, or nil to render offscreen.
    public func encode(camera: Camera, into buffer: MTLCommandBuffer, present: MTLTexture? = nil) {
        encode(cameras: [camera], into: buffer, present: present)
    }

    /// One frame through the cameras its shutter passes (#297): the motion blur of a flight
    /// near matter. With several, the frame is the mean of a render through each but the last,
    /// the light averaged before the tone curve, and each render draws the point stars as the
    /// streaks they leave on the way to the next camera. Only a frame drawn from inside is; any
    /// other draws through the middle camera.
    /// Between the matter's slabs and the eye's, each render is drawn with both and dissolved:
    /// slid from one to the other, their boundaries swept the disk (#396).
    public func encode(cameras: [Camera], into buffer: MTLCommandBuffer, present: MTLTexture? = nil) {
        guard !cameras.isEmpty else { return }
        // A look that asks for the dust's volume draws through the inside's library wherever
        // the camera is (#582): with no flight, as a frame that takes nothing else of it.
        let asked = inside
        let layers = volumeLayers(asked)
        guard let frame = asked ?? (layers > 0 ? .outside : nil), !settings.plain,
            let pass = insideResources(volume: layers > 0)
        else {
            volumeDrawn = false
            encodeSplat(camera: cameras[cameras.count / 2], into: buffer)
            encodePost(into: buffer, present: present)
            return
        }
        inside = frame
        defer { inside = asked }
        // No stack to cross-fade under the volume: the frame is drawn once.
        let stacks: [(eyeSlabs: Float?, weight: Float)] = layers > 0 ? [(nil, 1)] : frame.stacks
        let renders = max(cameras.count - 1, 1)
        let starBloom = frame.settings.starBloom
        // The share of the sky's light the bloom sees (#509): below 1 the sky is drawn last
        // and its light kept out of the bloom's source but for that share.
        let skyBloom = settings.sky.map { $0.brightness > 0 ? min(max($0.bloom, 0), 1) : 1 } ?? 1
        let source = starBloom < 1 || skyBloom < 1 ? bloomTarget() : nil
        for index in 0..<renders {
            for (layer, stack) in stacks.enumerated() {
                inside?.eyeSlabs = stack.eyeSlabs
                let weight = stack.weight / Float(renders)
                let after = index > 0 || layer > 0
                // The light before the point stars goes to the bloom whole, theirs in part, and
                // the sky's, drawn last, in its own part: the source is (1 - s) before the stars,
                // (s - k) before the sky and k all of it, s the stars' share and k the sky's.
                var split = false
                var skySplit = false
                let stars = starBloom < 1 ? starBloom : 1
                encodeSplat(
                    camera: cameras[index], into: buffer,
                    next: index + 1 < cameras.count ? cameras[index + 1] : nil,
                    beforeStars: starBloom < 1
                        ? source.map { source in
                            {
                                split = true
                                self.encodeInsideResolve(
                                    into: buffer, pass, source, weight: weight * (1 - starBloom),
                                    after: after)
                            }
                        } : nil,
                    beforeSky: skyBloom < 1
                        ? source.map { source in
                            {
                                self.encodeInsideResolve(
                                    into: buffer, pass, source,
                                    weight: weight * ((split ? stars : 1) - skyBloom), after: after || split)
                                skySplit = true
                            }
                        } : nil)
                encodeInsideResolve(into: buffer, pass, resolved, weight: weight, after: after)
                if let source {
                    let last = skySplit ? skyBloom : (split ? starBloom : 1)
                    encodeInsideResolve(
                        into: buffer, pass, source, weight: weight * last, after: after || split || skySplit)
                }
            }
        }
        encodePost(into: buffer, present: present, resolved: true, bloomFrom: source)
    }

    /// `accumulation` averaged down into `target`, `weight` of it, added to what is there
    /// `after` the first render of a frame.
    private func encodeInsideResolve(
        into buffer: MTLCommandBuffer, _ pass: InsidePass, _ target: MTLTexture, weight: Float, after: Bool
    ) {
        guard let compute = buffer.makeComputeCommandEncoder() else { return }
        var factor = UInt32(settings.supersample)
        var share = SIMD2<Float>(weight, after ? 1 : 0)
        dispatch(compute, pass.resolve, into: target) { encoder in
            encoder.setTexture(accumulation, index: 0)
            encoder.setTexture(target, index: 2)
            encoder.setBytes(&factor, length: 4, index: 0)
            encoder.setBytes(&share, length: 8, index: 1)
        }
        compute.endEncoding()
    }

    private func bloomTarget() -> MTLTexture? {
        if bloomSource == nil {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: resolved.pixelFormat, width: resolved.width, height: resolved.height,
                mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            bloomSource = device.makeTexture(descriptor: descriptor)
        }
        return bloomSource
    }

    /// Builds what a frame drawn from inside needs now, so that the first frame that is does not
    /// wait for it (#298).
    public func prepareInside() { _ = insideResources() }

    private func kindCounts() -> MTLTexture? {
        if kindDensity == nil {
            let size = FramePlan.columnSize(settings)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rg32Float, width: max(size.width, 1), height: max(size.height, 1),
                mipmapped: true)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            kindDensity = device.makeTexture(descriptor: descriptor)
        }
        return kindDensity
    }

    /// Nil when the inside of a galaxy cannot be drawn here, and the frame is then drawn as any
    /// other; `insideFailure` says why.
    private func insideResources(volume: Bool = false) -> InsidePass? {
        let starField = inside?.settings.starField ?? false
        if let held = insidePass, held.starField != starField { insidePass = nil }
        if let held = volumePass, held.starField != starField { volumePass = nil }
        if volume {
            if volumePass == nil, volumeFailure == nil {
                do {
                    volumePass = try InsidePass(
                        device: device, particles: drawnCount, dustRed: settings.dustReddening != 1,
                        volume: true, starField: starField)
                } catch {
                    noteVolumeFailure("\(error)")
                }
            }
            if let volumePass { return volumePass }
        }
        if insidePass == nil, insideFailure == nil {
            do {
                insidePass = try InsidePass(
                    device: device, particles: drawnCount, dustRed: settings.dustReddening != 1,
                    screenLaw: inside?.settings.dustScreen?.law != nil, starField: starField)
            } catch {
                insideFailure = "\(error)"
            }
        }
        return insidePass
    }

    /// The layers of the dust's volume a frame set to `frame` is drawn with (#582), 0 for the
    /// slabs: what its flight or its look asks for. None for the raw look, nor beside light
    /// tracers, whose grains the volume's passes do not lay: a take's pass draws with the slabs.
    private func volumeLayers(_ frame: InsideFrame?) -> Int {
        guard !settings.plain, tracerCount == 0, volumeFailure == nil else { return 0 }
        return DustVolume.layers(look: settings.dustVolume, inside: frame?.settings)
    }

    /// The dust a cloud is given for `dustClouds` 1: per particle drawn, as a grain's is.
    private var cloudAmount: Float {
        settings.dustClouds * 1_000_000 / Float(max(drawnCount + tracerCount, 1))
    }

    /// Throws when the look asks for clouds the frame's moment has none of, or for clouds with
    /// no volume to draw them into.
    public func checkClouds() throws {
        guard settings.dustClouds > 0, !settings.plain, let clouds else { return }
        guard settings.dustVolume > 0 else {
            throw RenderError.unsupported("dustClouds without a dustVolume to draw them into")
        }
        _ = try clouds.moment(time: time, amount: cloudAmount)
    }

    /// The clouds of the frame's moment on the GPU and those `camera` sees; nil, with
    /// `cloudsFailure` saying why, when the look asks for clouds that cannot be drawn.
    private func cloudResources(camera: Camera) -> (
        points: MTLBuffer, order: MTLBuffer, view: DustClouds.View, uniforms: CloudUniforms
    )? {
        guard cloudsFailure == nil else { return nil }
        func fail(_ reason: String) {
            cloudsFailure = reason
            FileHandle.standardError.write(Data("dust clouds: not drawn, \(reason)\n".utf8))
        }
        guard let clouds else {
            fail("the look asks for dustClouds and no clouds were given for the take")
            return nil
        }
        do {
            let moment = try clouds.moment(time: time, amount: cloudAmount)
            guard !moment.points.isEmpty else { return nil }
            var young: StarGroups.Moment?
            if bubbles != nil, let frame = inside, frame.settings.starGroups {
                young = try groups?.moment(
                    time: time, count: drawnCount, laws: StarGroups.Laws(frame.settings))
            }
            let key = CloudKey(
                serial: moment.serial, groups: young?.serial ?? 0,
                amount: settings.dustBubbles, life: settings.nebulaMyr)
            if cloudPoints?.key != key {
                var points = moment.points
                if let bubbles, key.amount > 0 {
                    let dust = cloudAmount * clouds.laws.dust
                    let youngGas = bubbles.populations(
                        time: time,
                        positions: positionBuffer.contents().assumingMemoryBound(to: SIMD3<Float>.self),
                        groups: young, dust: dust * min(key.amount, 1))
                    let firstEnvelope = points.count
                    DustBubbles.gather(youngGas.envelopes, into: &points)
                    DustBubbles.sweep(
                        &points, by: youngGas.sources, amount: key.amount, gasMass: bubbles.gasMass,
                        dustPerParticle: dust, life: key.life, firstEnvelope: firstEnvelope)
                }
                let length = points.count * MemoryLayout<CloudPoint>.stride
                guard
                    let buffer = device.makeBuffer(
                        bytes: points, length: length, options: .storageModeShared)
                else { throw RenderError.textureAllocation }
                cloudPoints = (key, points, buffer)
            }
            guard let cached = cloudPoints else { return nil }
            let view = DustClouds.view(
                cached.points, camera: camera, height: settings.height,
                aspect: Float(settings.width) / Float(max(settings.height, 1)), laws: clouds.laws)
            if ProcessInfo.processInfo.environment["SILLAGE_CLOUDS_LOG"] != nil {
                FileHandle.standardError.write(
                    Data(
                        "dust clouds: \(view.order.count) of \(cached.points.count) in view, \(view.clumps) clumps, by level \(view.drawn)\n"
                            .utf8))
            }
            guard !view.order.isEmpty,
                let order = device.makeBuffer(
                    bytes: view.order, length: view.order.count * MemoryLayout<UInt32>.stride,
                    options: .storageModeShared)
            else { return nil }
            return (
                cached.buffer, order, view,
                CloudUniforms(
                    camera: camera, width: settings.width, height: settings.height,
                    scale: settings.supersample, laws: clouds.laws)
            )
        } catch {
            fail("\(error)")
            return nil
        }
    }

    /// Throws when the flight asks for the young stars' groups and the frame's moment has none.
    public func checkGroups() throws {
        guard let frame = inside, frame.settings.starGroups else { return }
        guard let groups else {
            throw StarGroups.Failure.missing("the scene's groups folder, which was not given")
        }
        _ = try groups.moment(time: time, count: drawnCount, laws: StarGroups.Laws(frame.settings))
    }

    /// What the frame draws in place of the particles' own, on the GPU: its moment's young groups
    /// and open clusters, and the take's globular clusters; nil when it draws none of them.
    /// A moment that cannot be had leaves the groups out, with `groupsFailure` saying why.
    private func drawnResources() -> HeldDrawn? {
        guard let frame = inside else { return nil }
        let settings = frame.settings
        var moment: StarGroups.Moment?
        if settings.starGroups, groupsFailure == nil {
            func fail(_ reason: String) {
                groupsFailure = reason
                FileHandle.standardError.write(Data("star groups: not drawn, \(reason)\n".utf8))
            }
            if let groups {
                do {
                    moment = try groups.moment(time: time, count: drawnCount, laws: StarGroups.Laws(settings))
                } catch {
                    fail("\(error)")
                }
            } else {
                fail("the flight asks for starGroups and no groups were given for the take")
            }
        }
        let globular = settings.globulars > 0 && !globulars.isEmpty
        guard moment != nil || globular else { return nil }
        if let held = drawnParticles, held.moment == moment?.serial,
            held.globulars == (globular ? globularSerial : nil)
        {
            return held
        }
        let drawn = DrawnParticles(moment: moment, globulars: globular ? globulars : [], count: drawnCount)
        let entries = drawn.entries
        let length = max(entries.count, 1) * MemoryLayout<DrawnParticle>.stride
        // A new buffer for each moment: a frame still being drawn may read the last one.
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
            groupsFailure = "\(RenderError.textureAllocation)"
            return nil
        }
        entries.withUnsafeBytes {
            guard let base = $0.baseAddress else { return }
            buffer.contents().copyMemory(from: base, byteCount: $0.count)
        }
        let held = HeldDrawn(
            moment: moment?.serial, globulars: globular ? globularSerial : nil, buffer: buffer, drawn: drawn)
        drawnParticles = held
        return held
    }

    /// The buffer of how many particles each particle stands for, the globular clusters' light
    /// in particles' (#591); nil when the frame draws none.
    private func standingResources(_ drawn: DrawnParticles) -> MTLBuffer? {
        guard drawn.globulars > 0 else { return nil }
        if let held = standing, held.globulars == globularSerial, held.count == drawnCount {
            return held.buffer
        }
        let many = Globulars.standing(globulars, count: drawnCount)
        guard
            let buffer = many.withUnsafeBytes({
                device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
            })
        else { return nil }
        standing = (globularSerial, drawnCount, buffer)
        return buffer
    }

    private func noteVolumeFailure(_ reason: String) {
        guard volumeFailure == nil else { return }
        volumeFailure = reason
        FileHandle.standardError.write(Data("dust volume: drawn with the slabs, \(reason)\n".utf8))
    }

    /// The particle passes of a frame, as its plan lists them (`FramePlan`, which the CUDA
    /// renderer executes too). `particles` and `stages` draw part of the splat into what
    /// earlier parts left, for `render(camera:slice:)`; the first part clears and draws the
    /// star field.
    private func encodeSplat(
        camera: Camera, into buffer: MTLCommandBuffer, particles: Range<Int>? = nil,
        stages: ClosedRange<UInt32> = 0...1, first: Bool = true, next: Camera? = nil,
        beforeStars: (() -> Void)? = nil, beforeSky: (() -> Void)? = nil
    ) {
        // From inside a galaxy (#297): the passes its text changes come from its own library.
        // Not for a frame drawn in parts, which the canvas alone asks for.
        let within = settings.plain || particles != nil ? nil : inside
        var layers = within == nil ? 0 : volumeLayers(within)
        var deep = within.flatMap { _ in insideResources(volume: layers > 0) }
        // The dust's volume (#582): its two images, of this frame's grid and layers.
        var volume: InsidePass.Volume?
        if layers > 0 {
            let grid = DustVolume.gridSize(settings)
            volume =
                deep?.volume == nil
                ? nil
                : deep?.volumeTargets(layers: layers, width: grid.width, height: grid.height, device: device)
            if let volume {
                volumePass = deep ?? volumePass
                volumeBytes = volume.bytes
            } else {
                noteVolumeFailure(volumeFailure ?? "its images could not be made")
                layers = 0
                deep = within.flatMap { _ in insideResources() }
            }
        }
        volumeDrawn = volume != nil
        // The dust clouds (#583): the moment's, and those this camera sees.
        let clouded = volume != nil && settings.dustClouds > 0 ? cloudResources(camera: camera) : nil
        cloudsDrawn = clouded?.view.clumps ?? 0
        // The young stars' groups (#589) and the clusters (#591): every pass draws the young
        // particles at their groups' place and with their kernels as tight, the clusters' a few
        // parsecs long and the globulars' as bright as several, from copies of the positions,
        // the kernel lengths and the light read in place of the particles' own.
        groupsDrawn = 0
        clustersDrawn = 0
        globularsDrawn = 0
        var many: MTLBuffer?
        if within != nil, let held = drawnResources() {
            let drawn = held.drawn
            do {
                if youngGather == nil { youngGather = try YoungGather(device: device) }
                let copies = try youngGather?.encode(
                    positions: drawnPositions ?? positionBuffer, offset: positionOffset,
                    smoothing: smoothingSource, luminosity: drawn.globulars > 0 ? luminositySource : nil,
                    count: drawnCount, drawn: held.buffer, drawnCount: drawn.entries.count, into: buffer)
                gatheredPositions = copies?.positions
                gatheredSmoothing = copies?.smoothing
                gatheredLuminosity = copies?.luminosity
                groupsDrawn = drawn.groups
                clustersDrawn = drawn.clusters
                globularsDrawn = drawn.globulars
                many = standingResources(drawn)
            } catch {
                groupsFailure = "\(error)"
                FileHandle.standardError.write(Data("star groups: not drawn, \(error)\n".utf8))
            }
        }
        defer {
            gatheredPositions = nil
            gatheredSmoothing = nil
            gatheredLuminosity = nil
        }
        let counted = deep != nil && (within?.settings.neighbours ?? 0) > 0 ? kindCounts() : nil
        let column = counted ?? columnDensity
        // Its own pipelines, so a look without the web draws what it always drew.
        let wide = (settings.width * settings.supersample, settings.height * settings.supersample)
        let web =
            FramePlan.drawsWeb(settings, stages: stages) && clouded == nil
            ? (deep == nil
                ? webResources()
                : deep?.webPass(
                    device: device, width: wide.0, height: wide.1,
                    coarse: within?.settings.dustScreen == nil ? DustWeb.carrierCoarse : 1))
            : nil
        let plan = FramePlan(
            settings: settings, camera: camera, time: time, drawnCount: drawnCount,
            tracerCount: tracerCount, luminosityNormalisation: luminosityNormalisation,
            mapped: palette.mapped, laceScale: web?.scale, stages: stages, first: first,
            counted: counted != nil, volume: volume != nil, clouds: clouded != nil)
        if first { drawn = plan }
        let parts = split(particles ?? 0..<(drawnCount + tracerCount))
        let traced =
            tracerCount > 0
            ? tracers.flatMap { source in tracerPipelines.map { (source: source, pipelines: $0) } }
            : nil
        let uniformsLength = MemoryLayout<SplatUniforms>.stride
        let webLength = MemoryLayout<WebUniforms>.stride
        let deepTracers = traced == nil ? nil : deep?.tracerPipelines(device: device)
        // Near a disk the lace is carried through its dust layer's depth, within the radii the
        // settings give.
        var webbed = plan.web
        if let within, deep != nil {
            webbed?.carrier.z = within.settings.web[0]
            webbed?.carrier.w = within.settings.web[1]
        }
        if let web { webbed?.carrier.x = Float(web.coarse) }
        // A dust screen's tile (#506), read by the inside library's resolve.
        var screen = ScreenUniforms()
        var screenTile: MTLTexture?
        var screenLut: MTLTexture?
        if let ref = within?.settings.dustScreen, web != nil, deep != nil {
            do {
                let loaded = try deep!.screenTile(ref, device: device)
                screenTile = loaded.texture
                screenLut = loaded.lut
                screen.front = ScreenUniforms.front(ref)
                if let lut = loaded.tile.lut {
                    screen.renew = SIMD4(
                        ref.renew / Float(Physics.megayearsPerTimeUnit), 1, lut.range[0], lut.range[1])
                } else {
                    screen.renew = SIMD4(ref.renew / Float(Physics.megayearsPerTimeUnit), 0, 0, 1)
                }
                screen.shape = SIMD4(
                    Float(ref.galaxy + 1), loaded.tile.radii[0], loaded.tile.radii[1],
                    ref.rest / Float(Physics.megayearsPerTimeUnit))
                screen.depth = SIMD4(ref.depth, 0, 0, 0)
                if ref.dabs != nil, loaded.tile.lut == nil {
                    FileHandle.standardError.write(Data("dust screen: dabs need a tile with a lut\n".utf8))
                } else {
                    screen.dabs(ref.dabs)
                }
            } catch {
                FileHandle.standardError.write(Data("dust screen: \(error)\n".utf8))
            }
        }
        // Where its grains are spread over two slabs, each galaxy's dust in a carrier of its
        // own, so that two disks one behind the other are each multiplied by their own web.
        var apart: [(carrier: MTLTexture, tags: MTLTexture)]?
        if let within, web != nil {
            let count = InsideUniforms(
                within, camera: camera, next: next, settings: settings, splat: plan.splat, volume: layers
            ).websApart(galaxies: galaxySlots)
            if count > 1 { apart = deep?.webTargets(count, device: device) }
        }
        if volume != nil { volumePass = deep ?? volumePass } else { insidePass = deep ?? insidePass }

        // What a pass reads of the inside of a galaxy behind its own uniforms.
        func insideUniforms(_ within: InsideFrame, _ uniforms: SplatUniforms) -> InsideUniforms {
            var inside = InsideUniforms(
                within, camera: camera, next: next, settings: settings, splat: uniforms, volume: layers)
            if many != nil { inside.manyStars = Globulars.manyStars }
            return inside
        }

        // The uniforms of a pass that reads the inside of a galaxy behind them.
        func bindDeep(_ encoder: MTLRenderCommandEncoder, _ uniforms: SplatUniforms) {
            guard let within else { return }
            var both = InsideSplatUniforms(splat: uniforms, inside: insideUniforms(within, uniforms))
            encoder.setVertexBytes(&both, length: MemoryLayout<InsideSplatUniforms>.stride, index: 4)
        }

        // What the dust in front of it takes from the dust's glow under the volume (#582), a
        // colour at a time, which the glow's passes read beside the finished dust.
        var veil = Self.reddening(settings.dustReddening) * min(max(settings.dustVolumeGlow, 0), 1)
        func bindVeil(_ encoder: MTLRenderCommandEncoder) {
            guard volume != nil else { return }
            encoder.setFragmentBytes(&veil, length: MemoryLayout<SIMD4<Float>>.stride, index: 26)
        }

        // The stars to draw are listed once the column density they read is counted, before
        // the passes that draw: they go with the stars.
        let starred = stages.contains(1) && (within?.settings.stars ?? 0) > 0 && drawnCount > 0
        func listStars() {
            guard starred, let within, let deep else { return }
            let uniforms = plan.uniforms(for: .stars)
            var both = InsideSplatUniforms(splat: uniforms, inside: insideUniforms(within, uniforms))
            deep.encodeList(into: buffer) { encoder in
                encoder.setBuffer(drawnBuffer, offset: positionOffset, index: 0)
                encoder.setBuffer(luminosityBuffer, offset: 0, index: 2)
                encoder.setBuffer(componentBuffer, offset: 0, index: 3)
                encoder.setBytes(&both, length: MemoryLayout<InsideSplatUniforms>.stride, index: 4)
                encoder.setBuffer(galaxyBuffer, offset: 0, index: 5)
                encoder.setBuffer(smoothingBuffer, offset: 0, index: 7)
                encoder.setBuffer(formationBuffer, offset: 0, index: 8)
                encoder.setBuffer(traitBuffer, offset: 0, index: 10)
                // Read only when the uniforms say a particle stands for many.
                encoder.setBuffer(many ?? traitBuffer, offset: 0, index: 13)
                encoder.setTexture(column, index: 0)
            }
        }

        func descriptor(_ targets: [MTLTexture], load: MTLLoadAction = .clear)
            -> MTLRenderPassDescriptor
        {
            let pass = MTLRenderPassDescriptor()
            for (index, target) in targets.enumerated() {
                pass.colorAttachments[index].texture = target
                pass.colorAttachments[index].loadAction = load
                pass.colorAttachments[index].clearColor = MTLClearColor(
                    red: 0, green: 0, blue: 0, alpha: 0)
                pass.colorAttachments[index].storeAction = .store
            }
            return pass
        }

        // The light and the dust: one encoder for every pass that draws into them, opened by
        // the first of them.
        var frame: MTLRenderCommandEncoder?
        func frameEncoder() -> MTLRenderCommandEncoder? {
            if frame == nil {
                listStars()
                frame = buffer.makeRenderCommandEncoder(
                    descriptor: descriptor(
                        [accumulation, dustAccumulation], load: plan.clears ? .clear : .load))
            }
            return frame
        }

        func bindParticles(_ encoder: MTLRenderCommandEncoder) {
            encoder.setVertexBuffer(drawnBuffer, offset: positionOffset, index: 0)
            encoder.setVertexBuffer(populationBuffer, offset: 0, index: 1)
            encoder.setVertexBuffer(formationBuffer, offset: 0, index: 8)
            encoder.setVertexBuffer(luminosityBuffer, offset: 0, index: 2)
            encoder.setVertexBuffer(componentBuffer, offset: 0, index: 3)
            encoder.setVertexBuffer(galaxyBuffer, offset: 0, index: 5)
            encoder.setVertexBuffer(frameBuffer, offset: 0, index: 6)
            encoder.setVertexBuffer(smoothingBuffer, offset: 0, index: 7)
            encoder.setVertexBuffer(stellarBuffer, offset: 0, index: 9)
            encoder.setVertexBuffer(traitBuffer, offset: 0, index: 10)
            encoder.setVertexBuffer(rampKeyBuffer, offset: 0, index: 11)
            encoder.setVertexBuffer(rampBuffer, offset: 0, index: 12)
            encoder.setVertexTexture(column, index: 0)
            if let traced { bindTracers(encoder, traced.source) }
        }

        // The part's massive particles, then its light tracers. Each draw throws away the
        // particles belonging to another pass in the vertex stage, before any fragment work,
        // so the cost of a second pass over the buffer is a vertex shader and nothing else.
        // Compacting each draw's particles into its own index list was measured in #35: the
        // vertex stage did not shrink and the frame got slower.
        func drawParts(
            _ encoder: MTLRenderCommandEncoder, massive: MTLRenderPipelineState,
            tracers: MTLRenderPipelineState?
        ) {
            if !parts.massive.isEmpty {
                encoder.setRenderPipelineState(massive)
                encoder.drawPrimitives(
                    type: .point, vertexStart: parts.massive.lowerBound,
                    vertexCount: parts.massive.count)
            }
            if let tracers, !parts.tracers.isEmpty {
                encoder.setRenderPipelineState(tracers)
                encoder.drawPrimitives(
                    type: .point, vertexStart: parts.tracers.lowerBound,
                    vertexCount: parts.tracers.count)
            }
        }

        let bubbleShare = bubbles != nil ? min(max(settings.dustBubbles, 0), 1) : 0
        // The HII regions after the stars, through the same dust (#529); massive particles alone.
        func drawNebulae(_ encoder: MTLRenderCommandEncoder) {
            let puffs = settings.nebulae * (1 - bubbleShare)
            guard puffs > 0, !settings.plain, !parts.massive.isEmpty,
                let pipeline = nebulaPipeline(deep)
            else { return }
            var nebula = [
                SIMD4<Float>(puffs, settings.nebulaSize, settings.nebulaMyr, settings.nebulaSizes),
                SIMD4<Float>(settings.nebulaColour, settings.nebulaStretch),
            ]
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&nebula, length: MemoryLayout<SIMD4<Float>>.stride * 2, index: 24)
            encoder.drawPrimitives(
                type: .point, vertexStart: parts.massive.lowerBound * Self.nebulaPuffs,
                vertexCount: parts.massive.count * Self.nebulaPuffs)
        }

        for pass in plan.passes {
            var uniforms = plan.uniforms(for: pass)
            switch pass {
            case .column:
                guard
                    let encoder = buffer.makeRenderCommandEncoder(
                        descriptor: descriptor([column]))
                else { continue }
                encoder.setRenderPipelineState(counted == nil ? countPipeline : deep?.kinds ?? countPipeline)
                encoder.setVertexBuffer(drawnBuffer, offset: positionOffset, index: 0)
                encoder.setVertexBuffer(componentBuffer, offset: 0, index: 3)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                // The inside library's count reads its uniforms with the inside behind them.
                if counted != nil { bindDeep(encoder, uniforms) }
                encoder.setVertexBuffer(formationBuffer, offset: 0, index: 8)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: drawnCount)
                if let traced {
                    encoder.setRenderPipelineState(
                        counted == nil ? traced.pipelines.count : deep?.tracerKinds ?? traced.pipelines.count)
                    bindTracers(encoder, traced.source)
                    encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: tracerCount)
                }
                encoder.endEncoding()
                if let counted, let blit = buffer.makeBlitCommandEncoder() {
                    blit.generateMipmaps(for: counted)
                    blit.endEncoding()
                }

            case .webCarrier:
                guard let web, var webUniforms = webbed else { continue }
                for (index, target) in (apart ?? [(web.carrier, web.tags)]).enumerated() {
                    guard
                        let encoder = buffer.makeRenderCommandEncoder(
                            descriptor: descriptor([target.carrier, target.tags]))
                    else { continue }
                    encoder.setVertexBuffer(drawnBuffer, offset: positionOffset, index: 0)
                    encoder.setVertexBuffer(formationBuffer, offset: 0, index: 8)
                    encoder.setVertexBuffer(luminosityBuffer, offset: 0, index: 2)
                    encoder.setVertexBuffer(componentBuffer, offset: 0, index: 3)
                    encoder.setVertexBuffer(galaxyBuffer, offset: 0, index: 5)
                    encoder.setVertexBuffer(frameBuffer, offset: 0, index: 6)
                    encoder.setVertexBuffer(smoothingBuffer, offset: 0, index: 7)
                    encoder.setVertexBuffer(traitBuffer, offset: 0, index: 10)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    if let within {
                        var both = InsideSplatUniforms(
                            splat: uniforms, inside: insideUniforms(within, uniforms))
                        if apart != nil { both.inside.webOnly = Float(index + 1) }
                        encoder.setVertexBytes(
                            &both, length: MemoryLayout<InsideSplatUniforms>.stride, index: 4)
                    }
                    encoder.setVertexBytes(&webUniforms, length: webLength, index: 13)
                    if let traced { bindTracers(encoder, traced.source) }
                    drawParts(
                        encoder, massive: web.carrierPipeline,
                        tracers: traced == nil ? nil : web.tracerCarrier)
                    encoder.endEncoding()
                }
                // The young knots' gas, carried apart and lit in the HII colour (#543).
                if settings.nebulaWeb > 0, !settings.plain, !parts.massive.isEmpty,
                    let encoder = buffer.makeRenderCommandEncoder(
                        descriptor: descriptor([web.nebulaTargets.carrier, web.nebulaTargets.tags]))
                {
                    encoder.setVertexBuffer(drawnBuffer, offset: positionOffset, index: 0)
                    encoder.setVertexBuffer(formationBuffer, offset: 0, index: 8)
                    encoder.setVertexBuffer(luminosityBuffer, offset: 0, index: 2)
                    encoder.setVertexBuffer(componentBuffer, offset: 0, index: 3)
                    encoder.setVertexBuffer(galaxyBuffer, offset: 0, index: 5)
                    encoder.setVertexBuffer(frameBuffer, offset: 0, index: 6)
                    encoder.setVertexBuffer(smoothingBuffer, offset: 0, index: 7)
                    encoder.setVertexBuffer(traitBuffer, offset: 0, index: 10)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    if let within {
                        var both = InsideSplatUniforms(
                            splat: uniforms, inside: insideUniforms(within, uniforms))
                        encoder.setVertexBytes(
                            &both, length: MemoryLayout<InsideSplatUniforms>.stride, index: 4)
                    }
                    encoder.setVertexBytes(&webUniforms, length: webLength, index: 13)
                    var nebula = SIMD4<Float>(settings.nebulaWeb, settings.nebulaMyr, 0, 0)
                    encoder.setVertexBytes(&nebula, length: MemoryLayout<SIMD4<Float>>.stride, index: 24)
                    encoder.setRenderPipelineState(web.nebulaCarrier)
                    encoder.drawPrimitives(
                        type: .point, vertexStart: parts.massive.lowerBound, vertexCount: parts.massive.count)
                    encoder.endEncoding()
                }

            case .volume:
                guard let deep, let volume, let pipelines = deep.volume else { continue }
                let target = MTLRenderPassDescriptor()
                target.colorAttachments[0].texture = volume.laid
                target.colorAttachments[0].loadAction = .clear
                target.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                target.colorAttachments[0].storeAction = .store
                target.renderTargetArrayLength = volume.layers
                guard let encoder = buffer.makeRenderCommandEncoder(descriptor: target) else { continue }
                bindParticles(encoder)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                bindDeep(encoder, uniforms)
                // The copies a grain is drawn in, and the accumulation pixels to a cell.
                var grid = SIMD4<Float>(
                    Float(DustVolume.copies), Float(wide.0) / Float(volume.laid.width), 0, 0)
                encoder.setVertexBytes(&grid, length: MemoryLayout<SIMD4<Float>>.stride, index: 25)
                func lay(_ pipeline: MTLRenderPipelineState) {
                    guard !parts.massive.isEmpty else { return }
                    encoder.setRenderPipelineState(pipeline)
                    encoder.drawPrimitives(
                        type: .point, vertexStart: parts.massive.lowerBound,
                        vertexCount: parts.massive.count, instanceCount: DustVolume.copies)
                }
                // The grains the frame's own passes lay in its dust target, each in its layers.
                if let clouded {
                    // Under the clouds the grains lay none: the clumps, a level at a time.
                    var cloud = clouded.uniforms
                    encoder.setRenderPipelineState(pipelines.clouds)
                    encoder.setVertexBuffer(clouded.points, offset: 0, index: 28)
                    encoder.setVertexBuffer(clouded.order, offset: 0, index: 29)
                    func lay(level: Int, haze: Bool, clouds: Int) {
                        guard clouds > 0 else { return }
                        cloud.pass = SIMD4(Float(level), haze ? 1 : 0, grid.x, grid.y)
                        encoder.setVertexBytes(&cloud, length: MemoryLayout<CloudUniforms>.stride, index: 27)
                        encoder.drawPrimitives(
                            type: .point, vertexStart: 0, vertexCount: clouds << (2 * level),
                            instanceCount: DustVolume.copies)
                    }
                    lay(level: 0, haze: true, clouds: clouded.view.order.count)
                    for (level, clouds) in clouded.view.laid.enumerated() {
                        lay(level: level, haze: false, clouds: clouds)
                    }
                } else if web != nil, var webUniforms = webbed {
                    encoder.setVertexBytes(&webUniforms, length: webLength, index: 13)
                    lay(pipelines.web)
                } else {
                    lay(pipelines.dust)
                }
                encoder.endEncoding()
                deep.encodeFill(volume, into: buffer)

            case .clouds:
                guard let volume, let pipelines = deep?.volume, let clouded, let encoder = frameEncoder()
                else { continue }
                var cloud = clouded.uniforms
                encoder.setVertexBuffer(clouded.points, offset: 0, index: 28)
                encoder.setVertexBuffer(clouded.order, offset: 0, index: 29)
                // The haze first and the smallest clumps last: the faintest sums while the dust
                // target's half floats are finest.
                func drawClouds(_ pipeline: MTLRenderPipelineState) {
                    encoder.setRenderPipelineState(pipeline)
                    func draw(level: Int, haze: Bool, clouds: Int) {
                        guard clouds > 0 else { return }
                        cloud.pass = SIMD4(Float(level), haze ? 1 : 0, 0, 0)
                        encoder.setVertexBytes(&cloud, length: MemoryLayout<CloudUniforms>.stride, index: 27)
                        encoder.drawPrimitives(
                            type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                            instanceCount: clouds << (2 * level))
                    }
                    draw(level: 0, haze: true, clouds: clouded.view.order.count)
                    for (level, clouds) in clouded.view.drawn.enumerated() {
                        draw(level: level, haze: false, clouds: clouds)
                    }
                }
                drawClouds(pipelines.cloudDust)
                // Their glow from the same clumps, each through the dust in front of it.
                // And where stars have just formed, the HII regions' colour from the same clumps.
                if settings.dustGlow > 0 || settings.nebulaWeb > 0 || bubbleShare * settings.nebulae > 0 {
                    var glow = SIMD4<Float>(settings.dustGlowColour, settings.dustGlow)
                    var nebula = SIMD4<Float>(
                        settings.nebulaColour,
                        (1 - bubbleShare) * settings.nebulaWeb * (clouds?.laws.nebula ?? 0))
                    var rim = settings.nebulae
                    encoder.setFragmentBytes(&rim, length: MemoryLayout<Float>.stride, index: 2)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.setFragmentBytes(&nebula, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                    bindVeil(encoder)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    bindDeep(encoder, uniforms)
                    encoder.setVertexTexture(volume.filled, index: 1)
                    drawClouds(pipelines.cloudGlow)
                }

            case .starfield:
                if let backgroundGalaxyBuffer, let encoder = frameEncoder() {
                    encoder.setRenderPipelineState(galaxyFieldPipeline)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    encoder.setVertexBuffer(backgroundGalaxyBuffer, offset: 0, index: 0)
                    encoder.drawPrimitives(
                        type: .point, vertexStart: 0, vertexCount: settings.galaxyCount)
                }
                guard let starBuffer, let encoder = frameEncoder() else { continue }
                encoder.setRenderPipelineState(starfieldPipeline)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                encoder.setVertexBuffer(starBuffer, offset: 0, index: 0)
                encoder.drawPrimitives(
                    type: .point, vertexStart: 0, vertexCount: settings.starCount)

            case .dust:
                guard let encoder = frameEncoder() else { continue }
                bindParticles(encoder)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                if let deep {
                    bindDeep(encoder, uniforms)
                    drawParts(encoder, massive: deep.dust, tracers: deepTracers?.dust)
                } else if uniforms.dustWidth != 1, traced == nil, let dust = widenedDustPipeline() {
                    drawParts(encoder, massive: dust, tracers: nil)
                } else {
                    drawParts(encoder, massive: dustPipeline, tracers: traced?.pipelines.dust)
                }
                // The massive particles only: light tracers draw no glow.
                if settings.dustGlow > 0 && !settings.plain {
                    var glow = SIMD4<Float>(settings.dustGlowColour, settings.dustGlow)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    bindVeil(encoder)
                    // From inside, the glow's own pass, which can spread a near grain into a haze.
                    if deep != nil {
                        var glowing = uniforms
                        glowing.pass = 2
                        bindDeep(encoder, glowing)
                    }
                    drawParts(encoder, massive: deep?.glow ?? dustGlowPipeline, tracers: nil)
                }

            case .paintedDust:
                guard let web, var webUniforms = webbed, let encoder = frameEncoder()
                else { continue }
                bindParticles(encoder)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                bindDeep(encoder, uniforms)
                encoder.setVertexBytes(&webUniforms, length: webLength, index: 13)
                drawParts(
                    encoder, massive: web.painted, tracers: traced == nil ? nil : web.tracerPainted)
                // Under the volume the glow reads the finished dust: drawn once the web's is laid.
                if settings.dustGlow > 0 && !settings.plain && volume == nil {
                    var glow = SIMD4<Float>(settings.dustGlowColour, settings.dustGlow)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    drawParts(encoder, massive: web.paintedGlow, tracers: nil)
                }

            case .webResolve:
                guard let web, var webUniforms = webbed, let encoder = frameEncoder()
                else { continue }
                // A dust screen's dust has a structure of its own, and is left to it.
                let torn = within?.settings.dustScreen == nil ? tornResources(deep) : nil
                if let torn {
                    var tearing = DustWeb.TornUniforms(settings, galaxies: galaxySlots, torn: torn)
                    encoder.setFragmentBytes(
                        &tearing, length: MemoryLayout<DustWeb.TornUniforms>.stride, index: 4)
                    encoder.setFragmentTexture(torn.tile, index: 5)
                }
                encoder.setRenderPipelineState(torn?.resolve ?? web.resolve)
                encoder.setFragmentBuffer(frameBuffer, offset: 0, index: 0)
                encoder.setFragmentBytes(&webUniforms, length: webLength, index: 1)
                encoder.setFragmentTexture(web.lace, index: 0)
                if deep != nil {
                    encoder.setFragmentBytes(&screen, length: MemoryLayout<ScreenUniforms>.stride, index: 2)
                    encoder.setFragmentTexture(screenTile ?? web.lace, index: 3)
                    encoder.setFragmentTexture(screenLut ?? screenTile ?? web.lace, index: 4)
                    if let within {
                        // The frame's own slabs, the ones its grains and stars are drawn in (#511),
                        // which the dabs read whenever they lay their own dust, soft or not (#513).
                        var both = InsideSplatUniforms(
                            splat: uniforms, inside: insideUniforms(within, uniforms))
                        encoder.setFragmentBytes(
                            &both, length: MemoryLayout<InsideSplatUniforms>.stride, index: 3)
                    } else {
                        encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 3)
                    }
                }
                for target in apart ?? [(web.carrier, web.tags)] {
                    encoder.setFragmentTexture(target.carrier, index: 1)
                    encoder.setFragmentTexture(target.tags, index: 2)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                }
                bindVeil(encoder)
                if settings.dustGlow > 0 && !settings.plain && volume != nil {
                    // The painted strands' glow, through the dust now finished (#582).
                    var glow = SIMD4<Float>(settings.dustGlowColour, settings.dustGlow)
                    bindParticles(encoder)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    bindDeep(encoder, uniforms)
                    encoder.setVertexBytes(&webUniforms, length: webLength, index: 13)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    drawParts(encoder, massive: web.paintedGlow, tracers: nil)
                    encoder.setFragmentBuffer(frameBuffer, offset: 0, index: 0)
                }
                if settings.dustGlow > 0 && !settings.plain {
                    var glow = SIMD4<Float>(settings.dustGlowColour, settings.dustGlow)
                    encoder.setRenderPipelineState(torn?.webGlow ?? web.webGlow)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                    for target in apart ?? [(web.carrier, web.tags)] {
                        encoder.setFragmentTexture(target.carrier, index: 1)
                        encoder.setFragmentTexture(target.tags, index: 2)
                        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    }
                }
                if settings.nebulaWeb > 0 && !settings.plain {
                    var glow = SIMD4<Float>(settings.nebulaColour, 1)
                    var shape = SIMD4<Float>(settings.nebulaFloor, settings.nebulaCeiling, 0, 0)
                    encoder.setRenderPipelineState(torn?.nebulaGlow ?? web.nebulaGlow)
                    encoder.setFragmentBytes(&glow, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                    encoder.setFragmentBytes(&shape, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
                    encoder.setFragmentTexture(web.nebulaTargets.carrier, index: 1)
                    encoder.setFragmentTexture(web.nebulaTargets.tags, index: 2)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                }

            case .stars:
                guard var encoder = frameEncoder() else { continue }
                var red = Self.reddening(settings.dustReddening)
                // A sky the bloom sees only in part is drawn last, once the light before it is
                // resolved for the bloom (#509).
                let skyLast = plan.clears && beforeSky != nil && deep != nil
                if plan.clears && !skyLast { drawSky(encoder, camera: camera, red: red) }
                var law = ScreenLaw(within?.settings.dustScreen, web: webbed)
                func bindStars(_ encoder: MTLRenderCommandEncoder) {
                    bindParticles(encoder)
                    encoder.setFragmentBytes(&red, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                    // The dust in front of each of them, read off the filled volume (#582).
                    if let volume { encoder.setVertexTexture(volume.filled, index: 1) }
                    guard deep != nil else { return }
                    // A dust screen's colour law (#506): its parameters and the disk frames.
                    encoder.setFragmentBytes(&law, length: MemoryLayout<ScreenLaw>.stride, index: 1)
                    encoder.setFragmentBuffer(frameBuffer, offset: 0, index: 2)
                    bindDeep(encoder, uniforms)
                }
                bindStars(encoder)
                if let deep {
                    drawParts(encoder, massive: deep.splat, tracers: deepTracers?.splat)
                    drawNebulae(encoder)
                    // The light so far resolved for the bloom before the point stars join it.
                    if let beforeStars {
                        encoder.endEncoding()
                        frame = nil
                        beforeStars()
                        guard
                            let reopened = buffer.makeRenderCommandEncoder(
                                descriptor: descriptor([accumulation, dustAccumulation], load: .load))
                        else { continue }
                        frame = reopened
                        encoder = reopened
                        bindStars(encoder)
                    }
                    if starred {
                        encoder.setRenderPipelineState(deep.stars)
                        encoder.setVertexBuffer(deep.list, offset: 0, index: 23)
                        encoder.drawPrimitives(
                            type: .point, indirectBuffer: deep.draw, indirectBufferOffset: 0)
                    }
                    if skyLast, let beforeSky {
                        encoder.endEncoding()
                        frame = nil
                        beforeSky()
                        guard
                            let reopened = buffer.makeRenderCommandEncoder(
                                descriptor: descriptor([accumulation, dustAccumulation], load: .load))
                        else { continue }
                        frame = reopened
                        drawSky(reopened, camera: camera, red: red)
                    }
                } else if uniforms.widens, let wide = widenedPipelines(tracing: traced != nil) {
                    drawParts(encoder, massive: wide.massive, tracers: wide.tracers)
                    drawNebulae(encoder)
                } else {
                    drawParts(encoder, massive: splatPipeline, tracers: traced?.pipelines.splat)
                    drawNebulae(encoder)
                }

            case .plain:
                guard
                    let encoder = buffer.makeRenderCommandEncoder(
                        descriptor: descriptor([accumulation]))
                else { continue }
                encoder.setRenderPipelineState(plainPipeline)
                encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 4)
                encoder.setVertexBuffer(drawnBuffer, offset: positionOffset, index: 0)
                encoder.setVertexBuffer(componentBuffer, offset: 0, index: 3)
                encoder.setVertexBuffer(galaxyBuffer, offset: 0, index: 5)
                encoder.setVertexBuffer(frameBuffer, offset: 0, index: 6)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: drawnCount)
                if let traced {
                    encoder.setRenderPipelineState(traced.pipelines.plain)
                    bindTracers(encoder, traced.source)
                    encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: tracerCount)
                }
                encoder.endEncoding()
            }
        }
        frame?.endEncoding()
    }

    /// The source a look that widens some population compiles: the same text, with the
    /// widths in it (#339).
    static let widenedSource = "#define SILLAGE_POPULATION_WIDTHS 1\n" + Shaders.source

    /// Nil when they could not be built, and every population is then drawn at the tree's
    /// width.
    private func widenedPipelines(tracing: Bool) -> (
        massive: MTLRenderPipelineState, tracers: MTLRenderPipelineState?
    )? {
        guard !widenedUnavailable else { return nil }
        do {
            if widened == nil {
                let library = try ShaderCache.library(Self.widenedSource, on: device)
                widened = (
                    library,
                    try Self.additive(
                        "splatVertex", "splatFragment", writing: 0, attachments: 2,
                        format: .rgba16Float, library: library, device: device,
                        dustRed: settings.dustReddening != 1)
                )
            }
            if tracing, widenedTracers == nil, let library = widened?.library {
                widenedTracers = try Self.additive(
                    "splatTracerVertex", "splatFragment", writing: 0, attachments: 2,
                    format: .rgba16Float, library: library, device: device,
                    dustRed: settings.dustReddening != 1)
            }
        } catch {
            widenedUnavailable = true
            return nil
        }
        return widened.map { ($0.massive, tracing ? widenedTracers : nil) }
    }

    /// The dust pass compiled with the population widths, nil when it could not be built, and the
    /// dust is then drawn at the tree's width.
    private func widenedDustPipeline() -> MTLRenderPipelineState? {
        guard !widenedUnavailable else { return nil }
        if widenedDust == nil {
            guard let library = try? ShaderCache.library(Self.widenedSource, on: device) else { return nil }
            widenedDust = try? Self.additive(
                "splatVertex", "dustFragment", writing: 1, attachments: 2, format: .rgba16Float,
                library: library, device: device)
        }
        return widenedDust
    }

    /// Puffs a knot's HII region is drawn as: `nebulaSplat` in the shader.
    static let nebulaPuffs = 6

    /// Nil when it could not be built, and the frame is then drawn without its HII regions.
    private func nebulaPipeline(_ deep: InsidePass?) -> MTLRenderPipelineState? {
        let text = deep?.source ?? Shaders.source
        if let built = nebulaPipelines[text] { return built }
        guard !nebulaeUnavailable else { return nil }
        do {
            let library = try ShaderCache.library("#define SILLAGE_NEBULAE 1\n" + text, on: device)
            let built = try Self.additive(
                "nebulaVertex", "nebulaFragment", writing: 0, attachments: 2, format: .rgba16Float,
                library: library, device: device, dustRed: settings.dustReddening != 1,
                screenLaw: deep != nil && self.inside?.settings.dustScreen?.law != nil)
            nebulaPipelines[text] = built
            return built
        } catch {
            nebulaeUnavailable = true
            FileHandle.standardError.write(Data("nebulae: drawn without them, \(error)\n".utf8))
            return nil
        }
    }

    /// Nil when the look does not tear the web, or it could not be built.
    private func tornResources(_ deep: InsidePass?) -> DustWeb.Torn? {
        guard DustWeb.tears(settings), !tornUnavailable else { return nil }
        let text = deep?.source ?? Shaders.source
        if let held = tornPasses[text] { return held }
        do {
            let built = try DustWeb.Torn(library: deep?.library ?? library, device: device)
            tornPasses[text] = built
            return built
        } catch {
            tornUnavailable = true
            return nil
        }
    }

    /// Nil when the web could not be built, and the dust is then drawn as it always was.
    private func webResources() -> DustWeb.Pass? {
        if webPass == nil, !webUnavailable {
            do {
                webPass = try DustWeb.Pass(
                    library: library, device: device,
                    width: settings.width * settings.supersample,
                    height: settings.height * settings.supersample)
            } catch {
                webUnavailable = true
            }
        }
        return webPass
    }

    /// The post-processing of a frame, as its plan lists the passes (`PostPlan`, which the CUDA
    /// renderer executes too).
    /// `resolved` says the light is averaged down already, as a frame drawn from inside
    /// leaves it (#297).
    private func encodePost(
        into buffer: MTLCommandBuffer, present: MTLTexture?, resolved done: Bool = false,
        bloomFrom: MTLTexture? = nil
    ) {
        guard let compute = buffer.makeComputeCommandEncoder() else { return }
        let plan = PostPlan(settings: settings, fade: fade, grain: &grain)
        let target = present ?? output

        func texture(_ image: PostPlan.Image) -> MTLTexture {
            switch image {
            case .light: accumulation
            case .resolved: resolved
            case .down(let level): bloomDown[level]
            case .up(let level): bloomUp[level]
            case .sharpSource: sharpSource
            case .sharpSpikes: sharpSpikes
            case .spikes: spikeTexture
            case .output: target
            }
        }

        for pass in plan.passes {
            switch pass {
            case .resolve(let factor):
                guard !done else { continue }
                var factor = UInt32(factor)
                dispatch(compute, resolvePipeline, into: resolved) { encoder in
                    encoder.setTexture(accumulation, index: 0)
                    encoder.setTexture(resolved, index: 2)
                    encoder.setBytes(&factor, length: 4, index: 0)
                }

            case .plainComposite(let factor, let fade):
                var factor = UInt32(factor)
                var visible = fade
                dispatch(compute, plainCompositePipeline, into: target) { encoder in
                    encoder.setTexture(accumulation, index: 0)
                    encoder.setTexture(target, index: 2)
                    encoder.setBytes(&factor, length: 4, index: 0)
                    encoder.setBytes(&visible, length: 4, index: 1)
                }

            case .bright(var bloom):
                let first = bloomDown[0]
                dispatch(compute, brightPassPipeline, into: first) { encoder in
                    encoder.setTexture(bloomFrom ?? resolved, index: 0)
                    encoder.setTexture(first, index: 1)
                    encoder.setBytes(&bloom, length: MemoryLayout<BloomParams>.stride, index: 0)
                }

            case .downsample(let level):
                dispatch(compute, downsamplePipeline, into: bloomDown[level]) { encoder in
                    encoder.setTexture(bloomDown[level - 1], index: 0)
                    encoder.setTexture(bloomDown[level], index: 1)
                }

            case .upsample(let level, let source):
                let destination = bloomUp[level - 1]
                let from = texture(source)
                dispatch(compute, upsamplePipeline, into: destination) { encoder in
                    encoder.setTexture(from, index: 0)
                    encoder.setTexture(bloomDown[level - 1], index: 1)
                    encoder.setTexture(destination, index: 2)
                }

            case .compact(var amount, let broad):
                dispatch(compute, compactPipeline, into: sharpSource) { encoder in
                    encoder.setTexture(bloomDown[1], index: 0)
                    encoder.setTexture(bloomDown[broad], index: 1)
                    encoder.setTexture(sharpSource, index: 2)
                    encoder.setBytes(&amount, length: 4, index: 0)
                }

            case .spikes(var spike, let source, let into):
                let from = texture(source)
                let result = texture(into)
                dispatch(compute, spikePipeline, into: result) { encoder in
                    encoder.setTexture(from, index: 0)
                    encoder.setTexture(result, index: 1)
                    encoder.setBytes(&spike, length: MemoryLayout<SpikeParams>.stride, index: 0)
                }

            case .composite(var composite, let bloom, let spikes):
                let glow = texture(bloom)
                let rays = texture(spikes)
                dispatch(compute, compositePipeline, into: target) { encoder in
                    encoder.setTexture(resolved, index: 0)
                    encoder.setTexture(glow, index: 1)
                    encoder.setTexture(target, index: 2)
                    encoder.setTexture(rays, index: 3)
                    encoder.setBytes(
                        &composite, length: MemoryLayout<CompositeParams>.stride, index: 0)
                    var dither = settings.dither
                    encoder.setBytes(&dither, length: MemoryLayout<Float>.stride, index: 1)
                }
            }
        }
        compute.endEncoding()
    }

    private func dispatch(
        _ encoder: MTLComputeCommandEncoder,
        _ pipeline: MTLComputePipelineState,
        into texture: MTLTexture,
        configure: (MTLComputeCommandEncoder) -> Void
    ) {
        encoder.setComputePipelineState(pipeline)
        configure(encoder)
        let side = 16
        encoder.dispatchThreadgroups(
            MTLSize(
                width: (texture.width + side - 1) / side,
                height: (texture.height + side - 1) / side,
                depth: 1),
            threadsPerThreadgroup: MTLSize(width: side, height: side, depth: 1))
    }

    /// Renders straight into a view's drawable.
    /// Wall time the GPU spent on the last presented frame. The CPU side of `present` is
    /// encoding only — it commits and returns — so timing around the call measures nothing
    /// that matters. This is the number that decides whether a frame makes its vsync.
    /// How long the GPU spent on the last frame, from the command buffer's own clock.
    ///
    /// Held in a box rather than in the renderer, so the completion handler can write it
    /// without capturing `self`. It runs on whatever thread Metal finishes on, and it used to
    /// hop to the main actor to do the write — which captures a non-Sendable renderer into a
    /// main-actor closure from a task-isolated one, and is a data race the newer compiler on
    /// CI rejects outright while the one on this machine says nothing.
    public var lastGPUMilliseconds: Double { gpuClock.milliseconds }

    private let gpuClock = FrameClock()

    final class FrameClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0.0
        var milliseconds: Double {
            get {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
            set {
                lock.lock()
                value = newValue
                lock.unlock()
            }
        }
    }

    public func present(
        camera: Camera, drawable: CAMetalDrawable, meter: (@Sendable (Double) -> Void)? = nil
    ) {
        guard let buffer = queue.makeCommandBuffer() else { return }
        encode(camera: camera, into: buffer, present: drawable.texture)
        let (clock, pacer) = (gpuClock, pacer)
        // A copy of the picture for the CPU to read, when the canvas asks for the frame's mean
        // luminance (#298).
        let copy = meter == nil ? nil : meterTexture(like: drawable.texture)
        if let copy, let blit = buffer.makeBlitCommandEncoder() {
            blit.copy(
                from: drawable.texture, sourceSlice: 0, sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: copy.width, height: copy.height, depth: 1),
                to: copy, destinationSlice: 0, destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.endEncoding()
        }
        let reading = copy.map(MeterTexture.init)
        buffer.addCompletedHandler { finished in
            clock.milliseconds = (finished.gpuEndTime - finished.gpuStartTime) * 1000
            pacer?.frameFinished(gpuSeconds: finished.gpuEndTime - finished.gpuStartTime)
            if let meter, let texture = reading?.texture {
                var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
                pixels.withUnsafeMutableBytes { destination in
                    texture.getBytes(
                        destination.baseAddress!, bytesPerRow: texture.width * 4,
                        from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
                    meter(
                        InsideExposure.meanLuminance(
                            pixels: UnsafeRawPointer(destination.baseAddress!), width: texture.width,
                            height: texture.height, bytesPerRow: texture.width * 4,
                            bgra: texture.pixelFormat == .bgra8Unorm, step: 4))
                }
            }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    /// A shared texture the size and format of the drawable, which the CPU reads a frame from.
    private var meterCopy: MTLTexture?

    private func meterTexture(like drawable: MTLTexture) -> MTLTexture? {
        if let held = meterCopy, held.width == drawable.width, held.height == drawable.height,
            held.pixelFormat == drawable.pixelFormat
        {
            return held
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: drawable.pixelFormat, width: drawable.width, height: drawable.height,
            mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead]
        meterCopy = device.makeTexture(descriptor: descriptor)
        return meterCopy
    }

    /// A texture handed to a completion handler, which only reads it once its blit has run.
    private struct MeterTexture: @unchecked Sendable {
        let texture: MTLTexture
        init(_ texture: MTLTexture) { self.texture = texture }
    }

    /// Told when each presented frame finishes, so background work can fit between frames.
    public var pacer: CanvasPacer?

    /// Submits the splat pass alone while set, so `lastSplatTime` is its own span on the GPU
    /// clock and not a share of the frame's.
    public var timesSplatPass = false
    public private(set) var lastSplatTime: Double = 0

    /// Renders offscreen and reads the result back as 8-bit RGBA.
    public func render(camera: Camera) -> [UInt8] { render(cameras: [camera]) }

    /// As `encode(cameras:into:present:)`, read back.
    public func render(cameras: [Camera]) -> [UInt8] {
        guard !cameras.isEmpty else { return [] }
        guard let buffer = commandBuffer() else { return [] }
        let camera = cameras[cameras.count / 2]
        if inside != nil {
            encode(cameras: cameras, into: buffer)
        } else if timesSplatPass, let splat = queue.makeCommandBuffer() {
            encodeSplat(camera: camera, into: splat)
            splat.commit()
            splat.waitUntilCompleted()
            record(splat)
            lastSplatTime = splat.gpuEndTime - splat.gpuStartTime
            encodePost(into: buffer, present: nil)
        } else {
            encode(camera: camera, into: buffer)
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        record(buffer)
        lastGPUTime = buffer.gpuEndTime - buffer.gpuStartTime
        return readBack()
    }

    /// Keeps the first error of a command buffer that has been waited for.
    private func record(_ buffer: MTLCommandBuffer) {
        guard failure == nil else { return }
        if let error = buffer.error {
            failure = error
        } else if buffer.status != .completed {
            failure = RenderError.commandBuffer("a frame's command buffer ended as \(buffer.status.rawValue)")
        }
    }

    private func commandBuffer() -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer() else {
            if failure == nil { failure = RenderError.commandBuffer("Metal gave no command buffer") }
            return nil
        }
        return buffer
    }

    /// A frame whose light another pass draws (#314): `draw` encodes into the light target,
    /// which it clears, and the post stages make the picture as they do for the particles.
    /// `present` takes it instead of the output, read back otherwise.
    func render(
        present: MTLTexture? = nil, into given: MTLCommandBuffer? = nil,
        light draw: (MTLTexture, MTLCommandBuffer) -> Void
    ) -> [UInt8] {
        guard let buffer = given ?? commandBuffer() else { return [] }
        draw(accumulation, buffer)
        encodePost(into: buffer, present: present)
        guard given == nil else { return [] }
        buffer.commit()
        buffer.waitUntilCompleted()
        record(buffer)
        lastGPUTime = buffer.gpuEndTime - buffer.gpuStartTime
        return present == nil ? readBack() : []
    }

    /// As `render`, with the splat cut into command buffers of `slice` particles at most, each
    /// waited for before the next and each first handed to `pacer` with what the one before
    /// took, so the canvas's frames can go between them (#114). Additive, in the same order, so
    /// the same picture.
    public func render(camera: Camera, slice: Int, pacer: CanvasPacer? = nil) -> [UInt8] {
        let total = drawnCount + tracerCount
        guard !settings.plain, slice > 0, total > slice else {
            pacer?.waitForGap(lastGPUTime)
            return render(camera: camera)
        }
        var first = true
        var took = 0.0
        func run(_ encode: (MTLCommandBuffer) -> Void) -> Bool {
            guard let buffer = commandBuffer() else { return false }
            encode(buffer)
            pacer?.waitForGap(took)
            buffer.commit()
            buffer.waitUntilCompleted()
            record(buffer)
            took = buffer.gpuEndTime - buffer.gpuStartTime
            return true
        }
        for stage in UInt32(0)...1 {
            for start in Swift.stride(from: 0, to: total, by: slice) {
                let range = start..<min(start + slice, total)
                guard
                    run({
                        encodeSplat(
                            camera: camera, into: $0, particles: range, stages: stage...stage,
                            first: first)
                    })
                else { return [] }
                first = false
            }
        }
        guard run({ encodePost(into: $0, present: nil) }) else { return [] }
        lastGPUTime = took
        return readBack()
    }

    /// What the particle passes of the last frame drawn left in their targets, before any
    /// post-processing, and what they drew from, byte for byte as the GPU holds them (#276).
    public func particleTargets() -> ParticleTargets? {
        guard let plan = drawn, let buffer = queue.makeCommandBuffer(),
            let blit = buffer.makeBlitCommandEncoder()
        else { return nil }
        typealias File = ParticleTargets.File
        var reads: [(file: File, copy: MTLBuffer, lace: Bool)] = []
        func read(
            _ name: String, _ texture: MTLTexture, _ format: String, _ texel: Int, level: Int = 0,
            side: Int? = nil
        ) {
            let width = side ?? texture.width
            let height = side ?? texture.height
            let row = width * texel
            guard let copy = device.makeBuffer(length: row * height, options: .storageModeShared)
            else { return }
            blit.copy(
                from: texture, sourceSlice: 0, sourceLevel: level,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: copy, destinationOffset: 0, destinationBytesPerRow: row,
                destinationBytesPerImage: row * height)
            reads.append(
                (
                    File(name, format, texel, width * height, Data(), width: width, height: height),
                    copy, side != nil
                ))
        }
        let web = plan.web.flatMap { _ in webPass }
        read("light.f16", accumulation, "rgba16Float", 8)
        if !settings.plain {
            read("dust.f16", dustAccumulation, "rgba16Float", 8)
            if settings.columnSmoothing > 0 { read("column.f32", columnDensity, "r32Float", 4) }
        }
        if let web {
            read("carrier.f16", web.carrier, "rgba16Float", 8)
            read("tags.u8", web.tags, "rgba8Unorm", 4)
            read("level0-crop.f16", web.lace, "r16Float", 2, side: 256)
            read("level4.f16", web.lace, "r16Float", 2, level: 4, side: 256)
        }
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        let textures = reads.map { read in
            var file = read.file
            file.bytes = Data(bytes: read.copy.contents(), count: read.copy.length)
            return (file: file, lace: read.lace)
        }

        func bytes(_ buffer: MTLBuffer?, offset: Int = 0, _ stride: Int, _ count: Int) -> Data {
            guard let buffer, offset + stride * count <= buffer.length else { return Data() }
            return Data(bytes: buffer.contents() + offset, count: stride * count)
        }
        func file(
            _ name: String, _ type: String, _ buffer: MTLBuffer?, _ stride: Int, _ count: Int,
            offset: Int = 0
        ) -> File {
            let held = bytes(buffer, offset: offset, stride, count)
            return File(name, type, stride, held.count / max(stride, 1), held)
        }
        func value<T>(_ name: String, _ type: String, _ value: T) -> File {
            var held = Data(count: MemoryLayout<T>.stride)
            held.withUnsafeMutableBytes { $0.storeBytes(of: value, as: T.self) }
            return File(name, type, MemoryLayout<T>.stride, 1, held)
        }
        let vector = MemoryLayout<SIMD3<Float>>.stride
        var particles = [
            file("component.u32", "uint", componentBuffer, 4, drawnCount),
            file("galaxy.u32", "uint", galaxyBuffer, 4, drawnCount),
        ]
        var frame = [
            file("positions.f32x4", "float3", drawnBuffer, vector, drawnCount, offset: positionOffset)
        ]
        let splat = plan.uniforms(for: settings.plain ? .plain : .stars)
        var target = [
            value("splat-uniforms.bin", "SplatUniforms", splat),
            file("disk-frames.bin", "DiskFrame", frameBuffer, MemoryLayout<DiskFrame>.stride, frameCount),
        ]
        if !settings.plain {
            particles += [
                file("population.f32", "float", populationBuffer, 4, drawnCount),
                file("formation.f32", "float", formationBuffer, 4, drawnCount),
                file("luminosity.f32", "float", luminosityBuffer, 4, drawnCount),
                file("traits.f32x2", "float2", traitBuffer, 8, drawnCount),
                file("rampKeys.f32", "float", rampKeyBuffer, 4, drawnCount),
                file("stellar.f32x2", "float2", stellarBuffer, 8, StellarPopulation.samples),
            ]
            frame.append(file("smoothing.f32", "float", smoothingBuffer, 4, drawnCount))
            target.append(
                file("ramps.bin", "GalaxyRamp", rampBuffer, MemoryLayout<GalaxyRamp>.stride, galaxySlots))
            if let starBuffer {
                target.append(
                    file(
                        "starfield.bin", "BackgroundStar", starBuffer,
                        MemoryLayout<BackgroundStar>.stride, settings.starCount))
            }
            if let uniforms = plan.web, web != nil {
                target.append(value("web-uniforms.bin", "WebUniforms", uniforms))
            }
        }
        // The light tracers the frame drew behind the massive particles (#238), as bound. The
        // tree's spacing goes with the target: its cells are laid out anew by every run, and a
        // plain look binds none.
        var tracerDepth = 0
        if let tracers, tracerCount > 0 {
            let spacing = tracers.tracerSpacing
            tracerDepth = spacing?.depth ?? 0
            let cells = spacing?.cells ?? tracerFallback
            let treeFrame = spacing?.frame ?? tracerFallback
            frame += [
                file("states.f32x4", "float4", drawnPositions ?? tracers.positions, 16, tracerCount),
                file("words.u32x4", "uint4", tracers.velocities, 16, tracerCount),
                File(
                    "scales.f32", "float", 4, tracerScales.count,
                    tracerScales.withUnsafeBytes { Data($0) }),
            ]
            target += [
                file("cells.u32x2", "uint2", cells, 8, (cells?.length ?? 0) / 8),
                file("treeFrame.f32", "float", treeFrame, 4, (treeFrame?.length ?? 0) / 4),
            ]
        }
        return ParticleTargets(
            particles: particles, frame: frame,
            target: target + textures.filter { !$0.lace }.map(\.file),
            lace: textures.filter(\.lace).map(\.file),
            laceMean: web == nil ? nil : (try? DustWeb.lace(library: library, device: device))?.mean,
            width: settings.width, height: settings.height, supersample: settings.supersample,
            plain: settings.plain, starCount: starBuffer == nil ? 0 : settings.starCount,
            dustWeb: settings.plain ? 0 : settings.dustWeb,
            columnSmoothing: settings.plain ? 0 : settings.columnSmoothing,
            holeShadow: splat.holeShadow, mapped: splat.mapped != 0,
            luminosityNormalisation: splat.luminosityNormalisation, drawn: drawnCount,
            galaxies: frameCount, galaxySlots: galaxySlots, tracers: tracerCount,
            tracerDepth: tracerDepth)
    }

    private func readBack() -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: settings.width * settings.height * 4)
        pixels.withUnsafeMutableBytes { destination in
            output.getBytes(
                destination.baseAddress!,
                bytesPerRow: settings.width * 4,
                from: MTLRegionMake2D(0, 0, settings.width, settings.height),
                mipmapLevel: 0)
        }
        return pixels
    }

    public var gpuName: String { device.name }
}
