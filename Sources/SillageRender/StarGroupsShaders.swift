/// The young stars' groups (#589) in Metal Shading Language: what moves a young particle to its
/// groups' place and tightens its kernel, in copies of the positions and the kernel lengths that a
/// frame's passes then read (docs/notes/star-groups.md).
enum StarGroupsShaders {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        // Where a young particle is drawn at a moment; mirrors `YoungGroup` in StarGroups.swift.
        struct YoungGroup {
            float4 centre;      // its groups' place, and in w how much it is drawn there
            float kernelScale;  // its kernel against its own
            uint particle;
            float2 pad;
        };

        // One young particle moved and tightened: `smoothing` is null for a frame drawn without
        // kernel lengths.
        static inline void youngGatherOne(
            device float3 *positions, device float *smoothing, device const YoungGroup *groups, uint id
        ) {
            YoungGroup group = groups[id];
            float3 at = positions[group.particle];
            positions[group.particle] = at + (group.centre.xyz - at) * group.centre.w;
            if (smoothing) { smoothing[group.particle] *= group.kernelScale; }
        }

        #if defined(__METAL_VERSION__)

        kernel void youngGather(
            device float3 *positions [[buffer(0)]],
            device float *smoothing [[buffer(1)]],
            constant uint &count [[buffer(2)]],
            device const YoungGroup *groups [[buffer(3)]],
            constant uint &smoothed [[buffer(4)]],
            uint id [[thread_position_in_grid]])
        {
            if (id >= count) { return; }
            youngGatherOne(positions, smoothed != 0 ? smoothing : nullptr, groups, id);
        }

        #endif
        """
}
