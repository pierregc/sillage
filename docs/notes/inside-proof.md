# The proof: the inside of a galaxy with everything on (#593)

The last ticket of #578 (the inside of a galaxy). The ten whole skies of #588 drawn again with everything
the epic and #577 added, beside Gaia's map and ESO's panorama, with #587's figures before and after; a dive
into NGC 2207's disk in 4K with a legend on screen; and, as the epic's note, what still gives the drawing
away, each as a ticket or as a limit Sillage keeps. #584 (dust that holds while time runs) is still open:
the proof is drawn with what exists and says what that leaves. The pictures are on branch
`assets/593-proof`.

**In short.**

- **The skies move towards Gaia's where the epic aimed**: the band's light, width and dark clouds, the stars'
  range of brightness and the plane's colour, on four places of five. `calm-inner` and `ngc2207-arm`, the two
  skies #588 said to read first, now show a dusty band with clouds at every scale over a field of stars of
  every brightness, at about the photograph's level.
- **The clouds of #583 break a whole sky from inside an arm.** On `calm-arm` they hide the band and the six
  faces disagree, so the cube shows: the clouds are laid along each view, and from inside a cloudy arm the
  nearest ones cover what lies beyond. The dust's volume alone (#582) does neither: #608.
- **The dive**: 86 s, from 48 kpc down into the western arm, along it among its young groups and past an open
  cluster, up to a globular cluster and over it until the arm lies behind it, then thirty seconds with time
  running, the camera carried round the disk with the arm's own matter. Words on screen say what is simulated
  and what is drawn from it (`cues`, new in an overlay file). Judged on its 22 keys in 4K under the film's
  look; the film itself waits for the end of #577 and #578.
- **What gives the drawing away**, in the order the eye finds it, is at the end, each with its ticket.

## The skies

```sh
SKY_LOOKS=-proof references/milky-way/inside/draw.sh <calm> <NGC 2207> <out> \
  --inside '{"starField": true, "starGroups": true, "globulars": 300, "openClusters": 0.5}'
```

`visible-proof` and `stars-proof` are #588's two looks with the dust's volume and its clouds (`dustVolume`
128, `dustClouds` 2.5, `dustVolumeGlow` 0.12, as #583 left them); the inside block turns on the point stars
of #590, the young groups of #589 and the clusters of #591. Both scenes need their groups and clouds
written first (`scripts/star-groups.py`, `scripts/dust-clouds.py`). A sky takes about two and a half minutes
of GPU on an M-series Mac, ten in 25 minutes; `SKY_RESUME=1` keeps the skies a stopped run finished.

![The skies beside Gaia's and ESO's](https://raw.githubusercontent.com/pierregc/sillage/assets/593-proof/sheet.jpg)

![The centre, 120 by 40 degrees](https://raw.githubusercontent.com/pierregc/sillage/assets/593-proof/sheet-centre.jpg)

**By eye.** `calm-inner` reads as the Milky Way's band: a wide brown-gold band broken by dark clouds of every
size, its centre dimmed, over a field of stars from a few bright ones to sand. `calm-between` and
`calm-third` show the far disk as a thin band with its bulge, dusty and cut by a dark lane, under a sky of
stars. `ngc2207-arm` keeps the collision's warped band and IC 2163 under it, now dusty, with pink HII regions
and blue groups in the arm round the eye. `calm-arm` is broken (below).

**By the figures** (`wholesky.py figures`; the mean |z| of each cause's figures, #588 then now; lower is
nearer the references):

| sky (visible) | score | dust (#577) | young groups (#589) | brightness (#590) | colour (#590) | place and exposure |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| calm-inner | 4.52 -> 4.65 | 1.88 -> 1.08 | 3.42 -> 6.05 | 2.56 -> 1.64 | 2.79 -> 1.58 | 0.54 -> 1.57 |
| calm-arm | 5.01 -> 22.61 | 2.10 -> 8.61 | 5.27 -> 16.44 | 1.58 -> 6.15 | 2.48 -> 0.52 | 0.03 -> 1.54 |
| calm-between | 6.24 -> 6.45 | 1.54 -> 1.79 | 7.57 -> 9.01 | 1.25 -> 1.79 | 4.16 -> 0.83 | 0.23 -> 0.70 |
| calm-third | 7.69 -> 4.58 | 1.58 -> 2.17 | 11.87 -> 6.88 | 1.55 -> 0.94 | 2.87 -> 0.70 | 0.09 -> 0.43 |
| ngc2207-arm | 4.41 -> 4.65 | 1.20 -> 0.87 | 1.93 -> 7.44 | 2.18 -> 0.78 | 3.56 -> 0.81 | 0.90 -> 0.41 |

| figure | calm-inner | ngc2207-arm | ESO, Gaia |
| --- | ---: | ---: | ---: |
| `band_level` | 0.661 -> 0.198 | 0.321 -> 0.200 | 0.227, 0.531 |
| `band_width_inner` (degrees) | 3.3 -> 8.8 | 12.0 -> 7.2 | 7.0, 10.0 |
| `dark_share` | 0.027 -> 0.510 | 0.074 -> 0.293 | 0.300, 0.075 |
| `dark_size` | -0.59 -> 2.36 | -0.20 -> 1.52 | 2.00, 1.16 |
| `colour_plane` | 1.28 -> 0.64 | 1.41 -> 0.40 | 0.05, 0.39 |
| `colour_spread` | 1.05 -> 0.72 | 1.33 -> 0.81 | 0.42 |
| `star_span` | 0.61 -> 0.68 | 0.59 -> 0.93 | 1.00 |
| `top100_share` | 0.0002 -> 0.0040 | 0.0005 -> 0.0050 | 0.0032 |
| `point_share` | 0.027 -> 0.273 | 0.065 -> 0.210 | 0.170 |
| `cluster_blue_4` | -0.47 -> -0.74 | -0.47 -> -1.29 | -0.40 |
| `blue_over_glow` | 0.04 -> -1.00 | 0.41 -> -0.55 | -0.01 |

- **Dust, brightness and colour close** on every sky but `calm-arm`: the band falls from twice the
  photograph's light to its level, widens towards the centre to between ESO's and Gaia's width, and breaks
  into dark clouds of the right sizes (on `calm-inner` too many: half the band against ESO's third); the
  brightest hundred stars carry their share and the plane's colour is within the references' range.
- **The scores barely move** because a score follows its worst figures, and those are now the young stars'
  clustering: `cluster_blue_4` and `blue_over_glow` go the wrong way on every sky. #590's note found the same
  figures swinging by several tolerances between settings that change nothing in how stars group; here the
  field's evenly spread bright stars and the clouds over the groups both lower them. They rank, they do not
  judge; by eye the groups read in the arm (`ngc2207-arm`, and the dive below).

## The clouds break a sky from inside an arm

On `calm-arm` the band is gone: the sky is dark but for a square of sand towards the centre, and the faces of
the cube show as squares of another brightness, with pink regions cut at their edges (`seams` 0.21 as drawn,
#588's 0.09; on the stars look 0.95 against 0.16). Drawn again at 720 pixels a face with one part off at a
time:

| `calm-arm`, visible | seams as drawn | the band |
| --- | ---: | --- |
| #588's look, everything of the inside block | 0.11 | clear, thin, a dust lane |
| the volume and the clouds, nothing else | 0.54 | hidden, faces show |
| the volume without the clouds | 0.12 | clear, wide, orange |
| everything | 0.27 | hidden, faces show |

![calm-arm with one part off at a time](https://raw.githubusercontent.com/pierregc/sillage/assets/593-proof/diag.jpg)

The volume alone holds across the faces; the clouds do not. Each view chooses which clouds it draws and how
deep (`DustClouds.view`: the clouds in its frustum, each down to the level where a clump is a few pixels
long, but none deeper than the level at which the frame stays under 48 million clumps), so two faces that see
the same clouds through their edges can draw them at different depths, and the face towards the arm's densest
part draws its nearest clouds coarser. From inside a cloudy arm the nearest clouds then cover the far disk in
every direction near the plane. **#608** (new): clouds the same from every view, and a sky from inside an
arm that is not walled in by its nearest clouds.

`visible-volume` and `stars-volume` are the proof's looks without the clouds, for a whole sky until then:
`SKY_LOOKS=-volume`. `calm-arm` drawn so, with everything of the inside block, has `seams` 0.08 and its band
back, thin and dusty with its bulge.

## The dive

```sh
uv run references/ngc2207/proof/make_dive.py <NGC 2207>/flights
uv run --with numpy --with scipy scripts/star-groups.py <NGC 2207> --frames 63,64,65,66,67,68
uv run --with numpy --with scipy scripts/dust-clouds.py <NGC 2207> --frames 63,64,65,66,67,68
sillage-render export <NGC 2207> --look references/ngc2207/baseline/lanes-clouds.look.json \
  --flight <NGC 2207>/flights/dive.flight.json --overlay <NGC 2207>/flights/dive.overlay.json \
  --preset 4k --fps 30 --codec hevc     # or --flight-keys <dir> --width 3840 --height 2160
```

The 8 M take of NGC 2207 at the film's frozen moment, 400.75 Myr, with everything of #577 and #578 on.
`make_dive.py` writes the flight and its overlay from the places it names, worked out once on the take: the
western arm where #589's dive ended, its plane and its direction there, its largest open cluster and a
globular cluster 2.3 kpc over it.

| seconds | where |
| --- | --- |
| 0 to 13 | from 48 kpc, both galaxies in view, down onto the western arm to 1.6 kpc over it, paced by the nearness of the matter |
| 13 to 21 | down through the arm's dust into its plane |
| 21 to 30 | along the arm among its young groups, past its largest open cluster 25 pc to the side at 24 s |
| 30 to 45 | up out of the plane still looking down the arm, then up to the globular, slowing as it nears |
| 45 to 56 | a quarter turn round the globular at 450 pc, the aim held on it, until the arm lies behind it |
| 56 to 86 | time runs from 400.75 to 430.75 Myr, a million years a second, the camera carried with the arm |

![The dive's 22 keys under the film's look](https://raw.githubusercontent.com/pierregc/sillage/assets/593-proof/dive/sheet.jpg)

- **The look** is the film's with the clouds (`baseline/lanes-clouds`), and the inside block the
  film's (`flights/film.flight.json`: the near field, the glow's haze, 24 stars a particle, two renders
  a frame) with the point stars, the young groups and the clusters on, as the ticket asks: everything on,
  nothing retouched for the dive.
- **Every key gives the arm's normal as its up.** A flight eases an up only between two keys that both give
  one, and a key without one has the previous key's roll, 0 by default: the first draft turned its horizon in
  one frame at 18 s, the first key with an up.
- **The camera rides the arm while time runs.** The disk's axes keep their direction as the matter turns,
  so a camera held in them watches the arm stream past at 180 km/s, 5 kpc in thirty seconds. The keys of
  the last thirty seconds turn about the disk's spin at the arm's own angular speed (0.84 degrees a Myr at
  12.4 kpc, measured on stored frames 63 and 64), and the arm and its groups stay in view as they drift.
- **The globular is passed at 450 pc.** Nearer than about 300 pc its stars thin out over the whole frame and
  it no longer reads as a ball (#609).
- **Checked on a continuous draft** (960 by 540, under the visible look before the film's was taken back):
  `references/ngc2207/baseline/steadiness.py` found one pop, the horizon's turn at 18 s (2.3 times the
  change of the frames round it), since mended. The four stored frames that time crosses (at 62, 68.3, 74.7
  and 81 s) change nothing the eye or the figure sees: the groups and clouds of stored frames 63 to 68 cover
  the run.
- **Cost**, a 4K frame on an M-series Mac under the film's look: 1 s from afar, 4 s at 1.6 kpc over the
  arm, 26 to 57 s inside it, 2.5 to 3 s over it from the globular, near nothing on the halo's black. About
  8 hours for the 2,581 frames. A flight drawn in pieces (`--start`, `--duration`) now wears in each the
  words the whole video wears there, so the film can be drawn a piece at a time and joined.

**Pierre's review, 2026-12-20.** The dive is judged on its 22 keys in 4K (`dive/` on `assets/593-proof`,
`make_dive.py`'s keys drawn with `--flight-keys`); the 4K film is drawn once #577 and #578 are done, since
the tickets below change what it would show. His first look, on the first 16 seconds of a draft under the
visible look, gave three of the rows below: the colour off the target's reds (the visible look, since put
back to the film's), the round red regions, and the particles seen one by one at a few kiloparsecs.

## The legend

An overlay file may now carry `cues`: words at given seconds of the video, in the title's place, faded in,
held `seconds` (2.8 by default) and faded out, with an optional subtitle (`docs/reference.md`, Overlay). A
story's caption waits for a cue or goes, as it waits for the title; two cues that overlap are both drawn and
say so in the log. The dive's nine cues say what is simulated (gravity, where the matter goes, when its
stars form) and what is drawn from it (the clouds on the gas, the stars inside each particle, the groups and
the clusters), each when the picture shows it.

## What gives the drawing away

In the order the eye finds it, in the dive and then in the skies. Each is a ticket, or a limit Sillage
keeps and why.

| what | where | ticket |
| --- | --- | --- |
| The arm's dust from afar is smooth bands, not the photograph's lace | dive, 0 to 13 s | #604 |
| Between the arms, a few kiloparsecs out, the disk's light breaks into soft spots, one a particle | dive, 4 to 13 s | #610 (new) |
| The HII regions are streaks along the gas's flow from inside the arm, discs when drawn round: neither reads as the photograph's glowing clouds, and the young stars sit among them rather than in cavities they cleared | dive, 18 to 30 s; the skies' nadir | #585 |
| The globular is a faint ball of sand with no bright core and no giants: against the red arm it nearly vanishes, and nearer than 300 pc it melts into the frame | dive, 36 to 56 s | #609 (new) |
| The clouds differ from one view to the next: a whole sky from inside an arm shows its cube and loses its band | `calm-arm`, `ngc2207-arm` | #608 (new) |
| Time runs for thirty million years on the stored frames written for it; through a passage or a merger the clouds are not tried | dive, 56 to 86 s | #584 |
| The clouds are drawn on the Mac only, so the film cannot be drawn on a rented GPU, and Linux draws no words | | #586, `docs/notes/overlay.md` |

Kept as limits:

- **The young stars' clustering figures go the wrong way** on every sky (`cluster_blue_4`,
  `blue_over_glow`). #590's note found them swinging by several tolerances between settings that change
  nothing in how stars group; by eye the groups read. They rank, they do not judge.
- **Looking up from the disk the sky is black** but for faint stars and the globular, for ten seconds of the
  dive (35 to 46 s). A galaxy's halo is that dark; the dive keeps it to say where the globular stands.
