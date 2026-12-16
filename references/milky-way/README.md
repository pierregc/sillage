# The Milky Way from inside: Gaia's sky and ESO's panorama in numbers (#587)

The reference for the inside of a galaxy (epic #578): the one galaxy we see from within, as Gaia counts it and
as a camera shows it, and the figures a whole-sky frame of Sillage can be measured by too. What the figures
found, what each one reads and what in this sky comes from where the Sun happens to be is in
[`docs/notes/milky-way-reference.md`](../../docs/notes/milky-way-reference.md).

The pictures and Gaia's counts are not on `main` (`pictures/` and `data/` are ignored): they are on the branch
`assets/587-milky-way`, under `pictures/` and `data/`, with the sheets. `tools/fetch.py` downloads the pictures
again from their publishers or takes them from that branch with `--assets`; `tools/gaia.py fetch` runs the
archive's queries again.

## The pictures

| id | what | size (px) | credit | licence |
| --- | --- | --- | --- | --- |
| [`eso0932a`](https://www.eso.org/public/images/eso0932a/) | The Milky Way, the whole sky: a photographic mosaic by S. Brunier (GigaGalaxy Zoom, 2009), equirectangular in galactic coordinates, the original TIFF | 6000 x 3000 | ESO/S. Brunier | CC BY 4.0 |
| `eso0932a-jpg` | The same, ESO's large JPEG: the slot `eso0932a` of `references/dust` (#579) | 6000 x 3000 | ESO/S. Brunier | CC BY 4.0 |
| [`gaia-colour`](https://sci.esa.int/web/gaia/-/the-colour-of-the-sky-from-gaia-s-early-data-release-3-equirectangular-projection) | The colour of the sky from Gaia's Early Data Release 3, equirectangular: the total flux and colour of 1.8 billion stars per pixel, drawn by ESA with a strong stretch | 4000 x 2000 | ESA/Gaia/DPAC. Acknowledgement: A. Moitinho | CC BY-SA 3.0 IGO |
| `gaia-colour-16k` | The same map at 16000 x 8000 (247 MB: ESA serves it, the assets branch does not) | 16000 x 8000 | ESA/Gaia/DPAC. Acknowledgement: A. Moitinho | CC BY-SA 3.0 IGO |
| [`gaia-density`](https://sci.esa.int/web/gaia/-/the-density-of-stars-from-gaia-s-early-data-release-3-equirectangular-projection) | The density of stars from Gaia's Early Data Release 3, equirectangular, grey | 8000 x 4000 | ESA/Gaia/DPAC. Acknowledgement: A. Moitinho and M. Barros | CC BY-SA 3.0 IGO |

`gaia-linear.png` (3600 x 1800) is not downloaded: `tools/catalogue.py --render` draws it from Gaia's counts,
the stars fainter than G 9 as a glow and the brighter as points, in linear light with no stretch. It is on the
sheets beside the others, not scored.

All are drawn alike: galactic coordinates, the centre of the Galaxy in the middle, longitude growing to
the left, north up. EDR3's sources and photometry are DR3's. Show the credit with the picture, unaltered; the
Gaia maps are CC BY-SA 3.0 IGO, so a work made from them (a sheet) is shared under the same licence.

## Gaia's counts

From ESA's Gaia archive (`gea.esac.esa.int`, table `gaiadr3.gaia_source`), aggregated rather than row by row,
by `tools/gaia.py fetch`; each file in `data/` has a `.json` beside it with the ADQL that ran.

| file | what |
| --- | --- |
| `gaia-map7.csv.gz` | per HEALPix level-7 pixel (0.46 degrees, 196 608 of them, nested, equatorial): every source counted, its G, BP and RP fluxes summed, and the faint red (18 <= G < 19, BP-RP >= 1.75) and faint blue (BP-RP < 1.0) counted |
| `gaia-cube3.csv.gz` | per level-3 pixel (7.3 degrees), whole magnitude of G and quarter magnitude of BP-RP: counts and G flux, in a random 1 % of the sources |
| `gaia-bright.csv.gz` | the 177 427 stars brighter than G 9: l, b, G, BP-RP |
| `bsc.csv.gz` | the Yale Bright Star Catalogue (Hoffleit and Warren 1991, VizieR V/50, CfA's mirror): the 9110 stars to V 6.5, for the brightest, which Gaia saturates or misses |

Credit: ESA/Gaia/DPAC (Gaia Collaboration, Vallenari et al. 2023, A&A 674, A1); the Gaia data are free to use
with that acknowledgement. The Yale Bright Star Catalogue is public.

## Files

- `targets.json`: the pictures (source, size, projection, credit, licence, whether scored) and, per figure of
  `tools/sky.py`, the value each scored picture gives and the tolerance (`sky.py targets` writes them).
- `catalogue.json`: the same sky from the catalogue's counts, in linear light and numbers of stars, with the
  curves (latitude profiles, clustering by scale, stars and light per magnitude, colours by brightness and
  latitude): `tools/catalogue.py`.
- `checks.json`: the scored pictures and their blurred, dimmed and colourless copies, scored (`sky.py check`).

## Running it

```bash
uv run --with pillow references/milky-way/tools/fetch.py                 # the pictures (--assets: from the branch)
uv run references/milky-way/tools/gaia.py fetch                          # Gaia's counts, about an hour and a half
P="uv run --with numpy --with scipy --with pillow"
$P --with healpy references/milky-way/tools/catalogue.py --render references/milky-way/pictures
$P references/milky-way/tools/sky.py targets                             # the pictures' figures into targets.json
$P references/milky-way/tools/sky.py check --json references/milky-way/checks.json
$P references/milky-way/tools/sky.py score my-sky.png                    # any whole sky against the references
S="$P --with matplotlib references/milky-way/tools/sheet.py"
$S references /tmp/references.jpg; $S dark /tmp/dark.jpg; $S copies /tmp/copies.jpg; $S figures /tmp/figures.png
```

A whole-sky frame of Sillage is scored as it is drawn: equirectangular (2:1) or Hammer-Aitoff
(`--projection hammer`), the galaxy's centre in the middle, longitude growing to the left (`--flip` otherwise),
the disk's north up, 8-bit sRGB.

## Sillage's whole sky (#588)

`tools/wholesky.py draw` draws that frame from any place in a take: six square views from the eye, drawn by
`sillage-render export --flight --flight-keys` as the renderer is, stitched into the projection above.
What it found is in [`docs/notes/whole-sky.md`](../../docs/notes/whole-sky.md); the ten skies with their places and
the sheets are on the branch `assets/588-whole-sky`.

```bash
$P references/milky-way/tools/wholesky.py ring <scene> --myr T --radius R --look L --out ring.png   # where to stand
$P references/milky-way/tools/wholesky.py draw <scene> --myr T --galaxy G --radius R --azimuth DEG \
    --look references/milky-way/inside/visible.look.json --out sky.png                           # one sky
references/milky-way/inside/draw.sh <calm scene> <NGC 2207 scene> <out dir>                       # the ten of #588
$P references/milky-way/tools/wholesky.py figures figures.json sky.png ...                          # the figures, by cause
```

`inside/` holds the two looks (`visible`, `stars`), the calm disk's scene (`calm.scene.json`: NGC 2207's
galaxy alone, run at 8 M by `hires`) and `figures.json`, the ten skies' figures and their gap to the
references split by the ticket that should close it.
