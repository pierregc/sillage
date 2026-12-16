# The Milky Way from inside, in numbers: Gaia's sky and ESO's panorama (#587)

Part of #578 (the inside of a galaxy). Pierre, 2026-12-16: the reference for the inside of a galaxy is the Milky
Way as Gaia sees it, the working base and the goal; and, from the dust baseline ([dust-baseline.md](dust-baseline.md), #580), the word for it is
*milky*, a glow as the Milky Way looks in the night sky, not dots. This note says what was gathered, what each
figure reads and gives on the references, whether the tool tells the references from spoilt copies of them,
and what in Gaia's sky belongs to the place the Sun happens to stand. Everything is in `references/milky-way/`
([README](../../references/milky-way/README.md): files, credits, licences, commands); the pictures, Gaia's counts
and the sheets are on branch `assets/587-milky-way`.

**In short.**

- **Two kinds of figure.** The catalogue gives the sky in linear light and in numbers of stars
  (`catalogue.json`, from 1 811 709 771 sources); a picture gives it through a tone curve and an eye
  (`targets.json`, read by `tools/sky.py` from any whole-sky image). They do not agree, and the gap is itself a
  finding: ESA's map and ESO's photograph are two drawings of one sky that differ by about two tolerances on
  the band's brightness, its width, its colour and how deep its dark clouds look.
- **The band is thin in stars, wide in light.** In counts the band is 6 degrees wide towards the centre, 19
  towards the anticentre; in light 16 and 25, because the light is carried by near, bright stars spread all
  over the sky. The plane holds 60 times the stars of the poles but only 6.4 times the light.
- **A few stars carry the light, but not most of it.** The 100 brightest carry 5 % of all the starlight Gaia
  sees, the naked-eye stars 15 %; half the light is in stars of G 9 to 15, which no eye separates. That is the
  glow. Stars per tenfold fainter: 17 from G 4 to 9, 10 from 9 to 14, 6 from 14 to 19.
- **Bright blue stars group; faint red ones are gated by dust.** In cells of 1 degree the 2500 brightest blue
  stars are 11 times more clustered than the brightest red, and their clustering falls by a factor 8 from 1 to
  4 degrees (clusters and associations). The faint red stars are about as clustered at 1 degree but stay so at
  4 (a factor 1.6): their counts are cut by dark clouds, not gathered.
- **Colours follow latitude.** The light of the plane is 0.28 magnitude redder in BP-RP than at 15 to 30
  degrees and the centre 0.50 redder than the anticentre; 56 % of the sources within 5 degrees of the plane are
  red (BP-RP >= 1.75), 26 % above 30 degrees.
- **The tool separates the references from their copies.** Both references score 0.00 to 0.01; their blurred,
  dimmed and colourless copies 1.16 to 6.26. The dimmed copies are the closest call (1.16): only the darkness of
  the sky away from the band reads a lowered exposure firmly.

## What was gathered

- **Gaia's whole sky, as ESA draws it** (EDR3, whose sources and photometry are DR3's): *The colour of the sky
  from Gaia's Early Data Release 3* in its equirectangular version (4k on the assets branch, 16k from ESA), and
  *The density of stars* (8k, grey). ESA/Gaia/DPAC, acknowledgement A. Moitinho (and M. Barros for the
  density), CC BY-SA 3.0 IGO. The colour map is the total flux and colour of the stars in each pixel, drawn with
  a strong stretch: the poles are grey, not black.
- **Gaia's counts, from the archive** (`tools/gaia.py`), aggregated by HEALPix index rather than row by row:
  every source per 0.46 degree pixel with its G, BP and RP fluxes summed and the faint red and blue stars
  counted (`map7`); counts by magnitude and colour per 7 degree pixel in a random 1 % (`cube3`); the 177 427
  stars brighter than G 9 one by one (`bright`); and the Yale Bright Star Catalogue for the brightest, which
  Gaia saturates or misses (nothing brighter than G 1.7 is in DR3, where the sky has some twenty stars). The archive cancels an anonymous query after about 45 seconds and has no CASE: the full
  pass is cut into the 192 level-2 HEALPix pixels (source_id ranges, 25 minutes three at a time) and the
  populations are counted with arithmetic indicators.
- **A photographed panorama**: ESO's *The Milky Way panorama* by S. Brunier (`eso0932a`, GigaGalaxy Zoom,
  2009), 6000 x 3000, equirectangular in galactic coordinates, ESO/S. Brunier, CC BY 4.0: the original TIFF
  for the measures, the large JPEG for `references/dust` (#579). It is a mosaic of photographs taken from the
  ground over months: planets are in it, and the sky's own glow was flattened when it was mounted.
- **Gaia's catalogue drawn as a camera would** (`gaia-linear.png`, `tools/catalogue.py --render`): the stars
  fainter than G 9 as a glow, the brighter ones as points of their own flux and colour, in linear light with no
  stretch. It is the third picture on the sheets, not a reference: it is ours.

![The pictures](https://raw.githubusercontent.com/pierregc/sillage/assets/587-milky-way/references.jpg)

## How a picture is read

`tools/sky.py` takes any whole sky drawn as these are (galactic coordinates, the centre in the middle,
longitude growing to the left; equirectangular or Hammer-Aitoff), decodes its 8-bit sRGB to linear light and
resamples it by area onto one grid of 0.1 degree, so that pictures of any size are read at one scale. ESA's map
at 16k gives the 4k's figures within 0.6 of a tolerance, but for the glow's colour variety (a whole tolerance
lower) and the point stars, which that map does not draw.
Point stars are peaks five times the local noise over the 5-pixel median; the median is the *glow*.

| figure | what it reads | ESO's photograph | ESA's Gaia map | the catalogue drawn linearly |
| --- | --- | ---: | ---: | ---: |
| `band_width_inner` | the band's full width at half maximum towards the centre, degrees, glow over the polar floor | 7.0 | 10.0 | 10.9 |
| `band_width_outer` | the same towards the anticentre | 11.6 | 24.5 | 28.0 |
| `centre_contrast` | log10 of the centre's band light over the anticentre's | 0.73 | 0.55 | 0.53 |
| `plane_to_pole` | log10 of the light within 5 degrees of the plane over that above 60 | 1.44 | 1.87 | 1.58 |
| `band_level`, `pole_level` | display value of the band's median and of the polar sky, 0 to 1 | 0.23, 0.028 | 0.53, 0.033 | 0.31, 0.020 |
| `dark_share` | share of the band dimmed under half its envelope | 0.30 | 0.075 | 0.052 |
| `dark_depth` | median ln(envelope / light) of the dimmed places | 1.00 | 0.91 | 0.87 |
| `dark_size` | log10 of the area (square degrees) of the cloud holding the median dimmed pixel | 2.0 | 1.2 | 1.1 |
| `dark_largest`, `dark_slope` | the largest cloud's share of the dark area; slope of N(> A) from 0.1 to 10 square degrees | 0.18, -0.77 | 0.20, -0.63 | 0.26, -0.53 |
| `cluster_blue_1`, `_4` | log10 excess variance of the bluer half of the 5000 brightest stars in 1 and 4 degree cells, over an 8 degree trend | 0.12, -0.40 | - | -0.02, -0.58 |
| `cluster_red_1` | the same for the redder half, 1 degree | -0.47 | - | -0.60 |
| `cluster_glow_1`, `_4` | the same for the red glow, stars removed | -0.08, -0.22 | -0.67, -0.82 | -0.64, -0.82 |
| `blue_over_glow` | bright blue stars' clustering over the glow's, 2 degrees, log10 | -0.01 | - | 0.55 |
| `star_span` | log10 of the 10th brightest star's flux over the 10 000th's, as drawn | 1.00 | - | 0.47 |
| `top100_share` | the 100 brightest stars' share of the whole sky's light, as drawn | 0.003 | - | 0.002 |
| `point_share` | share of the band's light in point stars | 0.17 | - | 0.20 |
| `colour_plane` | 2.5 log10(red / blue) of the light within 5 degrees | 0.05 | 0.39 | 0.59 |
| `colour_gradient`, `colour_centre` | the plane minus 15 to 30 degrees; the centre minus the anticentre | 0.05, 0.25 | 0.71, 0.70 | 0.31, 0.53 |
| `colour_variety` | spread (16th to 84th centile) of the glow's colour over the band's 1 degree cells | 0.41 | 0.70 | 0.51 |
| `colour_spread`, `colour_bright` | spread of the 5000 brightest stars' colours; the 100 brightest against ranks 1000 to 5000 | 0.42, -0.01 | - | 0.51, -0.01 |

The targets (`targets.json`) are the photograph and ESA's map, each figure's range between them widened by a
tolerance: half their gap, a fifth of their size, or a floor below which the eye sees nothing, whichever is
largest. Figures of point stars come from the photograph alone. A score is the power mean (p = 4) of each
figure's distance outside its range in tolerances: 0 inside every range, near the worst figure otherwise.

![The dark clouds as the tool finds them](https://raw.githubusercontent.com/pierregc/sillage/assets/587-milky-way/dark.jpg)

**Dark clouds.** The glow's fall with latitude is taken out first (each row divided by its 80th centile over 30
degrees of longitude); an upper envelope is then smoothed at 2 degrees with every dip filled, eight times, and
a place is dark where the light is under half the envelope, within 15 degrees of the plane where the band is
over a quarter of its brightest at that longitude. Clouds wider than about 30 degrees of longitude are partly
taken as the band's own shape: the darkening of the whole inner plane is not counted, the rifts in it are. The
photograph shows four times the dark share of Gaia's map: it was taken in visible light, which dust stops
more than Gaia's broad red-leaning G band does, and its tone curve deepens the rifts where ESA's stretch fills
them. Its clouds join into one network along the Great Rift (a median cloud of 100 square degrees).

## The catalogue's figures

From `catalogue.json` (`tools/catalogue.py`), on every source of DR3:

- **The band.** Width at half maximum in light (G flux): 16 degrees towards the centre, 25 towards the
  anticentre; in counts 6 and 19. Light within 5 degrees of the plane over light above 60: 6.4 times (0.81 in
  log10); counts, 60 times (1.78). The centre's band over the anticentre's: 2.6 times in light, 13 in counts.
- **Range of brightness.** Stars per tenfold fainter: 16.7 from G 4 to 9, 9.7 from 9 to 14, 5.9 from 14 to 19
  (an infinite uniform space would give 31.6: the disk thins out, then dust and Gaia's limit cut). Share of the
  light by magnitude: G < 6, 16 %; 6 to 9, 22 %; 9 to 12, 26 %; 12 to 15, 21 %; 15 to 18, 11 %; fainter, 4 %.
  The 100 brightest stars (to V 2.6, from the Bright Star Catalogue) carry 5.2 % of the starlight Gaia sees, the
  stars to V 6 15 %.
- **How stars group** (log10 excess variance in cells over an 8 degree trend, within 30 degrees of the plane):

  | cell | 2500 brightest blue (G < 5.7, BP-RP < 1.13) | 2500 brightest red | faint red (G 18-19, BP-RP >= 1.75) | faint blue (BP-RP < 1) | red light |
  | --- | ---: | ---: | ---: | ---: | ---: |
  | 1 degree | 0.14 | -0.90 | 0.07 | 0.07 | -0.65 |
  | 2 degrees | -0.18 | -1.03 | -0.01 | 0.03 | -0.83 |
  | 4 degrees | -0.75 | (none) | -0.12 | -0.05 | -1.00 |

  The bright blue stars are clusters and associations, a scale of a few degrees at a few hundred parsecs; the
  bright red ones, giants of every age, are as smooth as chance at 4 degrees. The faint stars of either colour
  are clumped at every scale by the dark clouds that hide them; the light, summed over all, is smoother still.
- **Colours.** BP-RP of the summed light: 1.38 within 5 degrees of the plane, 1.06 above 60; the plane is 0.28
  redder than 15 to 30 degrees and the centre 0.50 redder than the anticentre. Median BP-RP of a source: 1.98
  within 5 degrees, 1.14 above 30. Red sources (BP-RP >= 1.75) are 56 % within 5 degrees, 27 % from 5 to 15,
  23 % from 15 to 30, 26 % above; blue ones (BP-RP < 1) 4, 12, 25 and 35 %. By brightness the median holds
  between 1.0 and 1.25 down to G 15 and rises to 1.5 to 1.6 from G 16 to 20, where the distant reddened giants of
  the plane outnumber the near dwarfs.

![The catalogue's curves and the check](https://raw.githubusercontent.com/pierregc/sillage/assets/587-milky-way/figures.png)

## The check: spoilt copies must lose

`sky.py check` scores each reference and three copies of it: blurred (a Gaussian of 0.3 degree on linear light),
dimmed (three stops, encoded again in 8 bits) and colourless (the luminance in all three channels), each
against both references and against its own picture alone.

| picture | as it is | blurred | dimmed | colourless |
| --- | ---: | ---: | ---: | ---: |
| ESO's photograph | 0.01 | 6.26 | 1.16 | 2.11 |
| ESA's Gaia map | 0.00 | 1.27 (1.27 against itself) | 1.16 (1.52) | 1.39 (2.52) |

Every copy loses. What sinks each: blurring wipes the point stars (their clustering at 1 degree, `cluster_red_1`
+12.8 tolerances on the photograph) and, on Gaia's map, which has no stars to lose, smooths the grain of the
polar sky (its median falls, +2.4) and joins the dark clouds into fewer larger ones (+1.8); dimming darkens the polar sky (`pole_level` +2.4); taking the colour out zeroes the spread of
the stars' colours (+4.2) and the variety of the glow's (+2.8). Two weak points, said plainly: the dimmed copy
is caught by one figure only, because the two references differ so much in how bright they draw the band that
its tolerance is wide; and each reference left out of the targets is 1.80 from the other, further than either dimmed
copy and the colourless copy of Gaia's map are from both. The figures tell a spoilt picture from its own reference firmly; between two
honest drawings of the sky they leave room, which a Sillage frame will get too.

![The references and their copies](https://raw.githubusercontent.com/pierregc/sillage/assets/587-milky-way/copies.jpg)

## Where Gaia stands, and what follows for a comparison

Gaia sees the Galaxy from one place: in the plane, about 8.2 kpc from the centre and some 20 pc above the
mid-plane, in a quiet stretch between two arms, inside a cavity of hot thin gas about 100 to 200 pc across (the
Local Bubble). It is complete to about G 20.7 away from the crowded bulge, and in the plane it is blind past a
few kiloparsecs, where dust has taken all the light. What in its sky comes from that place:

- **The nearest clouds are the largest.** Ophiuchus, Taurus, Orion, Lupus, the Aquila Rift, the Coalsack lie 100
  to 500 pc away: they cover tens of square degrees and reach 15 to 25 degrees from the plane, along the tilted
  ring of the Gould Belt (north of the plane towards the centre, south towards the anticentre). The size of the
  largest clouds, `dark_largest` and the clouds off the plane say how near the camera stands to its nearest
  cloud, not what dust a galaxy has. With the Sun inside a bubble no cloud covers half the sky.
- **The centre is half hidden.** The bulge is 8 kpc away behind some 30 magnitudes of dust in the plane: it
  shows through windows a few degrees off it. `centre_contrast` is the bulge dimmed by the disk between; a camera
  in a galaxy with less dust, or nearer the centre, sees a far brighter one.
- **The band's width is a distance.** A disk 300 pc thick seen from inside fills a band whose width in degrees is
  set by how far one sees along the plane: 2 kpc of view give about 9 degrees, 20 kpc less than one. Dust sets
  that horizon for Gaia; towards the anticentre the disk also ends, so the stars seen are nearer and the band
  wider. The band of a Sillage frame will be as wide as its own dust lets it see.
- **The brightest stars are neighbours.** Nearly all stars to G 6 are within a few hundred parsecs and spread
  over the whole sky; the bright blue ones gather in the few associations near the Sun (Scorpius-Centaurus,
  Orion, Perseus). Their clustering at 4 degrees counts those few groups: a camera elsewhere draws its own
  handful, at other scales.
- **The Sun sits a little above the plane**, so far stars of the plane lie a fraction of a degree below the
  equator of the sky; nothing in these figures reads that.
- **Outside the Galaxy**: the Magellanic Clouds, Andromeda and, in the photograph, two planets. Gaia also leaves
  stripes of its scanning law in the faint counts, and misses the brightest stars, which the Bright Star
  Catalogue gives.

For a comparison, a Sillage whole sky should be drawn from a place like Gaia's (in the disk's plane, some 8 kpc
from the centre of a spiral of the Milky Way's size, between arms) and judged on the figures that belong to the
galaxy: the band's width and its rise towards the centre, the colour of the light by latitude and towards the
centre, the share and depth of the dark clouds, the share of light carried by the brightest stars, the clustering
of bright blue stars at 1 degree against that of the faint and red. The sizes of the largest clouds, the
clustering of the brightest at 4 degrees and anything off the plane belong to where the camera stands, and must
be read with the camera's surroundings in view, not against Gaia's numbers.

## What none of the figures sees

The milky texture Pierre asks for: the grain of a glow made of countless unresolved stars against a field of
dots is read only indirectly, by `point_share` and `star_span`. A frame of evenly spread stars of one size, the
fault the epic names, should show in `star_span` (too narrow), `cluster_blue_1` (too low) and `point_share`
(too high); that is the next ticket's test, on a real Sillage sky beside this one.
