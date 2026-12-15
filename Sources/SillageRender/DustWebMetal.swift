import Foundation
import Metal

/// What Metal draws the dust web with (#200).
extension DustWeb {
    /// What a frame with the web draws with: before the splat pass, the grains under the web
    /// draw the dust they hand to it and the galaxy it belongs to into two coarse targets;
    /// the splat pass draws the rest of the dust as the painted strands lay it, multiplies
    /// that carrier by the web once per pixel, and goes on to the stars as before.
    struct Pass {
        let carrierPipeline: MTLRenderPipelineState
        let painted: MTLRenderPipelineState
        /// The same two for light tracers (#238).
        let tracerCarrier: MTLRenderPipelineState
        let tracerPainted: MTLRenderPipelineState
        let resolve: MTLRenderPipelineState
        /// The dust's glow under the web (#457's glow): the painted strands' grains, and the web's
        /// dust once per pixel.
        let paintedGlow: MTLRenderPipelineState
        let webGlow: MTLRenderPipelineState
        /// The young knots' gas under the web (#543), and the two coarse targets it is carried in.
        let nebulaCarrier: MTLRenderPipelineState
        let nebulaGlow: MTLRenderPipelineState
        let nebulaTargets: (carrier: MTLTexture, tags: MTLTexture)
        let carrier: MTLTexture
        let tags: MTLTexture
        /// More of the two, for a frame that carries each galaxy's dust apart (#399): made the
        /// first time such a frame is drawn.
        private var others: [(carrier: MTLTexture, tags: MTLTexture)] = []
        let lace: MTLTexture
        /// One over the lace's mean, so that the web moves no exposure.
        let scale: Float
        /// How many times coarser than the frame the carrier is drawn: `carrierCoarse`, or 1 for a
        /// dust screen (#506), whose tile holds detail down to the frame's pixel.
        let coarse: Int

        init(library: MTLLibrary, device: MTLDevice, width: Int, height: Int, coarse: Int = carrierCoarse)
            throws
        {
            func pipeline(
                _ vertex: String, _ fragment: String, _ formats: [MTLPixelFormat],
                _ blends: [Int: MTLBlendOperation]
            ) throws -> MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: vertex)
                descriptor.fragmentFunction = library.makeFunction(name: fragment)
                for (index, format) in formats.enumerated() {
                    guard let attachment = descriptor.colorAttachments[index] else { continue }
                    let blend = blends[index]
                    attachment.pixelFormat = format
                    attachment.writeMask = blend == nil ? [] : .all
                    attachment.isBlendingEnabled = blend != nil
                    attachment.rgbBlendOperation = blend ?? .add
                    attachment.alphaBlendOperation = blend ?? .add
                    attachment.sourceRGBBlendFactor = .one
                    attachment.sourceAlphaBlendFactor = .one
                    attachment.destinationRGBBlendFactor = .one
                    attachment.destinationAlphaBlendFactor = .one
                }
                do {
                    return try device.makeRenderPipelineState(descriptor: descriptor)
                } catch {
                    throw RenderError.pipelineCreation("\(fragment): \(error)")
                }
            }
            let frame: [MTLPixelFormat] = [.rgba16Float, .rgba16Float]
            carrierPipeline = try pipeline(
                "webCarrierVertex", "webCarrierFragment", [.rgba16Float, .rgba8Unorm],
                [0: .add, 1: .max])
            painted = try pipeline("dustWebVertex", "dustFragment", frame, [1: .add])
            tracerCarrier = try pipeline(
                "webCarrierTracerVertex", "webCarrierFragment", [.rgba16Float, .rgba8Unorm],
                [0: .add, 1: .max])
            tracerPainted = try pipeline("dustWebTracerVertex", "dustFragment", frame, [1: .add])
            resolve = try pipeline("webResolveVertex", "webResolveFragment", frame, [1: .add])
            paintedGlow = try pipeline("dustWebVertex", "dustGlowFragment", frame, [0: .add])
            webGlow = try pipeline("webResolveVertex", "webGlowFragment", frame, [0: .add])
            nebulaGlow = try pipeline("webResolveVertex", "nebulaGlowFragment", frame, [0: .add])
            nebulaCarrier = try pipeline(
                "nebulaWebCarrierVertex", "webCarrierFragment", [.rgba16Float, .rgba8Unorm],
                [0: .add, 1: .max])

            self.coarse = max(coarse, 1)
            let size = (max(width / self.coarse, 1), max(height / self.coarse, 1))
            carrier = try Self.target(.rgba16Float, size, device)
            tags = try Self.target(.rgba8Unorm, size, device)
            nebulaTargets = (
                try Self.target(.rgba16Float, size, device), try Self.target(.rgba8Unorm, size, device)
            )
            let baked = try DustWeb.lace(library: library, device: device)
            lace = baked.texture
            scale = 1 / max(baked.mean, 1e-6)
        }

        private static func target(_ format: MTLPixelFormat, _ size: (Int, Int), _ device: MTLDevice)
            throws -> MTLTexture
        {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: size.0, height: size.1, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw RenderError.textureAllocation
            }
            return texture
        }

        /// `count` pairs of coarse targets, the web's own first, one for each galaxy of a frame
        /// that carries their dust apart. Nil when they could not be made.
        mutating func targets(_ count: Int, device: MTLDevice) -> [(carrier: MTLTexture, tags: MTLTexture)]? {
            let size = (carrier.width, carrier.height)
            while others.count + 1 < count {
                guard let carrier = try? Self.target(.rgba16Float, size, device),
                    let tags = try? Self.target(.rgba8Unorm, size, device)
                else { return nil }
                others.append((carrier, tags))
            }
            return [(carrier, tags)] + others.prefix(max(count - 1, 0))
        }
    }

    /// What the dust thrown out of its lanes and broken across them reads of a frame (#571);
    /// mirrors `TornUniforms` in `Shaders`.
    struct TornUniforms {
        var shape: SIMD4<Float>
        var norm: SIMD4<Float>

        init(_ settings: RenderSettings, galaxies: Int, torn: Torn) {
            shape = SIMD4(
                max(settings.dustClumps, 0), max(settings.dustSpurs, 0),
                max(settings.dustSpurs, 0) * tornCarry, Float(galaxies))
            norm = SIMD4(torn.mean, 1 / max(torn.spread, 1e-6), tornLace, tornStay)
        }
    }

    /// The three passes that read the carried dust, when a look tears the web (#571): built the
    /// first time one does.
    struct Torn {
        let resolve: MTLRenderPipelineState
        let webGlow: MTLRenderPipelineState
        let nebulaGlow: MTLRenderPipelineState
        let tile: MTLTexture
        /// The baked clumps' mean and spread.
        let mean: Float
        let spread: Float

        init(library: MTLLibrary, device: MTLDevice) throws {
            func pipeline(_ fragment: String, writing target: Int) throws -> MTLRenderPipelineState {
                try Renderer.additive(
                    "webResolveVertex", fragment, writing: target, attachments: 2, format: .rgba16Float,
                    library: library, device: device)
            }
            resolve = try pipeline("tornResolveFragment", writing: 1)
            webGlow = try pipeline("tornGlowFragment", writing: 0)
            nebulaGlow = try pipeline("tornNebulaFragment", writing: 0)
            let baked = try DustWeb.tile(
                "bakeTorn", side: tornTexels, format: .rgba16Float, library: library, device: device)
            tile = baked.texture
            mean = baked.mean.x
            spread = max(baked.mean.w - mean * mean, 0).squareRoot()
        }
    }

    /// Whether a look tears the web.
    static func tears(_ settings: RenderSettings) -> Bool {
        settings.dustClumps > 0 || settings.dustSpurs > 0
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var tiles: [String: (texture: MTLTexture, mean: SIMD4<Float>)] =
        [:]

    /// The lace, baked once per device and kept for as long as the process runs: it is static
    /// in each copy's own frame, so a pixel reads it in two filtered samples where it used to
    /// evaluate ninety hashes for every grain over it.
    static func lace(library: MTLLibrary, device: MTLDevice) throws -> (
        texture: MTLTexture, mean: Float
    ) {
        let baked = try tile(
            "bakeLace", side: laceTexels, format: .r16Float, library: library, device: device)
        return (baked.texture, baked.mean.x)
    }

    /// A tile `kernel` bakes, with its mipmaps and its mean. Baked under the lock and waited for,
    /// so no renderer ever samples it half written.
    private static func tile(
        _ kernel: String, side: Int, format: MTLPixelFormat, library: MTLLibrary, device: MTLDevice
    ) throws -> (texture: MTLTexture, mean: SIMD4<Float>) {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(kernel) \(UInt(bitPattern: ObjectIdentifier(device).hashValue))"
        if let held = tiles[key] { return held }
        guard let function = library.makeFunction(name: kernel) else {
            throw RenderError.pipelineCreation("missing kernel \(kernel)")
        }
        let pipeline: MTLComputePipelineState
        do {
            pipeline = try device.makeComputePipelineState(function: function)
        } catch {
            throw RenderError.pipelineCreation("\(kernel): \(error)")
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: side, height: side, mipmapped: true)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor),
            let queue = device.makeCommandQueue(),
            let buffer = queue.makeCommandBuffer(),
            let readback = device.makeBuffer(length: 256, options: .storageModeShared),
            let compute = buffer.makeComputeCommandEncoder()
        else { throw RenderError.textureAllocation }
        compute.setComputePipelineState(pipeline)
        compute.setTexture(texture, index: 0)
        compute.dispatchThreadgroups(
            MTLSize(width: (side + 15) / 16, height: (side + 15) / 16, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        compute.endEncoding()
        guard let blit = buffer.makeBlitCommandEncoder() else { throw RenderError.textureAllocation }
        blit.generateMipmaps(for: texture)
        // The last level is one texel, the mean of the whole tile.
        blit.copy(
            from: texture, sourceSlice: 0, sourceLevel: texture.mipmapLevelCount - 1,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 1, height: 1, depth: 1),
            to: readback, destinationOffset: 0, destinationBytesPerRow: 256,
            destinationBytesPerImage: 256)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        let texel = readback.contents().bindMemory(to: Float16.self, capacity: 4)
        var mean = SIMD4<Float>()
        for i in 0..<(format == .r16Float ? 1 : 4) { mean[i] = Float(texel[i]) }
        tiles[key] = (texture, mean)
        return (texture, mean)
    }
}
