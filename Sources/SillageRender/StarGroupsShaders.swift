/// Particles drawn in place of their own, in Metal Shading Language: the young stars' groups
/// (#589), the open and the globular clusters (#591). What moves a particle, tightens its kernel
/// and changes its light, in copies of the positions, the kernel lengths and the light that a
/// frame's passes then read (docs/notes/star-groups.md, docs/notes/star-clusters.md).
enum StarGroupsShaders {
    static let source = """
        #include <metal_stdlib>
        using namespace metal;

        #if defined(__METAL_VERSION__)
        #define SHARED static
        #endif

        // How a particle is drawn at a moment; mirrors `DrawnParticle` in StarGroups.swift.
        struct DrawnParticle {
            float4 centre;      // the place it is drawn towards, and in w how much it is drawn there
            float kernelScale;  // its kernel, times its own
            uint particle;
            float kernelAdd;    // plus this, in kpc
            float light;        // its light against its own
        };

        // One particle moved, its kernel and its light changed: `smoothing` and `luminosity` are
        // null for a frame drawn without them.
        SHARED void gatherOne(
            device float3 *positions, device float *smoothing, device float *luminosity,
            device const DrawnParticle *drawn, uint id
        ) {
            DrawnParticle entry = drawn[id];
            float3 at = positions[entry.particle];
            positions[entry.particle] = at + (entry.centre.xyz - at) * entry.centre.w;
            if (smoothing) {
                smoothing[entry.particle] = smoothing[entry.particle] * entry.kernelScale + entry.kernelAdd;
            }
            if (luminosity) { luminosity[entry.particle] *= entry.light; }
        }

        #if defined(__METAL_VERSION__)

        kernel void gatherDrawn(
            device float3 *positions [[buffer(0)]],
            device float *smoothing [[buffer(1)]],
            device float *luminosity [[buffer(2)]],
            device const DrawnParticle *drawn [[buffer(3)]],
            constant uint4 &counts [[buffer(4)]],
            uint id [[thread_position_in_grid]])
        {
            if (id >= counts.x) { return; }
            gatherOne(
                positions, counts.y != 0 ? smoothing : nullptr, counts.z != 0 ? luminosity : nullptr, drawn, id);
        }

        #endif
        """
}
