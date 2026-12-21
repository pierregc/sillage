# Kernels that show alone

Pierre's feedback on the Cartwheel's third film, 2026-11-23: at mid distance the particles of
sparse regions read as blobs, the outer arms of the small galaxy around 50 s and the inner disk
at 21 and 23 s. Measured on the film's take (`cartwheel2`, 8 M and 12 M tracers) with its look and
its flight, stills in 4K.

## What the blobs are

At those moments the eye is 35 to 60 kpc from the disk, past the near field (`field` 8 to
20 kpc), so nothing is a point star yet and every particle is its splat. In the sparse stretches
each one is a disk 10 to 15 pixels across with dark sky round it.

- **The kernel is a volume's.** Its width is the tree's spacing times the look's
  `smoothingScale` (1.2 here), and its profile falls as `exp(-4.5 r²)` to the point's edge: a
  sigma of a sixth of the width, so half its height 0.39 of the width across, less than half a
  spacing. In a dense arm the disk's thickness stacks several spacings along a line of sight and
  the kernels overlap in projection. Where the disk is sparse and seen near face on nothing
  stacks, and a kernel covers less than one neighbour ([gigantism](gigantism.md) measured the
  same on the grain of a whole frame).
- **The glow's grains are the worst.** A look's `dustGlow` draws the grains of dust a second
  time into the light. A grain's point is 1.3 times its kernel, sized from the spacing of every
  particle, and the grains are a sixth of them: against their own kind they stand twice as far
  apart again. With the glow alone drawn, the grains are pebbles even in the arms. Red on a dark
  sky, they are what the eye sees first; without the glow the stars' blobs are still there, softer.
- **Mid distance is where it shows.** From far a kernel is a pixel or two and reads as a point;
  in the near field the stars take the light (#357) and the glow is spread into a haze
  (`glowHaze`). Between the two a kernel is wide enough to be seen as a disk and nothing merges it.

Two things a look could already do were tried and do not answer it. `columnSmoothing` 40 and 120
widen the stars' kernels in projection everywhere: the stars' blobs go, the dense arms lose their
grain with them, and the grains' glow is not touched. `dustWeb` 0.8 draws the glow along the web's
filaments in the arms (#458) and leaves the grains of the sparse stretches, which the web's
carrier does not take, as ragged blobs.

## What a flight does about it

`inside.neighbours`, in a flight's file: a kernel that shows alone is widened until it covers that
many particles of its kind in projection, its light kept. 0, the default, draws every frame as
before.

- **The count.** The column pass counts what emits and the grains of dust apart, into the two
  channels of a texture of cells eight accumulation pixels across, and a pyramid is built over
  it. A particle's density on screen is read at the finest level whose cell holds six of its
  kind, blended into the next where it holds fewer: in a sparse stretch a cell of the first level
  holds less than one particle and its count is the particle's own, which is what makes the
  column of `columnSmoothing` an estimate of nothing there.
- **The width.** A kernel's profile holds its light within 2 π sigma², so it is drawn
  `6 sqrt(neighbours / (2 π density))` wide, never narrower than the tree's width and at most
  `loneWidest` (120 pixels of a frame 2160 high). The light per area follows the width as it
  always did, so the flux is kept.
- **A star's from a size on screen.** Between `loneFrom` and `loneFull` (1.5 and 4 pixels of a
  frame 2160 high; 5 and 12 at first, see below) a star's kernel goes over to that width. Under
  the first it is a point and stays one: the fine grain of a dense arm and the points of a sparse
  one are left alone, and a dense arm whose kernels already overlap is never widened whatever
  their size.
- **A grain's glow at any size.** What the dust gives off is never a point. The dust's own
  opacity keeps the tree's kernel: only the glow's draw is widened.
- **The near field keeps its own.** The stars' cross-fade, the fade at the near plane and the
  capped kernels' law read the tree's width as before; a point star is not widened; a near
  grain's glow takes the wider of its haze and this.

The Cartwheel's flight first asked for 8, with a window of 5 to 12 pixels. Its stills at 21, 23 and 50 s lose every blob: the glow is a
continuous red with the arms' shape, and the stars that were points stay points over it. The
photograph the film holds on gains the same, its inner disk a diffuse red where it was a stipple.
Without `neighbours` the film's stills are the bytes main draws, in the near field and out of it.
With it, the point stars of the near field are the same stars: at 62 s, 2.5 kpc over the small
disk, the frame moves by 1.4 levels rms in the red, and on the way in, at 58 and 100 s, the glow
between the stars is smoother too (15 and 19 levels), the red blobs beside the Cartwheel's nucleus
gone with the rest.

| 4K still | render before | with `neighbours` 8 |
| --- | --- | --- |
| 21 s | 89 ms | 91 ms |
| 23 s | 75 ms | 94 ms |
| 50 s | 44 ms | 56 ms |
| 62 s | 82 ms | 85 ms |
| 100 s | 190 ms | 215 ms |

Between two frames a thirtieth of a second apart (1080p, at 21.5 and 50.5 s) the rms of the
difference falls, 17.4 to 15.0 levels and 15.3 to 12.3: the widths follow a count read through
bilinear cells and blended between levels, and nothing pops.

## The stars that were still disks

Pierre's first look at those stills: the red is right, and the white and blue over it are still
small disks. Two causes, neither of them the count.

- **A star brighter than its neighbours.** The compact minority the sampler draws and the young
  carry 5 to 15 times an old star's light (at the film's `glint` 0.3). Widened to cover eight
  neighbours, such a star still stands that many times over them, a soft disk of its own. It is
  now widened to cover as many times more of them as it is brighter, so that it stands no
  higher than they do.
- **The way from a point to a haze.** Between `loneFrom` and `loneFull` a star's kernel was part
  widened: a disk of an in-between size, which is the very thing to avoid. The window's
  defaults went down to 1.5 and 4 pixels, under which a kernel reads as a point anyway.

And `lonePoints`, the share of the stars that show alone kept as points instead of widened: no
wider than a point star (`starSize`) however near the camera comes, their light kept up to the
point stars' cap, the bright ones first (a star `b` times its neighbours is a point `b` times as
often) and the same ones wherever the camera is, by a draw of their index. A field then keeps
stars over its glow, and no star is ever a disk: it is a point or it is part of the haze. In the
near field the capped kernels' law dims these points as #357's point stars take the light.

Such a point is drawn no narrower than three accumulation pixels: a splat's profile narrower
than that falls between the pixels, and its light changes with where it stands on them, as #357
found for its point stars. A 4K frame supersampled twice is at that size already and draws the
same bytes; at 1080p, between two frames 3 ms apart with every lone star a point, the rms of the
difference falls from 7.8 to 7.0 levels (6.4 with none, which is the film grain's).

Between two frames a thirtieth of a second apart (1080p, at 50.5 and 21.5 s) the film as it was
moved by 15.3 and 17.4 levels rms; the dial at 0 by 11.6 and 14.2, at 0.35 by 13.3 and 15.2, at 1
by 14.7 and 15.6. Points or haze, a field flickers less than the disks did.

Four doses of the stills at 21, 23 and 50 s, `neighbours` and the window with them:

| | neighbours | window | lonePoints | reads as |
| --- | --- | --- | --- | --- |
| first | 8 | 5 to 12 | 0 | red merged, white and blue disks left |
| 16 | 16 | 5 to 12 | 0 | smoother, some disks left |
| milky | 16 | 1.5 to 4 | 0 | no disk and no point |
| points | 16 | 1.5 to 4 | 0.35 | points over a haze, no disk |

Pierre liked the last two alike and asked for one dial between them: `lonePoints` is it, from a
milky field at 0 to a sharp one at 1, `neighbours` setting apart how smooth the haze under it is.
The film's flight takes 16 and 0.35 until he says otherwise.

## Limits

- Flights only. An export without a flight draws from the library it always had.
- Under a `dustWeb` the glow of the painted strands' grains goes through the web's own vertex
  function and is not widened.
- Metal only for now: the CUDA engine ignores `neighbours` (#459).

## Kernels at the ceiling (#610)

Pierre's review of #593's dive, 2026-12-20: on the way down onto NGC 2207's western arm, at about
4 s and still at 7 s, a few kiloparsecs from the disk and not yet in it, the light between the
arms broke into soft round spots, one a particle. The dive's flight did not ask for `neighbours`,
and asking for it changed nothing: the spots are kernels the look's ceiling caps.

- **Why the dial missed them.** Between the arms the tree's spacing is wide, and seen from 10 to
  25 kpc every kernel there is wider on screen than the look's `maximumKernel` (24 pixels for
  the film's look, in accumulation pixels at any frame size): each is drawn at the ceiling, a disk
  24 pixels wide with dark sky between it and the next. The widening was measured against the
  tree's width, wider than any width it would have widened to, so it left them as they were.
- **What changed.** A kernel is widened from the width it is drawn at, the ceiling where the
  tree's is wider. A kernel under the ceiling is measured as before, so a flight without
  `neighbours`, and every frame of one where nothing is capped, draws what it drew.
- **The young keep theirs where the near field is whole.** With the dial on, a young particle seen
  from within its group was widened by its light, as a star brighter than its neighbours is, into
  a ball of blue haze round the group's stars (the dive at 18 s). Nearer than half the near
  field's first distance (3 kpc for the dive's `field` of 6 to 14), where a young particle's light
  is its point stars', it keeps the width it is drawn at, and widens as before past the first
  distance itself: kept further out, the young particles of a sparse stretch stood apart as spots
  again at 7 s.

The dive (`references/ngc2207/proof/make_dive.py`) now flies with `neighbours` 16 and
`lonePoints` 0.1. Measured on its 4K keys under the film's look: the spread of the light between the
arms at the spots' scale (a band-pass of 3 to 12 pixels of the light with its point stars filtered
out, over its mean, where the light is dark) falls from 0.117 to 0.099 at 4 s, 0.132 to 0.094 at
5.5 s and 0.127 to 0.080 at 7 s; from 10 s on the near field's point stars carry the light and it
moves by under 0.01. Inside the arm, at 21 and 24 s, the frames move by 0.04 and 0.01 levels rms;
the young groups at 18 s by 2.5, a faint haze between them and a few far stars turned to it.
The keys take as long to draw (112 and 110 s for the nine of the approach). The film's 16 views
(`baseline/views.flight.json`) under `lanes-clouds` and `ngc2207-webb-lanes` are the same bytes
from main and from this branch. A test draws a sparse sheet whose kernels the ceiling caps and
fails on main (`aKernelAtTheCeilingThatShowsAloneWidens`).

What stays: at 4 s a faint mottle a few times wider than the spots, the old disk's own clumps
seen through the widening; the CUDA engine still ignores `neighbours` (#459).
