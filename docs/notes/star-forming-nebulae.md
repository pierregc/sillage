# Star forming regions as nebulae (#529)

Hubble's `heic0615a` of the Antennae shows red star forming regions gathered into trails and dense
knots, and a walk inside (#528) should go through them. The measure
([antennae.md](antennae.md#do-the-young-stars-gather-into-a-network-529-the-measure)) says the
network is in the run: on B's 8 M take with sticky gas, the knots younger than 5 Myr put 1.00 of
themselves in the densest tenth of the area against 0.83 by chance (Hubble's red: 1.00), and the
ones younger than 25 Myr 0.51 against 0.42. What was missing was the drawing: a knot was a pink
point from far and a cluster of point stars from inside, never a cloud.

## What is drawn

`look.nebulae` turns on one more draw after the stars, on both engines (`nebulaSplat` in
`Shaders`, `nebulaVertex` on Metal and in `cuda/src/render.cu`, `SC_RENDER_NEBULAE`):

- **Which knots.** Gas the run turned into stars, and the HII regions the sampler placed, as the
  knots' Halpha already decides it. Its light fades as `exp(-age / nebulaMyr)`, 5 Myr by default,
  the life of the O stars; past a hundredth it is not drawn. On B at 573 Myr that is the 3,146
  knots under 10 Myr, of 8 M particles.
- **Its size.** It grows from a third of `nebulaSize` (0.15 kpc, a radius) to all of it as it
  fades: the stars clear the cloud they formed in.
- **Its shape.** Six puffs a knot: a wide one on it, the glow the others sit in, and five of 0.3
  to 0.7 of its radius scattered over it by the knot's index, so a region keeps its shape from
  frame to frame. Where knots are dense the puffs of neighbours overlap into trails; nothing is
  painted where the run formed no knot.
- **Its texture** (`nebulaPixel`), after Pierre's verdict on the first version, gaussian puffs
  that read as pink Christmas baubles from inside, and his reference, the Lagoon: each puff's
  coordinates are bent by a value noise so its outline is no circle, its body is torn into clumps
  by a second, a ridged noise draws filaments through it and past it, faint and red, and the
  puff fades to nothing at its point's edge. The noise is on an integer lattice and hashed, the
  same bits on both engines, and belongs to the puff, so it holds still from frame to frame.
- **Its light.** The knot's own light per unit mass at its age, times the fade, times
  `nebulae`, spread over each puff as a surface brightness, as every splat is, in
  `nebulaColour` (Halpha with Hbeta and [OIII], `hiiColour`'s default). A few tens makes the
  regions read from far; at 1 they are as bright as the knot itself. Puffs differ in light by a
  factor of eight. The colour runs, as in the Lagoon, from a pale pink at the region's centre,
  where the hot stars are, to a dark pink at its edges and in its filaments: each puff is paler
  the nearer its own centre and the nearer the region's.
- **Through the dust.** Each puff is laid with the light, behind the dust slabs in front of it
  and half of its own, as a star is; from inside, through the inside slabs. A region inside a
  lane is dimmed and reddened by it.
- **From inside.** The same draw. A puff the eye comes within its own diameter of fades, so the
  camera passes through a cloud rather than into a ball, and one wider than 511 pixels, the
  largest point Metal draws, fades by how much wider, rather than shrinking into a bright disc.

Metal compiles the draw only into the libraries of a look that asks for it
(`#define SILLAGE_NEBULAE`); a look without it draws from the libraries it always had, and every
existing export is unchanged to the byte: the engine fixtures give their frames again to the bit.

## On B, at Hubble's framing

![](https://raw.githubusercontent.com/pierregc/sillage/assets/antennae/nebulae-529.jpg)

Stills in `nebulae-529.jpg` on `assets/antennae`, all from B's 8 M take at 573.3 Myr with the
`hubble` look and `nebulae` 30, `nebulaSize` 0.25, `nebulaColour` [1, 0.3, 0.55]: Hubble's framing
(20.9 kpc across), the wide view, a dense region of knots 4 kpc from the nearer nucleus, from 2 kpc, and the same
region from 120 pc inside it, each beside the same view without.

- **The network shows.** The regions follow the arcs and the ring of NGC 4038 and the southern arc
  of NGC 4039, where the measure put the youngest knots. From 2 kpc a region is a lumpy pink cloud
  a few hundred parsecs long with its stars in it.
- **The knots crowd the nuclei**, so NGC 4039's bulge goes pink, where Hubble's red avoids the
  cores. That is the run, as the measure found: the renderer draws what it is given.
- **Many regions sit inside the lanes**, since the knots form from the same sticky gas the dust
  is; the lane dims and reddens them, which is right, but makes them orange there with the
  default colour. Hubble's regions are pink, light linear [1, 0.41, 0.56] measured on its red
  pixels; `nebulaColour` [1, 0.3, 0.55] gives that.
- **From inside**, the first version's gaussian puffs read as bright pink balls, and at 4K the
  nearest shrank into discs at the 511 pixel cap. With the texture they read as torn clouds with
  pale pink centres and dark pink edges and filaments, the stars of the cluster in front and behind
  (`nebulae-529-v2.jpg`, `nebulaSize` 0.35). What a cloud nearer than its own size would show,
  the haze all round the eye, is still missing: those puffs fade out.

## Finer regions, and their time (#543)

Pierre on the Antennae film: the regions were balls all of one size, two whole rings where Hubble has
two arcs, and they blinked while time ran. Hubble's are filaments as fine as the dust lanes, of every
size, and fewer. What changed, all off by default:

- **Sizes** (`nebulaSizes`): each region's radius times 2^(w(2h-1)), h a hash of its knot, so a look
  holds large complexes and specks; its light goes with its area.
- **Stretch** (`nebulaStretch`): the puffs strung along the disk's rotation at the knot, that many
  radii either way, a third as far across, each puff drawn as an ellipse along the filament's direction
  on the frame. The direction rides in the puff's noise seed (sixteen steps over half a turn), and a
  negative core flags a stretched puff.
- **The web** (`nebulaWeb`, Metal): young knots are drawn into the dust web's carrier in the nebula's
  targets, and the web's resolve lights that gas in the nebula's colour. The regions then follow the
  filaments the dust already draws, which no placement of balls does. The rule of #542 does the rest:
  fewer regions where the gas is only dense, more where it is squeezed.
- **Time**: with any of the above, a region's light is `e^(-a/τ)(1 - e^(-3a/τ))` times 4/3, a in
  megayears since the knot formed: it rises over about a third of τ and fades slowly, where it used to
  arrive whole, and its light over its life is what it was (a peak of one instead gave 59 % more, and a
  clip far pinker than the still Pierre had judged). `nebulaSeconds` sets τ, in an export, to the megayears the video
  crosses in that many seconds (`TakeExport.pace`, over a second round each frame, the span clipped to
  the flight) when that is longer than `nebulaMyr`, and lowers the light by as much, so the total stays.

Measured on a 12 s clip at Hubble's framing, time running 520 to 600 Myr, the Antennae look with
sizes 1, stretch 2, web 8 and a 3 s floor: each region rises in about a second and stays three or more.
`references/antennae/tools/flicker.py` reads pink per 24 px block against its
own one second mean; the steepest change left is a starburst fading over a second and a half.

**Too pink** (Pierre, on the clip): at the second passage some thousands of knots form at once all
over both bodies, and the web's glow, a sum over them, flooded the bodies pink and white (16 % of the
lit pixels pink at Hubble's framing, where Hubble has 7 %). Two shapes on that sum, in a glow of its own
(`nebulaGlowFragment`, Metal): `nebulaFloor` is taken off it, so the thin haze of knots lights nothing
while their crowded complexes still do, and `nebulaCeiling` caps it softly, `c (1 - e^(-x/c))`.

A fixed ceiling could not please both moments: the one that kept the passage sparing left the arcs at
the photograph's moment too faint, and the reverse. Pierre asked for it adaptive. On B's take 7 200 knots
formed in the 4 Myr before 545 Myr, 1 085 before 573, and the take's median over its frames is 1 280.
`nebulaCrowd` (TakeExport, per frame) multiplies the puffs, the web's glow and its ceiling by
(1280 / young)^c when young is above the median. At 0.8, with the web at 5 under a ceiling of 0.4, the
passage falls between the ceilings of 0.2 and 0.05 and the photograph's moment keeps 7 % of its lit
pixels pink, Hubble's share; the merger (620 Myr) 6 %. Measuring it also showed the web's glow was not
paced with the puffs when time ran fast: its knots lived longer and each kept its light, so it grew
with the pace. It is lowered with them now.

**From inside** the web's glow, drawn on the web's coarse targets, turned into pink blotches a
kiloparsec wide filling the frame. A flight's export fades it as the eye comes within 3 kpc of the
nearest matter and drops it under 0.5 (`TakeExport.inside`); the puffs stay, and the walk keeps its few
small regions.

One trap on the way: the light was renamed in the shader and a second `fade` declared below it, which
the nebula's own library (built with `SILLAGE_NEBULAE`) refused. The renderer then draws without the
regions, by design, and said nothing; it now says so on stderr.

## Cost

With the texture, at 4K with `nebulaSize` 0.35, a frame takes 1.45 s at Hubble's framing, 2.0 s
from 2 kpc and 1.9 s from inside, against 1.1, 1.5 and 1.4 s without the nebulae: three noises of
four octaves over each pixel of every puff.

The first version's:

At 4K (supersample 2) on the M4 Max, from B's take: Hubble's framing 1.1 s a frame, the region
from 2 kpc 1.5 s, from inside 1.4 s, the same with and without the nebulae to the tenth of a
second the export reports. The draw is a vertex a puff over all 8 M particles, most of them
dropped at once for not being a young knot.

## Engine agreement

`Tests/Fixtures/engines/frames/nebulae.rgba` is the fixture take in `webb` with an HII region round
every knot, which the CUDA engine is held to as it is held to `glow` (`CUDAPostTests`, PSNR 48 dB
at least). On the CI's CPU target it gives 51.0 dB, the largest difference 30 levels and 0.11 % of
the pixels over 8 (`glow`: 66.9 dB): the regions' edges land a rounding apart. The puff's noise
seed travels in 1024ths: CUDA's `half` is a float, and a seed rounded to a half on Metal alone
drew other noise there (42 dB). It was written on
the M4 Max, which gives the other five frames to the bit.

## Left

- From inside: puffs wider than 511 pixels drawn as screen quads rather than faded, for the haze
  of a cloud the eye is in.
- Regions shaped by the gas around the knot rather than scattered by its index.
- The nuclei: fewer knots there is a matter for the run (star formation's rule near the
  bulges), not the renderer.
