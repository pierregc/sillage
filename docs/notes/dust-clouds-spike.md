# Clouds that do not look procedural: three ways side by side (spike #581)

Part of #577 (dust in volume), after the references and measures of #579
([dust-references.md](dust-references.md)) and the baseline of #580 ([dust-baseline.md](dust-baseline.md)).
Pierre's warning when he asked for the epic: the patterns must not repeat and must not read as procedural, and
he had no solution in mind. This spike looks for the mechanism before the engine is touched. Nothing in the
engine changes.

Three ways were built off the engine, on the frozen moment of NGC 2207's 8 M take (400.75 Myr) and 19 Myr
later (419.76 Myr), and drawn by a small offline renderer that walks each pixel through a volume over the
take's own starlight:

1. **Clouds** born on the gas, each with a life, carried and stretched by the run's own flow.
2. **A field** with no tile, a turbulence read where the matter came from, ruled by the gas around it.
3. **Both**: the clouds where the gas is dense and a softer field for the haze where it is thin.

Everything is in `references/dust/clouds/` ([README](../../references/dust/README.md), "The cloud spike");
the sheets and every still are on the branch `assets/581-dust-clouds`.

## In short

- **The pick is Pierre's and is not made yet.** The blind sheets name the three ways A, B and C; the key is in
  `key.json` beside them and under "The sheets" below. Look at the sheets before reading on.
- **The measures point to the clouds (way 1), with way 3's haze where the gas is thin, and name the field
  (way 2) the most procedural of the three.** From above, on the figures of #579, the clouds sit among the
  real pictures (2.00, every crop under the worst reference, 2.69), the field is over every reference on every
  crop (3.41: long combed ridges), both are in between (2.38). Edge on: 1.88, 2.31 and 2.57, against
  references up to 2.15.
- **The finding that decides more than the figures: the take's gas cannot carry anything fine by itself.** A
  gas particle moves at 20 to 30 km/s per axis against its neighbours, 136 pc from one stored frame to the
  next. Whatever is drawn has to ride the *mean* flow, carried forwards from where it was born. Clouds do that
  by construction: a cloud of the second moment, carried back, lands 2 pc from itself at the first. A field
  reads where its matter came from again at every frame, and the same matter reads its origin 34 pc apart
  between the two moments: its pattern slides against the matter.
- **Edge on and at a grazing angle the three hold where today's engine does not**: a lane with thickness,
  ragged clouds, gaps and light leaking through. That comes from the volume, not from the way: the volume
  along the view (#582) is what gives depth, the way only decides what the dust looks like. From inside the
  three are a fog more than clouds.

## The bench

**The take.** `take.py` reads the stored frames (version 7): 183 frames 6.34 Myr apart, 8 M particles, of which
1.55 M are gas (1.42 M of them have not formed their star at 400.75 Myr and bear the dust, 17 343 formed one
in the last 40 Myr). Frame 63 is 400.747 Myr, the film's frozen moment; frame 66 is 419.756 Myr.

**The views** (`views.json`): five of the baseline's, taken by their key from
`references/ngc2207/baseline/views.flight.json` (`above` = turn-00, Earth's view; `grazing` = close-0, the arm
at 1:40 of the film; `edge` = turn-03, NGC 2207 edge on; `inside` = close-2, in the mid-plane on the arm;
`inside-ic2163` = close-3), two nearer ones along the same lines of sight where a cloud is more than a pixel
(`above-near`, NGC 2207's arms 6 kpc from its centre, 7 kpc across at 3.6 pc a pixel; `edge-near`, its lane,
14 kpc across at 7.3 pc a pixel), and one inside a denser arm (`inside-arm`). A view tied to a galaxy is turned
at the second moment by the angle its gas has turned (38 degrees for `above-near`), so the same matter is in
frame.

**The renderer** (`kernels.py`, `render.py`; NumPy and numba, no GPU). The volume is tied to the camera: one
column a pixel, 160 slices along it, evenly spaced in the logarithm of the depth between two depths of the
pixel's own, which follow where the gas lies along that pixel (1st to 99th centile). So a slice is 22 pc thick
where the gas is on the near view from above, 49 pc on Earth's view, and 90 to 200 pc where the view runs
along the layer (grazing, edge on, from inside), with no slab to hide in any of them. Dust is laid in it as
optical depth per slice; the starlight is laid in the same slices on a grid four times coarser (each star a
round patch as wide as its neighbours are far, 30 pc to 1 kpc, so the old stars are a milky light and not
points; stars under 30 Myr are knots of 6 to 30 pc); each column is then walked front to back, the light of a
slice dimmed by the dust in front of it, red less than blue (0.78, 1, 1.3 of the green opacity). The dust's
own glow is its optical depth dimmed the same way, drawn in red: the Webb looks' glow from the same volume,
with nothing behind it showing through.

Five traps cost time and belong to #582 as much as to this spike:

- A star laid in the one slice its depth falls in draws contour lines wherever the slices' depths vary across
  the picture. It is shared between the two slices its depth lies between.
- A coarser grid (the light, the gas a field reads) has its own depths per column. Read at the same slice
  index as the pixel it leaves a hatching at the coarse grid's period; each of the four columns round a pixel
  has to be read at the pixel's own depths.
- A Gaussian thinner than a cell must be widened to half a cell *in the grid's slanted axes* (along the pixel's
  ray and across it). Widened along the camera's axes, a flat cloud off the axis falls between the cells and
  the lane shows a moire.
- A field read once per slice aliases as soon as a slice is thicker than half its finest period, and the flow
  squeezes the pattern further (up to 16 times). Octaves are cut by the pixel size times that squeeze, and a
  thick slice is read at up to 8 depths, shaken from cell to cell: read at the same share of every slice, the
  field still drew a moire of the slices where the lane crosses the bulge edge on.
- The turbulence is bounded, so the mean of exp(k t) is far from a Gaussian's exp(k^2 / 2) at high contrast:
  normalised that way the field lost a third of its dust where the gas is dense. The mean is tabulated.

Drawn at 1920 x 1080 with 160 slices; times are in "What it costs".

## What the run gives, and what it does not

The laws of track C ([sombrero-dust-track-c.md](sombrero-dust-track-c.md)) were found on a ring that turns on
circular orbits by formula. Here the matter is a take's gas, and the first thing measured is how it moves:

- Against the mean of its 16 nearest gas particles, a gas particle moves at 25, 30 and 22 km/s (rms per axis):
  the gas has the velocity dispersion of the disk's stars. Its 16th neighbour is 100 pc away (median).
- A cloud born on a particle and carried by the mean flow is 136 pc from that particle one stored frame later
  (median), 384 pc after three (19 Myr), 500 pc after four.
- The gas layer is thick: 220 to 260 pc (robust sigma about the disk's plane) inside 6 kpc of NGC 2207's
  centre, 530 to 740 pc from 6 to 15 kpc, warp included.

So nothing fine can ride one particle (clouds would swarm past each other at 25 km/s), and a set of neighbours
followed for 20 Myr is mixed: 128 neighbours spread 1.35 times in one stored frame and 3 times in four, and
their least-squares map from then to now, the first thing tried, collapses along the layer's normal like
cos(nu t), the vertical oscillation, which is no flow. This is the same wall the Sombrero met from the other side ("grains left to move freely
lose their detail in 20 Myr", [sombrero-dust-views.md](sombrero-dust-views.md)).

What the run does give is its **mean flow** (`flow.py`). At each stored frame one gas particle in eight is an
anchor (193 545 of them): the mean velocity of its 256 nearest gas particles of the same galaxy (central
difference of the frames before and after), the gradient of that velocity by least squares, and the local
mid-plane and normal of the gas layer from the 1024 anchors nearest (about a kiloparsec round, wider than the
layer is thick). A point is carried through those fields from one stored frame to another, forwards or
backwards, by midpoint steps (three a stored frame), with the deformation the flow gives a small blob riding
with it. A flow field takes 13 to 20 s a stored frame to build, once; a moment then takes 30 s.

Carried that way a blob is stretched 1.19 times along its longest axis after 6 Myr, 1.62 after 19, 2.1 after
32 and 2.9 after 51 (medians; held under 4), and squeezed as much across.

## What the three ways share

Dust in the three is the same amount in the same places at the scale of the gas; only its texture differs.

- **One unit of dust a gas particle**, an optical depth of 6e-4 in green when spread over a kpc^2: 1.1 through
  NGC 2207's arms 6 kpc from its centre seen from above (mean of the near view), 0.2 over Earth's view.
- **Dust gathers where the gas does, more than the warm gas itself** (`gather`): a particle's share goes as
  the gas density at the particle (its 32 neighbours) over the density a kiloparsec round (the 1024 nearest),
  held under 4. Without the hold a third of all the dust sat on the two nuclei.
- **Dust settles** (`settle`): its height above the gas layer's local mid-plane is 0.4 of the gas's own, where
  the gas round is a sheet. The take's gas layer is several times thicker than a real dust lane.

Both are an artist's freedom in the epic's sense: driven by what the run computed, not acting on it.

## Way 1: clouds born on the gas, with a life

- **Who bears one.** One gas particle in three (drawn by a hash of its index), with the dust of three: 473 000
  clouds at a moment.
- **A life.** Each such particle bears one cloud after another. A cloud's life is drawn once per particle,
  25 to 50 Myr, the first at a phase of its own; the cloud's weight is sin^2 over its life, so it fades in and
  out and nothing pops. A cloud's draw (mass, shape, sub-clumps) is a hash of the particle and of which of its
  clouds this is: nothing else, so any frame can be drawn alone.
- **Born on the particle, carried by the mean flow.** A cloud is born where its particle is at the stored
  frame nearest its birth, and from then on it is that point carried by the mean flow, not the particle: the
  particle wanders off at 25 km/s, the cloud stays with the matter.
- **Stretched by the flow.** Its shape at birth is mapped by the flow's deformation since (1.6 times along and
  0.65 across at 19 Myr, medians), which also turns it to trail.
- **Mass and size.** Masses on a power law of index 1.8 over a range of 55; a cloud's half length (sigma) is
  30 pc times mass^0.4, so clouds are 60 to 300 pc long; half to 0.9 as wide; 0.4 as high as long, flat along
  the gas layer's normal. Track C's ring had clouds of 20 to 200 pc; at 20 pc and one cloud a particle the
  arms read as pepper, which is what the first sheets showed.
- **A crooked thread that branches**, not a heap of balls. A clump's four sub-clumps are strung along its own
  axis (0.9 of its length, each a little off the line), each half its length, 0.4 to 0.7 as wide and 0.3 to 0.5
  as high, of unequal masses (log-normal, sigma 0.6), and each turned from its parent's axis by about 0.5
  radian, mostly within the parent's sheet. Half of a clump's mass stays as its own haze. Round sub-clumps
  strewn at random inside their parent, as in track C, gave pepper again.
- **As deep as the camera needs.** The hierarchy goes down until a clump is 1.2 pixels, at most 6 levels (a
  60 pc cloud ends at 1 pc): from Earth's view a cloud is one to five Gaussians, from inside it is thousands.
  A coarser level is the blur of the finer one, so nothing changes as the camera nears.

## Way 2: a field with no tile, ruled by the run

- **The field** is the dust the gas bears times exp(k t), t a turbulence of up to 9 octaves of hashed gradient
  noise (no table, no period), first period 250 pc, each octave 0.52 of the one before, 30 % of it ridged, the
  point pushed aside by a slow noise first. Divided by its exact mean, so the dust is the same as way 1's.
- **Read where the matter came from.** The turbulence is read at the place the matter now at a point was at
  an earlier stored frame (an epoch), so the pattern rides the mean flow and is combed by its shear. Two copies
  half a period apart (a period is 8 stored frames, 51 Myr), each weighted sin^2 over its life, their mix
  divided by the root of the squared weights as the dust web does ([dust-web.md](dust-web.md)); each renewal
  reads the turbulence at a fresh offset. Where the matter was comes from the anchors carried backwards, to
  first order about the nearest one.
- **Strength and grain follow the gas**: k is 1.5 plus 0.2 per e-fold of gas density (held between 0.2 and
  2.6), and the octaves' gain rises by 0.04 per e-fold, finer where the gas is denser.
- **Opened where stars formed**: every gas particle that formed its star in the last 25 Myr empties a bubble
  of 20 pc times the square root of its age in Myr round where the star now is, fading with age, and piles a
  part of what it held on the rim.

## Way 3: both

The clouds of way 1 and the field of way 2 as the haze between them: 0.6 of its contrast, a first period of
375 pc, a lower gain, the same bubbles. The clouds' share of the dust follows the gas: 60 % at the median gas
density, 15 points more per e-fold of density, between 10 and 90 %. Thin gas is haze, dense gas is clouds:
with a fixed share the outer arms showed their clouds one by one.

## The sheets

On `assets/581-dust-clouds`, drawn with a look that has no glow (what Pierre asked to judge by, after the
baseline) unless said:

- `blind-<view>.jpg`, one a view: a real picture at the same kind of angle, today's engine at the same view
  (the baseline's still, or drawn for the spike's own three views), and the starlight alone, above A, B and C.
- `later-<view>.jpg`: A, B and C at 400.75 Myr above the same 19 Myr later.
- `glow.jpg`: the dust's own glow in red beside the film's look.
- `closeups.jpg`: crops at one pixel for one.

![The lane edge on](https://raw.githubusercontent.com/pierregc/sillage/assets/581-dust-clouds/blind-edge-near.jpg)

![From above, 7 kpc across](https://raw.githubusercontent.com/pierregc/sillage/assets/581-dust-clouds/blind-above-near.jpg)

![Inside an arm](https://raw.githubusercontent.com/pierregc/sillage/assets/581-dust-clouds/blind-inside-arm.jpg)

**The key**: A is the field (way 2), B the clouds (way 1), C both (way 3); drawn from seed 581.

One reading of the sheets, before Pierre's and not in its place:

- **Edge on**, the three give a lane with thickness, gaps, light leaking through and reddened rims, where
  today's engine draws a black strip. B (clouds) is the most ragged, separate dark clumps and a few stray
  dashes above the plane; A (field) the smoothest, a smoke; C between the two.
- **From above**, at the scale of the pair, the three are hard to tell apart on a sheet. At full size A reads
  as brushed strokes along the arms, B as grainy lanes, C as B softened.
- **Where the gas is thin** (the outer arm at a grazing angle, clearest with the glow), B's clouds show one by
  one, like sparks; A and C are a haze. That is why way 3 gives the thin gas to the haze and the dense gas to
  the clouds (its share of clouds follows the gas density).
- **From inside**, all three are a fog more than clouds: the near dust is soft, and the spike's starlight is
  milky by construction.
- **None has the crisp dark threads of Hubble's pictures** at one pixel for one: half of every clump is its
  own haze, and the field's finest octaves are cut where the slices are thick.

## The measures

### The figures of #579

`figures.py targets` adds the frames to `references/dust/targets.json` as picture `clouds-581`, side
`procedural`: for each way and each moment, three crops of the near view from above with its glow (read as the
references from above are, red less blue) and two stretches of the lane edge on with no glow (read in
absorption); and today's engine at the same two views. `measures.py --only clouds-,today-`, then `separate.py`.

| | from above | over every reference | edge on | over every reference |
| --- | --- | --- | --- | --- |
| the references | 0.78 to 2.69, median 1.64 | | 0.78 to 2.15, median 1.54 | |
| way 1, clouds | **2.00** (1.17 to 2.44) | 0 of 6 | **1.88** (1.31 to 2.13) | 0 of 4 |
| way 2, field | **3.41** (2.79 to 3.92) | 6 of 6 | **2.31** (1.48 to 7.35) | 2 of 4 |
| way 3, both | **2.38** (2.06 to 3.08) | 1 of 6 | **2.57** (0.98 to 7.23) | 3 of 4 |
| today's engine, same views | 2.52 (1.96 to 2.68) | 0 of 3 | 3.29 (1.24 to 5.33) | 1 of 2 |

Summaries (the power mean of |z| over the kept figures, median of the crops, their range in brackets). By
moment, 401 then 420 Myr: from above 2.00 and 2.01 (clouds), 3.42 and 3.41 (field), 2.41 and 2.35 (both); edge
on 2.11 and 1.50, 1.79 and 4.93, 2.57 and 4.11.

- **The clouds are not told from real dust**: no crop over the worst reference, from above or edge on, at
  either moment. Their leanings: a two-fold anisotropy stronger than the pictures' (`lattice` -3.0 from above,
  -2.2 edge on: the flow combs them along the arm), and too little fine power (`slope` +1.6 and, not kept edge
  on, +2.2), which the 3D figures say too.
- **The field is the most procedural, and what gives it away is its combing.** From above every crop is over
  every reference: `filaments` +4.3, `length` +4.2 and, not kept, `web` +4.6: long line-like ridges, the
  turbulence sheared by the flow it rides for up to 51 Myr; `slope` +2.9. Edge on, `repetition` +3.4, and +11.0
  on the crop where the lane crosses the bulge at 420 Myr; `slope` +7.5 (not kept): a lane smooth along its
  length whose strata echo one another. There the slices are 190 pc thick and the field is cut to its first
  octaves to stay affordable, which is part of it.
- **Both** takes after the clouds from above (2.38, one crop of six over the references) and after its haze edge
  on (`repetition` +3.8, three crops of four over).
- **Today's engine at the same near views**, for scale: from above 2.52, on the other side of the references
  (`slope` -4.3, `length` -2.7: grain and crumbs); edge on 3.29 (`phase` +3.8, `cascade` +3.0: a few dense
  streaks on a smooth strip).
- As #579 warned, a crop moves a summary by about 0.5 and the edge-on family keeps five figures only. The gap
  between the field and the clouds from above (1.4, no overlap between their crops) is outside that; the order
  of the three edge on is not.

### In three dimensions

`clouds.py cube` lays each way in boxes of NGC 2207's disk the size of the map of the Sun's surroundings
(1.6 x 1.6 x 0.6 kpc at 4 pc, sitting on the dust layer) and reads the figures of `tools/volume.py`:

| | slope | half | 90 % | clouds | c/a (median) | filaments | sheets | blobs | largest |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Edenhofer et al. 2024** | 2.83 | 0.036 | 0.19 | 353 | 0.40 | 0.42 | 0.20 | 0.37 | 0.49 |
| lognormal | 2.80 | 0.072 | 0.42 | 136 | 0.44 | 0.10 | 0.01 | 0.88 | 0.60 |
| way 1, clouds | 3.77 | 0.051 | 0.24 | 331 | 0.26 | 0.68 | 0.26 | 0.11 | 0.87 |
| way 2, field | 3.61 | 0.041 | 0.24 | 87 | 0.21 | 0.73 | 0.22 | 0.11 | 0.91 |
| way 3, both | 3.80 | 0.065 | 0.31 | 238 | 0.24 | 0.59 | 0.26 | 0.14 | 0.96 |

Medians of three boxes (6, 0), (0, 8) and (-7, -3) kpc from the centre in the disk's axes; the three boxes are
in `results.json`. `half` and `90 %` are the shares of the volume that hold half and 90 % of the dust, `clouds`
how many connected parts over the density that encloses half of it.

- **As concentrated as real dust, all three**: half the dust in 4 to 6.5 % of the volume (3.6 % in the real
  map, 7.2 % for a lognormal), 90 % in 24 to 31 % (19 % real, 42 % lognormal). Part of it is the layer itself:
  the boxes are 600 pc deep and the dust layer thinner.
- **The clouds have the real map's count** of dense parts (331 against 353); the field makes four times
  fewer, larger ones (87).
- **All three are too thin, too stringy and too connected.** Thickness against length 0.21 to 0.26 against
  0.40; 59 to 73 % of the dense dust in filaments against 42 % (which the map's own smearing overstates,
  [dust-references.md](dust-references.md)); 11 to 14 % in blobs against 37 %; the largest part holds 87 to
  96 % against 49 %. The flow's stretch and the thread-like sub-clumps overshoot: a cloud should be rounder at
  birth and its sub-clumps strewn wider across its axis.
- **Too little fine structure**: slopes of 3.6 to 3.8 against 2.83. At 4 pc a cell the hierarchy stops at
  clumps of about 5 pc, and half of every clump's mass is its own haze (`keep` 0.5); less haze would flatten
  the slope.

### Twenty million years apart

`clouds.py hold`. The clouds that live through both moments are the tracers: each is the same parcel of the
mean flow at 400.75 and at 419.76 Myr.

- **The look holds.** The `later-` sheets show each way at both moments, and the figures of #579 are the same
  at both from above (given by moment above); edge on they move with the crop.
- **Clouds are where the flow puts them.** 47 % of the clouds of 400.75 Myr are alive at 419.76 Myr and bear
  45 % of its dust. Carried back through the mean flow, a cloud of the second moment lands 2 pc from itself at
  the first (median; 23 pc at the 90th centile): nothing slides.
- **A field slides.** One of the field's two copies is the same at both moments (the one laid at frame 60,
  382 Myr). For the same matter, the field reads that copy's origin 34 pc apart at the two moments (median;
  177 pc at the 90th centile), where each point carried back by itself agrees to 2 and 43 pc. The backward
  map is read on the nearest anchor at each frame, and anchors are warm particles that are elsewhere at the
  next frame: the pattern creeps against the matter by a share of its own grain.
- **How much of the pattern is left**, on the near view from above: the two pictures' columns read at the
  tracers' own places and correlated band by band, less what another way's picture at the first moment shares
  with it (the gas alone).

  | | 7 to 29 pc | 29 to 117 pc | 117 to 467 pc |
  | --- | --- | --- | --- |
  | clouds | 0.06 (0.02) | 0.13 (0.10) | 0.52 (0.52) |
  | field | 0.03 (0.00) | 0.13 (-0.01) | 0.27 (0.26) |
  | both | 0.05 (0.02) | 0.17 (0.09) | 0.49 (0.46) |

  Correlation on the same matter over 19 Myr, and in brackets with another way's picture: 19 370 tracers.

  Above 117 pc the two moments share what the gas gives any way (the arms), and nothing more. Under it, what
  is the way's own is small: 0.03 to 0.04 for the clouds, 0.14 for the field at 29 to 117 pc. By their weights
  alone the clouds would keep 0.17 of their pattern over 19 Myr (half of them are replaced, and those that
  stay have gone from fading in to fading out) and the field 0.70 (one copy of two stays). For the clouds the
  rest is the flow's stretch, which moves a cloud's sub-clumps about its centre; their pattern is new every
  40 Myr or so, a cloud at a time, by the life they were given, and a longer life would keep more at the
  price of more stretch. The field keeps a fifth of what its weights promise: the copy that should have
  stayed has slid.

## What it costs

What each way read to draw a picture of 1920 x 1080 with 160 slices, at 400.75 Myr (`results.json`):

| view | clouds in view | Gaussians drawn | cells read a pixel | seconds | field: cells with dust a pixel | octaves a pixel | seconds |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `above`, Earth's view | 458 330 | 1.4 M | 295 | 5 | 36 | 185 | 14 |
| `grazing` | 208 543 | 6.3 M | 812 | 7 | 67 | 2 626 | 54 |
| `above-near` | 68 285 | 17.8 M | 3 144 | 25 | 120 | 5 320 | 62 |
| `edge-near` | 306 767 | 27.8 M | 3 008 | 43 | 101 | 3 698 | 95 |
| `inside` | 362 844 | 17.9 M | 2 485 | 30 | 139 | 6 796 | 126 |
| `inside-arm` | 174 714 | 62.8 M | 21 599 | 112 | 130 | 7 640 | 146 |

- **Clouds.** A cell read is one Gaussian at one slice of one pixel: a quadratic form and an exponential, about
  30 operations. So 10^4 operations a pixel from afar, 10^5 on the nearer views, 6 x 10^5 inside an arm, where
  near clumps and the haze of each of their parents cover the screen over many slices. The count of Gaussians is
  set by the pixel, not by the scene: three a cloud on Earth's view, 260 a cloud on the near view from above.
  An engine that lays a Gaussian over the pixels it covers and takes its column along the ray in closed form
  reads it once a pixel, not once a slice it crosses: several times fewer.
- **The field.** An octave is one gradient noise, eight hashes and about 100 operations: 2 x 10^4 operations a
  pixel from afar, 3 to 8 x 10^5 on every nearer view, whatever is in it. It also has to be read on a grid of
  the run (the gas density and where the matter came from), 11 numbers a cell here.
- **Both** costs the two.
- Seconds are on the M6's 12 cores shared with two other jobs; expanding the clouds' hierarchy runs on one core
  here (about 1.5 microseconds a Gaussian). `flow.py` prepares a moment in 30 s once the flow fields exist.

## How it stays attached to matter that a collision tears

- **No disk frame.** Nothing in the three ways knows a disk: no radius, no azimuth, no rotation curve, no
  pattern speed. A cloud is a gas particle's index, a birth frame and the mean flow's map since; the layer it
  is flat along is the local mid-plane of the gas about a kiloparsec round, and where that gas is a heap and
  not a sheet (the nuclei, the bridge) the settling goes and the cloud keeps the gas's own height. IC 2163's
  axes being 24 degrees off its visible disk ([dust-baseline.md](dust-baseline.md)) costs nothing here.
- **The flow is per galaxy.** The mean velocity round a point is read on gas of the same galaxy, so where the
  two disks interpenetrate each stream carries its own clouds through the other.
- **A cloud is carried forwards, once.** Its place at any frame is its birth place taken through the same
  steps, so two frames agree on it to 2 pc (median) and 23 pc (90th centile) over 19 Myr. A field's
  coordinates are found again backwards at every frame and disagree by 34 pc (median) and 177 pc (90th
  centile) for the same matter: at the take's noise (a mean velocity known to about 1.6 km/s) a pattern has
  to be carried, not looked up. A field kept in the engine would need its coordinates carried forwards on
  tracers, which is what the clouds already are.
- **Torn matter stretches a cloud up to the limit and then lets it die.** The stretch is held under 4 along
  any axis; a cloud lives 25 to 50 Myr and its successor is born on the particle where it then is, so dust
  reappears where the gas has gone within one life. What a tidal tail does to a cloud over 100 Myr was not
  drawn: at both moments the nuclei are 15 and 13 kpc apart and closing, the disks warped and bridged but
  still disks.

## For the engine

What #583 would take from this, if the pick is way 1:

- Per cloud at a drawn time: a centre, a 3 x 3 deformation, a weight, a seed. On the Mac `flow.py` builds a
  moment in 30 s once the flow fields exist (13 to 20 s a stored frame, 183 frames: under an hour for a whole
  take, once, a sidecar of about 17 MB a stored frame as written here). Clouds' centres and deformations at the
  stored frames can be kept the same way (473 000 clouds x 12 floats) and interpolated between frames, as
  particles are.
- The hierarchy is hashed from the seed and needs no storage. Its depth is set by the pixel, so the number of
  Gaussians drawn is bounded by the picture, not by the scene: 1.4 M on Earth's view, 6 to 28 M on the nearer
  ones and 63 M inside an arm at 1080p.
- If the pick is way 3, its haze is the part that slides: carry it on the clouds (below) before building a
  field in the engine.
- Gaussians laid in the volume of #582 in its own slanted axes, widened to half a cell (the traps above).
- Births are on stored frames here (a cloud is born at the frame nearest its birth), which is exact for the
  two moments drawn; a film needs the birth place between two stored frames, the particle's interpolated one.

## Not verified

- **Pierre's pick.** The sheets are made for it and it is not made.
- **A film.** Two moments 19 Myr apart say the look holds and the clouds are where the flow puts them; they do
  not show a frame every 0.1 Myr. A cloud's weight, place and stretch are continuous in time by construction;
  its birth place on a stored frame is not yet (above).
- **Disks torn apart.** Both moments are early in this take's encounter (the nuclei at 15 and 13 kpc, their
  least 9 kpc at 472 Myr, the merger from 600 Myr on). The mean flow is least sure where two streams cross and
  in thin tails (256 neighbours span kiloparsecs there), and neither was looked at closely.
- **The figures from above are read on the glow**, as the references are on Webb's red, and the spike's glow is
  the bare column: no young stars heat it (`glow_young` is 0).
- **The light is the spike's**, not the engine's: no palette, no nebulae, no point stars but the youngest.
  It is the same under the three ways.
- **Laws tuned by eye on a few views**, in an afternoon: sizes, the share of haze, the field's contrast. The
  3D figures say where they are still off (too thin, too stringy, too connected, too smooth).
- **A haze made of clouds.** Way 3's haze is a field, and a field slides. The clouds' own top-level haze
  (`keep`), raised where the gas is thin, would give the same softness from one mechanism; not tried.
- **CUDA, Metal, 4K**: nothing here ran on a GPU.
