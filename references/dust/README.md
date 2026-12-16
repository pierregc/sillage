# Dust references and the measures of #579

Real dust seen from above, edge on, from inside and in three dimensions, and the figures that tell it from a
procedural dust (epic #577, ticket #579). What the figures found is in
[`docs/notes/dust-references.md`](../../docs/notes/dust-references.md).

The pictures are not on `main` (`pictures/` is ignored): the full-size files are on the branch
`assets/579-dust-references` under `pictures/`, with the sheets. `tools/fetch.py` downloads them again from
their publishers, or takes them from that branch with `--assets`.

## The pictures

Every picture is used at its publisher's full resolution (the "large" JPEG of ESA/Hubble and ESA/Webb, which
is the full size) and only cut and reduced for the measures. Show the credit with the picture, unaltered.

| id | object | seen | instrument | size (px) | credit | licence |
| --- | --- | --- | --- | --- | --- | --- |
| [`heic2414a`](https://esahubble.org/images/heic2414a/) | NGC 2207 and IC 2163 | from above | Webb MIRI and NIRCam over Hubble | 6353 x 2983 | NASA, ESA, CSA, STScI | CC BY 4.0 |
| [`heic2414b`](https://esahubble.org/images/heic2414b/) | NGC 2207 and IC 2163 | from above | Webb MIRI | 2538 x 1944 | NASA, ESA, CSA, STScI | CC BY 4.0 |
| [`weic2403c`](https://esawebb.org/images/weic2403c/) | NGC 628 | from above | Webb NIRCam and MIRI (PHANGS) | 3124 x 1956 | NASA, ESA, CSA, STScI, J. Lee (STScI), T. Williams (Oxford), PHANGS Team | CC BY 4.0 |
| [`weic2403j`](https://esawebb.org/images/weic2403j/) | NGC 1566 | from above | Webb NIRCam and MIRI (PHANGS) | 2125 x 3461 | NASA, ESA, CSA, STScI, J. Lee (STScI), T. Williams (Oxford), R. Chandar (UToledo), D. Calzetti (UMass), PHANGS Team | CC BY 4.0 |
| [`potw1220a`](https://esahubble.org/images/potw1220a/) | NGC 891 | edge on | Hubble ACS | 3847 x 3995 | ESA/Hubble & NASA. Acknowledgement: Nick Rose | CC BY 4.0 |
| [`potw1228a`](https://esahubble.org/images/potw1228a/) | NGC 4565 | edge on | Hubble ACS | 4003 x 3159 | ESA/Hubble & NASA | CC BY 4.0 |
| [`opo0624a`](https://esahubble.org/images/opo0624a/) | NGC 5866 | edge on | Hubble ACS | 3190 x 3756 | NASA, ESA, and The Hubble Heritage Team (STScI/AURA) | CC BY 4.0 |
| [`potw1503a`](https://esahubble.org/images/potw1503a/) | NGC 4217 | edge on, filaments over the lane | Hubble ACS | 1079 x 1093 | ESA/Hubble & NASA. Acknowledgement: R. Schoofs | CC BY 4.0 |
| [`heic2506a`](https://esahubble.org/images/heic2506a/) | Sombrero (M104) | 6 degrees from edge on | Hubble ACS | 14319 x 8477 | ESA/Hubble & NASA, K. Noll | CC BY 4.0 |
| [`weic2427a`](https://esawebb.org/images/weic2427a/) | Sombrero (M104) | 6 degrees from edge on | Webb MIRI | 3898 x 1303 | NASA, ESA, CSA, STScI | CC BY 4.0 |
| [`eso0932a`](https://www.eso.org/public/images/eso0932a/) | the Milky Way, whole sky | from inside | photographic mosaic | | ESO/S. Brunier | CC BY 4.0 |
| [Edenhofer et al. 2024](https://doi.org/10.5281/zenodo.8187943) | dust within 1.25 kpc of the Sun | in three dimensions | 3D map from Gaia, 2MASS, WISE and LAMOST extinctions | HEALPix sky pixels times radii, measured in `volume.json` | G. Edenhofer, C. Zucker, P. Frank, A. K. Saydjari, J. S. Speagle, D. Finkbeiner, T. A. Enßlin, A&A 685, A82 (2024) | CC BY 4.0 |

One slot is empty on this branch, and one file stays out of Git:

- `eso0932a`, the whole-sky panorama, comes with #587 (the references of the inside epic), worked on the Mac
  because ESO's hosts refuse the cloud machines. Its three targets in `targets.json` (`milky-way-centre`,
  `-cygnus`, `-taurus`) are marked `unchecked`: their boxes are placed on the panorama's usual layout (the
  Galactic centre in the middle, the plane across) and must be looked at once the file is in
  `pictures/eso0932a.jpg`.
- The 3D map is not in Git (3.25 GB, `pictures/` is ignored). Zenodo answers scripted downloads with HTTP 403
  from both the cloud and the Mac; fetch `mean_and_std_healpix.fits` of https://zenodo.org/records/8187943 in a
  browser (md5 `10c823a5fcf81b47b6e15530bcdf54dc`) into `pictures/edenhofer2024/`, then `tools/volume.py map`.

Procedural dust, measured against them:

| id | what | where it comes from |
| --- | --- | --- |
| `web-571` | today's dust web at the frozen moment of NGC 2207 (8 M take, look `ngc2207-webb-lanes`), before and after #571, beside the picture at the same places and scale | `571-closeups.jpg` of branch `assets/ngc2207` |
| `web-561` | the 4K still of #561 | `561-still-4k.jpg` of branch `assets/ngc2207` (not measured: the close-ups hold the same frame) |
| `sombrero-bench` | the six rings Pierre refused (#485), drawn again on the dust bench at 3072 px and 24 M grains, with Hubble's frame reduced to the same scale and the bench's light alone | `tools/rings.py` |
| `clouds-581` | the three ways of the cloud spike (#581) on NGC 2207's 8 M take at 401 and 420 Myr, from above (with their glow) and edge on, and today's engine at the same two views | `clouds/figures.py targets`; the frames are on `assets/581-dust-clouds` under `pictures/clouds-581/` |

## Files

- `targets.json`: the pictures (source, size, credit, licence) and the targets, rectangles cut from them:
  centre in shares of the width and height, size in shares of the width, angle in degrees (image axes, y down),
  `bin` the reduction, `mode` how the dust is read (`absorb` or `emit`), `side` (`reference`, `procedural`,
  `control`).
- `measures.json`: the figures of every target (`tools/measures.py`).
- `adversaries.json`: the same for each reference given one procedural fault (`tools/adversaries.py`).
- `separation.json`: which figures are kept, every map's z and summary (`tools/separate.py`).
- `volume.json`: the 3D figures of procedural volumes, and of the real map once it is fetched (`tools/volume.py`).

## Running it

```bash
uv run --with pillow references/dust/tools/fetch.py                     # the pictures (--assets: from the branch)
uv run --with numpy --with scipy --with pillow references/dust/tools/rings.py   # the six rings, about 2 min
uv run --with numpy --with scipy --with pillow references/dust/tools/measures.py --maps /tmp/dust-maps
uv run --with numpy --with scipy --with pillow references/dust/tools/adversaries.py --maps /tmp/dust-maps --save /tmp/dust-adv
uv run --with numpy references/dust/tools/separate.py --out references/dust/separation.json
S="uv run --with numpy --with scipy --with pillow --with matplotlib references/dust/tools/sheets.py"
$S boxes /tmp/boxes                     # references.jpg: every picture with its targets and credit
$S crops /tmp/crops-above.jpg --maps /tmp/dust-maps --only ngc2207,ngc628,ngc1566,web
$S faults /tmp/faults.jpg --maps /tmp/dust-maps --adv-maps /tmp/dust-adv
$S figures /tmp/figures.png
uv run --with numpy --with scipy --with astropy --with healpy references/dust/tools/volume.py map --json references/dust/volume.json
```

A new frame (a still of #580 or a cloud of #581) is measured by adding a target to `targets.json` with its
picture, its side `procedural` and the view it is seen from, then running `measures.py --only ID` and
`separate.py`.

## The cloud spike (#581)

`clouds/` holds the spike that tried three ways to make dust in volume, off the engine, on the frozen moment of
NGC 2207's 8 M take: clouds born on the gas and carried by its mean flow, a field with no tile ruled by the run,
and both. What it found is in [`docs/notes/dust-clouds-spike.md`](../../docs/notes/dust-clouds-spike.md); the
sheets and every still are on the branch `assets/581-dust-clouds`.

| file | what |
| --- | --- |
| `clouds/take.py` | a take's stored frames read in Python (positions, components, centres, spins) |
| `clouds/flow.py` | the gas's mean flow at a stored frame, a point carried through it, and what one moment needs: each cloud, the field's coordinates, the stars |
| `clouds/kernels.py` | the offline renderer's loops (numba): Gaussians and fields laid in a volume tied to the camera, the starlight, the walk along each pixel |
| `clouds/render.py` | the camera, the volume, the three ways and their laws (`PARAMS`) |
| `clouds/clouds.py` | `prepare`, `draw`, `cube` (the 3D figures of `tools/volume.py` on each way), `hold` (what is left 19 Myr later) |
| `clouds/sheets.py` | the blind sheets beside the references and today's engine |
| `clouds/figures.py` | the frames as targets of `targets.json` (picture `clouds-581`), and each way's scores |
| `clouds/views.json` | the views: five of the baseline's, two nearer ones, one inside a denser arm |
| `clouds/results.json` | the figures the note quotes |

```bash
C="uv run --with numpy --with scipy --with pillow --with numba references/dust/clouds"
T=~/claude-workspace/ngc2207/c562/G8M; W=<work dir>
$C/clouds.py prepare $T --work $W/work                       # about 5 min the first time
$C/clouds.py draw $T --work $W/work --out $W/draw            # every view, both moments, about 50 min on the M6
$C/sheets.py flight $W/work $W/near.flight.json             # the spike's own views, to draw today's engine there
$C/sheets.py fetch $W/fetched && $C/sheets.py blind $W/draw $W/fetched $W/sheets --engine $W/engine
$C/clouds.py cube $T --work $W/work --out $W/cube --json $W/cube/volume.json
$C/clouds.py hold --work $W/work --draw $W/draw --json $W/hold.json
DUST_PICTURES=$W/pictures $C/figures.py targets $W/draw --engine $W/engine   # then measures.py --only clouds-,today- and separate.py
$C/figures.py scores --json $W/scores.json
$C/clouds.py results --draw $W/draw --cube $W/cube/volume.json --hold $W/hold.json --scores $W/scores.json
```
