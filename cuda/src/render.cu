// The renderer's particle passes on CUDA (#276). Metal draws each particle as a point with the
// rasteriser: a vertex function says where it lands and what it carries, the rasteriser covers
// the pixels of its square, and a fragment function says what each one takes, blended into the
// target. Here a kernel does a pass: a thread a particle calls the shared per-particle function
// of Shaders, walks the pixels of the square as the rasteriser would, and calls the shared
// per-pixel function for each. The entry points, the walk and the accumulation are this file's;
// no arithmetic of a splat is.
//
// The light and the dust accumulate as 64-bit fixed point through integer atomics that saturate,
// so a pixel's sum is exact whatever order the threads run in, and a frame drawn twice is the
// same to the bit. Nothing here needs a block barrier: every kernel runs on the CPU target.
#include "cuda_cpu.h"

#include <initializer_list>
#include <mutex>
#include <new>

#include "engine.h"
#include "fixed.h"
#include "raster.h"
#include "band.h"
#include "Shaders.h"

namespace metal {
namespace Shaders {

using namespace fixedpoint;

// A count of the column pass is one.
constexpr float countUnit = 1.0f;

// Half floats, for the measure of what Metal's rgba16Float targets lose (#283): a float to the
// nearest half, ties to even, and back.
static __device__ __forceinline__ uint halfBits(float value) {
    uint bits = as_type<uint>(value);
    uint sign = (bits >> 16) & 0x8000u;
    uint biased = (bits >> 23) & 0xFFu;
    uint mantissa = bits & 0x7FFFFFu;
    if (biased == 0xFFu) { return sign | (mantissa != 0u ? 0x7E00u : 0x7C00u); }
    int exponent = int(biased) - 112;
    if (exponent >= 31) { return sign | 0x7C00u; }
    if (exponent <= 0) {
        if (exponent < -10) { return sign; }
        mantissa |= 0x800000u;
        uint shift = uint(14 - exponent);
        uint half = mantissa >> shift;
        uint rest = mantissa & ((1u << shift) - 1u);
        uint tie = 1u << (shift - 1u);
        if (rest > tie || (rest == tie && (half & 1u) != 0u)) { half += 1u; }
        return sign | half;
    }
    uint half = (uint(exponent) << 10) | (mantissa >> 13);
    uint rest = mantissa & 0x1FFFu;
    if (rest > 0x1000u || (rest == 0x1000u && (half & 1u) != 0u)) { half += 1u; }
    return sign | half;
}

static __device__ __forceinline__ float halfValue(uint half) {
    uint sign = (half & 0x8000u) << 16;
    uint exponent = (half >> 10) & 0x1Fu;
    uint mantissa = half & 0x3FFu;
    if (exponent == 0u) {
        float small = float(mantissa) * 5.9604645e-8f;
        return sign != 0u ? -small : small;
    }
    if (exponent == 31u) { return as_type<float>(sign | 0x7F800000u | (mantissa << 13)); }
    return as_type<float>(sign | ((exponent + 112u) << 23) | (mantissa << 13));
}

// A cell that holds a half, blended as Metal blends a fragment into an rgba16Float target:
// the fragment's value is a half, and so is the sum. Its result depends on the order.
static __device__ __forceinline__ void addHalf(fixed_t *cell, float value) {
    if (!(value > 0.0f)) { return; }
    float laid = halfValue(halfBits(value));
    if (!(laid > 0.0f)) { return; }
#if defined(SILLAGE_CPU)
    fixed_t held = __atomic_load_n(cell, __ATOMIC_RELAXED);
    for (;;) {
        fixed_t sum = halfBits(halfValue(uint(held)) + laid);
        if (__atomic_compare_exchange_n(cell, &held, sum, true, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) { return; }
    }
#else
    fixed_t held = *cell;
    for (;;) {
        fixed_t sum = halfBits(halfValue(uint(held)) + laid);
        fixed_t seen = atomicCAS(cell, held, sum);
        if (seen == held) { return; }
        held = seen;
    }
#endif
}

// `halves` accumulates as Metal does, for the measure; otherwise in fixed point.
static __device__ __forceinline__ void add4(fixed_t *pixel, float4 value, float unit, bool halves = false) {
    if (halves) {
        addHalf(pixel, value.x);
        addHalf(pixel + 1, value.y);
        addHalf(pixel + 2, value.z);
        addHalf(pixel + 3, value.w);
        return;
    }
    addFixed(pixel, toFixed(value.x, unit));
    addFixed(pixel + 1, toFixed(value.y, unit));
    addFixed(pixel + 2, toFixed(value.z, unit));
    addFixed(pixel + 3, toFixed(value.w, unit));
}

// The larger of a cell and a value that is not negative: their bits order as they do.
static __device__ __forceinline__ void maxBits(uint *cell, float value) {
    uint bits = as_type<uint>(value > 0.0f ? value : 0.0f);
    if (bits == 0u) { return; }
#if defined(SILLAGE_CPU)
    uint held = __atomic_load_n(cell, __ATOMIC_RELAXED);
    while (held < bits
           && !__atomic_compare_exchange_n(cell, &held, bits, true, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {}
#else
    atomicMax(cell, bits);
#endif
}

static __device__ __forceinline__ uint claim(uint *counter) {
#if defined(SILLAGE_CPU)
    return __atomic_fetch_add(counter, 1u, __ATOMIC_RELAXED);
#else
    return atomicAdd(counter, 1u);
#endif
}

// The buffers of a pass, as Metal binds them to its vertex function.
struct Massive {
    const float3 *positions;
    const float *population;
    const float *formation;
    const float *luminosity;
    const uint *component;
    const uint *galaxy;
    const float *smoothing;
    const float2 *traits;
    const float *rampKeys;
    // How many particles each stands for in the point stars (#591); null for one each.
    const float *many;
};

struct Tracers {
    const float4 *states;
    const uint *words;
    const uint2 *cells;
    const float *treeFrame;
    uint depth;
    float scales[16];
};

struct Frame {
    SplatUniforms u;
    WebUniforms w;
    const DiskFrame *frames;
    const float2 *stellar;
    const GalaxyRamp *ramps;
    ColumnDensity column;
};

struct Range {
    uint first;
    uint count;
};

// The targets a splat's pixels write, and the finished dust a star reads at its own.
struct Targets {
    fixed_t *light;
    fixed_t *dust;
    const float4 *finishedDust;
    uint width;
    uint height;
    // Whether the targets hold half floats, blended as Metal blends them (#283's measure).
    bool halves;
    // What the dust takes of each colour: `reddening`, or a look's `dustReddening` (#478).
    float3 red;
    // A dust screen's colour law (#506), Metal's function constant `screenLaw`, and the disk
    // frames it reads.
    bool lawSet;
    ScreenLaw law;
    const DiskFrame *frames;
    // The dust's glow: its colour and how bright (#456).
    float4 glow;
    // The dust's volume filled (#582), which a star reads in place of its slab, and what a unit
    // of dust takes from the glow; no texel for a frame drawn with the slabs.
    VolumeTexture volume;
    float3 veil;
};

// The volume while its grains lay their dust in it: a layer after another of the coarse grid.
struct VolumeTargets {
    fixed_t *laid;
    uint width;
    uint height;
    uint layers;
    // The layers a grain is laid in, and the accumulation pixels to a cell.
    uint copies;
    float cell;
    bool halves;
};

// A dust screen (#506) as the web's resolve reads it: no screen while `uniforms.shape.x` is 0.
struct Screen {
    ScreenUniforms uniforms;
    texels2d tile;
    texels2d lut;
};

struct CarrierTargets {
    fixed_t *carrier;
    uint *tags;
    uint width;
    uint height;
    bool halves;
};

// Which fragment function a splat's pixels go through: Metal's pipeline pairs it with the
// vertex function.
constexpr uint layDust = 0u;
constexpr uint layLight = 1u;
constexpr uint layStarfield = 2u;
constexpr uint layGlow = 3u;
constexpr uint layNebula = 4u;

// The second way for large splats: a splat whose square covers more than `threshold` pixels is
// set aside, and a block of threads shares its pixels afterwards. A list that is full leaves
// the splat to its particle's thread.
struct Large {
    void *entries;
    uint *count;
    uint capacity;
    uint threshold;
};

template <class Point>
static __device__ __forceinline__ bool setAside(const Large &large, uint pixels, const Point &point) {
    if (large.threshold == 0u || pixels <= large.threshold) { return false; }
    uint slot = claim(large.count);
    if (slot >= large.capacity) { return false; }
    static_cast<Point *>(large.entries)[slot] = point;
    return true;
}

template <class Point>
static __device__ __forceinline__ bool setAside(const Large &large, const Square &square, const Point &point) {
    return setAside(large, uint(square.right - square.left) * uint(square.bottom - square.top), point);
}

static __device__ __forceinline__ void laySplat(uint lay, const Splat &splat, int x, int y, float2 coord,
                                                const Targets &targets) {
    // Past the kernel's edge, in the corners of the square, Metal's fragment is discarded.
    float r2 = splatRadius2(coord);
    if (r2 > 1.0f) { return; }
    size_t pixel = size_t(y) * targets.width + size_t(x);
    if (lay == layDust) {
        half4 dust = splat.grain.w > 0.0f
            ? insideDustPixel(splat.opticalDepth, splat.slab, r2, coord, splat.grain, splat.grainX, splat.grainY,
                              splat.grainZ)
            : dustPixel(splat.opticalDepth, splat.slab, r2);
        add4(targets.dust + pixel * 4u, dust, fixedUnit, targets.halves);
    } else if (lay == layLight) {
        half4 dust = targets.finishedDust[pixel];
        half4 light = targets.lawSet
            ? screenLightPixel(splat.color, splat.slab, dust, r2, targets.red, float2(float(x) + 0.5f, float(y) + 0.5f),
                               targets.law, targets.frames)
            : lightPixel(splat.color, splat.slab, dust, r2, targets.red);
        add4(targets.light + pixel * 4u, light, fixedUnit, targets.halves);
    } else if (lay == layNebula) {
        add4(targets.light + pixel * 4u,
             nebulaPixel(splat.color, splat.slab, targets.finishedDust[pixel], coord, splat.spikes,
                         splat.opticalDepth, targets.red),
             fixedUnit, targets.halves);
    } else if (lay == layGlow) {
        half4 light = dustGlowPixel(targets.glow, splat.opticalDepth, r2);
        if (targets.volume.texels) { light = volumeGlowPixel(light, targets.finishedDust[pixel], targets.veil); }
        add4(targets.light + pixel * 4u, light, fixedUnit, targets.halves);
    } else {
        add4(targets.light + pixel * 4u, starfieldPixel(splat.color, splat.spikes, coord, r2), fixedUnit,
             targets.halves);
    }
}

// Under the volume what emits stands behind the dust in front of it, not behind its slabs (#582).
template <class Point>
static __device__ __forceinline__ void standBehind(Point &point, const Frame &f, const Targets &targets) {
    if (!targets.volume.texels || !(point.pointSize > 0.0f)) { return; }
    point.slab = volumeBehind(point.position, f.u.inside, targets.volume);
}

static __device__ __forceinline__ void drawSplat(const Splat &splat, uint lay, const Targets &targets,
                                                 const Large &large) {
    Square square;
    if (!pointSquare(splat.position, splat.pointSize, targets.width, targets.height, square)) { return; }
    if (setAside(large, square, splat)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) {
            laySplat(lay, splat, x, y, pointCoord(square, x, y), targets);
        }
    }
}

// A pixel of a background galaxy: Metal's galaxyFieldFragment, which discards past its ellipse.
static __device__ __forceinline__ void layGalaxy(const GalaxyPoint &point, int x, int y, float2 coord,
                                                 const Targets &targets) {
    float r = galaxyFieldRadius(coord, point.shape, point.ratio);
    if (r > 1.0f) { return; }
    size_t pixel = size_t(y) * targets.width + size_t(x);
    add4(targets.light + pixel * 4u, galaxyFieldPixel(point.color, point.shape, r), fixedUnit, targets.halves);
}

// A tag as Metal's rgba8Unorm target holds it.
static __device__ __forceinline__ float unorm8(float value) {
    return floorf(min(max(value, 0.0f), 1.0f) * 255.0f + 0.5f) / 255.0f;
}

static __device__ __forceinline__ void layCarrier(const WebCarrier &grain, int x, int y, float2 coord,
                                                  const CarrierTargets &targets) {
    float r2 = splatRadius2(coord);
    if (r2 > 1.0f) { return; }
    half4 tags = webTagPixel(grain.tag, grain.slab);
    size_t pixel = (size_t(y) * targets.width + size_t(x)) * 4u;
    add4(targets.carrier + pixel, webCarrierPixel(grain.carried, grain.slab, r2), fixedUnit, targets.halves);
    for (int channel = 0; channel < 4; ++channel) { maxBits(targets.tags + pixel + channel, unorm8(tags[channel])); }
}

static __device__ __forceinline__ void drawCarrier(const WebCarrier &grain, const CarrierTargets &targets,
                                                   const Large &large) {
    Square square;
    if (!pointSquare(grain.position, grain.pointSize, targets.width, targets.height, square)) { return; }
    if (setAside(large, square, grain)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) {
            layCarrier(grain, x, y, pointCoord(square, x, y), targets);
        }
    }
}

// A thread a particle, from the range's first. A CUDA grid is whole blocks: no thread past the
// count gets through.
static __device__ __forceinline__ bool particle(Range range, uint &vid) {
    uint index = blockIdx.x * blockDim.x + threadIdx.x;
    vid = range.first + index;
    return index < range.count;
}

// The column pass: a count into the cell a particle that emits falls in.
static __device__ __forceinline__ void drawCount(const CountPoint &point, fixed_t *cells, uint width,
                                                 uint height) {
    Square square;
    if (!pointSquare(point.position, point.pointSize, width, height, square)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) {
            addFixed(cells + size_t(y) * width + size_t(x), toFixed(countPixel().x, countUnit));
        }
    }
}

__global__ void countVertex(Massive m, Frame f, Range range, fixed_t *cells, uint width, uint height) {
    uint vid;
    if (!particle(range, vid)) { return; }
    drawCount(countPoint(m.positions[vid], m.component[vid], m.formation[vid], f.u), cells, width, height);
}

__global__ void countTracerVertex(Tracers t, Frame f, Range range, fixed_t *cells, uint width, uint height) {
    uint vid;
    if (!particle(range, vid)) { return; }
    drawCount(countTracer(t.states[vid], t.words[vid * 4u + 3u], f.u), cells, width, height);
}

// The dust and the stars: `lay` says which, as the pipeline does on Metal.
__global__ void splatVertex(Massive m, Frame f, Range range, uint lay, Targets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Splat splat = massiveSplat(vid, m.positions, m.population, m.formation, m.luminosity, m.component, f.u,
                               m.galaxy, f.frames, m.smoothing, f.stellar, m.traits, m.rampKeys, f.ramps,
                               f.column);
    if (lay == layLight) { standBehind(splat, f, targets); }
    drawSplat(splat, lay, targets, large);
}

// The young knots' HII regions (#529): a thread a puff, six to a particle, laid as light.
__global__ void nebulaVertex(Massive m, Frame f, Range range, float4 nebula, float4 colour, Targets targets,
                             Large large) {
    uint index = blockIdx.x * blockDim.x + threadIdx.x;
    if (index >= range.count * 6u) { return; }
    Splat splat = nebulaSplat(range.first * 6u + index, m.positions, m.formation, m.luminosity, m.component,
                              m.galaxy, f.frames, f.u, f.stellar, nebula, colour);
    standBehind(splat, f, targets);
    drawSplat(splat, layNebula, targets, large);
}

__global__ void splatTracerVertex(Tracers t, Frame f, Range range, uint lay, Targets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Splat splat = tracerSplat(vid, t.states[vid], t.words[vid * 4u + 3u], f.u, f.frames, f.stellar, f.ramps, t.cells,
                              t.treeFrame, t.depth, t.scales, f.column);
    drawSplat(splat, lay, targets, large);
}

__global__ void starfieldVertex(const BackgroundStar *stars, Frame f, Range range, Targets targets,
                                Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    drawSplat(starfieldSplat(stars[vid], f.u), layStarfield, targets, large);
}

// The galaxies behind the field stars, drawn before them in the same pass.
__global__ void galaxyFieldVertex(const BackgroundGalaxy *galaxies, Frame f, Range range, Targets targets,
                                  Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    GalaxyPoint point = galaxyFieldPoint(galaxies[vid], f.u);
    Square square;
    if (!pointSquare(point.position, point.pointSize, targets.width, targets.height, square)) { return; }
    if (setAside(large, square, point)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) { layGalaxy(point, x, y, pointCoord(square, x, y), targets); }
    }
}

// The point stars of a frame drawn from inside a galaxy (#347). The near particles' stars are
// listed in the order of their indices as Metal lists them, a block of particles a thread: the
// counts, one thread that turns them into where each block's entries start, then the entries.
__global__ void insideCount(Massive m, Frame f, uint *counts, uint3 span) {
    uint block = blockIdx.x * blockDim.x + threadIdx.x;
    insideCounted(block, m.positions, m.luminosity, m.component, f.u, m.galaxy, m.smoothing, m.formation, m.traits,
                  m.many, counts, span, f.column);
}

__global__ void insideOffsets(uint *counts, uint3 span, uint *draw) {
    if (blockIdx.x != 0u || threadIdx.x != 0u) { return; }
    insideOffset(counts, span, draw);
}

__global__ void insideFill(Massive m, Frame f, const uint *offsets, uint3 span, uint2 *list) {
    uint block = blockIdx.x * blockDim.x + threadIdx.x;
    insideFilled(block, m.positions, m.luminosity, m.component, f.u, m.galaxy, m.smoothing, m.formation, m.traits,
                 m.many, offsets, span, list, f.column);
}

// A pixel of a star's point: Metal's pointStarFragment, which discards past the star's box, with
// the halo a real field gives a star past its cap (#590).
static __device__ __forceinline__ void layStar(const Star &star, int x, int y, float2 coord,
                                               const Targets &targets) {
    float share = starShare(coord, star.half_streak, star.radius, star.pixel);
    share += star.halo * starHaloShare(coord, star.half_streak, star.haloWidth, star.haloReach, star.pixel);
    if (share <= 0.0f) { return; }
    size_t pixel = size_t(y) * targets.width + size_t(x);
    half4 dust = targets.finishedDust[pixel];
    half4 light = targets.lawSet
        ? screenStarPixel(star.color, star.slab, dust, share, targets.red, float2(float(x) + 0.5f, float(y) + 0.5f),
                          targets.law, targets.frames)
        : starPixel(star.color, star.slab, dust, share, targets.red);
    add4(targets.light + pixel * 4u, light, fixedUnit, targets.halves);
}

// A thread a star, where Metal draws the list's entries as points, eight instances each.
__global__ void pointStarVertex(Massive m, Frame f, const uint2 *list, uint stars, Targets targets, Large large,
                                bool whole) {
    uint index = blockIdx.x * blockDim.x + threadIdx.x;
    if (index >= stars) { return; }
    Star star = pointStar(index / insideGroup, index % insideGroup, m.positions, m.population, m.formation,
                          m.luminosity, m.component, f.u, m.galaxy, f.frames, m.smoothing, f.stellar, m.traits,
                          m.rampKeys, f.ramps, list, f.column);
    standBehind(star, f, targets);
    Square square;
    if (!pointSquare(star.position, star.pointSize, targets.width, targets.height, square)) { return; }
    float radius = starRadius(star.radius, star.halo, star.haloWidth, star.haloReach);
    Band band = starBand(star.half_streak, radius, star.pixel, square, whole);
    if (large.threshold > 0u && setAside(large, bandPixels(band, square), star)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        int left, right;
        bandRow(band, square, y, left, right);
        for (int x = left; x < right; ++x) { layStar(star, x, y, pointCoord(square, x, y), targets); }
    }
}

// The dust under the web: what the painted strands lay, or their glow.
__global__ void dustWebVertex(Massive m, Frame f, Range range, uint lay, Targets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Splat splat = massiveDustWeb(vid, m.positions, m.formation, m.luminosity, m.component, f.u, m.galaxy,
                                 f.frames, m.smoothing, m.traits, f.w);
    drawSplat(splat, lay, targets, large);
}

__global__ void dustWebTracerVertex(Tracers t, Frame f, Range range, Targets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Splat splat = tracerDustWeb(vid, t.states[vid], t.words[vid * 4u + 3u], f.u, f.frames, f.w, t.cells, t.treeFrame,
                                t.depth, t.scales);
    drawSplat(splat, layDust, targets, large);
}

// The dust the web multiplies, into the coarse carrier and its tags.
__global__ void webCarrierVertex(Massive m, Frame f, Range range, CarrierTargets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    WebCarrier grain = massiveWebCarrier(vid, m.positions, m.formation, m.luminosity, m.component, f.u, m.galaxy,
                                         f.frames, m.smoothing, m.traits, f.w);
    drawCarrier(grain, targets, large);
}

__global__ void webCarrierTracerVertex(Tracers t, Frame f, Range range, CarrierTargets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    WebCarrier grain = tracerWebCarrier(t.states[vid], t.words[vid * 4u + 3u], f.u, f.frames, f.w, t.cells,
                                        t.treeFrame, t.depth, t.scales);
    drawCarrier(grain, targets, large);
}

// The carrier times the web, a thread a pixel of the frame, where Metal draws one triangle
// over it. The carrier is read with Metal's bilinear sampler and the tags with its nearest; a
// dust screen's galaxy is read off its tile instead of the lace.
__global__ void webResolveFragment(Frame f, Lace lace, texels2d carried, texels2d tagged, Screen screen,
                                   fixed_t *dust, uint width, uint height, bool halves) {
    size_t pixel = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (pixel >= size_t(width) * height) { return; }
    float2 centre(float(pixel % width) + 0.5f, float(pixel / width) + 0.5f);
    float2 uv = webResolveAt(centre, f.w);
    float4 carrier = sample_bilinear(carried, uv);
    // Where nothing was carried Metal's fragment is discarded, unless dabs carry their own dust.
    bool own = screenVolume(f.frames, f.w, screen.uniforms) > 0.0f;
    if (!own && !webCarried(carrier)) { return; }
    float4 tags = sample_nearest(tagged, uv);
    half4 resolved = screen.uniforms.shape.x > 0.0f
        ? screenResolved(uv, carrier, tags, f.frames, f.w, lace, screen.uniforms, screen.tile, screen.lut, f.u)
        : webResolved(uv, carrier, tags, f.frames, f.w, lace);
    add4(dust + pixel * 4u, resolved, fixedUnit, halves);
}

// The deep sky (#512), a thread a pixel of the target, where Metal draws one triangle over it:
// its light through all the finished dust of the pixel.
__global__ void skyFragment(SkyParams p, Targets targets) {
    size_t pixel = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (pixel >= size_t(targets.width) * targets.height) { return; }
    float2 centre(float(pixel % targets.width) + 0.5f, float(pixel / targets.width) + 0.5f);
    add4(targets.light + pixel * 4u, skyPixel(centre, targets.finishedDust[pixel], p, targets.red), fixedUnit,
         targets.halves);
}

// What the web's dust gives off, a thread a pixel as the resolve, into the light.
__global__ void webGlowFragment(Frame f, Lace lace, texels2d carried, texels2d tagged, Targets targets) {
    size_t pixel = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (pixel >= size_t(targets.width) * targets.height) { return; }
    float2 centre(float(pixel % targets.width) + 0.5f, float(pixel / targets.width) + 0.5f);
    float2 uv = webResolveAt(centre, f.w);
    float4 carrier = sample_bilinear(carried, uv);
    if (!webCarried(carrier)) { return; }
    float4 webbed = float4(webResolved(uv, carrier, sample_nearest(tagged, uv), f.frames, f.w, lace));
    half4 light = webGlowPixel(targets.glow, webbed);
    if (targets.volume.texels) { light = volumeGlowPixel(light, targets.finishedDust[pixel], targets.veil); }
    add4(targets.light + pixel * 4u, light, fixedUnit, targets.halves);
}

// The dust's volume (#582): what lays dust in the frame's target lays it here too, on the coarse
// grid, a copy a layer its kernel spans, where Metal draws an instance a copy.
static __device__ __forceinline__ void layVolume(const VolumeGrain &grain, int x, int y, float2 coord,
                                                 const VolumeTargets &targets) {
    float r2 = splatRadius2(coord);
    if (r2 > 1.0f) { return; }
    fixed_t *cell = targets.laid + (size_t(grain.layer) * targets.height + size_t(y)) * targets.width + size_t(x);
    float laid = volumePixel(grain.laid, r2);
    if (targets.halves) {
        addHalf(cell, laid);
    } else {
        addFixed(cell, toFixed(laid, fixedUnit));
    }
}

static __device__ __forceinline__ void drawVolume(const VolumeGrain &grain, const VolumeTargets &targets,
                                                  const Large &large) {
    Square square;
    if (!pointSquare(grain.position, grain.pointSize, targets.width, targets.height, square)) { return; }
    if (setAside(large, square, grain)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) {
            layVolume(grain, x, y, pointCoord(square, x, y), targets);
        }
    }
}

// The grains of a frame without the web, as `splatVertex` lays them in its dust pass.
__global__ void volumeDustVertex(Massive m, Frame f, Range range, VolumeTargets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Splat grain = massiveSplat(vid, m.positions, m.population, m.formation, m.luminosity, m.component, f.u,
                               m.galaxy, f.frames, m.smoothing, f.stellar, m.traits, m.rampKeys, f.ramps,
                               f.column);
    for (uint copy = 0u; copy < targets.copies; ++copy) {
        drawVolume(volumeGrain(grain.position, grain.pointSize, float(grain.opticalDepth), copy, targets.copies,
                               targets.cell, f.u),
                   targets, large);
    }
}

// The grains of a frame under the web: what the painted strands lay and what the grains hand the
// web, before the web multiplies it.
__global__ void volumeWebVertex(Massive m, Frame f, Range range, VolumeTargets targets, Large large) {
    uint vid;
    if (!particle(range, vid)) { return; }
    Drawn p = massiveDrawn(vid, m.positions, m.formation, m.luminosity, m.component, m.galaxy, m.smoothing,
                           m.traits);
    DiskFrame frame = f.frames[p.galaxy];
    WebGrain grain;
    bool dust = webGrain(p, f.u, frame, f.w, grain);
    Splat painted = dustWeb(p, dust, grain, f.u, frame, f.w);
    WebCarrier carried = webCarrier(p, dust, grain, f.u, frame, f.w);
    for (uint copy = 0u; copy < targets.copies; ++copy) {
        drawVolume(volumeWebGrain(grain.position, painted.pointSize, float(painted.opticalDepth),
                                  carried.pointSize * f.w.carrier.x, carried.carried, copy, targets.copies,
                                  targets.cell, f.u),
                   targets, large);
    }
}

// A cell's dust as it was laid; a unit of zero says it holds halves.
static __device__ __forceinline__ float volumeHeld(fixed_t held, float unit) {
    return unit > 0.0f ? float(held) / unit : halfValue(uint(held));
}

// The layers summed front to back, a thread a cell of the grid: `filled` holds a face more than
// there are layers.
__global__ void volumeFill(const fixed_t *laid, float *filled, uint cells, uint layers, float unit) {
    uint cell = blockIdx.x * blockDim.x + threadIdx.x;
    if (cell >= cells) { return; }
    float front = 0.0f;
    float before = volumeHeld(laid[cell], unit);
    float here = before;
    filled[cell] = 0.0f;
    for (uint layer = 0u; layer < layers; ++layer) {
        float after = volumeHeld(laid[size_t(min(layer + 1u, layers - 1u)) * cells + cell], unit);
        front = volumeFilled(front, volumeEased(before, here, after));
        filled[size_t(layer + 1u) * cells + cell] = front;
        before = here;
        here = after;
    }
}

// The dust clouds (#583) of a view: the moment's clouds and the order that lists those in view.
struct Clouds {
    CloudUniforms c;
    const CloudPoint *points;
    const uint *order;
};

// A clump's rectangle of the frame, whose pixels take its column, and Metal's CloudOut with it:
// `f2.w` how much it is lit, `f3.z` the share of the dust in front of it, `f3.w` its channel in
// the dust pass and its heat in the glow's.
struct CloudRect {
    int left;
    int right;
    int top;
    int bottom;
    float4 f0;
    float4 f1;
    float4 f2;
    float4 f3;
};

static __device__ __forceinline__ bool cloudRect(const CloudSplat &s, float behind, float lit, float last,
                                                 const Targets &targets, CloudRect &rect) {
    if (s.box.x >= s.box.z) { return false; }
    float wide = float(targets.width) * 0.5f;
    float high = float(targets.height) * 0.5f;
    rect.left = pixelEdge(snapped((s.box.x + 1.0f) * wide, 256.0f), targets.width);
    rect.right = pixelEdge(snapped((s.box.z + 1.0f) * wide, 256.0f), targets.width);
    rect.top = pixelEdge(snapped((1.0f - s.box.w) * high, 256.0f), targets.height);
    rect.bottom = pixelEdge(snapped((1.0f - s.box.y) * high, 256.0f), targets.height);
    rect.f0 = s.f0;
    rect.f1 = s.f1;
    rect.f2 = float4(s.f2.x, s.f2.y, s.f2.z, lit);
    rect.f3 = float4(s.f3.x, s.f3.y, behind, last);
    return rect.left < rect.right && rect.top < rect.bottom;
}

static __device__ __forceinline__ void layCloud(const CloudRect &rect, int x, int y, bool glows, float2 frame,
                                                float4 nebula, const Targets &targets) {
    float2 at((float(x) + 0.5f) * 2.0f / float(targets.width) - 1.0f,
              1.0f - (float(y) + 0.5f) * 2.0f / float(targets.height));
    float column = cloudColumn(at * frame, rect.f0, rect.f1, rect.f2, rect.f3);
    size_t pixel = size_t(y) * targets.width + size_t(x);
    if (glows) {
        add4(targets.light + pixel * 4u,
             cloudGlowPixel(targets.glow, nebula, column, rect.f2.w, rect.f3.w, targets.finishedDust[pixel],
                            rect.f3.z, targets.veil),
             fixedUnit, targets.halves);
    } else {
        add4(targets.dust + pixel * 4u, cloudDustPixel(column, uint(rect.f3.w)), fixedUnit, targets.halves);
    }
}

static __device__ __forceinline__ void drawCloud(const CloudRect &rect, bool glows, float2 frame, float4 nebula,
                                                 const Targets &targets, const Large &large) {
    if (setAside(large, uint(rect.right - rect.left) * uint(rect.bottom - rect.top), rect)) { return; }
    for (int y = rect.top; y < rect.bottom; ++y) {
        for (int x = rect.left; x < rect.right; ++x) { layCloud(rect, x, y, glows, frame, nebula, targets); }
    }
}

// A clump a thread, into the dust.
__global__ void cloudVertex(Clouds clouds, Range range, Targets targets, Large large) {
    uint iid;
    if (!particle(range, iid)) { return; }
    uint channel;
    float lit;
    CloudClump g = cloudDrawn(iid, false, clouds.c, clouds.points, clouds.order, channel, lit);
    CloudRect rect;
    if (!cloudRect(cloudSplat(g, clouds.c), 0.0f, lit, float(channel), targets, rect)) { return; }
    drawCloud(rect, false, clouds.c.frame.xy, float4(0.0f), targets, large);
}

// The same clumps' glow into the light, each through the dust in front of it.
__global__ void cloudGlowVertex(Clouds clouds, Frame f, Range range, float4 nebula, Targets targets, Large large) {
    uint iid;
    if (!particle(range, iid)) { return; }
    const CloudUniforms &c = clouds.c;
    uint channel;
    float lit;
    CloudClump g = cloudDrawn(iid, false, c, clouds.points, clouds.order, channel, lit);
    CloudSplat s = cloudSplat(g, c);
    CloudPoint p = clouds.points[clouds.order[iid >> (2u * uint(c.pass.x))] & 0xFFFFFFu];
    s = cloudGlowing(s, p, c);
    float behind = 0.0f;
    if (s.box.x < s.box.z && s.depth > c.forward.w) {
        behind = float(volumeBehind(f.u.viewProjection * float4(g.centre, 1.0f), f.u.inside, targets.volume).x);
    }
    CloudRect rect;
    if (!cloudRect(s, behind, lit, p.more.z, targets, rect)) { return; }
    drawCloud(rect, true, c.frame.xy, nebula, targets, large);
}

// The clumps in the volume, a point a clump and a copy a layer, as the grains are laid.
__global__ void cloudVolumeVertex(Clouds clouds, Frame f, Range range, VolumeTargets targets, Large large) {
    uint iid;
    if (!particle(range, iid)) { return; }
    uint channel;
    float lit;
    CloudClump g = cloudDrawn(iid, true, clouds.c, clouds.points, clouds.order, channel, lit);
    CloudSplat s = cloudSplat(g, clouds.c);
    float4 position = f.u.viewProjection * float4(g.centre, 1.0f);
    for (uint copy = 0u; copy < targets.copies; ++copy) {
        drawVolume(cloudGrain(s, g.amount, position, copy, clouds.c, f.u), targets, large);
    }
}

// The raw look's points: every pixel of the square, with no kernel.
static __device__ __forceinline__ void drawPlain(const PlainPoint &point, fixed_t *light, uint width,
                                                 uint height, bool halves) {
    Square square;
    if (!pointSquare(point.position, point.pointSize, width, height, square)) { return; }
    for (int y = square.top; y < square.bottom; ++y) {
        for (int x = square.left; x < square.right; ++x) {
            add4(light + (size_t(y) * width + size_t(x)) * 4u, plainPixel(point.color), fixedUnit, halves);
        }
    }
}

__global__ void plainVertex(Massive m, Frame f, Range range, fixed_t *light, uint width, uint height,
                            bool halves) {
    uint vid;
    if (!particle(range, vid)) { return; }
    drawPlain(plainPoint(m.positions[vid], m.component[vid], m.galaxy[vid], f.u, f.frames), light, width, height,
              halves);
}

__global__ void plainTracerVertex(Tracers t, Frame f, Range range, fixed_t *light, uint width, uint height,
                                  bool halves) {
    uint vid;
    if (!particle(range, vid)) { return; }
    drawPlain(plainTracer(t.states[vid], t.words[vid * 4u + 3u], f.u, f.frames), light, width, height, halves);
}

// One tile of the lace, a thread a texel.
__global__ void bakeLace(float *lace, uint width) {
    size_t texel = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (texel >= size_t(width) * width) { return; }
    lace[texel] = laceTexel(uint2(uint(texel % width), uint(texel / width)), width);
}

// CUDA's own kernels, which have no Metal function: what Metal's blit, its blending and its
// tile memory do there.

// A level of the lace from the one before, each texel the mean of four: generateMipmaps.
__global__ void laceLevel(float *lace, uint from, uint to, uint side) {
    size_t texel = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (texel >= size_t(side) * side) { return; }
    size_t x = (texel % side) * 2u;
    size_t y = (texel / side) * 2u;
    const float *above = lace + from;
    size_t wide = size_t(side) * 2u;
    lace[to + texel] = 0.25f * (above[y * wide + x] + above[y * wide + x + 1u] + above[(y + 1u) * wide + x]
                                + above[(y + 1u) * wide + x + 1u]);
}

// A fixed point target as the floats the next pass reads; a unit of zero says it holds halves.
__global__ void finishFixed(const fixed_t *fixed, float *values, size_t count, float unit) {
    size_t index = size_t(blockIdx.x) * blockDim.x + threadIdx.x;
    if (index >= count) { return; }
    values[index] = unit > 0.0f ? float(fixed[index]) / unit : halfValue(uint(fixed[index]));
}

// The splats set aside, a block each: its threads share the pixels of the square.
__global__ void largeSplats(const Splat *splats, uint count, uint lay, Targets targets) {
    if (blockIdx.x >= count) { return; }
    Splat splat = splats[blockIdx.x];
    Square square;
    if (!pointSquare(splat.position, splat.pointSize, targets.width, targets.height, square)) { return; }
    uint wide = uint(square.right - square.left);
    uint pixels = wide * uint(square.bottom - square.top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        int x = square.left + int(pixel % wide);
        int y = square.top + int(pixel / wide);
        laySplat(lay, splat, x, y, pointCoord(square, x, y), targets);
    }
}

// A star's block shares the rows its band crosses, each as wide as the widest of them.
__global__ void largeStars(const Star *stars, uint count, Targets targets, bool whole) {
    if (blockIdx.x >= count) { return; }
    Star star = stars[blockIdx.x];
    Square square;
    if (!pointSquare(star.position, star.pointSize, targets.width, targets.height, square)) { return; }
    float radius = starRadius(star.radius, star.halo, star.haloWidth, star.haloReach);
    Band band = starBand(star.half_streak, radius, star.pixel, square, whole);
    int top = square.bottom;
    int bottom = square.top;
    int widest = 0;
    for (int y = square.top; y < square.bottom; ++y) {
        int left, right;
        bandRow(band, square, y, left, right);
        if (right == left) { continue; }
        top = min(top, y);
        bottom = max(bottom, y + 1);
        widest = max(widest, right - left);
    }
    if (widest == 0) { return; }
    uint wide = uint(widest);
    uint pixels = wide * uint(bottom - top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        int y = top + int(pixel / wide);
        int left, right;
        bandRow(band, square, y, left, right);
        int x = left + int(pixel % wide);
        if (x >= right) { continue; }
        layStar(star, x, y, pointCoord(square, x, y), targets);
    }
}

__global__ void largeGalaxies(const GalaxyPoint *points, uint count, Targets targets) {
    if (blockIdx.x >= count) { return; }
    GalaxyPoint point = points[blockIdx.x];
    Square square;
    if (!pointSquare(point.position, point.pointSize, targets.width, targets.height, square)) { return; }
    uint wide = uint(square.right - square.left);
    uint pixels = wide * uint(square.bottom - square.top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        int x = square.left + int(pixel % wide);
        int y = square.top + int(pixel / wide);
        layGalaxy(point, x, y, pointCoord(square, x, y), targets);
    }
}

__global__ void largeCarriers(const WebCarrier *grains, uint count, CarrierTargets targets) {
    if (blockIdx.x >= count) { return; }
    WebCarrier grain = grains[blockIdx.x];
    Square square;
    if (!pointSquare(grain.position, grain.pointSize, targets.width, targets.height, square)) { return; }
    uint wide = uint(square.right - square.left);
    uint pixels = wide * uint(square.bottom - square.top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        int x = square.left + int(pixel % wide);
        int y = square.top + int(pixel / wide);
        layCarrier(grain, x, y, pointCoord(square, x, y), targets);
    }
}

__global__ void largeVolumes(const VolumeGrain *grains, uint count, VolumeTargets targets) {
    if (blockIdx.x >= count) { return; }
    VolumeGrain grain = grains[blockIdx.x];
    Square square;
    if (!pointSquare(grain.position, grain.pointSize, targets.width, targets.height, square)) { return; }
    uint wide = uint(square.right - square.left);
    uint pixels = wide * uint(square.bottom - square.top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        int x = square.left + int(pixel % wide);
        int y = square.top + int(pixel / wide);
        layVolume(grain, x, y, pointCoord(square, x, y), targets);
    }
}

__global__ void largeClouds(const CloudRect *rects, uint count, uint glows, float2 frame, float4 nebula,
                            Targets targets) {
    if (blockIdx.x >= count) { return; }
    CloudRect rect = rects[blockIdx.x];
    uint wide = uint(rect.right - rect.left);
    uint pixels = wide * uint(rect.bottom - rect.top);
    for (uint pixel = threadIdx.x; pixel < pixels; pixel += blockDim.x) {
        layCloud(rect, rect.left + int(pixel % wide), rect.top + int(pixel / wide), glows != 0u, frame, nebula,
                 targets);
    }
}

}  // namespace Shaders
}  // namespace metal

namespace sh = metal::Shaders;

struct sc_renderer {
    sc_context *context;
    sc_render_config config;
    uint32_t laceLevels;
    bool baked;
    float laceMean;
    uint32_t largeThreshold;
    uint32_t largeCount;
    bool halves;
    bool wholeSquares;
    std::mutex largeLock;
    // What a later pass reads as floats and an earlier one changed.
    bool columnStale;
    bool carrierStale;
    bool dustStale;
    bool hasMassive;
    bool hasTracers;
    sc_render_massive massive;
    sc_render_tracers tracers;
    uint32_t stellarSamples;
    uint32_t starCount;
    uint32_t galaxyCount;
    float glow[4];
    float nebula[8];
    uint32_t frameCount;
    uint32_t rampCount;
    sc_buffer *lightFixed;
    sc_buffer *dustFixed;
    sc_buffer *light;
    sc_buffer *dust;
    sc_buffer *columnFixed;
    sc_buffer *column;
    sc_buffer *carrierFixed;
    sc_buffer *carrier;
    sc_buffer *tags;
    sc_buffer *lace;
    sc_buffer *large;
    sc_buffer *largeCounter;
    sc_buffer *stellar;
    sc_buffer *stars;
    sc_buffer *galaxies;
    sc_buffer *frames;
    sc_buffer *ramps;
    sc_buffer *fallback;
    // The list of the point stars (#347), made the first time a frame draws some.
    sc_buffer *starCounts;
    sc_buffer *starList;
    sc_buffer *starDraw;
    uint32_t starsListed;
    metal::float3 red;
    // A dust screen (#506): its tile with its levels and its lut, kept once; what the resolve
    // reads of it and its colour law, set each frame.
    sc_buffer *screenTile;
    sc_buffer *screenLut;
    uint32_t tileWidth;
    uint32_t tileHeight;
    uint32_t tileLevels;
    uint32_t lutWidth;
    uint32_t lutHeight;
    sh::ScreenUniforms screen;
    bool lawSet;
    sh::ScreenLaw law;
    // The dust's volume (#582) of the frames that follow, no layer for the slabs, and the clouds
    // drawn in it (#583).
    sc_render_volume volume;
    bool volumeStale;
    sc_buffer *volumeLaid;
    sc_buffer *volumeFilled;
    sc_buffer *clouds;
    sc_buffer *cloudOrder;
    uint32_t cloudCount;
    uint32_t cloudsListed;
};

namespace sillage {
namespace render {

constexpr uint32_t width = 256u;
// A galaxy index is at most 15 in a tracer's word: the frames and the ramps hold that many.
constexpr uint32_t galaxySlots = 16u;

#define LAUNCH(kernel, grid, block, ...)                                                      \
    do {                                                                                      \
        SILLAGE_LAUNCH(sh::kernel, dim3(grid), dim3(block), __VA_ARGS__);                     \
        if (sc_status launched = check(cudaGetLastError(), #kernel)) { return launched; }     \
    } while (0)

static uint32_t groups(size_t threads) { return uint32_t((threads + width - 1u) / width); }

static size_t pixels(const sc_renderer *renderer) {
    return size_t(renderer->config.width) * renderer->config.height;
}

static size_t cells(const sc_renderer *renderer) {
    return size_t(renderer->config.column_width) * renderer->config.column_height;
}

static size_t coarse(const sc_renderer *renderer) {
    return size_t(renderer->config.carrier_width) * renderer->config.carrier_height;
}

static bool webbed(const sc_renderer *renderer) { return coarse(renderer) > 0u && renderer->config.lace_texels > 0u; }

// Where each level of the lace starts, in texels, and the texels of them all.
static size_t laceTexels(uint32_t side, uint32_t levels) {
    size_t total = 0u;
    for (uint32_t level = 0u; level < levels; ++level) {
        size_t wide = side >> level;
        total += wide * wide;
    }
    return total;
}

static void releaseAll(sc_renderer *renderer) {
    for (sc_buffer **buffer :
         {&renderer->lightFixed, &renderer->dustFixed, &renderer->light, &renderer->dust, &renderer->columnFixed,
          &renderer->column, &renderer->carrierFixed, &renderer->carrier, &renderer->tags, &renderer->lace,
          &renderer->large, &renderer->largeCounter, &renderer->stellar, &renderer->stars, &renderer->galaxies,
          &renderer->frames,
          &renderer->ramps, &renderer->fallback, &renderer->starCounts, &renderer->starList, &renderer->starDraw,
          &renderer->screenTile, &renderer->screenLut, &renderer->volumeLaid, &renderer->volumeFilled,
          &renderer->clouds, &renderer->cloudOrder}) {
        release(*buffer);
    }
}

static sc_status clear(sc_buffer *buffer) {
    return buffer ? check(cudaMemset(buffer->device, 0, buffer->length < 16u ? 16u : buffer->length), "cudaMemset")
                  : SC_OK;
}

static sc_status finish(const sc_buffer *fixed, sc_buffer *values, size_t count, float unit) {
    LAUNCH(finishFixed, groups(count), width, pointer<const sh::fixed_t>(fixed), pointer<float>(values), count, unit);
    return SC_OK;
}

static sh::Massive massive(const sc_renderer *renderer) {
    const sc_render_massive &m = renderer->massive;
    return sh::Massive{pointer<const metal::float3>(m.positions, m.positions_offset),
                       pointer<const float>(m.population),
                       pointer<const float>(m.formation),
                       pointer<const float>(m.luminosity),
                       pointer<const metal::uint>(m.component),
                       pointer<const metal::uint>(m.galaxy),
                       pointer<const float>(m.smoothing),
                       pointer<const metal::float2>(m.traits),
                       pointer<const float>(m.ramp_keys),
                       pointer<const float>(m.many)};
}

static sh::Tracers tracers(const sc_renderer *renderer) {
    const sc_render_tracers &t = renderer->tracers;
    sh::Tracers bound;
    bound.states = pointer<const metal::float4>(t.states);
    bound.words = pointer<const metal::uint>(t.words);
    // Before there is a tree a tracer reads one spacing, as Metal's fallback buffer gives it.
    bound.cells = pointer<const metal::uint2>(t.cells ? t.cells : renderer->fallback);
    bound.treeFrame = pointer<const float>(t.cells && t.tree_frame ? t.tree_frame : renderer->fallback);
    bound.depth = t.cells ? t.depth : 0u;
    for (int galaxy = 0; galaxy < 16; ++galaxy) { bound.scales[galaxy] = t.scales[galaxy]; }
    return bound;
}

static bool layered(const sc_renderer *renderer) { return renderer->volume.layers > 0u; }

static sh::VolumeTargets volumeTargets(const sc_renderer *renderer) {
    const sc_render_volume &volume = renderer->volume;
    return sh::VolumeTargets{pointer<sh::fixed_t>(renderer->volumeLaid), volume.width, volume.height, volume.layers,
                             volume.copies, volume.cell, renderer->halves};
}

static sh::Targets targets(const sc_renderer *renderer) {
    const float *glow = renderer->glow;
    const sc_render_volume &volume = renderer->volume;
    return sh::Targets{pointer<sh::fixed_t>(renderer->lightFixed), pointer<sh::fixed_t>(renderer->dustFixed),
                       pointer<const metal::float4>(renderer->dust), renderer->config.width,
                       renderer->config.height, renderer->halves, renderer->red, renderer->lawSet,
                       renderer->law, pointer<const sh::DiskFrame>(renderer->frames),
                       metal::float4(glow[0], glow[1], glow[2], glow[3]),
                       sh::VolumeTexture{layered(renderer) ? pointer<const float>(renderer->volumeFilled) : nullptr,
                                         volume.width, volume.height, volume.layers + 1u},
                       metal::float3(volume.veil[0], volume.veil[1], volume.veil[2])};
}

static sh::CarrierTargets carrierTargets(const sc_renderer *renderer) {
    return sh::CarrierTargets{pointer<sh::fixed_t>(renderer->carrierFixed), pointer<metal::uint>(renderer->tags),
                              renderer->config.carrier_width, renderer->config.carrier_height, renderer->halves};
}

// The splats of one pass, the first way or the second: its particles' threads, then a block
// for each splat they set aside.
template <class Point, class Vertices, class Blocks>
static sc_status draw(sc_renderer *renderer, Vertices vertices, Blocks blocks) {
    sh::Large none{nullptr, nullptr, 0u, 0u};
    if (renderer->largeThreshold == 0u || renderer->config.large_capacity == 0u) { return vertices(none); }
    std::lock_guard<std::mutex> held(renderer->largeLock);
    if (sc_status status = clear(renderer->largeCounter)) { return status; }
    sh::Large large{renderer->large->device, pointer<metal::uint>(renderer->largeCounter),
                    renderer->config.large_capacity, renderer->largeThreshold};
    if (sc_status status = vertices(large)) { return status; }
    uint32_t aside = 0u;
    if (sc_status status = check(cudaMemcpy(&aside, renderer->largeCounter->device, 4u, cudaMemcpyDeviceToHost),
                                 "reading the large splats' count")) {
        return status;
    }
    renderer->largeCount = aside;
    uint32_t held_back = aside < large.capacity ? aside : large.capacity;
    return held_back > 0u ? blocks(pointer<const Point>(renderer->large), held_back) : SC_OK;
}

static bool glows(sc_render_pass pass) { return pass == SC_RENDER_DUST_GLOW || pass == SC_RENDER_PAINTED_GLOW; }

static uint32_t layOf(sc_render_pass pass) {
    if (pass == SC_RENDER_STARS) { return sh::layLight; }
    if (pass == SC_RENDER_NEBULAE) { return sh::layNebula; }
    if (pass == SC_RENDER_STARFIELD) { return sh::layStarfield; }
    return glows(pass) ? sh::layGlow : sh::layDust;
}

// The galaxies behind the field stars, before the stars.
static sc_status drawGalaxies(sc_renderer *renderer, const sh::Frame &frame) {
    if (renderer->galaxyCount == 0u) { return SC_OK; }
    sh::Targets onto = targets(renderer);
    auto vertices = [&](sh::Large large) -> sc_status {
        LAUNCH(galaxyFieldVertex, groups(renderer->galaxyCount), width,
               pointer<const sh::BackgroundGalaxy>(renderer->galaxies), frame, sh::Range{0u, renderer->galaxyCount},
               onto, large);
        return SC_OK;
    };
    auto blocks = [&](const sh::GalaxyPoint *aside, uint32_t count) -> sc_status {
        LAUNCH(largeGalaxies, count, width, aside, count, onto);
        return SC_OK;
    };
    return draw<sh::GalaxyPoint>(renderer, vertices, blocks);
}

static sc_status drawSplats(sc_renderer *renderer, const sh::Frame &frame, sc_render_pass pass, sh::Range some,
                            sh::Range traced) {
    sh::Targets onto = targets(renderer);
    uint32_t lay = layOf(pass);
    bool painted = pass == SC_RENDER_PAINTED_DUST || pass == SC_RENDER_PAINTED_GLOW;
    // Metal draws no light tracer's glow.
    if (glows(pass) || pass == SC_RENDER_NEBULAE) { traced.count = 0u; }
    if (pass == SC_RENDER_STARFIELD) {
        if (sc_status status = drawGalaxies(renderer, frame)) { return status; }
        if (renderer->starCount == 0u) { return SC_OK; }
    }
    auto vertices = [&](sh::Large large) -> sc_status {
        if (pass == SC_RENDER_STARFIELD) {
            LAUNCH(starfieldVertex, groups(renderer->starCount), width,
                   pointer<const sh::BackgroundStar>(renderer->stars), frame, sh::Range{0u, renderer->starCount},
                   onto, large);
            return SC_OK;
        }
        if (pass == SC_RENDER_NEBULAE) {
            const float *nebula = renderer->nebula;
            if (some.count > 0u) {
                LAUNCH(nebulaVertex, groups(some.count * 6u), width, massive(renderer), frame, some,
                       metal::float4(nebula[0], nebula[1], nebula[2], nebula[3]),
                       metal::float4(nebula[4], nebula[5], nebula[6], nebula[7]), onto, large);
            }
            return SC_OK;
        }
        if (some.count > 0u) {
            if (painted) {
                LAUNCH(dustWebVertex, groups(some.count), width, massive(renderer), frame, some, lay, onto, large);
            } else {
                LAUNCH(splatVertex, groups(some.count), width, massive(renderer), frame, some, lay, onto, large);
            }
        }
        if (traced.count > 0u) {
            if (painted) {
                LAUNCH(dustWebTracerVertex, groups(traced.count), width, tracers(renderer), frame, traced, onto, large);
            } else {
                LAUNCH(splatTracerVertex, groups(traced.count), width, tracers(renderer), frame, traced, lay, onto,
                       large);
            }
        }
        return SC_OK;
    };
    auto blocks = [&](const sh::Splat *aside, uint32_t count) -> sc_status {
        LAUNCH(largeSplats, count, width, aside, count, lay, onto);
        return SC_OK;
    };
    return draw<sh::Splat>(renderer, vertices, blocks);
}

static sc_status drawCarriers(sc_renderer *renderer, const sh::Frame &frame, sh::Range some, sh::Range traced) {
    sh::CarrierTargets onto = carrierTargets(renderer);
    auto vertices = [&](sh::Large large) -> sc_status {
        if (some.count > 0u) {
            LAUNCH(webCarrierVertex, groups(some.count), width, massive(renderer), frame, some, onto, large);
        }
        if (traced.count > 0u) {
            LAUNCH(webCarrierTracerVertex, groups(traced.count), width, tracers(renderer), frame, traced, onto, large);
        }
        return SC_OK;
    };
    auto blocks = [&](const sh::WebCarrier *aside, uint32_t count) -> sc_status {
        LAUNCH(largeCarriers, count, width, aside, count, onto);
        return SC_OK;
    };
    return draw<sh::WebCarrier>(renderer, vertices, blocks);
}

// The grains that lay their dust in the volume, and those of them set aside.
template <class Vertices>
static sc_status drawVolumes(sc_renderer *renderer, Vertices vertices) {
    sh::VolumeTargets onto = volumeTargets(renderer);
    auto blocks = [&](const sh::VolumeGrain *aside, uint32_t count) -> sc_status {
        LAUNCH(largeVolumes, count, width, aside, count, onto);
        return SC_OK;
    };
    return draw<sh::VolumeGrain>(renderer, vertices, blocks);
}

static sc_status drawGrains(sc_renderer *renderer, const sh::Frame &frame, sc_render_pass pass, sh::Range some) {
    if (some.count == 0u) { return SC_OK; }
    sh::VolumeTargets onto = volumeTargets(renderer);
    return drawVolumes(renderer, [&](sh::Large large) -> sc_status {
        if (pass == SC_RENDER_VOLUME_WEB) {
            LAUNCH(volumeWebVertex, groups(some.count), width, massive(renderer), frame, some, onto, large);
        } else {
            LAUNCH(volumeDustVertex, groups(some.count), width, massive(renderer), frame, some, onto, large);
        }
        return SC_OK;
    });
}

static sc_status drawClouds(sc_renderer *renderer, const sh::Frame &frame, sc_render_pass pass,
                            const sh::Clouds &clouds, metal::float4 nebula, sh::Range some) {
    if (some.count == 0u) { return SC_OK; }
    if (pass == SC_RENDER_VOLUME_CLOUDS) {
        sh::VolumeTargets onto = volumeTargets(renderer);
        return drawVolumes(renderer, [&](sh::Large large) -> sc_status {
            LAUNCH(cloudVolumeVertex, groups(some.count), width, clouds, frame, some, onto, large);
            return SC_OK;
        });
    }
    sh::Targets onto = targets(renderer);
    uint32_t glowing = pass == SC_RENDER_CLOUD_GLOW ? 1u : 0u;
    metal::float2 half = clouds.c.frame.xy;
    auto vertices = [&](sh::Large large) -> sc_status {
        if (glowing != 0u) {
            LAUNCH(cloudGlowVertex, groups(some.count), width, clouds, frame, some, nebula, onto, large);
        } else {
            LAUNCH(cloudVertex, groups(some.count), width, clouds, some, onto, large);
        }
        return SC_OK;
    };
    auto blocks = [&](const sh::CloudRect *aside, uint32_t count) -> sc_status {
        LAUNCH(largeClouds, count, width, aside, count, glowing, half, nebula, onto);
        return SC_OK;
    };
    return draw<sh::CloudRect>(renderer, vertices, blocks);
}

// Particles a thread of the listing kernels goes through, and the most entries a list holds,
// eight stars each: `InsidePass.block` and `InsidePass.mostEntries` of the Metal renderer.
constexpr uint32_t starBlock = 1024u;
constexpr uint32_t mostStarEntries = 16000000u;
// The most entries a particle takes, `InsidePass.particleEntries`: `nearStars` at its most (#357).
constexpr uint32_t particleStarEntries = 2048u;

// A buffer of the star list, grown to `length` bytes when it holds fewer.
static sc_status room(sc_renderer *renderer, sc_buffer **buffer, size_t length) {
    if (*buffer && (*buffer)->length >= length) { return SC_OK; }
    sc_status status = SC_OK;
    sc_buffer *grown = allocate(renderer->context, length, &status);
    if (status != SC_OK) { return status; }
    release(*buffer);
    *buffer = grown;
    return SC_OK;
}

// The point stars of the massive particles near the eye: listed, then drawn a thread a star.
static sc_status drawStars(sc_renderer *renderer, const sh::Frame &frame) {
    renderer->starsListed = 0u;
    uint32_t count = renderer->hasMassive ? renderer->massive.count : 0u;
    if (count == 0u || frame.u.inside.starCount == 0u) { return SC_OK; }
    if (frame.u.inside.manyStars > 0.0f && !renderer->massive.many) {
        return fail(SC_INVALID_ARGUMENT, "point stars that stand for many particles, and no counts of them");
    }
    uint32_t blocks = (count + starBlock - 1u) / starBlock;
    uint64_t wanted = uint64_t(count) * particleStarEntries;
    uint32_t entries = wanted < mostStarEntries ? uint32_t(wanted) : mostStarEntries;
    if (sc_status status = room(renderer, &renderer->starCounts, size_t(blocks) * 4u)) { return status; }
    if (sc_status status = room(renderer, &renderer->starList, size_t(entries) * 8u)) { return status; }
    if (sc_status status = room(renderer, &renderer->starDraw, 16u)) { return status; }
    metal::uint3 span(count, starBlock, entries);
    auto counts = pointer<metal::uint>(renderer->starCounts);
    auto list = pointer<metal::uint2>(renderer->starList);
    LAUNCH(insideCount, groups(blocks), width, massive(renderer), frame, counts, span);
    LAUNCH(insideOffsets, 1u, 1u, counts, span, pointer<metal::uint>(renderer->starDraw));
    LAUNCH(insideFill, groups(blocks), width, massive(renderer), frame, counts, span, list);
    uint32_t listed = 0u;
    if (sc_status status = check(cudaMemcpy(&listed, renderer->starDraw->device, 4u, cudaMemcpyDeviceToHost),
                                 "reading the point stars' count")) {
        return status;
    }
    uint32_t stars = listed * sh::insideGroup;
    renderer->starsListed = stars;
    if (stars == 0u) { return SC_OK; }
    sh::Targets onto = targets(renderer);
    auto vertices = [&](sh::Large large) -> sc_status {
        LAUNCH(pointStarVertex, groups(stars), width, massive(renderer), frame, list, stars, onto, large,
               renderer->wholeSquares);
        return SC_OK;
    };
    auto aside = [&](const sh::Star *held, uint32_t some) -> sc_status {
        LAUNCH(largeStars, some, width, held, some, onto, renderer->wholeSquares);
        return SC_OK;
    };
    return draw<sh::Star>(renderer, vertices, aside);
}

static sc_status drawPass(sc_renderer *renderer, const sh::Frame &frame, sc_render_pass pass, sh::Range some,
                          sh::Range traced) {
    const sc_render_config &config = renderer->config;
    switch (pass) {
        case SC_RENDER_COLUMN: {
            auto into = pointer<sh::fixed_t>(renderer->columnFixed);
            if (some.count > 0u) {
                LAUNCH(countVertex, groups(some.count), width, massive(renderer), frame, some, into,
                       config.column_width, config.column_height);
            }
            if (traced.count > 0u) {
                LAUNCH(countTracerVertex, groups(traced.count), width, tracers(renderer), frame, traced, into,
                       config.column_width, config.column_height);
            }
            return SC_OK;
        }
        case SC_RENDER_WEB_CARRIER: return drawCarriers(renderer, frame, some, traced);
        case SC_RENDER_STARFIELD:
        case SC_RENDER_DUST:
        case SC_RENDER_PAINTED_DUST:
        case SC_RENDER_STARS:
        case SC_RENDER_DUST_GLOW:
        case SC_RENDER_PAINTED_GLOW:
        case SC_RENDER_NEBULAE: return drawSplats(renderer, frame, pass, some, traced);
        case SC_RENDER_POINT_STARS: return drawStars(renderer, frame);
        case SC_RENDER_VOLUME_DUST:
        case SC_RENDER_VOLUME_WEB: return drawGrains(renderer, frame, pass, some);
        case SC_RENDER_VOLUME_CLOUDS:
        case SC_RENDER_CLOUD_DUST:
        case SC_RENDER_CLOUD_GLOW: break;
        case SC_RENDER_WEB_RESOLVE:
        case SC_RENDER_WEB_GLOW: {
            auto lace = metal::texels2d_of(pointer<const float>(renderer->lace), config.lace_texels,
                                           config.lace_texels, 1u, renderer->laceLevels);
            auto carried = metal::texels2d_of(pointer<const float>(renderer->carrier), config.carrier_width,
                                              config.carrier_height, 4u);
            auto tagged = metal::texels2d_of(pointer<const float>(renderer->tags), config.carrier_width,
                                             config.carrier_height, 4u);
            if (pass == SC_RENDER_WEB_GLOW) {
                LAUNCH(webGlowFragment, groups(pixels(renderer)), width, frame, lace, carried, tagged,
                       targets(renderer));
                return SC_OK;
            }
            // Without a lut the tile stands in for it, as Metal binds it.
            const sc_buffer *lut = renderer->screenLut ? renderer->screenLut : renderer->screenTile;
            sh::Screen screen{renderer->screen,
                              metal::texels2d_of(pointer<const float>(renderer->screenTile), renderer->tileWidth,
                                                 renderer->tileHeight, 1u, renderer->tileLevels),
                              metal::texels2d_of(pointer<const float>(lut), renderer->lutWidth, renderer->lutHeight,
                                                 1u)};
            LAUNCH(webResolveFragment, groups(pixels(renderer)), width, frame, lace, carried, tagged, screen,
                   pointer<sh::fixed_t>(renderer->dustFixed), config.width, config.height, renderer->halves);
            return SC_OK;
        }
        case SC_RENDER_PLAIN: {
            auto light = pointer<sh::fixed_t>(renderer->lightFixed);
            if (some.count > 0u) {
                LAUNCH(plainVertex, groups(some.count), width, massive(renderer), frame, some, light, config.width,
                       config.height, renderer->halves);
            }
            if (traced.count > 0u) {
                LAUNCH(plainTracerVertex, groups(traced.count), width, tracers(renderer), frame, traced, light,
                       config.width, config.height, renderer->halves);
            }
            return SC_OK;
        }
    }
    return fail(SC_INVALID_ARGUMENT, "no render pass %d", int(pass));
}

// What a finish divides the light, the dust and the carrier by: nothing when they hold halves.
static float unit(const sc_renderer *renderer) { return renderer->halves ? 0.0f : sh::fixedUnit; }

static bool known(sc_render_pass pass) { return pass >= SC_RENDER_COLUMN && pass <= SC_RENDER_CLOUD_GLOW; }

static bool needsWeb(sc_render_pass pass) {
    return pass == SC_RENDER_WEB_CARRIER || pass == SC_RENDER_PAINTED_DUST || pass == SC_RENDER_WEB_RESOLVE
        || pass == SC_RENDER_PAINTED_GLOW || pass == SC_RENDER_WEB_GLOW || pass == SC_RENDER_VOLUME_WEB;
}

static bool laysVolume(sc_render_pass pass) {
    return pass == SC_RENDER_VOLUME_DUST || pass == SC_RENDER_VOLUME_WEB || pass == SC_RENDER_VOLUME_CLOUDS;
}

static bool clouded(sc_render_pass pass) {
    return pass == SC_RENDER_VOLUME_CLOUDS || pass == SC_RENDER_CLOUD_DUST || pass == SC_RENDER_CLOUD_GLOW;
}

static bool drawsDust(sc_render_pass pass) {
    return pass == SC_RENDER_DUST || pass == SC_RENDER_PAINTED_DUST || pass == SC_RENDER_WEB_RESOLVE
        || pass == SC_RENDER_STARS || pass == SC_RENDER_POINT_STARS || pass == SC_RENDER_NEBULAE;
}

// What a later pass reads, brought up to date when an earlier one changed it.
static sc_status finishDust(sc_renderer *renderer) {
    if (!renderer->dustStale) { return SC_OK; }
    if (sc_status status = finish(renderer->dustFixed, renderer->dust, pixels(renderer) * 4u, unit(renderer))) {
        return status;
    }
    renderer->dustStale = false;
    return SC_OK;
}

static sc_status finishColumn(sc_renderer *renderer) {
    if (!renderer->columnStale) { return SC_OK; }
    if (sc_status status = finish(renderer->columnFixed, renderer->column, cells(renderer), sh::countUnit)) {
        return status;
    }
    renderer->columnStale = false;
    return SC_OK;
}

static sc_status finishCarrier(sc_renderer *renderer) {
    if (!renderer->carrierStale) { return SC_OK; }
    if (sc_status status =
            finish(renderer->carrierFixed, renderer->carrier, coarse(renderer) * 4u, unit(renderer))) {
        return status;
    }
    renderer->carrierStale = false;
    return SC_OK;
}

static sc_status fillVolume(sc_renderer *renderer) {
    if (!layered(renderer) || !renderer->volumeStale) { return SC_OK; }
    const sc_render_volume &volume = renderer->volume;
    uint32_t grid = volume.width * volume.height;
    LAUNCH(volumeFill, groups(grid), width, pointer<const sh::fixed_t>(renderer->volumeLaid),
           pointer<float>(renderer->volumeFilled), grid, volume.layers, unit(renderer));
    renderer->volumeStale = false;
    return SC_OK;
}

}  // namespace render
}  // namespace sillage

using namespace sillage;
using namespace sillage::render;

extern "C" {

sc_status sc_renderer_create(sc_context *context, const sc_render_config *config, sc_renderer **made) {
    if (!config || !made) {
        return fail(SC_INVALID_ARGUMENT, "sc_renderer_create: no config or no renderer to write");
    }
    *made = nullptr;
    if (config->width == 0u || config->height == 0u) {
        return fail(SC_INVALID_ARGUMENT, "sc_renderer_create: a frame of %u by %u pixels", config->width,
                    config->height);
    }
    uint32_t side = config->lace_texels;
    if (side != 0u && ((side & (side - 1u)) != 0u || side > 32768u)) {
        return fail(SC_INVALID_ARGUMENT, "sc_renderer_create: a lace of %u texels a side, not a power of two", side);
    }
    sc_renderer *renderer = new (std::nothrow) sc_renderer();
    if (!renderer) { return fail(SC_OUT_OF_MEMORY, "no host memory for a renderer"); }
    renderer->context = context;
    renderer->config = *config;
    if (renderer->config.column_width == 0u || renderer->config.column_height == 0u) {
        renderer->config.column_width = 1u;
        renderer->config.column_height = 1u;
    }
    if (side == 0u || coarse(renderer) == 0u) {
        renderer->config.lace_texels = 0u;
        renderer->config.carrier_width = 0u;
        renderer->config.carrier_height = 0u;
    }
    side = renderer->config.lace_texels;
    for (uint32_t wide = side; wide > 0u; wide >>= 1) { renderer->laceLevels += 1u; }

    size_t frame = pixels(renderer);
    size_t carried = coarse(renderer);
    size_t aside = renderer->config.large_capacity;
    size_t entry = sizeof(sh::Splat) > sizeof(sh::WebCarrier) ? sizeof(sh::Splat) : sizeof(sh::WebCarrier);
    if (sizeof(sh::Star) > entry) { entry = sizeof(sh::Star); }
    if (sizeof(sh::GalaxyPoint) > entry) { entry = sizeof(sh::GalaxyPoint); }
    if (sizeof(sh::VolumeGrain) > entry) { entry = sizeof(sh::VolumeGrain); }
    if (sizeof(sh::CloudRect) > entry) { entry = sizeof(sh::CloudRect); }
    struct Wanted {
        sc_buffer **buffer;
        size_t length;
    };
    sc_status status = SC_OK;
    for (const Wanted &wanted : {
             Wanted{&renderer->lightFixed, frame * 32u},
             Wanted{&renderer->dustFixed, frame * 32u},
             Wanted{&renderer->light, frame * 16u},
             Wanted{&renderer->dust, frame * 16u},
             Wanted{&renderer->columnFixed, cells(renderer) * 8u},
             Wanted{&renderer->column, cells(renderer) * 4u},
             Wanted{&renderer->carrierFixed, carried * 32u},
             Wanted{&renderer->carrier, carried * 16u},
             Wanted{&renderer->tags, carried * 16u},
             Wanted{&renderer->lace, laceTexels(side, renderer->laceLevels) * 4u},
             Wanted{&renderer->large, aside * entry},
             Wanted{&renderer->largeCounter, 4u},
             Wanted{&renderer->frames, galaxySlots * sizeof(sh::DiskFrame)},
             Wanted{&renderer->ramps, galaxySlots * sizeof(sh::GalaxyRamp)},
             Wanted{&renderer->stellar, 16u},
             Wanted{&renderer->fallback, 16u},
         }) {
        *wanted.buffer = allocate(context, wanted.length, &status);
        if (status != SC_OK) {
            releaseAll(renderer);
            delete renderer;
            return status;
        }
    }
    // The spacing a tracer is drawn with before there is a tree to read one off.
    float spacing = 0.05f;
    status = check(cudaMemcpy(renderer->fallback->device, &spacing, 4u, cudaMemcpyHostToDevice), "cudaMemcpy");
    if (status != SC_OK) {
        releaseAll(renderer);
        delete renderer;
        return status;
    }
    renderer->dustStale = true;
    renderer->red = sh::reddening;
    *made = renderer;
    return SC_OK;
}

void sc_renderer_destroy(sc_renderer *renderer) {
    if (!renderer) { return; }
    releaseAll(renderer);
    delete renderer;
}

// A small table the renderer keeps a copy of on the device.
static sc_status keep(sc_renderer *renderer, sc_buffer **buffer, const void *bytes, size_t length, size_t least) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!bytes && length > 0u) { return fail(SC_INVALID_ARGUMENT, "no bytes to keep"); }
    size_t room = length > least ? length : least;
    if (!*buffer || (*buffer)->length < room) {
        sc_status status = SC_OK;
        sc_buffer *grown = allocate(renderer->context, room, &status);
        if (status != SC_OK) { return status; }
        release(*buffer);
        *buffer = grown;
    }
    if (sc_status status = use(renderer->context)) { return status; }
    if (sc_status status = clear(*buffer)) { return status; }
    return length > 0u
        ? check(cudaMemcpy((*buffer)->device, bytes, length, cudaMemcpyHostToDevice), "cudaMemcpy") : SC_OK;
}

sc_status sc_render_set_stellar(sc_renderer *renderer, const float *table, uint32_t samples) {
    if (sc_status status = keep(renderer, &renderer->stellar, table, size_t(samples) * 8u, 16u)) { return status; }
    renderer->stellarSamples = samples;
    return SC_OK;
}

sc_status sc_render_set_starfield(sc_renderer *renderer, const void *stars, uint32_t count) {
    if (sc_status status =
            keep(renderer, &renderer->stars, stars, size_t(count) * sizeof(sh::BackgroundStar), 32u)) {
        return status;
    }
    renderer->starCount = count;
    return SC_OK;
}

sc_status sc_render_set_galaxies(sc_renderer *renderer, const void *galaxies, uint32_t count) {
    if (sc_status status =
            keep(renderer, &renderer->galaxies, galaxies, size_t(count) * sizeof(sh::BackgroundGalaxy), 48u)) {
        return status;
    }
    renderer->galaxyCount = count;
    return SC_OK;
}

sc_status sc_render_set_glow(sc_renderer *renderer, const float *glow) {
    if (!renderer || !glow) { return fail(SC_INVALID_ARGUMENT, "no renderer or no glow"); }
    for (int channel = 0; channel < 4; ++channel) { renderer->glow[channel] = glow[channel]; }
    return SC_OK;
}

sc_status sc_render_set_nebulae(sc_renderer *renderer, const float *nebula) {
    if (!renderer || !nebula) { return fail(SC_INVALID_ARGUMENT, "no renderer or no nebulae"); }
    for (int channel = 0; channel < 8; ++channel) { renderer->nebula[channel] = nebula[channel]; }
    return SC_OK;
}

sc_status sc_render_set_volume(sc_renderer *renderer, const sc_render_volume *volume) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!volume) {
        renderer->volume = sc_render_volume{};
        return SC_OK;
    }
    if (volume->width == 0u || volume->height == 0u || volume->layers == 0u || volume->copies == 0u
        || !(volume->cell > 0.0f) || uint64_t(volume->width) * volume->height > 0xFFFFFFFFull) {
        return fail(SC_INVALID_ARGUMENT, "a volume of %u by %u cells in %u layers, %u to a grain", volume->width,
                    volume->height, volume->layers, volume->copies);
    }
    if (sc_status status = use(renderer->context)) { return status; }
    size_t grid = size_t(volume->width) * volume->height;
    if (sc_status status = room(renderer, &renderer->volumeLaid, grid * volume->layers * 8u)) { return status; }
    if (sc_status status = room(renderer, &renderer->volumeFilled, grid * (size_t(volume->layers) + 1u) * 4u)) {
        return status;
    }
    renderer->volume = *volume;
    return SC_OK;
}

sc_status sc_render_set_clouds(sc_renderer *renderer, const void *points, uint32_t count, const uint32_t *order,
                               uint32_t listed) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (points) {
        // An entry of the order names a cloud in 24 bits.
        if (count > 0xFFFFFFu + 1u) { return fail(SC_INVALID_ARGUMENT, "%u clouds, more than an order can name", count); }
        renderer->cloudCount = 0u;
        if (sc_status status =
                keep(renderer, &renderer->clouds, points, size_t(count) * sizeof(sh::CloudPoint), 80u)) {
            return status;
        }
        renderer->cloudCount = count;
    }
    renderer->cloudsListed = 0u;
    for (uint32_t index = 0u; index < listed; ++index) {
        if ((order[index] & 0xFFFFFFu) >= renderer->cloudCount) {
            return fail(SC_INVALID_ARGUMENT, "an order that names cloud %u of %u", order[index] & 0xFFFFFFu,
                        renderer->cloudCount);
        }
    }
    if (sc_status status = keep(renderer, &renderer->cloudOrder, order, size_t(listed) * 4u, 16u)) { return status; }
    renderer->cloudsListed = listed;
    return SC_OK;
}

sc_status sc_render_bake_lace(sc_renderer *renderer, float *mean) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!webbed(renderer)) { return fail(SC_INVALID_ARGUMENT, "this renderer was made without the dust web"); }
    if (sc_status status = use(renderer->context)) { return status; }
    if (!renderer->baked) {
        uint32_t side = renderer->config.lace_texels;
        auto lace = pointer<float>(renderer->lace);
        LAUNCH(bakeLace, groups(size_t(side) * side), width, lace, side);
        uint32_t from = 0u;
        for (uint32_t level = 1u; level < renderer->laceLevels; ++level) {
            uint32_t above = side >> (level - 1u);
            uint32_t to = from + above * above;
            uint32_t wide = side >> level;
            LAUNCH(laceLevel, groups(size_t(wide) * wide), width, lace, from, to, wide);
            from = to;
        }
        // The last level is one texel, the mean of the whole tile.
        if (sc_status status = check(cudaMemcpy(&renderer->laceMean, lace + from, 4u, cudaMemcpyDeviceToHost),
                                     "reading the lace's mean")) {
            return status;
        }
        renderer->baked = true;
    }
    if (mean) { *mean = renderer->laceMean; }
    return SC_OK;
}

sc_status sc_render_set_large(sc_renderer *renderer, uint32_t threshold) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (threshold > 0u && renderer->config.large_capacity == 0u) {
        return fail(SC_INVALID_ARGUMENT, "this renderer was made with no room for large splats");
    }
    renderer->largeThreshold = threshold;
    return SC_OK;
}

sc_status sc_render_set_half_floats(sc_renderer *renderer, int32_t halves) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    renderer->halves = halves != 0;
    return SC_OK;
}

sc_status sc_render_set_whole_squares(sc_renderer *renderer, int32_t whole) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    renderer->wholeSquares = whole != 0;
    return SC_OK;
}

sc_status sc_render_set_particles(sc_renderer *renderer, const sc_render_massive *massive,
                                  const sc_render_tracers *tracers) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (massive) {
        size_t count = massive->count;
        struct Held {
            const sc_buffer *buffer;
            size_t offset;
            size_t stride;
            const char *name;
        };
        for (const Held &held : {
                 Held{massive->positions, massive->positions_offset, 16u, "positions"},
                 Held{massive->population, 0u, 4u, "populations"},
                 Held{massive->formation, 0u, 4u, "formation times"},
                 Held{massive->luminosity, 0u, 4u, "luminosities"},
                 Held{massive->component, 0u, 4u, "components"},
                 Held{massive->galaxy, 0u, 4u, "galaxies"},
                 Held{massive->smoothing, 0u, 4u, "smoothing lengths"},
                 Held{massive->traits, 0u, 8u, "traits"},
                 Held{massive->ramp_keys, 0u, 4u, "ramp keys"},
             }) {
            if (!holds(held.buffer, held.offset, count * held.stride)) {
                return fail(SC_INVALID_ARGUMENT, "the %s do not hold %zu values of %zu bytes", held.name, count,
                            held.stride);
            }
        }
        if (massive->many && !holds(massive->many, 0u, count * 4u)) {
            return fail(SC_INVALID_ARGUMENT, "the counts of particles each stands for do not hold %zu values", count);
        }
        renderer->massive = *massive;
    }
    if (tracers) {
        size_t count = tracers->count;
        if (!holds(tracers->states, 0u, count * 16u) || !holds(tracers->words, 0u, count * 16u)) {
            return fail(SC_INVALID_ARGUMENT, "the tracers' buffers do not hold %zu states and words", count);
        }
        if (tracers->cells && (!holds(tracers->cells, 0u, 8u) || !holds(tracers->tree_frame, 0u, 16u))) {
            return fail(SC_INVALID_ARGUMENT, "the tracers' spacing records or their frame are empty");
        }
        renderer->tracers = *tracers;
    }
    renderer->hasMassive = massive != nullptr;
    renderer->hasTracers = tracers != nullptr;
    return SC_OK;
}

sc_status sc_render_set_frame(sc_renderer *renderer, const void *disk_frames, uint32_t frame_count,
                              const void *ramps, uint32_t ramp_count) {
    if (sc_status status = keep(renderer, &renderer->frames, disk_frames, size_t(frame_count) * sizeof(sh::DiskFrame),
                                galaxySlots * sizeof(sh::DiskFrame))) {
        return status;
    }
    if (sc_status status = keep(renderer, &renderer->ramps, ramps, size_t(ramp_count) * sizeof(sh::GalaxyRamp),
                                galaxySlots * sizeof(sh::GalaxyRamp))) {
        return status;
    }
    renderer->frameCount = frame_count;
    renderer->rampCount = ramp_count;
    return SC_OK;
}

sc_status sc_render_clear(sc_renderer *renderer) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (sc_status status = use(renderer->context)) { return status; }
    if (sc_status status = clear(renderer->lightFixed)) { return status; }
    if (sc_status status = clear(renderer->dustFixed)) { return status; }
    renderer->dustStale = true;
    return SC_OK;
}

sc_status sc_render_begin(sc_renderer *renderer, sc_render_pass pass) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!known(pass)) { return fail(SC_INVALID_ARGUMENT, "no render pass %d", int(pass)); }
    if (needsWeb(pass) && (!webbed(renderer) || !renderer->baked)) {
        return fail(SC_INVALID_ARGUMENT, "a pass of the dust web on a renderer without its lace baked");
    }
    if (sc_status status = use(renderer->context)) { return status; }
    if ((laysVolume(pass) || clouded(pass)) && !layered(renderer)) {
        return fail(SC_INVALID_ARGUMENT, "a pass of the dust's volume before sc_render_set_volume");
    }
    switch (pass) {
        case SC_RENDER_COLUMN:
            renderer->columnStale = true;
            return clear(renderer->columnFixed);
        case SC_RENDER_WEB_CARRIER:
            renderer->carrierStale = true;
            if (sc_status status = clear(renderer->carrierFixed)) { return status; }
            return clear(renderer->tags);
        case SC_RENDER_VOLUME_DUST:
        case SC_RENDER_VOLUME_WEB:
        case SC_RENDER_VOLUME_CLOUDS: {
            const sc_render_volume &volume = renderer->volume;
            renderer->volumeStale = true;
            if (sc_status status = finishColumn(renderer)) { return status; }
            return check(cudaMemset(renderer->volumeLaid->device, 0,
                                    size_t(volume.width) * volume.height * volume.layers * 8u),
                         "cudaMemset");
        }
        case SC_RENDER_CLOUD_DUST: renderer->dustStale = true; return SC_OK;
        case SC_RENDER_STARFIELD:
        case SC_RENDER_PLAIN: return SC_OK;
        case SC_RENDER_DUST:
        case SC_RENDER_PAINTED_DUST:
        case SC_RENDER_WEB_RESOLVE:
        case SC_RENDER_STARS:
        case SC_RENDER_POINT_STARS:
        case SC_RENDER_DUST_GLOW:
        case SC_RENDER_PAINTED_GLOW:
        case SC_RENDER_WEB_GLOW:
        case SC_RENDER_NEBULAE:
        case SC_RENDER_CLOUD_GLOW: break;
    }
    // A splat sizes its kernel from the column's cells, the resolve reads the carrier, and a
    // star reads the finished dust.
    bool resolves = pass == SC_RENDER_WEB_RESOLVE || pass == SC_RENDER_WEB_GLOW;
    if (sc_status status = resolves ? finishCarrier(renderer) : finishColumn(renderer)) { return status; }
    // The glow writes the light alone, through the finished dust under the volume.
    bool glowing = glows(pass) || pass == SC_RENDER_WEB_GLOW;
    if (glowing) { return layered(renderer) ? finishDust(renderer) : SC_OK; }
    if (pass == SC_RENDER_DUST || pass == SC_RENDER_PAINTED_DUST || pass == SC_RENDER_WEB_RESOLVE) {
        renderer->dustStale = true;
        return SC_OK;
    }
    if (sc_status status = fillVolume(renderer)) { return status; }
    return finishDust(renderer);
}

sc_status sc_render_draw(sc_renderer *renderer, sc_render_pass pass, const void *splat_uniforms,
                         size_t splat_length, const void *web_uniforms, size_t web_length,
                         uint32_t massive_first, uint32_t massive_count, uint32_t tracer_first,
                         uint32_t tracer_count) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!known(pass)) { return fail(SC_INVALID_ARGUMENT, "no render pass %d", int(pass)); }
    if (!splat_uniforms || splat_length != sizeof(sh::SplatUniforms)) {
        return fail(SC_INVALID_ARGUMENT, "SplatUniforms is %zu bytes in the MSL, and %zu were given",
                    sizeof(sh::SplatUniforms), splat_length);
    }
    if (clouded(pass)) { return fail(SC_INVALID_ARGUMENT, "the clouds are drawn by sc_render_clouds"); }
    if (laysVolume(pass) && !layered(renderer)) {
        return fail(SC_INVALID_ARGUMENT, "a pass of the dust's volume before sc_render_set_volume");
    }
    sh::Frame frame;
    memcpy(&frame.u, splat_uniforms, sizeof frame.u);
    memset(&frame.w, 0, sizeof frame.w);
    if (needsWeb(pass)) {
        if (!web_uniforms || web_length != sizeof(sh::WebUniforms)) {
            return fail(SC_INVALID_ARGUMENT, "WebUniforms is %zu bytes in the MSL, and %zu were given",
                        sizeof(sh::WebUniforms), web_length);
        }
        if (!webbed(renderer) || !renderer->baked) {
            return fail(SC_INVALID_ARGUMENT, "a pass of the dust web on a renderer without its lace baked");
        }
        memcpy(&frame.w, web_uniforms, sizeof frame.w);
    }
    bool particles = pass != SC_RENDER_STARFIELD && pass != SC_RENDER_WEB_RESOLVE && pass != SC_RENDER_POINT_STARS
        && pass != SC_RENDER_WEB_GLOW;
    if (particles && massive_count > 0u
        && (!renderer->hasMassive || massive_first > renderer->massive.count
            || massive_count > renderer->massive.count - massive_first)) {
        return fail(SC_INVALID_ARGUMENT, "no massive particles from %u to %u", massive_first,
                    massive_first + massive_count);
    }
    if (particles && tracer_count > 0u
        && (!renderer->hasTracers || tracer_first > renderer->tracers.count
            || tracer_count > renderer->tracers.count - tracer_first)) {
        return fail(SC_INVALID_ARGUMENT, "no light tracers from %u to %u", tracer_first,
                    tracer_first + tracer_count);
    }
    if (drawsDust(pass) && !renderer->dustFixed->length) {
        return fail(SC_INVALID_ARGUMENT, "a pass of the splat on a renderer without its dust");
    }
    if (sc_status status = use(renderer->context)) { return status; }
    frame.frames = pointer<const sh::DiskFrame>(renderer->frames);
    frame.ramps = pointer<const sh::GalaxyRamp>(renderer->ramps);
    frame.stellar = pointer<const metal::float2>(renderer->stellar);
    frame.column = metal::texels2d_of(pointer<const float>(renderer->column), renderer->config.column_width,
                                      renderer->config.column_height, 1u);
    return drawPass(renderer, frame, pass, sh::Range{massive_first, massive_count},
                    sh::Range{tracer_first, tracer_count});
}

sc_status sc_render_clouds(sc_renderer *renderer, sc_render_pass pass, const void *splat_uniforms,
                           size_t splat_length, const void *cloud_uniforms, size_t cloud_length,
                           const float *nebula, uint32_t first, uint32_t count) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!clouded(pass)) { return fail(SC_INVALID_ARGUMENT, "no pass of the clouds %d", int(pass)); }
    if (!splat_uniforms || splat_length != sizeof(sh::SplatUniforms)) {
        return fail(SC_INVALID_ARGUMENT, "SplatUniforms is %zu bytes in the MSL, and %zu were given",
                    sizeof(sh::SplatUniforms), splat_length);
    }
    if (!cloud_uniforms || cloud_length != sizeof(sh::CloudUniforms)) {
        return fail(SC_INVALID_ARGUMENT, "CloudUniforms is %zu bytes in the MSL, and %zu were given",
                    sizeof(sh::CloudUniforms), cloud_length);
    }
    if (!layered(renderer)) { return fail(SC_INVALID_ARGUMENT, "the clouds before sc_render_set_volume"); }
    sh::Clouds clouds;
    memcpy(&clouds.c, cloud_uniforms, sizeof clouds.c);
    uint32_t level = clouds.c.pass.x > 0.0f ? uint32_t(clouds.c.pass.x) : 0u;
    if (level > 15u || uint64_t(first) + count > uint64_t(renderer->cloudsListed) << (2u * level)) {
        return fail(SC_INVALID_ARGUMENT, "no clumps from %u to %llu at level %u of %u clouds in view", first,
                    static_cast<unsigned long long>(uint64_t(first) + count), level, renderer->cloudsListed);
    }
    if (sc_status status = use(renderer->context)) { return status; }
    clouds.points = pointer<const sh::CloudPoint>(renderer->clouds);
    clouds.order = pointer<const metal::uint>(renderer->cloudOrder);
    sh::Frame frame;
    memset(&frame, 0, sizeof frame);
    memcpy(&frame.u, splat_uniforms, sizeof frame.u);
    metal::float4 lit(0.0f);
    if (nebula) { lit = metal::float4(nebula[0], nebula[1], nebula[2], nebula[3]); }
    return drawClouds(renderer, frame, pass, clouds, lit, sh::Range{first, count});
}

sc_status sc_render_set_reddening(sc_renderer *renderer, const float *red) {
    if (!renderer || !red) { return fail(SC_INVALID_ARGUMENT, "sc_render_set_reddening: no renderer or no colours"); }
    renderer->red = metal::float3(red[0], red[1], red[2]);
    return SC_OK;
}

sc_status sc_render_sky(sc_renderer *renderer, const void *params, size_t length) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (!params || length != sizeof(sh::SkyParams)) {
        return fail(SC_INVALID_ARGUMENT, "SkyParams is %zu bytes in the MSL, and %zu were given", sizeof(sh::SkyParams),
                    length);
    }
    if (!renderer->dustFixed->length) { return fail(SC_INVALID_ARGUMENT, "the sky on a renderer without its dust"); }
    if (sc_status status = use(renderer->context)) { return status; }
    // The sky reads the finished dust, as a star does.
    if (sc_status status = finishDust(renderer)) { return status; }
    sh::SkyParams sky;
    memcpy(&sky, params, sizeof sky);
    LAUNCH(skyFragment, groups(pixels(renderer)), width, sky, targets(renderer));
    return SC_OK;
}

sc_status sc_render_set_screen_tile(sc_renderer *renderer, const float *tile, uint32_t width, uint32_t height,
                                    uint32_t levels, const float *lut, uint32_t lut_width) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    uint32_t most = 0u;
    for (uint32_t side = width > height ? width : height; side > 0u; side >>= 1) { most += 1u; }
    if (!tile || width == 0u || height == 0u || levels == 0u || levels > most || levels > 16u) {
        return fail(SC_INVALID_ARGUMENT, "a dust screen's tile of %u by %u with %u levels", width, height, levels);
    }
    if (lut && lut_width == 0u) { return fail(SC_INVALID_ARGUMENT, "a dust screen's lut of no width"); }
    size_t texels = 0u;
    for (uint32_t level = 0u; level < levels; ++level) {
        size_t wide = (width >> level) > 0u ? (width >> level) : 1u;
        size_t high = (height >> level) > 0u ? (height >> level) : 1u;
        texels += wide * high;
    }
    if (sc_status status = keep(renderer, &renderer->screenTile, tile, texels * 4u, 16u)) { return status; }
    renderer->tileWidth = width;
    renderer->tileHeight = height;
    renderer->tileLevels = levels;
    if (lut) {
        if (sc_status status = keep(renderer, &renderer->screenLut, lut, size_t(lut_width) * height * 4u, 16u)) {
            return status;
        }
        renderer->lutWidth = lut_width;
    } else {
        release(renderer->screenLut);
        renderer->lutWidth = width;
    }
    renderer->lutHeight = height;
    return SC_OK;
}

sc_status sc_render_set_screen(sc_renderer *renderer, const void *screen, size_t length, const void *law,
                               size_t law_length) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (screen && length != sizeof(sh::ScreenUniforms)) {
        return fail(SC_INVALID_ARGUMENT, "ScreenUniforms is %zu bytes in the MSL, and %zu were given",
                    sizeof(sh::ScreenUniforms), length);
    }
    if (law && law_length != sizeof(sh::ScreenLaw)) {
        return fail(SC_INVALID_ARGUMENT, "ScreenLaw is %zu bytes in the MSL, and %zu were given", sizeof(sh::ScreenLaw),
                    law_length);
    }
    sh::ScreenUniforms uniforms;
    memset(&uniforms, 0, sizeof uniforms);
    if (screen) { memcpy(&uniforms, screen, sizeof uniforms); }
    if (uniforms.shape.x > 0.0f) {
        if (!renderer->screenTile) { return fail(SC_INVALID_ARGUMENT, "a dust screen before its tile"); }
        if (uniforms.shape.x > float(galaxySlots) + 0.5f) {
            return fail(SC_INVALID_ARGUMENT, "a dust screen of galaxy %d, past the frames' %u", int(uniforms.shape.x) - 1,
                        galaxySlots);
        }
    }
    renderer->screen = uniforms;
    renderer->lawSet = law != nullptr;
    memset(&renderer->law, 0, sizeof renderer->law);
    if (law) { memcpy(&renderer->law, law, sizeof renderer->law); }
    return SC_OK;
}

sc_status sc_render_finish(sc_renderer *renderer) {
    if (!renderer) { return fail(SC_INVALID_ARGUMENT, "no renderer"); }
    if (sc_status status = use(renderer->context)) { return status; }
    if (sc_status status = finishDust(renderer)) { return status; }
    if (sc_status status = finishColumn(renderer)) { return status; }
    if (sc_status status = finishCarrier(renderer)) { return status; }
    return finish(renderer->lightFixed, renderer->light, pixels(renderer) * 4u, unit(renderer));
}

sc_buffer *sc_render_target_of(sc_renderer *renderer, sc_render_target which) {
    if (!renderer) { return nullptr; }
    switch (which) {
        case SC_RENDER_LIGHT: return renderer->light;
        case SC_RENDER_DUST_TARGET: return renderer->dust;
        case SC_RENDER_COLUMN_TARGET: return renderer->column;
        case SC_RENDER_CARRIER: return webbed(renderer) ? renderer->carrier : nullptr;
        case SC_RENDER_TAGS: return webbed(renderer) ? renderer->tags : nullptr;
        case SC_RENDER_LACE: return webbed(renderer) ? renderer->lace : nullptr;
        case SC_RENDER_LIGHT_FIXED: return renderer->lightFixed;
        case SC_RENDER_DUST_FIXED: return renderer->dustFixed;
        case SC_RENDER_VOLUME: return layered(renderer) ? renderer->volumeFilled : nullptr;
    }
    return nullptr;
}

uint64_t sc_render_fixed_unit(void) { return uint64_t(sh::fixedUnit); }

uint32_t sc_render_large_count(const sc_renderer *renderer) { return renderer ? renderer->largeCount : 0u; }

uint32_t sc_render_stars_listed(const sc_renderer *renderer) { return renderer ? renderer->starsListed : 0u; }

}  // extern "C"
