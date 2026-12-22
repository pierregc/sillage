/* The renderer's particle passes (#276): what Metal's rasteriser draws with the vertex and
 * fragment functions of Shaders, as compute kernels. A kernel a pass, a thread a particle: the
 * shared per-particle function says where the point lands and what it carries, the kernel walks
 * the pixels of its square, and the shared per-pixel function says what each one takes.
 * Included by sillage_cuda.h.
 *
 * The light and the dust accumulate as 64-bit fixed point through integer atomics, exact and
 * free of the order the threads run in: a frame drawn twice is the same to the bit. Every
 * kernel here runs on the CPU target too. docs/notes/cuda-engine.md. */
#ifndef SILLAGE_CUDA_RENDER_H
#define SILLAGE_CUDA_RENDER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct sc_renderer sc_renderer;

typedef struct sc_render_config {
    /* The supersampled light and dust, in pixels. */
    uint32_t width;
    uint32_t height;
    /* The column density's cells. */
    uint32_t column_width;
    uint32_t column_height;
    /* The dust web's coarse carrier and its tags; 0 by 0 for a renderer that draws no web. */
    uint32_t carrier_width;
    uint32_t carrier_height;
    /* Texels on a side of the baked lace, a power of two; 0 without the web. */
    uint32_t lace_texels;
    /* Splats the second way can set aside in one pass; 0 for the first way alone. */
    uint32_t large_capacity;
} sc_render_config;

/* FramePlan.Pass, in its order. */
typedef enum sc_render_pass {
    SC_RENDER_COLUMN = 0,
    SC_RENDER_WEB_CARRIER = 1,
    SC_RENDER_STARFIELD = 2,
    SC_RENDER_DUST = 3,
    SC_RENDER_PAINTED_DUST = 4,
    SC_RENDER_WEB_RESOLVE = 5,
    SC_RENDER_STARS = 6,
    SC_RENDER_PLAIN = 7,
    /* The point stars of a frame drawn from inside a galaxy (#347), after SC_RENDER_STARS and
     * with its uniforms: the near particles' stars are listed, then drawn. */
    SC_RENDER_POINT_STARS = 8,
    /* The dust's glow (#456), into the light with sc_render_set_glow's colour, each after the
     * pass it glows from and with its uniforms: the grains of SC_RENDER_DUST, the painted
     * strands of SC_RENDER_PAINTED_DUST (massive particles alone, as Metal draws them), and the
     * web of SC_RENDER_WEB_RESOLVE, a pixel each. */
    SC_RENDER_DUST_GLOW = 9,
    SC_RENDER_PAINTED_GLOW = 10,
    SC_RENDER_WEB_GLOW = 11,
    /* The young knots' HII regions (#529), after SC_RENDER_STARS and with its uniforms, into the
     * light through the finished dust, with sc_render_set_nebulae's values: massive particles
     * alone, six puffs a particle. */
    SC_RENDER_NEBULAE = 12,
    /* The dust's volume along the view (#582), emptied then laid by one of three, before the passes
     * that read it: the grains SC_RENDER_DUST lays, those of SC_RENDER_PAINTED_DUST and
     * SC_RENDER_WEB_CARRIER, or the clouds' clumps. After sc_render_set_volume. */
    SC_RENDER_VOLUME_DUST = 13,
    SC_RENDER_VOLUME_WEB = 14,
    SC_RENDER_VOLUME_CLOUDS = 15,
    /* The dust clouds (#583) in place of the grains' dust and of the web: their clumps' columns
     * into the dust, then their glow into the light through the finished dust. Drawn by
     * sc_render_clouds, as SC_RENDER_VOLUME_CLOUDS is. */
    SC_RENDER_CLOUD_DUST = 16,
    SC_RENDER_CLOUD_GLOW = 17
} sc_render_pass;

typedef enum sc_render_target {
    /* float4 a pixel, rows from the top: the light and its coverage, after sc_render_finish. */
    SC_RENDER_LIGHT = 0,
    /* float4 a pixel: the dust of the four depth slabs, once a pass has read it or after
     * sc_render_finish. */
    SC_RENDER_DUST_TARGET = 1,
    /* A float a cell: the emitting particles counted there. */
    SC_RENDER_COLUMN_TARGET = 2,
    /* float4 a coarse pixel: the dust handed to the web, slab by slab. */
    SC_RENDER_CARRIER = 3,
    /* float4 a coarse pixel: the galaxy that carried dust into each slab plus one, over 255. */
    SC_RENDER_TAGS = 4,
    /* The baked lace, a float a texel, level after level down to one texel. */
    SC_RENDER_LACE = 5,
    /* The light and the dust as they accumulate: four 64-bit fixed point values a pixel. */
    SC_RENDER_LIGHT_FIXED = 6,
    SC_RENDER_DUST_FIXED = 7,
    /* The dust's volume filled, a float a cell, a face more than it has layers: the dust in
     * front of each face, once a pass has read it. */
    SC_RENDER_VOLUME = 8
} sc_render_target;

/* The massive particles, as Metal binds them: 16 bytes a position from positions_offset, a
 * float2 a trait, 4 bytes a value elsewhere. The renderer keeps the pointers, not the buffers.
 * `many` is how many particles each stands for in the point stars (#591), a float a particle,
 * which the InsideUniforms' manyStars reads; NULL when every particle stands for itself. */
typedef struct sc_render_massive {
    const sc_buffer *positions;
    size_t positions_offset;
    const sc_buffer *population;
    const sc_buffer *formation;
    const sc_buffer *luminosity;
    const sc_buffer *component;
    const sc_buffer *galaxy;
    const sc_buffer *smoothing;
    const sc_buffer *traits;
    const sc_buffer *ramp_keys;
    uint32_t count;
    const sc_buffer *many;
} sc_render_massive;

/* The light tracers (#238): a float4 a state, four 32-bit words a motion of which the last is
 * the tracer's word, the massive tree's spacing records with the frame they are read in and its
 * depth (cells NULL before there is a tree), and each galaxy's scale length. */
typedef struct sc_render_tracers {
    const sc_buffer *states;
    const sc_buffer *words;
    const sc_buffer *cells;
    const sc_buffer *tree_frame;
    uint32_t depth;
    uint32_t count;
    float scales[16];
} sc_render_tracers;

/* The dust's volume along the view (#582): a grid of `width` by `height` cells of `cell`
 * accumulation pixels each way, `layers` layers of view depth (the InsideUniforms' volumeLayers), a
 * grain laid in `copies` of them, and what a unit of dust takes of red, green and blue from the
 * dust's own glow. */
typedef struct sc_render_volume {
    uint32_t width;
    uint32_t height;
    uint32_t layers;
    uint32_t copies;
    float cell;
    float veil[3];
} sc_render_volume;

sc_status sc_renderer_create(sc_context *context, const sc_render_config *config,
                             sc_renderer **renderer);
void sc_renderer_destroy(sc_renderer *renderer);

/* StellarPopulation.table: a float2 a sample. */
sc_status sc_render_set_stellar(sc_renderer *renderer, const float *table, uint32_t samples);
/* BackgroundStar, 32 bytes each. */
sc_status sc_render_set_starfield(sc_renderer *renderer, const void *stars, uint32_t count);
/* BackgroundGalaxy, 48 bytes each: drawn behind the field stars in SC_RENDER_STARFIELD. */
sc_status sc_render_set_galaxies(sc_renderer *renderer, const void *galaxies, uint32_t count);
/* The dust's glow: a linear colour then how bright, four floats. */
sc_status sc_render_set_glow(sc_renderer *renderer, const float *glow);
/* The HII regions, eight floats: how bright, their radius in kpc, the megayears they fade over, 0, then
 * their linear colour and 0. */
sc_status sc_render_set_nebulae(sc_renderer *renderer, const float *nebula);
/* The frames that follow order their dust in a volume: what emits reads there the share of its
 * pixel's dust in front of it, and the dust's glow is dimmed by the dust it comes from. NULL goes
 * back to the slabs. 8 bytes a cell of a layer and 4 a cell of a face, kept once made. */
sc_status sc_render_set_volume(sc_renderer *renderer, const sc_render_volume *volume);
/* The dust clouds (#583): the moment's CloudPoint, 80 bytes each, or NULL to keep the last ones
 * given, and `order`, the clouds in view as DustClouds.View lists them. */
sc_status sc_render_set_clouds(sc_renderer *renderer, const void *points, uint32_t count, const uint32_t *order,
                               uint32_t listed);
/* Bakes the lace and its levels, once, and gives its mean. */
sc_status sc_render_bake_lace(sc_renderer *renderer, float *mean);
/* Splats whose square covers more than `threshold` pixels are set aside and drawn a block
 * each, the second way; 0 draws every splat from its particle's thread, the first way. */
sc_status sc_render_set_large(sc_renderer *renderer, uint32_t threshold);

/* 1 accumulates the light, the dust and the carrier as half floats, blended as Metal blends
 * its rgba16Float targets: the measure of what they lose (#283). The result then depends on
 * the order the threads run in, and the fixed targets hold a half's bits a value. Set before
 * a frame is cleared. */
sc_status sc_render_set_half_floats(sc_renderer *renderer, int32_t halves);

/* 1 walks every pixel of a point star's square, as before #425; 0, the default, only the band
 * its streak's box crosses. The bits are the same: the whole square is the measure's "before". */
sc_status sc_render_set_whole_squares(sc_renderer *renderer, int32_t whole);

/* Either may be NULL. */
sc_status sc_render_set_particles(sc_renderer *renderer, const sc_render_massive *massive,
                                  const sc_render_tracers *tracers);
/* DiskFrame, 128 bytes a galaxy, and GalaxyRamp, 112 bytes a galaxy slot. */
sc_status sc_render_set_frame(sc_renderer *renderer, const void *disk_frames,
                              uint32_t frame_count, const void *ramps, uint32_t ramp_count);

/* Empties the light and the dust. */
sc_status sc_render_clear(sc_renderer *renderer);
/* What a pass needs done once before its particles are drawn: the targets it fills alone
 * emptied, the ones it reads brought up to date. */
sc_status sc_render_begin(sc_renderer *renderer, sc_render_pass pass);
/* Draws a pass over a range of the massive particles, then of the tracers: SplatUniforms with
 * its length, which ends on the InsideUniforms of a frame drawn from inside a galaxy (#347),
 * and WebUniforms with its length for the web's passes. The column, the field stars, the web's
 * resolve, the point stars and the plain points take no range of their own: the column and
 * the plain points draw the ranges given, which their callers make everything, and the point
 * stars are those of every massive particle. After sc_render_begin,
 * calls for parts of one pass may run at once from several threads on the first way. */
sc_status sc_render_draw(sc_renderer *renderer, sc_render_pass pass, const void *splat_uniforms,
                         size_t splat_length, const void *web_uniforms, size_t web_length,
                         uint32_t massive_first, uint32_t massive_count, uint32_t tracer_first,
                         uint32_t tracer_count);
/* Draws a pass of the clouds: `count` clumps from `first` of the level that CloudUniforms' `pass`
 * names, four to the level's power a cloud, with SplatUniforms as sc_render_draw takes them.
 * `nebula` is the HII regions' linear colour and how bright the lit clumps shine in it, read by
 * the glow alone; NULL for none. After sc_render_begin, a call a level. */
sc_status sc_render_clouds(sc_renderer *renderer, sc_render_pass pass, const void *splat_uniforms,
                           size_t splat_length, const void *cloud_uniforms, size_t cloud_length,
                           const float *nebula, uint32_t first, uint32_t count);
/* What the dust takes of red, green and blue in the light of the stars and of the sky: the
 * MSL's `reddening` until set, or a look's `dustReddening` (#478). */
sc_status sc_render_set_reddening(sc_renderer *renderer, const float *red);
/* Draws the deep sky (#512) into the light, through the finished dust of each pixel: SkyParams
 * with its length. */
sc_status sc_render_sky(sc_renderer *renderer, const void *params, size_t length);
/* A dust screen's tile (#506), once: `levels` levels of floats, level 0 first and each half the
 * one before on each side, never under 1, as Metal's generateMipmaps makes them, and its lut,
 * `lut_width` floats by `height`, or NULL for a tile of columns. */
sc_status sc_render_set_screen_tile(sc_renderer *renderer, const float *tile, uint32_t width, uint32_t height,
                                    uint32_t levels, const float *lut, uint32_t lut_width);
/* What the web's resolve reads of a dust screen, ScreenUniforms with its length, and the light
 * passes' colour law, ScreenLaw with its length, for the frames that follow; NULL for none. */
sc_status sc_render_set_screen(sc_renderer *renderer, const void *screen, size_t length, const void *law,
                               size_t law_length);
/* Brings SC_RENDER_LIGHT and SC_RENDER_DUST_TARGET up to date. */
sc_status sc_render_finish(sc_renderer *renderer);
/* A target of the renderer, which owns it. NULL for one this renderer does not have. */
sc_buffer *sc_render_target_of(sc_renderer *renderer, sc_render_target which);
/* What one unit of light or dust is in SC_RENDER_LIGHT_FIXED and SC_RENDER_DUST_FIXED. */
uint64_t sc_render_fixed_unit(void);
/* Splats set aside by the last pass drawn the second way, those past the capacity included. */
uint32_t sc_render_large_count(const sc_renderer *renderer);
/* The point stars the last SC_RENDER_POINT_STARS listed, to the eight. */
uint32_t sc_render_stars_listed(const sc_renderer *renderer);

/* The particles drawn in place of their own (#589, #591), as Metal's gatherDrawn moves them:
 * `entries` DrawnParticle of StarGroupsShaders, 32 bytes each, each naming a particle below
 * `particles` that no other entry names, change that particle's position in `positions` (16
 * bytes a particle from positions_offset), its kernel length in `smoothing` and its light in
 * `luminosity` (a float a particle each, NULL to leave them out). The buffers are the frame's
 * copies, which the passes then draw from. */
sc_status sc_gather_drawn(sc_buffer *positions, size_t positions_offset, sc_buffer *smoothing,
                          sc_buffer *luminosity, const sc_buffer *drawn, uint32_t entries, uint32_t particles);

#ifdef __cplusplus
}
#endif

#endif
