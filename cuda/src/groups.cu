// The particles drawn in place of their own on CUDA (#592): the young stars' groups (#589), the
// open and the globular clusters (#591). A thread an entry calls the shared `gatherOne` of
// StarGroupsShaders, as Metal's gatherDrawn dispatches it, into copies of the positions, the
// kernel lengths and the light that the frame's passes then read. No arithmetic of a group is
// in this file.
#include "cuda_cpu.h"

#include <initializer_list>

#include "engine.h"
#include "StarGroupsShaders.h"

namespace metal {
namespace StarGroupsShaders {

__global__ void gatherDrawn(float3 *positions, float *smoothing, float *luminosity, const DrawnParticle *drawn,
                            uint4 counts) {
    uint id = blockIdx.x * blockDim.x + threadIdx.x;
    if (id >= counts.x) { return; }
    gatherOne(positions, counts.y != 0u ? smoothing : nullptr, counts.z != 0u ? luminosity : nullptr, drawn, id);
}

}  // namespace StarGroupsShaders
}  // namespace metal

namespace gs = metal::StarGroupsShaders;

using namespace sillage;

extern "C" {

sc_status sc_gather_drawn(sc_buffer *positions, size_t positions_offset, sc_buffer *smoothing,
                          sc_buffer *luminosity, const sc_buffer *drawn, uint32_t entries, uint32_t particles) {
    const char *call = "sc_gather_drawn";
    if (entries == 0u) { return SC_OK; }
    if (!positions || !holds(positions, positions_offset, size_t(particles) * 16u)) {
        return fail(SC_INVALID_ARGUMENT, "%s: the positions do not hold %u particles", call, particles);
    }
    for (const sc_buffer *values : {smoothing, luminosity}) {
        if (values && !holds(values, 0u, size_t(particles) * 4u)) {
            return fail(SC_INVALID_ARGUMENT, "%s: a copy of %zu bytes for %u particles", call, values->length,
                        particles);
        }
    }
    if (!drawn || !holds(drawn, 0u, size_t(entries) * sizeof(gs::DrawnParticle))) {
        return fail(SC_INVALID_ARGUMENT, "%s: the entries do not hold %u of %zu bytes", call, entries,
                    sizeof(gs::DrawnParticle));
    }
    if (sc_status status = use(positions->context)) { return status; }
    constexpr uint32_t block = 256u;
    metal::uint4 counts(entries, smoothing ? 1u : 0u, luminosity ? 1u : 0u, 0u);
    SILLAGE_LAUNCH(gs::gatherDrawn, dim3((entries + block - 1u) / block), dim3(block),
                   pointer<metal::float3>(positions, positions_offset), pointer<float>(smoothing),
                   pointer<float>(luminosity), pointer<const gs::DrawnParticle>(drawn), counts);
    return check(cudaGetLastError(), "gatherDrawn");
}

}  // extern "C"
