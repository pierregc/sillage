# Young stars in the groups they were born in (#589)

Part of #578 (the inside of a galaxy), after #588 ([whole-sky.md](whole-sky.md)), #590
([star-field.md](star-field.md)) and #583 ([dust-clouds.md](dust-clouds.md)), whose mean flow it rides. Real
young stars are gathered at every scale: clusters of a few parsecs, associations of about a hundred, complexes of
a kiloparsec, strung along the gas they formed in, and they come apart in about a hundred million years
(Efremov and Elmegreen 1998, Grasha et al. 2017). Sillage had the two ends, clusters of a few parsecs inside one
particle (#405) and clumps of half a kiloparsec in the run (#570), and nothing between: from 10 to 500 pc a
particle's stars were spread evenly and neighbours knew nothing of each other. This note says what a flight's
`"starGroups": true` changes, what it gives on NGC 2207's western arm against ESO's photograph, on a dive and on
two stills 5 Myr apart, and what it costs. The sheets are on branch `assets/589-star-groups`.

**In short.**

- **One switch in a flight's `inside` block, off by default**, and a folder beside the take that
  `scripts/star-groups.sh` writes in seconds. Off, every frame is drawn as before, to the bit (a test holds it).
- **What moves is the whole young particle**: its place and its kernel, from copies of the positions and of the
  kernel lengths that every pass of the frame reads. Its glow, its point stars and the share between the two go
  together at every distance, so nothing slides, pops or changes scale as the camera comes in: on a 12 s dive at
  4K from 20 kpc to 250 pc of the densest young place of the arm, no frame changes more against the one before
  than without the groups (at most 1.05 times its neighbours' change, 1.05 without).
- **Against the photograph**, from inside the western arm with the real field of #590: the clustering of the
  bright blue stars in degree cells goes from -0.52 to -0.01 (ESO's +0.12), in four-degree cells from -0.80 to
  -0.64 (-0.40); the bright red stars' stays where it was (-0.47 to -0.45, ESO's -0.47) and so does the red
  glow's (-0.35 both).
- **5 Myr apart** the same groups stand where the flow took them, a little looser.
- **It costs** 4 to 6 ms a 4K frame: a copy of the positions and the kernels and one small pass, and the moment's
  groups worked out on the CPU when the take's time moves.

## Why the particles cannot show it

A gas particle of the run moves at tens of km/s against its neighbours: on NGC 2207's 8 M take two particles born
50 pc apart are 400 pc apart a few megayears later. The stars they stand for would not be: a real association
keeps its members within a hundred parsecs for tens of megayears. What holds together in the run is the gas's mean
flow, which `scripts/dust-clouds.sh` reads for the clouds (#583). So a young star is carried twice, by
`scripts/star-groups.sh`:

- its **anchor**: its birth place carried by the mean flow since its birth, with the flow's deformation since
  then, the place it is drawn round while it is young;
- its **groups**: at its birth it joins the complex, then the association, of a star born a little before it
  close by, or founds one. A founder gathers its members within a radius drawn log-normal round 400 pc for a
  complex and 100 pc for an association (spread 0.4 in log), for a span of birth times that grows with the size as
  Efremov and Elmegreen's ages grow with separation, 3.3 Myr times the separation in pc to the 0.33: 30 Myr for a
  complex, 19 for an association. The stars of one place born far apart in time are separate generations. Which
  group a star joins depends only on the stars born before it in the same span, so the same star gets the same
  groups whichever frames are written, and the same frame twice the same stars.

A group is born where the gas is dense enough to form stars, which is where the clouds of #583 are born too: a
nursery is a cloud with its stars, the youngest still inside it.

```bash
scripts/star-groups.sh <scene folder> --myr 395:410   # or --frames 63,64, --all
```

It writes `<scene folder>/groups/frame-NNNN.groups`, one a stored frame, each young star of the last 150 Myr in
72 bytes ([the bytes](#the-file), [the tool](prepare-a-take.md)). On NGC 2207 (8 M) frames 63 and 64 hold 59 457
young stars in 4 733 complexes and 38 441 associations. The flow is carried from the oldest birth it needs, some
200 Myr before the first frame asked (stored frame 32 at 204 Myr for frame 63 at 400 Myr), so a take needs its
stored frames from then on.

## How the engine draws them

`StarGroups` reads the folder and works out the moment: between two stored frames a star's anchor rides the cubic
through both places along the flow's velocity at both, and a star born between them is carried back from the
later one. For a star of age A (Myr), its drawn place is

- pulled from its anchor towards where its complex's founder stood at its birth, mapped by the flow's deformation
  since then, by `groupPull[0]` times exp(-A / `groupLife[0]`), then from there towards its association's by
  `groupPull[1]` times exp(-A / `groupLife[1]`);
- mixed with the particle's own place by exp(-A / `groupRide`): at birth it stands at its groups' place, after a
  few `groupRide` at its own;

and its kernel is `groupTight` times its own at birth, loosening back as 1 - (1 - `groupTight`) exp(-A /
`groupLoosen`). Over the last quarter of the ages written (112 to 150 Myr) all of it fades to nothing, so a star
leaving the file moves by nothing. `YoungGather` copies the frame's positions and kernel lengths and writes
the moved and tightened young particles into the copies, with `gatherDrawn` of `StarGroupsShaders`, shared text
the CUDA engine runs as well (#592); the frame's passes read the copies in place of
the particles' own, and nothing in the shaders changes. Every frame of a flight draws them so, from far as from
near: seen from outside the galaxy the moves are a few hundred parsecs and the picture is the same within a few
levels.

| field | default | what it does |
| --- | ---: | --- |
| `starGroups` | false | the switch: needs the take's `groups` folder; an export refuses a moment it does not hold |
| `groupPull` | [0.85, 0.8] | how far a young star is pulled at birth towards its complex's place, then its association's |
| `groupLife` | [60, 25] | the megayears over which each pull falls by e |
| `groupTight` | 0.15 | its kernel at birth against its own: its glow and its stars as tight |
| `groupLoosen` | 30 | the megayears over which the kernel loosens by e |
| `groupRide` | 60 | the megayears over which it leaves its groups' place for its own, by e |

The CUDA engine draws them as well, through the same gather (#592, [the CUDA engine](cuda-engine.md)).

## Against the photograph

The whole sky from inside NGC 2207's western arm at the frozen moment (400.75 Myr, galaxy 0, radius 10 kpc,
azimuth 285), drawn with `references/milky-way/tools/wholesky.py draw` and measured with `sky.py` against ESO's
panorama, `eso0932a` (tolerance in brackets):

| | field | + groups | ESO |
| --- | ---: | ---: | ---: |
| bright blue stars, 1 degree cells (0.1) | -0.520 | -0.012 | 0.117 |
| bright blue stars, 4 degree cells (0.1) | -0.803 | -0.642 | -0.398 |
| bright red stars, 1 degree cells (0.1) | -0.468 | -0.451 | -0.468 |
| red glow, 1 degree cells (0.30) | -0.346 | -0.352 | -0.081 |
| red glow, 4 degree cells | -0.496 | -0.513 | -0.222 |
| blue stars over the glow (0.1) | -0.260 | 0.108 | -0.007 |
| score | 3.03 | 1.81 | |

The visible look with the real field of #590. Under `stars.look.json` (the point stars alone) the blue stars' figure goes
from -0.68 to -0.24 and the red stars, without any clustering before, take a trace of it (-0.90, ESO's -0.47);
under the visible look without the real field, from +0.02 to +0.18, past the photograph by half a tolerance,
with the red stars from -0.57 to -0.45. The red glow, the faint red stars, does not move in any of the three.

The laws were chosen on this sky. Tighter at birth helps the degree cells most: `groupTight` 0.3 gave -0.13, 0.15
gives -0.01, 0.1 gives +0.01 but moves the red stars by two tolerances. Longer lives make it worse, not better
(`groupLife` [100, 40] and `groupRide` 90: -0.40), and so do shorter ones ([40, 15] and 40: -0.27): the stars
older than about 50 Myr have been carried far enough by the flow that their groups have spread with it. Stronger
pulls ([0.95, 0.9]) help the four-degree cells (-0.60) and cost the degree cells (-0.18). Neighbouring laws move
the red stars' figure by up to two tolerances (-0.45 at 0.15, -0.34 at 0.3, -0.27 at 0.1), so the choice is not
finer than that.

![The band from inside the arm, without and with the groups](https://raw.githubusercontent.com/pierregc/sillage/assets/589-star-groups/sky-band.jpg)

![Two places of the band at 1:1, without (above) and with](https://raw.githubusercontent.com/pierregc/sillage/assets/589-star-groups/sky-zoom.jpg)

## A dive, and two stills 5 Myr apart

`dive-plain` and `dive-groups`: 12 s at 30 frames a second in 4K, the frozen moment, from 20 kpc to 250 pc of the
densest place of the arm in young stars (127 born in the last 30 Myr within 500 pc), the real field on. Far out the
two differ by a level and a half in 255 on average; as the camera nears, the young light gathers into knots and
strings along the arm with darker gaps between them, the pink nebulae with it. Measured on the frames at 480 by
270: the mean brightness moves by at most 0.99 levels a frame (0.81 without), and no frame changes more than 1.05
times the frames around it (1.05 without). A 6 s clip with the take's time running from 400.5 to 406.5 Myr shows
the same: 1.08 at most, 1.09 without.

![The dive, without (left) and with the groups, at 0, 5, 8, 10 and 12 s](https://raw.githubusercontent.com/pierregc/sillage/assets/589-star-groups/dive.jpg)

The dive at 1080p, side by side: `dive-before-after.mp4` on the same branch.

The stills: 1.5 kpc from the young place, the camera carried with its stars, at 400.41 and 405.41 Myr. The same
groups stand in the same places, a little looser at the second; without the groups the young light is spread
evenly over the arm. The bright stars stay as many (7 537 against 7 670 brighter than 200 in 255).

![The stills, without (left) and with, 5 Myr apart (top and bottom)](https://raw.githubusercontent.com/pierregc/sillage/assets/589-star-groups/stills.jpg)

![The middle of the first still at 1:1, without (left) and with](https://raw.githubusercontent.com/pierregc/sillage/assets/589-star-groups/stills-crop.jpg)

## What a frame costs

On this Mac (Apple Silicon), 4K, 8 M particles: the dive 51.5 s without and 53.5 s with for 361 frames, 5.5 ms a frame;
the clip with time running 15.0 and 15.8 s for 181 frames, 4.4 ms a frame, the moment's 59 000 groups worked out
again each frame. The copies take 160 MB of GPU memory at 8 M particles.

## What is left

- **The share between glow and stars** is set by the kernel's size on the screen, so a young particle drawn tight
  goes over to its stars a little later as the camera comes in. It does so smoothly; the bright stars are as many.
- **The calm take** has four stored frames (299.5 to 329.9 Myr): its groups can carry the stars born since
  299.5 Myr only.
- **The open clusters of #591** are to come from the tightest of these groups.

## The file

`groups/frame-NNNN.groups` is little endian: a header of 32 bytes, then a record of 72 bytes for each star formed
in the last `--oldest` Myr at the stored frame, sorted by particle (`GroupRecord` in `tools/records.h`).

The header: `SILLAGEG`, version 1 (uint32), the count (uint32), the stored frame (uint32), its time (float32, time
units of the take), megayears to a time unit (float32), and the oldest age kept (float32, Myr).

| field | type | what |
| --- | --- | --- |
| anchor | 3 float32 | kpc, its birth place carried by the mean flow to the frame |
| velocity | 3 float32 | the mean flow there, kpc a time unit of the take |
| deformation | 9 float16 | the flow's map since its birth, row by row, its stretches held within 4 |
| complex | 3 float16 | kpc, its complex's founder against its birth place, where it was born; 0 for a founder |
| association | 3 float16 | kpc, the same for its association |
| formed | float32 | its formation, time units of the take |
| particle | uint32 | |
| founders | 2 uint32 | the particles that founded its complex and its association |
| galaxy | uint8 | |
| founder | uint8 | 1 if it founded its complex, 2 its association, 3 both |
