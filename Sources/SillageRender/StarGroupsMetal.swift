import Foundation
import Metal

/// Draws particles in place of their own (#589, #591): copies of the positions with the young
/// ones moved to their groups' place, of the kernel lengths with theirs and the clusters'
/// tightened, and of the light with the globular clusters', that a frame's passes read in place
/// of the particles' own. A particle's glow, its point stars and the share between the two then
/// go together, at every distance the camera sees it from.
final class YoungGather {
    private let device: MTLDevice
    private let pipeline: MTLComputePipelineState
    private var positions: MTLBuffer?
    private var smoothing: MTLBuffer?
    private var luminosity: MTLBuffer?

    init(device: MTLDevice) throws {
        self.device = device
        let library: MTLLibrary
        do {
            library = try ShaderCache.library(StarGroupsShaders.source, on: device)
        } catch {
            throw RenderError.shaderCompilation("\(error)")
        }
        guard let function = library.makeFunction(name: "gatherDrawn") else {
            throw RenderError.pipelineCreation("missing kernel gatherDrawn")
        }
        do {
            pipeline = try device.makeComputePipelineState(function: function)
        } catch {
            throw RenderError.pipelineCreation("gatherDrawn: \(error)")
        }
    }

    /// Encodes into `buffer` the copies of `source`, up to its `count` positions from `offset`, of
    /// the kernel lengths and of the light, and what the `drawnCount` entries of `drawn` change in
    /// them. The copies are laid out as their sources, and are what the frame draws from; a
    /// source not given has no copy.
    func encode(
        positions source: MTLBuffer, offset: Int, smoothing lengths: MTLBuffer?, luminosity light: MTLBuffer?,
        count: Int, drawn: MTLBuffer, drawnCount: Int, into buffer: MTLCommandBuffer
    ) throws -> (positions: MTLBuffer, smoothing: MTLBuffer?, luminosity: MTLBuffer?) {
        let span = offset + count * MemoryLayout<SIMD3<Float>>.stride
        func store(_ held: MTLBuffer?, length: Int) throws -> MTLBuffer {
            if let held, held.length >= length { return held }
            guard let made = device.makeBuffer(length: max(length, 16), options: .storageModePrivate) else {
                throw RenderError.textureAllocation
            }
            return made
        }
        let moved = try store(positions, length: span)
        positions = moved
        let tightened = try lengths.map { try store(smoothing, length: $0.length) }
        smoothing = tightened ?? smoothing
        let lit = try light.map { try store(luminosity, length: $0.length) }
        luminosity = lit ?? luminosity
        guard let blit = buffer.makeBlitCommandEncoder() else { throw RenderError.textureAllocation }
        blit.label = "drawn particles: copies"
        blit.copy(from: source, sourceOffset: 0, to: moved, destinationOffset: 0, size: span)
        if let lengths, let tightened {
            blit.copy(
                from: lengths, sourceOffset: 0, to: tightened, destinationOffset: 0, size: lengths.length)
        }
        if let light, let lit {
            blit.copy(from: light, sourceOffset: 0, to: lit, destinationOffset: 0, size: light.length)
        }
        blit.endEncoding()
        if drawnCount > 0 {
            guard let encoder = buffer.makeComputeCommandEncoder() else {
                throw RenderError.textureAllocation
            }
            encoder.label = "drawn particles: gather"
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(moved, offset: offset, index: 0)
            encoder.setBuffer(tightened ?? moved, offset: 0, index: 1)
            encoder.setBuffer(lit ?? moved, offset: 0, index: 2)
            encoder.setBuffer(drawn, offset: 0, index: 3)
            var counts = SIMD4<UInt32>(UInt32(drawnCount), tightened == nil ? 0 : 1, lit == nil ? 0 : 1, 0)
            encoder.setBytes(&counts, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 4)
            let width = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
            encoder.dispatchThreads(
                MTLSize(width: drawnCount, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
            encoder.endEncoding()
        }
        return (moved, tightened, lit)
    }
}
