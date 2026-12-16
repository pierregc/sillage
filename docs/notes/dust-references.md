# Real dust from every angle, and what tells it from a procedural one (#579)

Part of #577 (dust in volume). Before any cloud is drawn, the epic needs pictures of real dust from the angles
the web fails at and figures that tell real dust from a procedural one. The Sombrero's bench measured depth and
colour first and found too late that they say nothing of texture ([sombrero-dust-sheet.md](sombrero-dust-sheet.md));
`texture.py` (#487) then told Hubble from the six refused rings, but only on the Sombrero's lane, against
Hubble's own frame. This ticket makes figures that run on any galaxy from any side, adds what "procedural"
means to the eye, and says which figure reads which fault.

Everything is in `references/dust/` ([README](../../references/dust/README.md): pictures, credits, licences,
commands); the full-size pictures and the sheets are on branch `assets/579-dust-references`.

## What was gathered

- **From above**: NGC 2207 and IC 2163 (`heic2414a`, Webb and Hubble; `heic2414b`, MIRI alone), and two PHANGS
  spirals where Webb resolves the dust into shells and bubbles, NGC 628 (`weic2403c`) and NGC 1566
  (`weic2403j`).
- **Edge on**: NGC 891 (`potw1220a`), NGC 4565 (`potw1228a`), NGC 5866 (`opo0624a`, a thin sharp lane),
  NGC 4217 (`potw1503a`, filaments rising over the lane), the Sombrero by Hubble (`heic2506a`, 14319 px) and by
  MIRI (`weic2427a`).
- **From inside**: ESO's whole-sky panorama (`eso0932a`, S. Brunier) is a slot: #587 brings the file (ESO's
  hosts refuse the cloud machines). Its three targets wait in `targets.json`, marked `unchecked`.
- **In three dimensions**: Edenhofer et al. (2024), the dust within 1.25 kpc of the Sun at parsec scale. Zenodo
  refused the cloud machine and the Mac alike (HTTP 403, "unusual traffic"); Pierre fetched the file in his
  browser (3.25 GB, md5 checked) and `tools/volume.py map` measured it (below).

All ESA/Hubble, ESA/Webb and ESO pictures are CC BY 4.0; the map is CC BY 4.0. Credits are in the README and in
`targets.json` beside each file.

**Procedural dust** to tell apart: today's web at the frozen moment of NGC 2207 (the 8 M take, look
`ngc2207-webb-lanes`, the 4K close-ups of #571, four places beside the picture at the same scale) and the web
before #571 at the same places; and the six Sombrero rings Pierre refused (#485), drawn again on the dust bench
at 3072 px and 24 M grains (`tools/rings.py`), beside Hubble's frame reduced to the same scale. No frame of the
web seen edge on or at a grazing angle exists anywhere: #580 renders the baseline views of that frozen moment.

## How a picture becomes a map of dust

A target is a rectangle cut from a picture, turned so that a lane lies along it, reduced by 2 (1 on the bench,
which is already at 8.6 pc a pixel). Compact bright points (stars, small clusters) are replaced by the median
around them on every target, real or drawn. Then the column of dust, by how the picture shows it:

- `absorb` (Hubble's lanes, the bench): tau = ln(I0 / I) on linear luminance, I0 an upper envelope of the light
  (smoothed 24 px, every dip under it filled, repeatedly). It is `texture.py`'s estimator without its model of
  the Sombrero's lane, so it runs on NGC 891 as on the bench.
- `emit` (Webb's composites and Sillage's Webb looks, which paint the dust red over white and blue stars): red
  minus blue on linear light; the luminance alone for MIRI's own pictures.

The map is F = ln(c + eps), eps a twentieth of the column's 95th centile. Every figure reads F the same way, in
pixels of the reduced map: the figures compare texture, not physical size (the pictures run from about 2 to
12 pc a pixel). `sheets.py crops` draws each crop above its map (`crops-above.jpg`, `crops-edge.jpg`).

## The figures

From `texture.py` (#487), made general: `slope` of the 2D power spectrum; `phase`, the excess kurtosis of three
bands (0 for any field with Gaussian phases); `skewness`; `intermittency`, how patchy a band's energy is;
`coupling`, a band's magnitude against the next coarser one; `cascade`, how the kurtosis grows towards fine
scales; `filaments`, the share of the strongest ridges that are line-like, their 90th centile `length` and the
share of ridge area in long parts (`web`); `sizes`, the spread of the dense clumps' areas; `euler`, Minkowski's
connected parts minus holes; `anisotropy`.

What "procedural" means to the eye, new:

- `repetition`: the highest autocorrelation of the speckle (F less its 16 px blur, less what its rows share)
  away from the central peak: a tile, a period, a copy.
- `symmetry`: the highest correlation of the speckle with its mirror left-right or top-bottom, or with itself
  turned half a turn about the rectangle's centre.
- `sameness`: how much less the local statistics of the dustier windows (96 px: contrast at 2 and 8 px, their
  ratio, kurtosis, orientation) move from window to window than on surrogates of the same map with the same
  spectrum and histogram (IAAFT), which are stationary by construction. 0 is as uniform as one stationary
  noise; below 0, more varied.
- `drift`: how much more two windows differ far apart than side by side.
- `bump`: the largest departure of the spectrum from a smooth curve: a preferred size (a cell, an octave).
- `lattice`: four-fold less two-fold anisotropy of the power: square cells.

## Proving each figure: adversaries, and which figures count

A figure only means something if real dust does not trip it and a fault does. So each reference's map is made
into eight maps that are the reference in every way but one (`tools/adversaries.py`, `faults.jpg`): `tile` (a
third repeated), `mirror` (left half onto the right), `gaussian` (same spectrum and histogram, random phases),
`stationary` (the reference's own large shapes kept, the texture under them replaced by one stationary texture:
an envelope times a single noise, what the rings and the web are), `lattice` (a value noise on a square
lattice under the same shapes), `cells` (round cells of one size), `combed` (the texture smeared four times
more along than across: sheared, brushed), `flat` (a map seen from above squashed tenfold, a pattern on a plane
seen at 6 degrees, scored with the edge-on lanes).

Maps are compared within their family, the side they are seen from: `above` (19 references, read in emission)
and `edge` (9 lanes in absorption; the Sombrero by MIRI has no family and is shown, not scored). For each
figure the references give a median and a spread (1.48 times the median absolute deviation); a map's z is its
distance to the median in spreads, with its own picture left out of the references (a reference's other crops
too, an adversary's base too). A figure is **kept** when it is stable (the references' own |z| under 3 at the
90th centile) and reads at least one fault (the median |z| of the adversaries carrying it 3 or more). The
summary is the power mean (p = 4) of |z| over the kept figures. The choice uses the references and the
adversaries only: the web and the rings were scored blind (`tools/separate.py`, `separation.json`).

## What came out

`figures.png` draws every map's z on every figure, one column a family, the kept figures shaded.

**Edge on, the six rings are separated.** References 0.78 to 2.15, the twelve crops of the six rings 2.28 to
7.05, every one above every reference; the bench's light alone reads 16 and 29. Kept: `repetition`, `sameness`,
`lattice`, `cascade`, `phase`. What sinks the rings:

- `phase` (+3 to +10.5): their speckle is spiky, a few dense streaks on a smooth ground, where real lanes are
  flat-topped, dust and gaps evenly; `texture.py` found the same on Hubble alone (#487).
- `repetition` (up to +8.4, p2, p4, p5): the bench's noise is periodic in azimuth (`sombrero-dust-sheet.md`,
  bench fixes), and on a 5.8 kpc stretch of lane its period shows.
- `cascade` (+2 to +3): the kurtosis does not grow towards fine scales as a hierarchy of clumps would.
- Outside the kept figures, every ring is off the references the same way on `slope` (+2 to +12, too smooth
  along: sheared noise), `coupling`, `filaments`, `length` and `web` (long combed streaks), `anisotropy`: what
  Pierre saw as soft and even, "nearly the same left and right". Those figures are not kept because the edge-on
  references disagree among themselves on them (NGC 891's broad patchy lane against the Sombrero's thin one).

**From above, the web is not separated.** References 0.78 to 2.69; today's web 1.16 (outer arm), 1.37 (arm before
IC 2163), 1.71 (western gap), 2.28 (NGC 2207's core); before #571 1.41, 1.50, 1.66 and 3.08 (the core). Only the
old web's core stands out (`slope` -5.3: too much fine power, the grain's sand). The leanings are faint but in
the expected directions: today's web has fewer line-like ridges than the picture (`filaments` -1.7 and -1.8,
crumbs rather than threads, outside the kept figures its dense clumps skew bright, `skewness` +2.5 on three of
four places), and the web before #571 has a preferred size (`bump` up to +4.8, the lace's cell). None reaches the references' own spread. This agrees with what the epic says of it: seen
from above it holds, and its fault is that it is flat.

**Flat is what no figure reads.** The `flat` adversaries (a real map from above laid on a plane at 6 degrees) score
1.45 to 5.27 against the lanes, 16 of 19 above every reference, but no kept figure reads them on its own (the
nearest, `lattice` at 2.8, reads the strong two-fold anisotropy). The web's own four places laid flat the same
way score 0.85 to 2.75, one of eight above every reference. A thin pattern on a plane seen at a grazing angle is
a thin lane, and one picture from one side cannot tell a plane from a volume.

So the "done when" of #579 holds for the rings and not for the web: with the frames that exist, the measures put
every reference on one side and the six rings on the other; today's web, seen from above, sits among the
references, and its fault (flatness) is not something a single 2D frame can show.

## Which figure reads which fault

Median |z| of the adversaries carrying each fault (3 or more in bold; the figure's own stability first).

| figure | stable (above / edge) | above | edge |
| --- | --- | --- | --- |
| `repetition` | 2.8 / 1.5 | tile **17.5** | tile **28.3** |
| `symmetry` | 2.0 / 3.5 | mirror **32.8** | mirror **48.2** (not kept: lanes trip it) |
| `sameness` | 2.3 / 2.4 | cells **3.3**, stationary 2.0, lattice 2.4 | cells **3.4**, gaussian 2.4 |
| `lattice` | 2.7 / 2.5 | combed **3.3** | cells **3.4**, combed **3.2**, flat 2.8 |
| `sizes` | 1.6 / 4.2 | cells **4.3** | cells **6.2** (not kept) |
| `cascade` | 2.5 / 1.9 | cells **6.1**, lattice **3.5**, stationary **3.1**, gaussian 2.7 | cells **3.2** |
| `phase` | 4.4 / 1.8 | (not kept) | cells **5.4**, lattice **4.2**, gaussian 2.6, stationary 2.6 |
| `intermittency` | 2.4 / 7.0 | cells **5.9**, lattice **3.2**, stationary **3.1** | (not kept: lattice 12, stationary 11) |
| `filaments` | 1.6 / 5.2 | cells **5.2** | (not kept) |
| `length` | 1.4 / 2.4 | combed **3.1** | combed 2.6 |
| `slope` | 1.6 / 4.4 | cells **5.4**, combed **5.3**, lattice **3.9** | (not kept: cells 9.7, lattice 8.0, combed 6.5) |
| `skewness` | 3.2 / 8.9 | | flat **5.3** (not kept) |
| `drift`, `bump`, `coupling`, `web`, `euler`, `anisotropy` | | read no fault as built | |

- **Repetition and mirror** are read without doubt (z 17 to 48), and no reference trips repetition. Symmetry is
  sound from above; along a lane the speckle has a top and a bottom that echo, and it is not kept there.
- **One size** (`cells`) is the easiest fault: sizes, filaments, cascade, intermittency, slope.
- **An envelope times one stationary noise** (`stationary`), the fault Pierre named and the one the rings and
  the web are built on, is read only weakly: cascade and intermittency at about 3 from above, nothing kept edge
  on. `sameness` was meant for it and reaches 2.0 and 1.0. The surrogate it compares with keeps the map's own
  large shapes in its spectrum, so a texture under an envelope varies from window to window almost as real dust
  does; reading this fault needs windows compared at the same column of dust, or a larger frame.
- **Random phases** (`gaussian`) are read by no kept figure from above (cascade 2.7) and only by the unstable
  ones edge on: at 2 px of reduced map the references' own phases differ too much between telescopes.
- The figure named `lattice` reads combing (a strong two-fold anisotropy), not square cells: a value noise
  under the reference's shapes shows no four-fold excess at 6 to 32 px.

## What none of them sees

- **Depth.** A plane seen at a grazing angle and a volume seen edge on make the same thin lane. Flatness, the
  epic's fault, needs two views of one moment: the frame at a grazing angle against the view from above
  foreshortened to it (a plane matches it, a volume does not), or parallax between frames of a flight. That
  test needs #580's baseline views and is not built.
- **Time.** Boiling, popping, a pattern sliding against the matter: one frame says nothing.
- **Where the dust is.** Every figure reads the texture of a crop; none asks whether dust lies where the gas,
  the arms and the young stars are. The web scores as real dust with no blue clusters in its shells (#574 left
  them out).
- **Colour.** The maps are one channel; the reddening and the red glow are not read (`texture.py`'s colour bar
  and `colour_law.py` remain the tools for it).
- **Scale.** The figures are in pixels of the reduced map. A texture right at one scale and wrong at another
  (the web's crumbs are the picture's at 10 pc a pixel and may not be at 1) needs the same place drawn at
  several scales.
- **Mixed families.** Edge-on references disagree among themselves on slope, intermittency, skewness and
  filaments (the Sombrero's thin lane against NGC 891's broad patchy one), so those figures are dropped there,
  though the rings are off on all of them; more edge-on references at one scale would let them count.

## In three dimensions

`tools/volume.py` resamples the map onto a cube (4 pc, 1.6 x 1.6 x 0.6 kpc about the Sun, Galactic axes) and
measures: the spectrum's slope; the share of the volume that holds half the dust (`half`) and 90 % of it; and the
clouds, the connected parts above the density that encloses half the dust, not cut by the box, with the axes
a >= b >= c of each one's inertia ellipsoid: thickness against length (c/a), the shares of their mass in
filaments (b/a under 0.5), sheets (c/b under 0.5) and blobs, and the largest cloud's share.

Procedural volumes with a spectrum of slope 3 (`volume.json`), what the real map is to be compared with:

| | slope | half | c/a (median) | filaments | sheets | blobs | largest |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Gaussian field | 2.98 | 0.42 | 0.44 | 0.26 | 0 | 0.74 | 0.97 |
| lognormal (exp of it) | 2.80 | 0.072 | 0.44 | 0.10 | 0.01 | 0.88 | 0.60 |
| blobs of one size | (17) | 0.27 | 0.70 | 0.56 | 0 | 0.44 | 0.88 |

And the real map, on the same cube (`edenhofer2024` in `volume.json`):

| | slope | half | c/a (median) | filaments | sheets | blobs | largest |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Edenhofer et al. 2024** | 2.83 | 0.036 | 0.40 | 0.42 | 0.20 | 0.37 | 0.49 |

- **The slope says nothing**: 2.83, between the Gaussian field and the lognormal. A procedural volume with the
  right spectrum is not real dust; the spectrum cannot be the target.
- **Real dust is twice as concentrated as a lognormal**: half of it in 3.6 % of the volume (7.2 % for the
  lognormal, 42 % for a Gaussian field), 90 % in 19 %. Most of the volume is nearly empty: cavities, not a
  floor of thin dust.
- **Its clouds are filaments and sheets, not blobs**: 62 % of the clouds' mass against 11 % for the lognormal and
  26 % for the Gaussian field; mass-weighted thickness against length 0.34 against 0.47. This is what a
  procedural cloud has to add to a lognormal: the same concentration is not enough, the shapes have to be
  stretched and flattened.
- **Less connected**: the largest cloud holds 49 % of the dense dust (60 % lognormal, 97 % Gaussian), over 353
  clouds in 1.6 x 1.6 x 0.6 kpc.
- **Caveat**: the map is smeared along lines of sight from the Sun (distances are less certain than directions,
  the radial streaks of a face-on projection show it), which stretches clouds radially. Part of the filament
  share is that smearing, so read 0.42 as an upper bound and the sheets and the concentration as the firmer
  figures.

![The map summed along z, 1.6 kpc square about the Sun, x towards the Galactic centre](https://raw.githubusercontent.com/pierregc/sillage/assets/579-dust-references/edenhofer-faceon.png)

Run again with:

```bash
uv run --with numpy --with scipy --with astropy --with healpy references/dust/tools/volume.py map --json /tmp/v.json
```

## Using it

- A new frame (a still of #580, a cloud of #581) is a target in `targets.json` with its side `procedural` and
  the view it is seen from; `measures.py --only ID`, then `separate.py`. Score crops at the reference's scale,
  several places a frame: one crop's noise moves a summary by about 0.5.
- Read the bars, not only the summary. Over the references' own range on `repetition` or `symmetry` is a
  defect on its own; `phase`, `cascade`, `sizes` say the texture is one noise; a ring or a web under every
  reference on every figure has still not been seen from a grazing angle.
- Pierre's eye decides (#577); the figures rank and guard against going back.

## Not verified

- The edge-on family mixes telescopes and scales: the Sombrero at 8.6 pc a pixel on the bench against NGC 891
  and NGC 4565 at about 5. Only five of the eighteen figures are kept there for it.
- The emission maps (red minus blue) count Hubble's red starlight and leave holes where young clusters are blue;
  the web's frames are read the same way, so the comparison is fair, but not a map of dust alone.
- The web's crops are JPEG panels of a sheet (`571-closeups.jpg`), 1200 px wide, reduced by 2.
- The Milky Way's targets are placed on the panorama's usual layout without the file; check them when #587
  brings it.
- The 3D figures are read on a map smeared along the lines of sight (above); no correction is made.
