import Foundation
import Metal

/// What Metal draws a frame from inside a galaxy with (#297): a library of its own, the text
/// every frame compiles with the inside of a galaxy in it, so that a frame without it draws
/// from the library it always had; the pipelines of the passes that text changes; and the list
/// of the near particles, whose point stars one instanced draw lays.
struct InsidePass {
    static let source =
        "#define SILLAGE_POPULATION_WIDTHS 1\n#define SILLAGE_INSIDE 1\n" + Shaders.source
    /// The same with the dust's volume along the view in it (#582), a library of its own again:
    /// a frame that does not ask for the volume draws from the text it always had.
    static let volumeSource = "#define SILLAGE_DUST_VOLUME 1\n" + source
    /// The same with a real field's stars (#590): only a flight that asks for them draws from it,
    /// so every other frame from inside keeps the library it had.
    static let fieldSource = "#define SILLAGE_STAR_FIELD 1\n" + source
    /// Particles a thread of the listing kernels goes through.
    static let block = 1024
    /// Stars a list entry stands for, `insideGroup` in the shader, and the most entries a list
    /// holds: a hundred and twenty-eight million stars, more than a frame can afford to draw.
    static let group = 8
    static let mostEntries = 16_000_000
    /// The most entries a particle takes: `nearStars` at its most (#357).
    static let particleEntries = 2048

    let library: MTLLibrary
    let dust: MTLRenderPipelineState
    let glow: MTLRenderPipelineState
    let splat: MTLRenderPipelineState
    let stars: MTLRenderPipelineState
    let resolve: MTLComputePipelineState
    /// The column pass of a frame that widens its lone kernels: what emits and the grains, apart.
    let kinds: MTLRenderPipelineState
    let tracerKinds: MTLRenderPipelineState
    private let count: MTLComputePipelineState
    private let offsets: MTLComputePipelineState
    private let fill: MTLComputePipelineState
    private let counts: MTLBuffer
    /// The stars to draw, eight to an entry: a particle's index and which eight of its stars.
    let list: MTLBuffer
    let entries: Int
    /// The stars' draw, as `MTLDrawPrimitivesIndirectArguments`.
    let draw: MTLBuffer
    let particles: Int
    /// Built the first time a frame with the web is drawn; nil when it could not be.
    var web: DustWeb.Pass?
    /// A dust screen's tile and lut (#506), loaded the first time a frame asks for them, by path.
    var screen: (path: String, texture: MTLTexture, lut: MTLTexture?, tile: DustScreenTile)?

    /// The tile of `ref`, loaded once.
    mutating func screenTile(_ ref: DustScreenRef, device: MTLDevice) throws -> (
        texture: MTLTexture, lut: MTLTexture?, tile: DustScreenTile
    ) {
        if let held = screen, held.path == ref.tile { return (held.texture, held.lut, held.tile) }
        let loaded = try DustScreenTile.load(ref.tile, device: device)
        screen = (ref.tile, loaded.texture, loaded.lut, loaded.tile)
        return loaded
    }
    var webUnavailable = false
    /// The light tracers' two, built the first time a frame draws some.
    var tracers: (dust: MTLRenderPipelineState, splat: MTLRenderPipelineState)?

    /// Whether the light fragments take a look's dust reddening (#478).
    let dustRed: Bool

    /// Whether they take a dust screen's colour law (#506).
    let screenLaw: Bool

    /// The text the library is compiled from.
    let source: String
    /// What fills the dust's volume (#582), in the library that holds it: the passes that lay
    /// the grains in its layers and the kernel that sums them front to back.
    let volume: VolumePipelines?
    /// The volume's two images, made for the first frame that fills them and again when its
    /// size or its layers change.
    private var volumeImages: Volume?

    struct VolumePipelines {
        let dust: MTLRenderPipelineState
        let web: MTLRenderPipelineState
        let fill: MTLComputePipelineState
        /// The dust clouds (#583): their clumps laid in the layers, their columns into the
        /// frame's dust and their glow into its light.
        let clouds: MTLRenderPipelineState
        let cloudDust: MTLRenderPipelineState
        let cloudGlow: MTLRenderPipelineState
    }

    /// The dust the grains lay, a layer of view depth a slice, and the dust in front of each
    /// layer's faces, one slice more, which whatever emits reads between two faces.
    struct Volume {
        let laid: MTLTexture
        let filled: MTLTexture
        var layers: Int { laid.arrayLength }
        /// Bytes the two images take.
        var bytes: Int { laid.width * laid.height * (2 * layers + 1) * 2 }
    }

    /// Whether its stars are a real field's (#590).
    let starField: Bool

    init(
        device: MTLDevice, particles: Int, dustRed: Bool = false, screenLaw: Bool = false,
        volume: Bool = false, starField: Bool = false
    ) throws {
        self.dustRed = dustRed
        self.screenLaw = screenLaw
        self.starField = starField
        guard device.readWriteTextureSupport == .tier2 else {
            throw RenderError.unsupported("textures read and written in one kernel")
        }
        if volume, !(device.supportsFamily(.apple5) || device.supportsFamily(.mac2)) {
            throw RenderError.unsupported("rendering to the layers of an image")
        }
        let body = volume ? Self.volumeSource : Self.source
        source = (starField ? "#define SILLAGE_STAR_FIELD 1\n" : "") + body
        do {
            library = try ShaderCache.library(source, on: device)
        } catch {
            throw RenderError.shaderCompilation("\(error)")
        }
        let library = library
        func additive(_ vertex: String, _ fragment: String, writing target: Int) throws
            -> MTLRenderPipelineState
        {
            try Renderer.additive(
                vertex, fragment, writing: target, attachments: 2, format: .rgba16Float,
                library: library, device: device, dustRed: dustRed,
                screenLaw: screenLaw)
        }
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
        dust = try additive("splatVertex", "dustFragment", writing: 1)
        glow = try additive("splatVertex", "dustGlowFragment", writing: 0)
        splat = try additive("splatVertex", "splatFragment", writing: 0)
        stars = try additive("pointStarVertex", "pointStarFragment", writing: 0)
        resolve = try compute("insideResolve")
        kinds = try Renderer.additive(
            "countKindsVertex", "countKindsFragment", writing: 0, attachments: 1,
            format: .rg32Float, library: library, device: device)
        tracerKinds = try Renderer.additive(
            "countKindsTracerVertex", "countKindsFragment", writing: 0, attachments: 1,
            format: .rg32Float, library: library, device: device)
        count = try compute("insideCount")
        offsets = try compute("insideOffsets")
        fill = try compute("insideFill")
        if volume {
            // Additive into one channel, a point a layer.
            func laying(_ vertex: String) throws -> MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: vertex)
                descriptor.fragmentFunction = library.makeFunction(name: "volumeFragment")
                descriptor.inputPrimitiveTopology = .point
                if let attachment = descriptor.colorAttachments[0] {
                    attachment.pixelFormat = Self.volumeFormat
                    attachment.isBlendingEnabled = true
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
                    throw RenderError.pipelineCreation("\(vertex): \(error)")
                }
            }
            self.volume = VolumePipelines(
                dust: try laying("volumeDustVertex"), web: try laying("volumeWebVertex"),
                fill: try compute("volumeFill"), clouds: try laying("cloudVolumeVertex"),
                cloudDust: try additive("cloudVertex", "cloudDustFragment", writing: 1),
                cloudGlow: try additive("cloudGlowVertex", "cloudGlowFragment", writing: 0))
        } else {
            self.volume = nil
        }
        self.particles = max(particles, 1)
        let blocks = (self.particles + Self.block - 1) / Self.block
        entries = min(self.particles * Self.particleEntries, Self.mostEntries)
        guard let counts = device.makeBuffer(length: blocks * 4, options: .storageModePrivate),
            let list = device.makeBuffer(length: entries * 8, options: .storageModePrivate),
            let draw = device.makeBuffer(length: 16, options: .storageModeShared)
        else { throw RenderError.textureAllocation }
        self.counts = counts
        self.list = list
        self.draw = draw
    }

    /// A half float a cell of a layer: the volume says what share of a pixel's dust stands in
    /// front of a depth, and the frame's own dust target keeps the amount.
    static let volumeFormat = MTLPixelFormat.r16Float

    /// The volume's images for `layers` layers over a grid `width` by `height`; nil when they
    /// could not be made.
    mutating func volumeTargets(layers: Int, width: Int, height: Int, device: MTLDevice) -> Volume? {
        if let held = volumeImages, held.layers == layers, held.laid.width == width,
            held.laid.height == height
        {
            return held
        }
        volumeImages = nil
        let laid = MTLTextureDescriptor()
        laid.textureType = .type2DArray
        laid.pixelFormat = Self.volumeFormat
        laid.width = max(width, 1)
        laid.height = max(height, 1)
        laid.arrayLength = max(layers, 1)
        laid.usage = [.renderTarget, .shaderRead]
        laid.storageMode = .private
        let filled = MTLTextureDescriptor()
        filled.textureType = .type3D
        filled.pixelFormat = Self.volumeFormat
        filled.width = laid.width
        filled.height = laid.height
        filled.depth = laid.arrayLength + 1
        filled.usage = [.shaderRead, .shaderWrite]
        filled.storageMode = .private
        guard let first = device.makeTexture(descriptor: laid),
            let second = device.makeTexture(descriptor: filled)
        else { return nil }
        volumeImages = Volume(laid: first, filled: second)
        return volumeImages
    }

    /// Sums the layers the grains laid front to back, a thread a cell of the grid.
    func encodeFill(_ images: Volume, into buffer: MTLCommandBuffer) {
        guard let pipeline = volume?.fill, let encoder = buffer.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(images.laid, index: 0)
        encoder.setTexture(images.filled, index: 1)
        let w = pipeline.threadExecutionWidth
        let h = max(pipeline.maxTotalThreadsPerThreadgroup / w, 1)
        encoder.dispatchThreads(
            MTLSize(width: images.laid.width, height: images.laid.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        encoder.endEncoding()
    }

    /// Lists the stars that may reach the frame and writes their draw. `bind` gives the kernels
    /// the particles, the frame's uniforms and its column density where the vertex stage reads
    /// them.
    func encodeList(into buffer: MTLCommandBuffer, bind: (MTLComputeCommandEncoder) -> Void) {
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        var span = SIMD4<UInt32>(UInt32(particles), UInt32(Self.block), UInt32(entries), 0)
        let blocks = (particles + Self.block - 1) / Self.block
        bind(encoder)
        encoder.setBuffer(counts, offset: 0, index: 20)
        encoder.setBytes(&span, length: 16, index: 21)
        encoder.setBuffer(draw, offset: 0, index: 22)
        encoder.setBuffer(list, offset: 0, index: 23)
        for (pipeline, threads) in [(count, blocks), (offsets, 1), (fill, blocks)] {
            encoder.setComputePipelineState(pipeline)
            encoder.dispatchThreads(
                MTLSize(width: threads, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(
                    width: min(pipeline.maxTotalThreadsPerThreadgroup, 64), height: 1, depth: 1))
        }
        encoder.endEncoding()
    }

    /// The stars the last frame drew, to the eight, once its commands have run.
    var listed: Int { Int(draw.contents().load(as: UInt32.self)) * Self.group }

    mutating func webPass(
        device: MTLDevice, width: Int, height: Int, coarse: Int = DustWeb.carrierCoarse
    ) -> DustWeb.Pass? {
        if let held = web, held.coarse != coarse { web = nil }
        if web == nil, !webUnavailable {
            do {
                web = try DustWeb.Pass(
                    library: library, device: device, width: width, height: height, coarse: coarse)
            } catch {
                webUnavailable = true
            }
        }
        return web
    }

    /// The web's coarse targets for a frame that carries each galaxy's dust apart (#399).
    mutating func webTargets(_ count: Int, device: MTLDevice) -> [(carrier: MTLTexture, tags: MTLTexture)]? {
        guard var held = web else { return nil }
        let targets = held.targets(count, device: device)
        web = held
        return targets
    }

    mutating func tracerPipelines(device: MTLDevice) -> (
        dust: MTLRenderPipelineState, splat: MTLRenderPipelineState
    )? {
        if tracers == nil {
            func additive(_ fragment: String, writing target: Int) -> MTLRenderPipelineState? {
                try? Renderer.additive(
                    "splatTracerVertex", fragment, writing: target, attachments: 2,
                    format: .rgba16Float, library: library, device: device, dustRed: dustRed,
                    screenLaw: screenLaw)
            }
            if let dust = additive("dustFragment", writing: 1),
                let splat = additive("splatFragment", writing: 0)
            {
                tracers = (dust, splat)
            }
        }
        return tracers
    }
}
