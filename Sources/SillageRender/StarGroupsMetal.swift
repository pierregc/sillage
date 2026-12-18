import Foundation
import Metal

/// Draws a moment's young particles at their groups' place (#589, docs/notes/star-groups.md): a
/// copy of the positions with them moved, and of the kernel lengths with theirs tightened, that a
/// frame's passes read in place of the particles' own. Their light, their point stars and the
/// share between the two then go together, at every distance the camera sees them from.
final class YoungGather {
    private let device: MTLDevice
    private let pipeline: MTLComputePipelineState
    private var positions: MTLBuffer?
    private var smoothing: MTLBuffer?

    init(device: MTLDevice) throws {
        self.device = device
        let library: MTLLibrary
        do {
            library = try ShaderCache.library(StarGroupsShaders.source, on: device)
        } catch {
            throw RenderError.shaderCompilation("\(error)")
        }
        guard let function = library.makeFunction(name: "youngGather") else {
            throw RenderError.pipelineCreation("missing kernel youngGather")
        }
        do {
            pipeline = try device.makeComputePipelineState(function: function)
        } catch {
            throw RenderError.pipelineCreation("youngGather: \(error)")
        }
    }

    /// Encodes into `buffer` the copies of `source`, up to its `count` positions from `offset`,
    /// and of their kernel lengths, and the move of the `groupCount` young particles `groups`
    /// holds. The copies are laid out as their sources, and are what the frame draws from.
    func encode(
        positions source: MTLBuffer, offset: Int, smoothing lengths: MTLBuffer?, count: Int,
        groups: MTLBuffer, groupCount: Int, into buffer: MTLCommandBuffer
    ) throws -> (positions: MTLBuffer, smoothing: MTLBuffer?) {
        let span = count * MemoryLayout<SIMD3<Float>>.stride
        func store(_ held: MTLBuffer?, length: Int) throws -> MTLBuffer {
            if let held, held.length >= length { return held }
            guard let made = device.makeBuffer(length: max(length, 16), options: .storageModePrivate) else {
                throw RenderError.textureAllocation
            }
            return made
        }
        let moved = try store(positions, length: offset + span)
        positions = moved
        let tightened = try lengths.map { _ in try store(smoothing, length: count * 4) }
        smoothing = tightened ?? smoothing
        guard let blit = buffer.makeBlitCommandEncoder() else { throw RenderError.textureAllocation }
        blit.label = "young groups: copies"
        blit.copy(from: source, sourceOffset: 0, to: moved, destinationOffset: 0, size: offset + span)
        if let lengths, let tightened {
            blit.copy(from: lengths, sourceOffset: 0, to: tightened, destinationOffset: 0, size: count * 4)
        }
        blit.endEncoding()
        if groupCount > 0 {
            guard let encoder = buffer.makeComputeCommandEncoder() else {
                throw RenderError.textureAllocation
            }
            encoder.label = "young groups: gather"
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(moved, offset: offset, index: 0)
            encoder.setBuffer(tightened ?? moved, offset: 0, index: 1)
            var total = UInt32(groupCount)
            var smoothed: UInt32 = tightened == nil ? 0 : 1
            encoder.setBytes(&total, length: 4, index: 2)
            encoder.setBuffer(groups, offset: 0, index: 3)
            encoder.setBytes(&smoothed, length: 4, index: 4)
            let width = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
            encoder.dispatchThreads(
                MTLSize(width: groupCount, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
            encoder.endEncoding()
        }
        return (moved, tightened)
    }
}
