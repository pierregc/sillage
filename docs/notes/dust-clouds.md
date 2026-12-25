# Dust clouds born on the gas, drawn by the engine (#583)

Part of #577 (dust in volume). The [cloud spike](dust-clouds-spike.md) (#581) tried three ways to
make dust with depth off the engine and Pierre picked the third: clouds born on the gas for the
shapes, a haze between them. This is that way in the engine, drawn into the
[volume along the view](dust-volume.md) of #582. Behind `look.dustClouds`, 0 by default: a look
that does not ask for it draws the same bytes as before (checked on two 4K stills of
`ngc2207-webb-lanes` and of `lanes-volume`, main against this branch). Metal and CUDA
(#586, [the port](cuda-engine.md#the-dust-in-volume-586)).

## What is drawn, and from which numbers of the run

Nothing is a tile or a baked pattern. Every cloud is one gas particle of the take, and everything
about it is read from the run or drawn from a seed that particle keeps.

`scripts/dust-clouds.sh <scene> --myr a:b | --frames 63,64 | --all` reads the take's stored
frames and writes `<scene>/clouds/frame-NNNN.clouds`, one record a cloud a stored frame
([the bytes](#the-file), [the tool](prepare-a-take.md)):

| of a cloud | from the run |
| --- | --- |
| which gas bears one | one gas particle in 3, the same ones at every frame |
| its place | the particle's place at the stored frame nearest its birth, carried to this frame along the gas's mean flow (one gas particle in 8 as anchors, 256 neighbours), then settled 0.4 of the way to the gas's mid-plane (1024 anchors) |
| its velocity | the mean flow there, which carries it between two stored frames |
| its shape | the flow's deformation since its birth (stretch tamed to 4), so a cloud in an arm is sheared along it |
| its plane | the normal of the gas's mid-plane there |
| its amount | the gas density over the median, to the power `dense` (0.6), and how much the flow gathered it (at most 4) |
| how much it glows for its dust | the same density, up to the median: dust glows where stars heat it, not in a tidal tail |
| its age | born at a moment drawn from its particle, for 25 to 50 Myr, weight sin² of its age: no cloud pops in or out |
| whether it glows as an HII region | the young stars (under 25 Myr) within 80 pc of it |
| how high it stands | one cloud in 5 keeps a share of its gas's own height: the dust above a lane |

The engine (`DustClouds.swift`, portable) reads the two stored frames round a moment and carries
each cloud between them along its velocity (a cubic through both places and both velocities). A
cloud is the same one at every moment: its seed is its particle and its life's count, so its
clumps are too.

A cloud is drawn as a hierarchy the vertex shader walks from that seed: a wide faint haze, then
clumps of 4 sub-clumps a level, half the size each time, down to the level where a clump is 1.2
pixels long (6 levels at most; a frame draws at most 48 million clumps, past which every cloud
stops a level earlier). Mass follows a power law (1.8 over a range of 55), size goes as 30 pc
times mass^0.4. The clumps' share of a cloud's dust is 0.7 at the median density and rises with
it, between 0.25 and 0.9: thin gas is haze, dense gas is clouds.

Each clump is a Gaussian ellipsoid, and its column from the eye along a pixel's ray is a closed
form (an error function), so a clump is exact from any distance, from the side and from inside.
A clump the eye stands in thins round it (from 3 of its spreads down to 1.5) instead of filling
the frame.

The clumps go where the web went:

- into the frame's dust target, which keeps the amount, in place of the lace, the clumps and the
  spurs of the [dust web](dust-web.md). `FramePlan` has a `clouds` pass and no web pass when the
  volume and the clouds are both on. A look without the volume keeps its web;
- into the volume, as points, which keeps the order: a star is dimmed by the clouds in front of
  it only;
- the red glow of the Webb looks (`dustGlow`) is emitted by the same clumps, dimmed by the dust in
  front of them read in the volume (`dustVolumeGlow`): the glow and the dark dust are one matter
  at one depth. Clumps lit by young stars add the HII regions' colour (`nebulaWeb`).

`clouds/laws.json` in the scene, if present, changes laws by name for a trial (`keep`, `dense`,
`strain`, `most`...); a name that is no law is refused. The defaults are the ones the frames
below were drawn with.

## A correction after the first frames

Under the film's look (`lanes-clouds`) the first frames showed three faults.

- **A straight red line across the edge-on view.** It is the tidal tail of IC 2163, which is
  straight and seen along its sheet from there. Its gas is thin (a twentieth of the median
  density) but each of its clouds bore a third of a disk cloud's dust (`dense` 0.35) and glowed
  as much for it, and settling drew them onto one sheet. No cloud was stretched or misplaced.
  `dense` is 0.6 now and the glow follows the density too (`glowDense` 1, up to the median): the
  tail is as faint as the web drew it.
- **Too much glow, and a red wall from inside a disk.** `dustGlow` 0.14 to 0.10, `dustVolumeGlow`
  back to 0.3, and a clump glows nothing within 0.75 kpc of the eye and whole from 6 kpc
  (`glowFar`): from inside, the dark dust is what shows and the glow is the far side's.
- **Arms as smooth concentric bands.** Not solved. One cloud in 33 is now a complex (`giants`
  0.03): six times the size, fifty times the dust, 2.2 times longer than wide along a direction
  of its own, with the usual hierarchy of sub-clumps inside. They fringe the arms with short
  spurs and bring the first box of the measure from above back near the range, but the arms still
  read as bands: the take's gas itself lies in smooth narrow ridges, and clouds that hold to the
  matter inherit them. The web's lace was a procedural pattern. Laying that pattern over the
  clouds as a modulation, held to the matter, is the next thing to try.

After it, at `dustGlow` 0.10 the measures from above are 2.34, 2.81, 2.89 (two boxes just past
the references' 2.69); at 0.14 they are 1.95, 2.10, 2.62, all inside, with a redder frame. Edge
on: 0.82 and 1.12. The complexes cost: under the film's look a 4K frame takes 0.8 to 1.0 s from
outside, 3.6 s over an arm at 0.3 kpc and 14.8 s inside IC 2163 (4.0 s at 1080p). The tables
below are the first frames'.

## A last pass: lace, hue, bubbles, lighter cores

The corrected frames were dark and of one red, with two black bands round each core.

- **A lace carried by the matter.** `dust-clouds.sh` draws a lace (the zero sheets of a smooth
  random field at 2.4, 1.0 and 0.4 kpc) where each cloud's particle stood at one earlier stored
  frame (`--lace-from`, 8 frames before the first by default) and stores it with the cloud; the
  shear winds it since. 85 % of a cloud's dust follows it (`lace`). The arms are mottled and
  broken where they were even; they are still bands. One reference frame serves a few stored
  frames only: a film needs two references cross-faded, which is not built.
- **Hue.** A clump's glow goes from the look's red towards pink and brightens with its gas's
  density and a draw of its own. `dustGlow` is back to 0.14.
- **Bubbles.** A cloud wholly lit by young stars loses 70 % of its dust and shines blue-white
  through less of the dust in front. In this take the young stars are almost all in the two inner
  arms and the cores, so the bubbles are there and not strewn along the arms as in the picture.
  Taken out again before merging (`cleared` 0, no blue-white): the bubbles are #585's, after #589
  has gathered the young stars where the picture has them.
- **Cores.** A cloud's dust stops rising with density at 1.5 times the median (`denseMost`): the
  black bands round the cores are gone.
- The complexes are off (`giants` 0): they cost three times the frame from inside for little.

Measures after it: above 1.68, 1.96, 2.95 (references to 2.69), edge on 1.21, 2.33 (to 2.15): one
box of each a little past the range. Cost under the film's look: 4K 0.6 to 0.8 s from outside,
1.1 s over an arm, 11 s inside IC 2163 (5 s under the visible look); 1080p 0.25 to 0.4 s and 5 s.

## Clouds that hold their dust from one stored frame to the next

In a film where time runs the red clouds flickered: some brightened, dimmed or vanished in a few
frames. A cloud's `gather` and `density` are read on its 32 nearest gas particles at each stored
frame (2.9 Myr), so they carry the noise of a count of 32, and the engine ran in a straight line
from one draw of that noise to the next.

The engine now takes both, for each stored frame, as their mean over the stored frames within 7 Myr
of it that hold the same cloud: five frames of a take stored every 2.9 Myr, more of one stored more
often (`steady` in `laws.json`, the whole width, 14 Myr; 0 is each frame's own).
Nothing else is averaged: a cloud's place, shape, life and young stars are as they were, and so are
the fades. The files are unchanged and need no rewriting. It is in `DustClouds.swift`, which Metal
and CUDA share. The stored frames at both ends of the folder have fewer to average, so prepare 7 Myr
more at each end of a film.

Measured on a 120 000 particle run of the NGC 2207 scene (without sticky gas, 22 stored frames 2.8 Myr
apart, 6 200 clouds), what `gather` and `density` make of a cloud's dust, from one stored frame to the
next:

| | rms change (ln) | doubled or halved | mean | spread between clouds (ln) |
| --- | --- | --- | --- | --- |
| each frame's own | 0.205 | 1.33 % | 1.026 | 1.049 |
| over 14 Myr | 0.070 | 0.01 % | 1.025 | 1.034 |

The change is a third of what it was and the clouds differ from one another as before: a still keeps its
look (21 frames at 640x360 on the CPU target, before and after: same mean level, 0.23 levels apart on
average). The noise is larger on a full take, where 32 neighbours are closer and change
faster: on the 2 M take of #585 a cloud's gas moved by 20 % in the median and 8 % of them doubled or halved.

What is left is the clouds' own lives. They fade in and out over 25 to 50 Myr, which at 10 Myr a second is
a few seconds, and the birth envelopes of #585 form in 9 Myr, under one second. That is the flight's pace
to set, about 3 Myr a second, not this average's.

## Amounts

`dustClouds` is the dust the clouds carry for the same gas as the web's `dustStrength` scales:
1 is the spike's amount. The two baseline looks (`references/ngc2207/baseline/lanes-clouds` and
`visible-clouds`, `dustStrength` 0.34) take 2.5; the Webb look's `dustGlow` goes from 0.27 to 0.14
and `dustVolumeGlow` from 0.3 to 0.12, the clumps being denser than the web's lace. With
`dustStrength` 1 (the "dust times 3" look of the sheet) `dustClouds` 1 is enough: at 2.5 the view
from inside IC 2163 is black above the plane.

## What the frames show

NGC 2207's 8 M take at 400.75 Myr, six views of the baseline, 4K, beside the volume alone (#582)
with the star field (#590). The sheet and every still are on the branch `assets/583-dust-clouds`.

- From above the lanes are darker and follow the arms further out than the web's did. The pink
  HII regions the web strewed along every arm are not there: the clumps lit by young stars glow
  as a few orange streaks on the two inner arms. One trial of brighter, fewer lit clumps made
  them worse; the law is left faint and the question open (see below).
- Edge on, each disk has a lane with a ragged edge and wisps above it.
- At the grazing view of the film's 1:40 the arm has relief: dark clouds in front of lit ones.
- From inside IC 2163 there is a dark band with clouds at several distances and the bulge's light
  behind it, where the volume alone showed dots of one size.

The measures of #579 at the spike's two near views (`engine-583-*` in `references/dust/targets.json`;
distance to the references, their own range first):

| view | references | the web today | the clouds |
| --- | --- | --- | --- |
| above (glow), 3 boxes | 0.78 to 2.69 | 1.96, 2.52, 2.68 | 1.91, 2.02, 2.46 |
| edge on (dark), 2 boxes | 0.78 to 2.15 | 1.24, 5.33 | 1.06, 2.14 |

All five boxes fall inside the references' range. From above the gain over the web is small and
the same two figures stay low (`length`, `slope`: filaments shorter and a spectrum flatter than
Webb's).

Two stills 5 Myr apart (400.75 and 405.75, both between stored frames 63 and 64) show the same
clouds, moved with the arms.

## Cost

M6 Max, the six views of the sheet, milliseconds a frame (the views from inside are drawn twice,
`subframes` 2):

| | Earth | NGC 2207 edge | IC 2163 edge | 1:40 | arm at 0.3 kpc | inside IC 2163 |
| --- | --- | --- | --- | --- | --- | --- |
| 1080p, volume alone | 210 | 319 | 199 | 113 | 119 | 525 |
| 1080p, clouds | 311 | 307 | 320 | 210 | 284 | 2268 |
| 4K, volume alone | 410 | 453 | 412 | 241 | 238 | 1038 |
| 4K, clouds | 666 | 644 | 586 | 721 | 1041 | 5094 |
| clumps, millions | 10 | 10 | 10 | 32 | 42 | 39 |

Peak memory of a 4K export with the clouds: 4.9 GB (2.8 GB resident). The sidecar is 34 MB a
stored frame (474 000 clouds), written in seconds ([the tool](prepare-a-take.md)).

## What is left

- From inside a disk a frame costs 2 to 5 s, 11 s at the spike's view inside an arm: large near
  clumps cover many pixels. A film through a disk needs this brought down (a coarser target for
  wide faint clumps, or fewer levels near the eye).
- The HII regions along the arms (above).
- Only frames 63 and 64 of the NGC 2207 take have clouds; a film needs `--all`.

## The file

`clouds/frame-NNNN.clouds` is little endian: a header of 32 bytes, then a record of 72 bytes for each
cloud alive at the stored frame, sorted by particle (`CloudRecord` in `tools/records.h`).

The header: `SILLAGEC`, version 1 (uint32), the count (uint32), the stored frame (uint32), its time
(float32, time units of the take), megayears to a time unit (float32), and how many gas particles there
are to one that bears a cloud (uint32).

| field | type | what |
| --- | --- | --- |
| centre | 3 float32 | kpc, drawn 0.6 of the way to the gas layer's mid-plane where the gas is a sheet: a take's gas layer is several times thicker than a dust lane |
| velocity | 3 float32 | the mean flow there, kpc a time unit of the take |
| deformation | 9 float16 | the flow's map since birth, row by row, its stretches held within 4 |
| normal | 3 float16 | the gas layer's normal there, on the side the gas spins about |
| gather | float16 | the dust it bears against the mean: the gas density at it over a kiloparsec round |
| density | float16 | the logarithm of the gas density at it over the median |
| birth, life | 2 float32 | time units of the take |
| particle | uint32 | the gas particle that bears it |
| cycle | uint16 | which of that particle's clouds it is |
| lit | float16 | the young stars round it: each gas particle of its galaxy that formed its star in the last 25 Myr, less with its age (5 Myr) and its distance (80 pc) |
| rise | float16 | kpc along the normal that settling took from it: its gas's own height, less its own |
| galaxy | uint8 | |
| lace | uint8 | 1 to 255: a lace drawn where its particle stood at the stored frame `--lace-from` and carried by the matter since; 0 for none |
