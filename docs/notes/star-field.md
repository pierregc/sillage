# Point stars with the brightness and the colours of a real field (#590)

Part of #578 (the inside of a galaxy), after #587 ([milky-way-reference.md](milky-way-reference.md)) and #588
([whole-sky.md](whole-sky.md)), and before #589 by Pierre's order of 2026-12-16: on Sillage's skies the colour is
what the eye sees first. #588's skies were one orange, the plane 5 to 7 tolerances too red, and their stars sand,
one size, one brightness. On the NGC 2207 film Pierre saw the same from inside: every point the same size, spread
alike, one galaxy all yellow, the other all white. This note says what a flight's `"starField": true` changes,
what it gives on the film's dive and on #588's skies beside Gaia's figures, and what stays open. The sheets, the
4K frames and the pass are on branch `assets/590-star-field`.

**In short.**

- **One switch in a flight's `inside` block, off by default.** Metal draws it from a third library of the same
  text with `SILLAGE_STAR_FIELD` defined, only for a flight that asks for it; without it the film's eight dive
  views under both looks and two 4K stills of NGC 2207's look from outside are the same to the bit, and the
  engine fixtures give what they gave before.
- **Brightness**: each particle's brightest eight stars are drawn as the brightest of a population are, far apart
  from one particle to the next (the brightest of one particle a third of its share at the median and twelve
  times it in one in a hundred, a young particle's wider still); its fainter stars give most of their light back
  to its glow, so the faint end melts into a milky light.
- **Size by brightness**: the light the cap takes from a star more than three times over it comes back as a soft
  halo round it, at most twelve times what its point keeps; the rest stay points. On a slow pass the largest bright
  patch is 6 pixels in 1080p and no star twinkles more than before.
- **Colour by age**: a star's colour is its own temperature's, drawn from its population's mix (the blue of a
  young population's few hot stars, white for its many, yellow to orange for the old, red giants among them),
  through a camera balanced at 6000 K; the near particles' glow takes its population's colour too, and the
  look's palette tints both at a tenth. The two galaxies of NGC 2207 now share one mix.
- **Against Gaia**: on the five skies of #588 the plane's colour comes from 1.28 to 1.48 down to 0.32 to 0.46
  (the references 0.05 to 0.39), the bright stars' colour spread from 1.0 to 1.5 down to 0.59 to 0.70 (0.42), the
  stars per tenfold fainter as drawn from 1 755 to 41 620 down to 185 to 1 782 (ESO's photograph 704), and the
  brightest hundred's share of the light from 0.0002 to 0.002 up to 0.0014 to 0.004 (0.0032). The points' share
  of the band rises but stays short (0.05 to 0.13 against 0.17).

## What a flight sets

Every field is in the flight's `inside` block, beside the point stars' others ([flights.md](flights.md)):

| field | default | what it does |
| --- | ---: | --- |
| `starField` | false | the switch: everything below is read only with it |
| `starBright` | 1 | the Pareto index of a particle's brightest stars (dN/dlog L as L to minus it); a young population's is 0.7 of it |
| `starGlow` | 0.8 | the share of the light of a particle's fainter stars, past its brightest eight, left in its glow |
| `starGiants` | 0.12 | the share of an old population's stars drawn as red giants (a young one's red supergiants at 0.4 of it) |
| `starWhiteK` | 6000 | the temperature drawn white: a camera's white balance |
| `starHue` | 0.35 | how strongly a star shows its own temperature against that white, in log (1 a blackbody's) |
| `starTint` | 0.1 | the look's own colour's share in the near light (0 the population's alone, 1 both multiplied) |
| `starHalo` | 1 | the share of the light the cap takes that the halo gives back (0 for no halo) |
| `starHaloFrom` | 3 | how many times the cap a star passes before it has a halo |
| `starHaloMost` | 12 | the most a halo holds, in times the light its point keeps |
| `starHaloSize` | 1.6 | the halo's width, in pixels of a frame 2160 high |

`starShare`, `starTail`, `starPeak` and the rest keep their meaning; under the field `starColours`, `starOldK` and
`starYoungK` are not read, and `starTail` only past the eighth rank.

## How it is drawn

**Brightness.** A particle stands for some ten thousand suns, and which of its few giants or hot stars it holds
is chance: that is what makes one particle's brightest star ten times another's at the same distance, and it is
what the rank-to-minus-one shares of #357 left out, each particle's brightest star the same share of the same
light. By Rényi's representation the brightest of N stars drawn from a Pareto law of index a is
exp(sum over j >= k of e_j / (a j)) for rank k, the e_j exponential draws shared by every star of the particle.
`fieldFactor` draws the first eight ranks so, each e_j held under 4, the product over its mean in closed form,
so a rank keeps its share on average (a test holds it within 3 % over 200 000 particles, old and young) and a
particle's stars stay in order. a is `starBright`, 0.7 of it for a young population, whose light sits in fewer
stars. Past the eighth rank the share is the rank's with #357's Pareto tail, times 1 - `starGlow`; the light
taken off stays in the particle's splat, which the closed form of the drawn stars' shares (`fieldStarLight`)
gives back, so a particle keeps its light whatever it draws. Gaia's counts give the index: 10 stars per tenfold
fainter from G 9 to 14 is a Pareto index of one in the counts.

**Size.** A star's point is held under `starPeak` times white as since #357; the light the cap took is carried
to the star's vertex in the splat's `spikes` (a point star has none), and past `starHaloFrom` times the cap it
comes back as a halo: a Moffat profile of index 2, `starHaloSize` wide, cut where it falls under about a hundredth
of the point, round the star's streak, over its exact integral, so it keeps its light wherever the star falls
among the pixels (a test sums it over the pixel grid within 2 % for six places and streaks). It saturates at
`starHaloMost` times the point: a star nearing the eye grows a little and stops, which is the other edge of
#510.

**Colour.** `fieldKelvin` draws a star's temperature: with `starGiants` (less among the young) a red giant at
3900 K, a young population's red supergiant at 3600, each 8 % either way; otherwise its population's light-weighted
temperature (`StellarPopulation`'s table, the same the splat reads, with the metallicity's warming), 8 % hotter
for the old since the giants are drawn apart, cooling with rank for the young from the blue of the few stars that
carry the light to the white of the many, spread 10 % for the old and 25 % for the young. `fieldColour` sees it
through a camera balanced at `starWhiteK`, takes its departure from white to `starHue` in log (a photograph's
star colours are far softer than a blackbody's against white, and the look's saturation comes after: 1.8 in
NGC 2207's), and tints it by the look's own colour for that particle at `starTint`. The splats of the near field
take their population's mean through the same camera, the look's nebula colour mixed in as before for gas still
lit, faded out over the near field's window: past `field`'s far distance the look paints as it always did.

The three numbers that set the colour were chosen on the skies (below): with the white at 5200 K the near field
was blue, at 6500 K and the full blackbody hue the stars' colours spread 1.6 against the photograph's 0.42, and
with the look tinting at a quarter the plane came back to 0.6.

## The film's dive

The eight views of `views.flight.json` (the frozen moment, 400.75 Myr of the 8 M take, the film's inside block
with one subframe): IC 2163 from 3.2 kpc over its disk (the film at 63 s) and from 2 kpc looking at NGC 2207
(70 s); NGC 2207 from 3.2 kpc under its arm (108 s, 116 s) and its centre (134 s); #580's arm from 0.3 kpc, in
the plane along the dust layer, and inside IC 2163.

![The views under the film's look](https://raw.githubusercontent.com/pierregc/sillage/assets/590-star-field/views-lanes.jpg)

![1:1 crops](https://raw.githubusercontent.com/pierregc/sillage/assets/590-star-field/crops.jpg)

- **The sand turns into a field**: a few white and blue-white stars with soft halos stand over many faint ones and
  a grey glow, some yellow and orange among them; the orange grain of every pixel is gone.
- **The colours follow age**: NGC 2207's arm, young, reads blue-white; IC 2163's bulge seen from inside it reads
  pale gold, its disk grey-white. Inside, both galaxies share one mix; NGC 2207 seen whole from IC 2163, past the
  near field, keeps its look's gold.
- **What it leaves**: the film's red dust glow and the pink nebulae are the look's and are as they were; the dense
  grain of the faint stars is finer and fainter but still there at 1:1; it is 8 M particles' worth of stars.

## The whole sky against Gaia

The five skies of #588 drawn again with `references/milky-way/inside/draw.sh <calm> <pair> <out> --inside
'{"starField": true}'`, visible look. `star_decade` is new in `sky.py measure` (not scored): the stars per tenfold
fainter as the picture draws them, from rank 30 to 3000.

![The skies](https://raw.githubusercontent.com/pierregc/sillage/assets/590-star-field/skies.jpg)

![The centre, 120 by 40 degrees](https://raw.githubusercontent.com/pierregc/sillage/assets/590-star-field/skies-centre.jpg)

| figure, before -> star field | calm-inner | calm-arm | calm-between | calm-third | ngc2207-arm | ESO, Gaia |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `colour_plane` | 1.28 -> 0.46 | 1.32 -> 0.32 | 1.48 -> 0.43 | 1.37 -> 0.33 | 1.41 -> 0.35 | 0.05, 0.39 |
| `colour_spread` | 1.04 -> 0.63 | 1.18 -> 0.61 | 1.47 -> 0.61 | 1.21 -> 0.59 | 1.33 -> 0.70 | 0.42 |
| `colour_bright` | 0.12 -> -0.03 | -0.18 -> 0.01 | -0.44 -> -0.03 | -0.30 -> -0.02 | -0.53 -> 0.05 | -0.01 |
| `star_span` | 0.61 -> 0.81 | 0.69 -> 0.91 | 0.94 -> 1.27 | 0.70 -> 1.00 | 0.59 -> 0.70 | 1.00 |
| `star_decade` | 22 069 -> 569 | 30 302 -> 185 | 1 755 -> 571 | 32 844 -> 511 | 41 620 -> 1 782 | 704 |
| `top100_share` | 0.0002 -> 0.0014 | 0.0008 -> 0.0035 | 0.0020 -> 0.0039 | 0.0010 -> 0.0040 | 0.0005 -> 0.0018 | 0.0032 |
| `point_share` | 0.027 -> 0.048 | 0.103 -> 0.134 | 0.073 -> 0.086 | 0.100 -> 0.125 | 0.065 -> 0.093 | 0.17 |
| score | 4.52 -> 3.90 | 5.01 -> 5.56 | 6.24 -> 4.55 | 7.69 -> 5.68 | 4.41 -> 3.03 | 0.00 |

- **The colour is closed but for a little**: the plane is grey-white with the band's centre pale gold, within the
  references' range on three skies and just outside it on the two others; the stars' colours spread half as far
  again as the photograph's, no longer three times as far, and the brightest are no bluer than the rest, as on
  the photograph.
- **The range of brightness moves to Gaia's**: on the calm skies the brightest thousands span as many decades as
  the photograph's (`star_decade` 185 to 571 against 704, from 1 755 to 32 844) and the brightest hundred carry
  their share of the light (0.0014 to 0.0040 against 0.0032, from 0.0002 to 0.0020). NGC 2207's sky moves the
  same way and less: its eye stands in an arm, where the near particles' faint stars outnumber the rest.
- **The score** falls on four skies of five; on `calm-arm` it rises, because the score follows its worst figures,
  which are now the clustering of bright stars (`cluster_red_1`, `blue_over_glow`) and the centre's contrast:
  the young groups' (#589) and the dust's (#577). Those figures also swing by several tolerances between two
  settings that change nothing in how stars group, on skies of a hundred thousand detections; they rank, they do
  not judge.
- **The points' share** of the band rises from 0.03 to 0.10 to 0.05 to 0.13, short of the photograph's 0.17: the
  band's light is the far disk's glow, and its points are the near particles'.

## Moving: no twinkle, no disc

`pass.flight.json` glides 20 pc above NGC 2207's plane along the arm, 300 pc in 8 s, time frozen, four subframes,
1080p, the film's look. Over its 241 frames the brightest 300 stars of each frame, matched in the next, change
their light by a median of 6.5 % (8.7 % before) and 28 % at the 90th centile (32 %), compression included; the
largest patch over 0.9 of white is 6 pixels (2 before): a bright star is a point with a small halo, and none grows
into a disc as it passes.

## Cost

The halo enlarges only the points of the stars past three times the cap, and the field draws as many stars
(50.6 M a render at the most on the views). Not timed alone (the GPU was shared): eight 4K keys took 24.4 and
19.4 s under the two looks with an early setting that gave every star over the cap a halo, against 22.2 and
16.7 s without the field.

## What stays open

- **Pierre's eye** on the dive's views and the skies: the done-when's first line is his.
- **CUDA (#592)**: the field's arithmetic is shared text and the CUDA engine compiles it (`kernel-check.sh`
  passes, `InsideUniforms` is 304 bytes and `SplatUniforms` 496 on both sides, the volume's fields of #582 after the field's), but its rasteriser does not draw
  the halo and nothing of it is checked against Metal on the CPU target. #592 ports the halo and adds a fixture.
- **The dust** is still an orange stripe along the plane and a dark mask over IC 2163's bulge, the look's; #577.
- **The faint grain** at 1:1 from inside an arm: finer and fainter but present; more stars a particle, or a
  coarser `starGlow`, trade it against the stars' crispness and the cost.
- **A galaxy seen whole from inside another** keeps its look's palette past the near field; a colour window wider
  than the stars' would give it the field's colours too, if Pierre wants the pair one mix at every distance.
- **#510**: the halo is bounded (`starHaloMost`), and a near star stays a point with a small halo; the zigzag is
  `heldLengths`'s, untouched here.
- Known failures on `main`, not touched: `metalDrawsTheInsideFrame`, `metalGivesTheHoleFixturesToTheBit`,
  `aMeasuringRunDoesNotCheckpoint`, and `dev.sh check`'s lint (#444).
