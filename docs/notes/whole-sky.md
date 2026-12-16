# The whole sky from inside a Sillage galaxy, beside Gaia's (#588)

Part of #578 (the inside of a galaxy), after #587 ([milky-way-reference.md](milky-way-reference.md)), which
gave the reference and the figures. This note says how Sillage now draws the whole sky from a place inside a
take, where the eye was put, what the skies show beside Gaia's map and ESO's panorama, read by eye and by the
figures of #587, and what follows for the order of the tickets. The tools are in `references/milky-way/`
([README](../../references/milky-way/README.md)); the ten skies with their places and the sheets are on branch
`assets/588-whole-sky`.

**In short.**

- **One command draws a whole sky** from any place in a take: `wholesky.py draw`. The renderer draws six
  square views from the eye as one flight with time frozen, as it is, with no shader change; the faces are
  stitched off the engine into the projection of Gaia's maps. Six faces at 2160 pixels take 2 to 4 seconds of
  GPU, the stitch about ten seconds on the CPU; the same command gives the same sky to the bit.
- **Five places, two looks, ten skies.** A calm spiral at 8 M (NGC 2207's disk alone, 330 Myr after it was laid
  down) at the Sun's radius for its size, in an arm, between two and on the edge of a third; the same disk at
  the Milky Way's own 8.2 kpc; and NGC 2207 at the film's frozen moment, in its western arm. Each in visible
  light with no glow and as Gaia counts, stars only. The two looks agree on the band, the stars and the
  plane's colour: the nebulae and the bloom carry little of the sky's light, and change only its colours off
  the plane.
- **What the eye sees first**, in order: the whole sky is one orange; the dust is a single thin orange stripe
  along the plane, not clouds; the band is a thin, even rule with the bulge standing clear of it; the stars are
  sand, one size, one brightness, evenly strewn; the young stars do not gather; near an arm, pink discs float
  in the sky. The collision reads: NGC 2207's sky has a warped band and IC 2163 hanging under its centre.
- **The figures agree**: the plane's colour is 5 to 7 tolerances too red, the bright stars' colours spread three
  times too wide, the bright blue stars are 7 to 11 tolerances too even, the band towards the centre is 3
  degrees wide against 7 to 10. Scores 4.4 to 8.9, where the two references stand 1.8 apart.
- **The dust in volume (#577) should close about a third of the gap by itself**: by the eye, two of the six
  faults (the clouds, the band and its bulge) and half of a third (the stripe's colour); by the figures,
  23 to 37 % of the summed distance, but the score hardly moves while the colours and the young stars stay
  as they are. **Brightness and colour (#590) should come before the young groups (#589)**: colour is what the
  eye sees first and the largest share on NGC 2207's sky, and #590 waits on nothing.

## The command

```bash
P="uv run --with numpy --with scipy --with pillow"
$P references/milky-way/tools/wholesky.py draw ~/claude-workspace/ngc2207/c562/G8M --myr 400.75 --galaxy 0 \
    --radius 10 --azimuth 285 --look references/milky-way/inside/visible.look.json --out sky.png
references/milky-way/inside/draw.sh <calm scene> ~/claude-workspace/ngc2207/c562/G8M <out dir>   # all ten, the figures, the sheets
```

`draw` stands the eye in galaxy G of the take at moment T, R kiloparsecs from its centre in its plane, at an
azimuth in the disk's own axes (those `sillage-render flight` prints) and 20 pc above the plane, as the Sun
is. It writes the flight, has `sillage-render export --flight --flight-keys` draw its six keys under the GPU
lock, and stitches them into `sky.png`: equirectangular, 4000 x 2000, galactic coordinates of that disk, the
centre in the middle, longitude growing to the left, north up, 8-bit sRGB, as Gaia's maps are drawn and as
`sky.py` reads them. North is the side the disk turns clockwise from, as the Milky Way does from its north
pole, so the eye's own orbit runs towards l = 90. `sky.json` keeps the place, the disk's axes, the frame and
the seams; `sky-faces/` the six faces and the flight. `ring` draws the disk face-on and prints its light round
the circle of radius R, to choose where to stand; `figures`, `sheet` and `dark` read the skies against the
references.

**How the faces are drawn.** The cube is laid on the world's axes, each face with an explicit `up`, so the six
cameras are exactly orthogonal; the eye is anchored on the disk (`{"galaxy": G, "offset": [...], "disk": true}`)
so it stands in the plane to the parsec, and each aim is a world point 1000 kpc away along the face's axis.
The disk's axes come from `flight`'s print, to two decimals: the sky's galactic frame is therefore within
about half a degree of the disk's, which no figure feels, while the faces fit each other exactly. Each face is
95.5 degrees wide (2 atan 1.1) and each direction of the sky is read from the face it falls nearest the middle
of, away from the edges where the bloom lacks the next face's light. The flight carries the film's inside
block (`field` 6 to 14 kpc, `glowHaze` 5, `glowFade` 0.5, 24 stars a particle) with the automatic exposure off
and one subframe: the automatic exposure would trim each face by itself. `--exposure` trims all six alike;
every sky here is at 0. Where two faces both see the sky, their readings (smoothed over four pixels, so a
point star read off two pixel grids reads alike) differ by a median 5 to 16 % over the brighter half of the
strip, against 10 to 100 % for faces mirrored left to right: the orientation is the renderer's, and no seam
shows on the sheets. The rows nearest the poles are one direction stretched across the width, as on Gaia's
maps.

The looks (`references/milky-way/inside/`) are the visible look of the dust baseline (#580: NGC 2207's
palettes, no dust glow, full reddening, no bloom, no spikes) with the field stars and the
background galaxies taken out, which are painted on the screen and have no place inside a galaxy; and
`stars.look.json`, the same with nebulae, the web's HII glow, bloom, spikes, sky and grain all off, the light of
the stars and the dust that dims them alone.

## Where the eye stands

**The calm disk.** No calm spiral had a take at 8 M on this Mac, so one was made: NGC 2207's galaxy from the
film's scene alone, at rest at the origin, face-on (`inside/calm.scene.json`), explored at 300 000 and run by
`hires` at 8 M of which 2 M carry the mass, as a night runs: 300 Myr settled, then twelve frames to 330 Myr,
28 minutes on the M6 (the cost model said 12), a take of 0.48 GB. It lies outside the repository with the
other takes (`~/claude-workspace/whole-sky-588/calm`). The skies are drawn at 329.9 Myr.

![The calm disk face-on, the circle of 16.4 kpc](https://raw.githubusercontent.com/pierregc/sillage/assets/588-whole-sky/ring-calm.jpg)

The Sun is 3.15 scale lengths from the Milky Way's centre (8.2 kpc on 2.6). For this disk's 5.2 kpc that is
16.4 kpc, which `ring` shows is the edge of its light: the disk has drawn in as it settled and its stars fade
past about 14 kpc, so from 16.4 kpc most of the disk lies on one side and the sky towards the anticentre is
nearly empty. Three places round that circle, chosen on its light by azimuth, and one at the Milky Way's own
radius, where the disk is all round the eye:

| sky | radius | azimuth | light on the circle, over its mean | what |
| --- | ---: | ---: | ---: | --- |
| `calm-arm` | 16.4 | 191 | 2.2 | in the outer arm, among its young knots |
| `calm-between` | 16.4 | 286 | 0.4 | between two arms, the faintest place on the circle |
| `calm-third` | 16.4 | 0 | 1.2 | on the edge of another arm |
| `calm-inner` | 8.2 | 150 | 0.6 | between two arms, the Milky Way's own radius |

**NGC 2207 at the frozen moment** (400.75 Myr of the film's take). The circle of 16.4 kpc crosses IC 2163 and
runs outside NGC 2207's torn disk on most of its length, so the eye stands at 10 kpc, in the western arm where
that circle is densest (`ngc2207-arm`, azimuth 285, four times the circle's mean).

## The skies beside the references

![Gaia's map, ESO's panorama, Gaia's counts drawn linearly, and the five skies in visible light](https://raw.githubusercontent.com/pierregc/sillage/assets/588-whole-sky/sheet.jpg)

![The centre of each, 120 by 40 degrees](https://raw.githubusercontent.com/pierregc/sillage/assets/588-whole-sky/sheet-centre.jpg)

`sheet.jpg` is the sheet to look at, `sheet-centre.jpg` the band's centre at full size, `sheet-stars.jpg` the
same skies as Gaia counts; the Gaia maps' licence (CC BY-SA 3.0 IGO) carries over to the sheets.

**What the eye sees first**, in order, on the calm disk, and what each is in the figures:

1. **One colour.** The whole sky is orange-gold, the glow, the stars and the dust alike; the Milky Way is
   grey-white with blue-white star clouds and brown-black dust. The plane's light is 1.28 to 1.48 in
   `colour_plane` against 0.05 to 0.39, five to seven tolerances out; the colour of the light varies over the band as the
   references' does (`colour_variety` within range), so what is wrong is the hue, not a lack of variation: one
   palette per galaxy, painting rather than tinting.
2. **The dust is a stripe, not clouds.** One thin even line runs along the plane from one side of the sky to the
   other, orange rather than dark, made of small flecks; no rift, no cloud off the plane, nothing over the
   bulge. It is the dust web seen from inside its own sheet, the floor of the baseline (#580), and the
   look's reddening under its saturation colours it. The Milky Way's dust is the band's largest structure:
   dark clouds from a fraction of a degree to tens of degrees, up to 25 degrees off the plane.
3. **The band is a ruled line with a ball on it.** Towards the centre the band is 2.6 to 3.3 degrees wide at half
   its height (`band_width_inner`, 7 to 10 on the references), even along its length, and the bulge stands
   round and clear above and below it; seen from the disk's edge the centre is 12 to 70 times the anticentre
   (`centre_contrast` 1.07 to 1.83 against 0.55 to 0.73). In the Milky Way the band is widest at the centre and
   the bulge is half hidden, because dust stops the view along the plane after a few kiloparsecs (#587: the band's
   width is a distance); with almost no dust in the way, Sillage's eye sees the far, thin inner disk.
4. **Sand.** The whole sky, poles included, is strewn evenly with points of one size and nearly one brightness;
   no star stands out. The 10th brightest point is 4 to 9 times the 10 000th (`star_span` 0.6 to 0.94; the
   photograph's, 1.0, is ten times), and points carry 3 to 11 % of the band's light against the photograph's
   17 % (`point_share`). The Milky Way's grain is finer and fades with latitude, and a few bright stars mark it.
5. **The young stars do not gather.** Bright blue points are as evenly spread as the rest: `cluster_blue_1`
   -0.6 to -1.0 against the photograph's +0.12, seven to eleven tolerances; at 4 degrees -0.5 to -1.1 against
   -0.4. The bright points' colours also scatter three times too wide (`colour_spread` 1.0 to 1.5 against
   0.42): each point takes a temperature drawn round its population's, under a sky whose glow is one hue.
6. **Pink discs.** From inside an arm (`calm-arm`), large flat pink patches float tens of degrees off the plane:
   the nebula dabs of nearby young knots, the baubles Pierre named on the baseline. They are the largest
   things in that sky after the band. Elsewhere they are absent.

**NGC 2207's sky** has every fault above, and shows the collision as it should: the band is warped into an S,
one hemisphere is brighter than the other because the eye stands off the torn disk's local plane, IC 2163 hangs
whole under the centre with its own lane, and the young knots of the western arm crowd the northern sky.
Its band is wide (12.5 degrees towards the centre) for the same reason. In visible light its bright blue
points are clustered as on the photograph at 1 degree (`cluster_blue_1` 0.02), but as Gaia counts they are
not (-0.53): what gathers there is the nebulae's knots, not the stars.

**The two looks** agree within a few hundredths on the band, the range of the stars and the plane's colour;
they part on what the nebulae colour off the plane (`colour_gradient`, `colour_variety`, up to 0.6 apart), on
the sky's floor (`plane_to_pole`) and, on NGC 2207, on the bright blue points' clustering, which the pink
knots lift (0.02 against -0.53 as Gaia counts). The scores differ by -0.1 to 1.2. In visible light the nebulae
and the bloom carry little of the whole sky's light, which is the stars' and the dust's: the faults are the
same under either look.

| figure | calm-inner | calm-arm | calm-between | calm-third | ngc2207-arm | ESO, Gaia |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `band_width_inner`, degrees | 3.3 | 2.6 | 2.8 | 2.6 | 12.5 | 7.0, 10.0 |
| `band_width_outer` | 12.9 | 17.6 | 8.7 | 9.3 | 18.4 | 11.6, 24.5 |
| `centre_contrast` | 0.23 | 1.55 | 1.83 | 1.07 | 0.71 | 0.73, 0.55 |
| `band_level` (exposure 0) | 0.66 | 0.35 | 0.16 | 0.29 | 0.32 | 0.23, 0.53 |
| `dark_share` | 0.03 | 0.26 | 0.27 | 0.15 | 0.07 | 0.30, 0.075 |
| `cluster_blue_1` | -0.79 | -0.61 | -0.96 | - | 0.02 | 0.12 |
| `blue_over_glow` | 0.04 | -0.46 | -0.86 | -1.67 | 0.41 | -0.01 |
| `star_span` | 0.61 | 0.69 | 0.94 | 0.70 | 0.58 | 1.00 |
| `point_share` | 0.03 | 0.10 | 0.07 | 0.10 | 0.07 | 0.17 |
| `colour_plane` | 1.28 | 1.32 | 1.48 | 1.37 | 1.41 | 0.05, 0.39 |
| `colour_spread` | 1.04 | 1.18 | 1.47 | 1.21 | 1.33 | 0.42 |
| `colour_bright` | 0.12 | -0.18 | -0.44 | -0.30 | -0.53 | -0.01 |
| score, visible / stars | 4.52 / 4.47 | 5.01 / 5.06 | 6.24 / 6.14 | 7.69 / 8.93 | 4.41 / 4.47 | 0.00 |

Every figure, its distance in tolerances and the split below are in `inside/figures.json`.

**The dark-cloud figures are fooled by sand.** On the skies seen from 16.4 kpc, `dark_share` reads 0.15 to 0.27,
inside the references' range, but `dark.jpg` shows what it counts: the grain of the faint outer band, where the
5-pixel median `sky.py` takes as the glow is still sand, read as a mesh of tiny clouds; the stripe at the centre
is the only real one. Where the band is bright all round (`calm-inner`) it reads 0.03. Until the stars are
fixed, the dark figures on a Sillage sky are read with `dark.jpg` beside them; `sky.py check` should gain a
copy that turns a reference's stars to sand, which none of its three spoilt copies does.

![The dark clouds sky.py finds on each sky](https://raw.githubusercontent.com/pierregc/sillage/assets/588-whole-sky/dark.jpg)

## The gap, by what should close it

`wholesky.py figures` splits each sky's distance to the references by the ticket whose change should move each
figure: the dust (#577: the band's width towards the centre, the centre's contrast, the dark clouds, the glow's
and the faint red stars' clustering), the young groups (#589: the bright blue stars' clustering), brightness
(#590: the range, the brightest hundred, the points' share) and colour (#590: every colour figure). Its share
of the summed distance (sum of |z|), then the score once its figures are closed, the others left:

| sky (visible) | score | dust (#577) | young groups (#589) | brightness (#590) | colour (#590) |
| --- | ---: | ---: | ---: | ---: | ---: |
| calm-inner | 4.52 | 34 %, 4.40 | 18 %, 3.54 | 14 %, 4.49 | 30 %, 4.22 |
| calm-arm | 5.01 | 37 %, 4.16 | 28 %, 4.72 | 8 %, 5.01 | 26 %, 4.64 |
| calm-between | 6.24 | 23 %, 6.01 | 34 %, 5.29 | 6 %, 6.24 | 37 %, 5.56 |
| calm-third | 7.69 | 24 %, 7.68 | 39 %, 3.88 | 8 %, 7.69 | 29 %, 7.57 |
| ngc2207-arm | 4.41 | 24 %, 4.38 | 12 %, 4.38 | 13 %, 4.40 | 43 %, 2.33 |

**What the dust in volume closes by itself.** About a quarter to a third of the summed distance, more on the
skies where the dark figures are not fooled. The score barely moves (5.0 to 4.2 at best) because the score
follows the worst figures, which are colours and the young stars. By the eye, the dust in volume closes the
second and third faults: clouds at every scale in place of the stripe, the band widened towards the centre and
the bulge half hidden, since a view stopped by dust after a few kiloparsecs is what makes the Milky Way's band
wide and its centre dim. It closes half of the first: the dust's own colour from inside, dark brown rather than
orange, is the clouds' to settle, the stars' and the glow's one orange is not. It leaves the sand, the young
stars and the pink discs (#577's bubbles replace the discs only if they replace them, as #580 asked). The faint
red stars' clustering (`cluster_red_1` -1.37 on `calm-arm`) should rise once clouds gate them, as Gaia's do.

## The order of the tickets that follow

1. **#577 goes on as planned** (the spike of clouds, the volume, the chosen clouds): it closes the clouds and
   the band, and #589 waits on its spike.
2. **#590, brightness and colour, before #589.** The colour is the first thing the eye sees, the largest share
   of the gap on NGC 2207's sky (43 %, and closing it alone takes that sky from 4.4 to 2.3), and the sand is the
   fourth; #590 depends on neither the clouds nor the groups. Its done-when should include `colour_plane`,
   `colour_spread`, `star_span` and `point_share` moving to the references on these skies, read with the
   stars-to-sand check above in place.
3. **#589, young groups**, after #577's spike: the largest share on the calm skies between arms (34 to 39 %),
   and closing it alone takes `calm-third` from 7.7 to 3.9.
4. **#591** (clusters as objects), **#592** (CUDA), **#593** (the proof) as written. The proof should be read
   on `calm-inner` and `ngc2207-arm` first: the first is the place most like Gaia's, the second the film's galaxy.

## What stays open

- **Where the Sun stands.** Scaled by the sampled scale length, the Sun's place falls on the visible disk's
  edge; by light (the disk's half-light radius) it would be nearer 8 to 10 kpc. `calm-inner` stands there and
  is the fairest sky to set against Gaia's; the three places at 16.4 kpc say what the arms change, which is
  little next to the faults above.
- **Exposure.** Every sky is at the look's own exposure; `calm-inner` reads brighter than both references
  (`band_level` 0.66), the others between them. A sky made to be shown would take `--exposure`.
- **The stars-only look** says little more than the visible one as the sky stands: until #590 gives the stars
  their own range and colours, the two differ only where the nebulae are.
- **The frame's half degree**, from `flight` printing axes to two decimals, and the faces' residual
  disagreement of a few per cent at the edges, mostly the bloom; neither shows.
- **The dark-cloud figures** need the sand check in `sky.py` (above) before they can rank a Sillage sky on
  their own.
