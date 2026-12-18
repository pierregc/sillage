// The renderer's particle passes on the CPU target (#276), through the C API alone: a star lays
// its whole kernel, a frame drawn twice is the same to the bit, both ways for large splats lay
// the same bits, the deep sky (#513) adds light through the dust, a dust screen's colour law
// colours it, the gather moves the particles drawn in place of their own (#592), and a call the
// renderer cannot answer is refused. The Swift tests draw whole
// scenes with the frame plan (Tests/SillageCUDATests/CUDARenderTests.swift); this one runs
// where there is no Swift, with g++ and with clang++.
#include "cuda_cpu.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

#include "sillage_cuda.h"
#include "Shaders.h"
#include "StarGroupsShaders.h"

#if defined(SILLAGE_CPU)

namespace metal {
namespace Shaders {

static int failures = 0;

static void expect(bool condition, const char *what) {
    if (condition) { return; }
    failures += 1;
    std::printf("cuda/tests/render_passes.cu: %s\n", what);
}

static bool ok(sc_status status, const char *what) {
    if (status == SC_OK) { return true; }
    failures += 1;
    std::printf("cuda/tests/render_passes.cu: %s: %s, %s\n", what, sc_status_name(status), sc_last_error());
    return false;
}

// A small generator, the same on every machine.
struct Random {
    uint state;
    float next() {
        state = state * 1664525u + 1013904223u;
        return float(state >> 8) * (1.0f / 16777216.0f);
    }
};

template <class T>
static sc_buffer *held(sc_context *context, const std::vector<T> &values) {
    sc_buffer *buffer = nullptr;
    ok(sc_buffer_create(context, values.size() * sizeof(T), &buffer), "a buffer");
    ok(sc_buffer_upload(buffer, 0, values.data(), values.size() * sizeof(T)), "an upload");
    return buffer;
}

// A camera on the y axis that looks at the origin with no perspective: one unit of length is
// `scale` of the half frame, and every particle stands at depth 50.
static SplatUniforms uniforms(float scale, uint count, uint side) {
    SplatUniforms u;
    std::memset(&u, 0, sizeof u);
    u.viewProjection = float4x4(float4(scale, 0.0f, 0.0f, 0.0f), float4(0.0f, 0.0f, 0.01f, 0.0f),
                                float4(0.0f, scale, 0.0f, 0.0f), float4(0.0f, 0.0f, 0.5f, 50.0f));
    u.megayearsPerUnit = 1.0f;
    u.ionisedMyr = 5.0f;
    u.ionisingRiseMyr = 1.0f;
    u.populationYoungMyr = 1.0f;
    u.populationSpan = 9.0f;
    u.populationLast = 1.0f;
    u.luminosityNormalisation = 1.0f;
    u.brightness = 1000000.0f / float(count);
    u.dustStrength = 1000000.0f / float(count);
    u.starSize = 1.0f;
    u.projectionScale = float(side) * 25.0f;
    u.smoothingScale = 1.0f;
    u.referenceArea = 0.01f;
    u.minimumSize = 2.0f;
    u.maximumSize = 40.0f;
    u.slabNear = 30.0f;
    u.slabScale = 1.0f / 40.0f;
    u.columnCell = 8.0f;
    u.glint = 1.0f;
    u.oldWidth = 1.0f;
    u.bulgeWidth = 1.0f;
    u.youngWidth = 1.0f;
    u.knotWidth = 1.0f;
    u.dustWidth = 1.0f;
    return u;
}

struct Scene {
    sc_context *context;
    std::vector<sc_buffer *> buffers;
    sc_render_massive massive;
    uint count;
};

// Stars and grains of dust scattered over the frame, a few of them wide.
static Scene scene(sc_context *context, uint count) {
    Random random{276u};
    std::vector<float4> positions(count);
    std::vector<float> population(count, 0.5f), formation(count), luminosity(count, 1.0f), smoothing(count),
        rampKeys(count, 1.7f);
    std::vector<uint> component(count), galaxy(count, 0u);
    std::vector<float2> traits(count, float2(1.0f, 1.0f));
    for (uint i = 0; i < count; ++i) {
        positions[i] = float4(random.next() * 1.6f - 0.8f, random.next() * 8.0f - 4.0f,
                              random.next() * 1.6f - 0.8f, 0.0f);
        bool dust = i % 4u == 0u;
        component[i] = dust ? 2u : 0u;
        formation[i] = dust ? 1e9f : -1e9f;
        smoothing[i] = i % 97u == 0u ? 0.3f : 0.004f + 0.02f * random.next();
    }
    Scene made;
    made.context = context;
    made.count = count;
    made.massive = sc_render_massive{held(context, positions), 0u,
                                     held(context, population),
                                     held(context, formation),
                                     held(context, luminosity),
                                     held(context, component),
                                     held(context, galaxy),
                                     held(context, smoothing),
                                     held(context, traits),
                                     held(context, rampKeys),
                                     count,
                                     nullptr};
    made.buffers = {const_cast<sc_buffer *>(made.massive.positions),  const_cast<sc_buffer *>(made.massive.population),
                    const_cast<sc_buffer *>(made.massive.formation),  const_cast<sc_buffer *>(made.massive.luminosity),
                    const_cast<sc_buffer *>(made.massive.component),  const_cast<sc_buffer *>(made.massive.galaxy),
                    const_cast<sc_buffer *>(made.massive.smoothing),  const_cast<sc_buffer *>(made.massive.traits),
                    const_cast<sc_buffer *>(made.massive.ramp_keys)};
    return made;
}

static void release(Scene &made) {
    for (sc_buffer *buffer : made.buffers) { sc_buffer_destroy(buffer); }
}

static std::vector<unsigned long long> fixed(sc_renderer *renderer, sc_render_target which, uint side) {
    std::vector<unsigned long long> values(size_t(side) * side * 4u);
    ok(sc_buffer_download(sc_render_target_of(renderer, which), 0, values.data(), values.size() * 8u), "a download");
    return values;
}

// Each channel's sum over the pixels.
static std::vector<double> sums(const std::vector<unsigned long long> &values) {
    std::vector<double> total(4, 0.0);
    for (size_t index = 0; index < values.size(); ++index) { total[index % 4u] += double(values[index]); }
    return total;
}

// The grains' glow over what a frame left, as the frame plan draws it after the dust.
static bool glow(sc_renderer *renderer, const Scene &made, SplatUniforms u, const float colour[4]) {
    u.pass = 0u;
    return ok(sc_render_set_glow(renderer, colour), "the glow") && ok(sc_render_begin(renderer, SC_RENDER_DUST_GLOW), "begin")
        && ok(sc_render_draw(renderer, SC_RENDER_DUST_GLOW, &u, sizeof u, nullptr, 0u, 0u, made.count, 0u, 0u), "glow")
        && ok(sc_render_finish(renderer), "finish");
}

// The dust then the stars of a scene, as the frame plan orders them.
static bool frame(sc_renderer *renderer, const Scene &made, SplatUniforms u) {
    DiskFrame frames[1];
    GalaxyRamp ramps[1];
    std::memset(frames, 0, sizeof frames);
    std::memset(ramps, 0, sizeof ramps);
    float stellar[4] = {8000.0f, 1.0f, 5000.0f, 1.0f};
    bool fine = ok(sc_render_set_stellar(renderer, stellar, 2u), "the stellar table")
        && ok(sc_render_set_particles(renderer, &made.massive, nullptr), "the particles")
        && ok(sc_render_set_frame(renderer, frames, 1u, ramps, 1u), "the frame") && ok(sc_render_clear(renderer), "clear");
    for (sc_render_pass pass : {SC_RENDER_DUST, SC_RENDER_STARS}) {
        u.pass = pass == SC_RENDER_STARS ? 1u : 0u;
        fine = fine && ok(sc_render_begin(renderer, pass), "begin")
            && ok(sc_render_draw(renderer, pass, &u, sizeof u, nullptr, 0u, 0u, made.count, 0u, 0u), "draw");
    }
    return fine && ok(sc_render_finish(renderer), "finish");
}

// The deep sky (#512) of a square frame looking along +y, a degree of it a pixel or so.
static SkyParams skyParams(uint side, float brightness) {
    SkyParams p;
    std::memset(&p, 0, sizeof p);
    float tangent = 0.5f;
    float pixel = 2.0f * tangent / float(side);
    p.right = float4(1.0f, 0.0f, 0.0f, tangent);
    p.up = float4(0.0f, 0.0f, 1.0f, tangent);
    p.forward = float4(0.0f, 1.0f, 0.0f, 0.0f);
    p.size = float4(float(side), float(side), 1.0f, 1.0f);
    p.field = float4(brightness, 0.5f, 0.0f, 0.0f);
    p.more = float4(1.0f, 0.0f, 7.0f, 1.0f);
    p.scale = float4(1.5707963f / 96.0f / pixel, pixel, 0.0f, 1.0f);
    return p;
}

static int run() {
    sc_context *context = nullptr;
    if (!ok(sc_context_create(0, &context), "a context")) { return 1; }
    const uint side = 96u;
    sc_render_config config = {side, side, side / 8u, side / 8u, 0u, 0u, 0u, 0u};

    // One star, 20 pixels wide and off the pixel grid: its coverage is the kernel's integral.
    {
        Scene one = scene(context, 1u);
        float4 at(0.0131f, 0.0f, 0.0071f, 0.0f);
        float born = -1e9f;
        uint kind = 0u;
        ok(sc_buffer_upload(const_cast<sc_buffer *>(one.massive.positions), 0, &at, sizeof at), "the star");
        ok(sc_buffer_upload(const_cast<sc_buffer *>(one.massive.formation), 0, &born, 4u), "its age");
        ok(sc_buffer_upload(const_cast<sc_buffer *>(one.massive.component), 0, &kind, 4u), "its kind");
        sc_renderer *renderer = nullptr;
        ok(sc_renderer_create(context, &config, &renderer), "a renderer");
        SplatUniforms u = uniforms(50.0f, 1u, side);
        u.minimumSize = 20.0f;
        u.maximumSize = 20.0f;
        if (frame(renderer, one, u)) {
            std::vector<float> light(size_t(side) * side * 4u);
            ok(sc_buffer_download(sc_render_target_of(renderer, SC_RENDER_LIGHT), 0, light.data(), light.size() * 4u),
               "the light");
            double coverage = 0.0;
            for (size_t pixel = 0; pixel < light.size(); pixel += 4u) { coverage += double(light[pixel + 3u]); }
            double integral = 3.14159265358979 * 100.0 * (1.0 - std::exp(-4.5)) / 4.5;
            std::printf("  a star's coverage %.3f, its kernel's integral %.3f\n", coverage, integral);
            expect(std::fabs(coverage / integral - 1.0) < 0.01, "a star does not lay its whole kernel");
        }
        sc_renderer_destroy(renderer);
        release(one);
    }

    // A frame twice, then the second way for large splats: the same bits.
    {
        const uint count = 6000u;
        Scene many = scene(context, count);
        SplatUniforms u = uniforms(50.0f, count, side);
        sc_renderer *renderer = nullptr;
        ok(sc_renderer_create(context, &config, &renderer), "a renderer");
        frame(renderer, many, u);
        auto light = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
        auto dust = fixed(renderer, SC_RENDER_DUST_FIXED, side);
        size_t lit = 0, dusty = 0;
        for (auto value : light) { lit += value != 0ull ? 1u : 0u; }
        for (auto value : dust) { dusty += value != 0ull ? 1u : 0u; }
        std::printf("  %u particles: %zu of %zu values of light, %zu of dust\n", count, lit, light.size(), dusty);
        expect(lit > light.size() / 8u && dusty > 0u, "the frame is empty");
        frame(renderer, many, u);
        expect(fixed(renderer, SC_RENDER_LIGHT_FIXED, side) == light, "the light of a frame drawn twice differs");
        expect(fixed(renderer, SC_RENDER_DUST_FIXED, side) == dust, "the dust of a frame drawn twice differs");
        expect(sc_render_set_large(renderer, 16u) == SC_INVALID_ARGUMENT, "large splats with no room for them");

        // The grains' glow (#456): light in its colour, from the dust, and no dust of its own.
        const float none[4] = {1.0f, 0.5f, 0.25f, 0.0f};
        glow(renderer, many, u, none);
        expect(fixed(renderer, SC_RENDER_LIGHT_FIXED, side) == light, "a glow of no brightness lays light");
        const float coral[4] = {1.0f, 0.5f, 0.25f, 2.0f};
        glow(renderer, many, u, coral);
        auto glowing = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
        expect(fixed(renderer, SC_RENDER_DUST_FIXED, side) == dust, "the glow lays dust");
        std::vector<double> before = sums(light), after = sums(glowing), grains = sums(dust);
        double red = after[0] - before[0];
        double held = grains[0] + grains[1] + grains[2] + grains[3];
        std::printf("  the glow: %.4g of red over %.4g of dust, green %.4f and blue %.4f of the red\n", red, held,
                    (after[1] - before[1]) / red, (after[2] - before[2]) / red);
        expect(red > 0.0 && std::fabs(red / (2.0 * held) - 1.0) < 0.01, "the glow is not twice the dust");
        expect(std::fabs((after[1] - before[1]) / red - 0.5) < 0.005, "the glow's green");
        expect(std::fabs((after[2] - before[2]) / red - 0.25) < 0.005, "the glow's blue");
        expect(after[3] == before[3], "the glow covers pixels");
        sc_renderer_destroy(renderer);

        for (uint capacity : {4096u, 5u}) {
            sc_render_config roomy = config;
            roomy.large_capacity = capacity;
            sc_renderer *second = nullptr;
            ok(sc_renderer_create(context, &roomy, &second), "a renderer with room for large splats");
            ok(sc_render_set_large(second, 16u), "the second way");
            frame(second, many, u);
            std::printf("  the second way: %u splats over 16 pixels, room for %u\n", sc_render_large_count(second),
                        capacity);
            expect(sc_render_large_count(second) > capacity || capacity > 5u, "the list never fills");
            expect(sc_render_large_count(second) > 0u, "no splat was set aside");
            expect(fixed(second, SC_RENDER_LIGHT_FIXED, side) == light, "the two ways lay another light");
            expect(fixed(second, SC_RENDER_DUST_FIXED, side) == dust, "the two ways lay another dust");
            sc_renderer_destroy(second);
        }

        // What the renderer refuses.
        sc_renderer *strict = nullptr;
        ok(sc_renderer_create(context, &config, &strict), "a renderer");
        ok(sc_render_set_particles(strict, &many.massive, nullptr), "the particles");
        expect(sc_render_draw(strict, SC_RENDER_DUST, &u, sizeof u - 8u, nullptr, 0u, 0u, count, 0u, 0u)
                   == SC_INVALID_ARGUMENT, "uniforms of another size");
        expect(sc_render_draw(strict, SC_RENDER_DUST, &u, sizeof u, nullptr, 0u, 1u, count, 0u, 0u)
                   == SC_INVALID_ARGUMENT, "a range past the particles");
        expect(sc_render_draw(strict, SC_RENDER_STARS, &u, sizeof u, nullptr, 0u, 0u, 0u, 0u, 3u)
                   == SC_INVALID_ARGUMENT, "tracers that were never given");
        expect(sc_render_begin(strict, SC_RENDER_WEB_RESOLVE) == SC_INVALID_ARGUMENT, "the web without its lace");
        expect(sc_render_begin(strict, SC_RENDER_WEB_GLOW) == SC_INVALID_ARGUMENT, "the web's glow without its lace");
        expect(sc_render_begin(strict, SC_RENDER_PAINTED_GLOW) == SC_INVALID_ARGUMENT,
               "the painted glow without its lace");
        expect(sc_render_set_glow(strict, nullptr) == SC_INVALID_ARGUMENT, "a glow of nothing");
        float mean = 0.0f;
        expect(sc_render_bake_lace(strict, &mean) == SC_INVALID_ARGUMENT, "a lace on a renderer without the web");
        sc_render_massive shorter = many.massive;
        shorter.count = count + 1u;
        expect(sc_render_set_particles(strict, &shorter, nullptr) == SC_INVALID_ARGUMENT, "buffers too short");
        sc_renderer_destroy(strict);
        release(many);
    }

    // The deep sky (#512): light added and none taken, none at no brightness, less through dust.
    {
        Scene clear = scene(context, 600u);
        std::vector<uint> stars(600u, 0u);
        std::vector<float> old(600u, -1e9f);
        ok(sc_buffer_upload(const_cast<sc_buffer *>(clear.massive.component), 0, stars.data(), 600u * 4u), "stars");
        ok(sc_buffer_upload(const_cast<sc_buffer *>(clear.massive.formation), 0, old.data(), 600u * 4u), "ages");
        Scene dusty = scene(context, 6000u);
        sc_renderer *renderer = nullptr;
        ok(sc_renderer_create(context, &config, &renderer), "a renderer");
        auto added = [&](const Scene &made, const SkyParams &sky) {
            frame(renderer, made, uniforms(50.0f, made.count, side));
            auto before = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
            ok(sc_render_sky(renderer, &sky, sizeof sky), "the sky");
            auto after = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
            std::vector<long long> sum(before.size());
            for (size_t i = 0; i < sum.size(); ++i) { sum[i] = (long long)(after[i] - before[i]); }
            return sum;
        };
        auto open = added(clear, skyParams(side, 1.0f));
        auto dark = added(clear, skyParams(side, 0.0f));
        auto dimmed = added(dusty, skyParams(side, 1.0f));
        size_t lit = 0, taken = 0, lighter = 0, dimmer = 0;
        for (size_t i = 0; i < open.size(); ++i) {
            lit += open[i] > 0 ? 1u : 0u;
            taken += open[i] < 0 || dimmed[i] < 0 ? 1u : 0u;
            lighter += dimmed[i] > open[i] ? 1u : 0u;
            dimmer += dimmed[i] < open[i] ? 1u : 0u;
        }
        std::printf("  the sky lights %zu of %zu values, %zu of them dimmed by the dust\n", lit, open.size(), dimmer);
        expect(lit > 0u, "the sky adds no light");
        expect(taken == 0u, "the sky takes light away");
        expect(std::all_of(dark.begin(), dark.end(), [](long long v) { return v == 0; }), "a dark sky adds light");
        expect(lighter == 0u && dimmer > 0u, "the dust does not dim the sky");
        SkyParams sky = skyParams(side, 1.0f);
        expect(sc_render_sky(renderer, &sky, sizeof sky - 16u) == SC_INVALID_ARGUMENT, "a sky of another size");
        sc_renderer_destroy(renderer);
        release(clear);
        release(dusty);
    }

    // A dust screen's colour law (#506): the stars' colour changes through the dust, their
    // coverage does not, and a screen is refused before its tile and at another size.
    {
        Scene dusty = scene(context, 6000u);
        sc_renderer *renderer = nullptr;
        ok(sc_renderer_create(context, &config, &renderer), "a renderer");
        frame(renderer, dusty, uniforms(50.0f, dusty.count, side));
        auto plain = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
        ScreenLaw law;
        std::memset(&law, 0, sizeof law);
        law.diffuse = float4(0.5f, 2.0f, 1.0f, 0.0f);
        law.rim = float4(1.0f, 1.0f, 1.0f, 0.0f);
        law.radii = float4(1.0f, 2.0f, 0.0f, 1.0f);
        law.target = float4(float(side), float(side), 1.0f, 0.0f);
        ok(sc_render_set_screen(renderer, nullptr, 0u, &law, sizeof law), "the screen's law");
        frame(renderer, dusty, uniforms(50.0f, dusty.count, side));
        auto lawful = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
        size_t coloured = 0, covered = 0;
        for (size_t i = 0; i < plain.size(); ++i) {
            bool alpha = i % 4u == 3u;
            coloured += !alpha && plain[i] != lawful[i] ? 1u : 0u;
            covered += alpha && plain[i] != lawful[i] ? 1u : 0u;
        }
        std::printf("  the screen's law changes %zu colour values and %zu coverages\n", coloured, covered);
        expect(coloured > 0u, "the screen's law changes no colour");
        expect(covered == 0u, "the screen's law changes a star's coverage");
        ok(sc_render_set_screen(renderer, nullptr, 0u, nullptr, 0u), "no screen");
        frame(renderer, dusty, uniforms(50.0f, dusty.count, side));
        expect(fixed(renderer, SC_RENDER_LIGHT_FIXED, side) == plain, "a cleared law still colours the stars");
        ScreenUniforms screen;
        std::memset(&screen, 0, sizeof screen);
        screen.shape = float4(1.0f, 1.0f, 2.0f, 0.0f);
        expect(sc_render_set_screen(renderer, &screen, sizeof screen, nullptr, 0u) == SC_INVALID_ARGUMENT,
               "a screen before its tile");
        expect(sc_render_set_screen(renderer, &screen, sizeof screen - 16u, nullptr, 0u) == SC_INVALID_ARGUMENT,
               "a screen of another size");
        expect(sc_render_set_screen(renderer, nullptr, 0u, &law, sizeof law + 16u) == SC_INVALID_ARGUMENT,
               "a law of another size");
        std::vector<float> tile(8u * 4u + 4u * 2u + 2u + 1u, 1.0f);
        expect(sc_render_set_screen_tile(renderer, tile.data(), 8u, 4u, 5u, nullptr, 0u) == SC_INVALID_ARGUMENT,
               "a tile with more levels than it halves to");
        ok(sc_render_set_screen_tile(renderer, tile.data(), 8u, 4u, 4u, nullptr, 0u), "a tile of four levels");
        ok(sc_render_set_screen(renderer, &screen, sizeof screen, nullptr, 0u), "a screen after its tile");
        sc_renderer_destroy(renderer);
        release(dusty);
    }

    // A background galaxy (#456): 20 pixels across, half as tall, its light within its ellipse
    // and no coverage; the second way lays the same bits.
    {
        Scene empty = scene(context, 1u);
        SplatUniforms u = uniforms(50.0f, 1u, side);
        BackgroundGalaxy galaxy;
        galaxy.direction = float4(0.0f, 0.0f, 0.0f, 20.0f * 50.0f / (2.0f * u.projectionScale));
        galaxy.color = float4(1.0f, 0.5f, 0.2f, 0.5f);
        galaxy.shape = float4(1.0f, 0.0f, 0.5f, 1.0f);
        std::vector<unsigned long long> first;
        for (uint capacity : {0u, 64u}) {
            sc_render_config roomy = config;
            roomy.large_capacity = capacity;
            sc_renderer *renderer = nullptr;
            ok(sc_renderer_create(context, &roomy, &renderer), "a renderer");
            ok(sc_render_set_galaxies(renderer, &galaxy, 1u), "the galaxy");
            if (capacity > 0u) { ok(sc_render_set_large(renderer, 16u), "the second way"); }
            ok(sc_render_set_particles(renderer, &empty.massive, nullptr), "the particles");
            ok(sc_render_clear(renderer), "clear");
            ok(sc_render_begin(renderer, SC_RENDER_STARFIELD), "begin");
            ok(sc_render_draw(renderer, SC_RENDER_STARFIELD, &u, sizeof u, nullptr, 0u, 0u, 0u, 0u, 0u), "draw");
            ok(sc_render_finish(renderer), "finish");
            auto light = fixed(renderer, SC_RENDER_LIGHT_FIXED, side);
            if (capacity == 0u) {
                first = light;
                size_t lit = 0, wide = 0, tall = 0;
                for (uint y = 0; y < side; ++y) {
                    for (uint x = 0; x < side; ++x) {
                        if (light[(size_t(y) * side + x) * 4u] == 0ull) { continue; }
                        lit += 1;
                        wide = std::max<size_t>(wide, size_t(std::abs(int(x) - int(side / 2u)) + 1));
                        tall = std::max<size_t>(tall, size_t(std::abs(int(y) - int(side / 2u)) + 1));
                    }
                }
                std::vector<double> total = sums(light);
                std::printf("  a galaxy: %zu pixels lit, %zu by %zu from its centre\n", lit, wide, tall);
                expect(lit > 80u && lit < 240u, "a galaxy covers another area than its ellipse");
                expect(wide >= 9u && wide <= 11u && tall >= 4u && tall <= 6u, "a galaxy is not 20 by 10 pixels");
                expect(total[3] == 0.0 && std::fabs(total[1] / total[0] - 0.5) < 0.01, "a galaxy's colour or coverage");
            } else {
                expect(sc_render_large_count(renderer) == 1u, "the galaxy was not set aside");
                expect(light == first, "the two ways lay another galaxy");
            }
            sc_renderer_destroy(renderer);
        }
        release(empty);
    }

    // The lace: its mean is its last level, and every level the mean of the one above.
    {
        sc_render_config webbed = {side, side, side / 8u, side / 8u, side / 2u, side / 2u, 64u, 0u};
        sc_renderer *renderer = nullptr;
        ok(sc_renderer_create(context, &webbed, &renderer), "a renderer with the web");
        float mean = 0.0f;
        ok(sc_render_bake_lace(renderer, &mean), "the lace");
        std::vector<float> lace(64u * 64u);
        ok(sc_buffer_download(sc_render_target_of(renderer, SC_RENDER_LACE), 0, lace.data(), lace.size() * 4u),
           "the lace's first level");
        double total = 0.0;
        for (float value : lace) { total += double(value); }
        std::printf("  a lace of 64 texels: mean %.6f\n", double(mean));
        expect(mean > 0.1f && std::fabs(total / double(lace.size()) / double(mean) - 1.0) < 1e-5,
               "the lace's last level is not its mean");
        sc_renderer_destroy(renderer);
    }

    // The particles drawn in place of their own (#592): an entry moves its particle towards its
    // centre as far as its weight, scales its kernel and adds to it, and scales its light; the
    // others are left as they were, and a copy not given is not touched.
    {
        using metal::StarGroupsShaders::DrawnParticle;
        std::vector<float4> places = {float4(0.0f), float4(1.0f, 0.0f, 0.0f, 0.0f), float4(2.0f, 2.0f, 2.0f, 0.0f),
                                      float4(-1.0f, 0.5f, 0.25f, 0.0f)};
        std::vector<float> lengths = {0.1f, 0.2f, 0.4f, 0.8f};
        std::vector<float> lights = {1.0f, 2.0f, 3.0f, 4.0f};
        DrawnParticle entry;
        std::memset(&entry, 0, sizeof entry);
        entry.centre = float4(4.0f, 0.0f, 2.0f, 0.5f);
        entry.kernelScale = 0.5f;
        entry.particle = 2u;
        entry.kernelAdd = 0.01f;
        entry.light = 3.0f;
        std::vector<DrawnParticle> entries = {entry};
        sc_buffer *positions = held(context, places);
        sc_buffer *smoothing = held(context, lengths);
        sc_buffer *luminosity = held(context, lights);
        sc_buffer *drawn = held(context, entries);
        ok(sc_gather_drawn(positions, 0u, smoothing, luminosity, drawn, 1u, 4u), "the gather");
        std::vector<float4> moved(4);
        std::vector<float> tightened(4), lit(4);
        ok(sc_buffer_download(positions, 0, moved.data(), 64u), "the gathered positions");
        ok(sc_buffer_download(smoothing, 0, tightened.data(), 16u), "the gathered lengths");
        ok(sc_buffer_download(luminosity, 0, lit.data(), 16u), "the gathered light");
        expect(moved[2].x == 3.0f && moved[2].y == 1.0f && moved[2].z == 2.0f, "the entry's particle is not halfway");
        expect(tightened[2] == 0.4f * 0.5f + 0.01f && lit[2] == 9.0f, "the entry's kernel or light is wrong");
        bool others = true;
        for (uint i : {0u, 1u, 3u}) {
            others = others && moved[i].x == places[i].x && moved[i].y == places[i].y && moved[i].z == places[i].z
                     && tightened[i] == lengths[i] && lit[i] == lights[i];
        }
        expect(others, "the gather changes a particle no entry names");
        ok(sc_gather_drawn(positions, 0u, nullptr, nullptr, drawn, 1u, 4u), "the gather without copies");
        ok(sc_buffer_download(smoothing, 0, tightened.data(), 16u), "the lengths left alone");
        ok(sc_buffer_download(positions, 0, moved.data(), 64u), "the positions gathered twice");
        expect(tightened[2] == 0.4f * 0.5f + 0.01f, "a copy not given was touched");
        expect(moved[2].x == 3.5f && moved[2].z == 2.0f, "the second gather did not start from the first");
        expect(sc_gather_drawn(positions, 0u, smoothing, luminosity, drawn, 2u, 4u) == SC_INVALID_ARGUMENT,
               "more entries than the buffer holds");
        expect(sc_gather_drawn(positions, 16u, smoothing, luminosity, drawn, 1u, 4u) == SC_INVALID_ARGUMENT,
               "positions past the buffer");
        for (sc_buffer *buffer : {positions, smoothing, luminosity, drawn}) { sc_buffer_destroy(buffer); }
    }

    sc_context_destroy(context);
    if (failures == 0) { std::printf("cuda/tests/render_passes.cu: the particle passes run on the CPU target\n"); }
    return failures == 0 ? 0 : 1;
}

}  // namespace Shaders
}  // namespace metal

int main() { return metal::Shaders::run(); }

#endif
