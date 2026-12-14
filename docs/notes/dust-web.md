# A web of dust that turns without tearing (spike #173)

Pierre pictures dust as fine interlaced filaments, like a spider web, turning with the galaxy
(faster near the centre) without tearing all the time, so the overall structure holds. On the
2026-10-30-b night it read as coarse blobs. The question: can dust be drawn as such a web, and
still follow the material where an encounter tears a disk, at a frame cost worth paying.
Three candidates were built and compared: a web of filaments carried by the rotation curve and
renewed before it shears (1), finer particle dust (2), and the web where the disk is intact with
particle dust where it is torn (3). Answer: (3), merged behind the look field `dustWeb`, off by
default; the look holds, but as built it cost far too much to ship, and #200 made it cheap (the
last section). The sheets and 1:1 crops are on the branch `assets/173-dust-web`.

## What the dust is made of now, and why it reads as blobs

A disk draws 14 to 38 % of its particles as dust (`dustFraction`), laid down on the inner edge
of the arms in a layer under half the disk's thickness. Each grain is a Gaussian splat 1.3 times
a star's kernel, whose width is the three-dimensional spacing read off the solver's tree, and
its opacity is multiplied by the lane factor read at the grain's centre: one, plus seven times
the squared arm wave, times `laneDetail` (two octaves keyed on the wound angle, in the pattern
frame, see [gas filaments](gas-filaments.md)). So the finest dust there is, is one grain. Seen
face-on a thin layer stacks few grains per kernel ([gigantism](gigantism.md)), and at 2 M a dust
clump comes out as a dark blot ringed with orange specks, each speck a star dimmed by one grain;
along the arms the lanes are broad orange smears.

What failed before, and what a web has to avoid (`gas-filaments.md`): filaments taken from the
complexes made a mat that lost the arms; strands stretched round the azimuth made rings; strands
laid along the spiral were sheared away within an orbit, as anything carried by the material
must be. Hence the bounded-shear construction: a texture carried by the flow only for a bounded
time and cross-faded with a fresh one (Max and Becker 1995, Neyret 2003).

## The test bed

- **An isolated calm disk.** Première of `2026-10-30-b/scene-0031` alone, moved onto the calm
  disk of #172 (clumpiness 0.05, the young population at 0.5, mass contrast 0.3, streaming,
  a tenth of the lopsided term, the paint at 0.9 of the circular rate), Toomre Q 1.33, scale
  length 5.55 kpc, a third of its disk drawn as dust, laid face-on in the xy plane. 2 M particles
  and a live halo of 3 M, a step of 0.074 Myr, 2000 steps settled (149 Myr) and 4200 captured
  over 312 Myr, 300 frames, one in two kept (1.9 GB). 38 min on a GPU shared with five other
  jobs. It turns once in 45, 70, 117, 217, 334 and 471 Myr at 0.25, 0.5, 1, 2, 3 and 4 scale
  lengths, so the captured stretch is a turn and a half at two scale lengths. Seen face-on
  (elevation 1.52), at 60 degrees and edge-on, framed 22 kpc.
- **The encounter** `2026-10-30-b/scene-0031` at 2 M, and `scene-0030` at 8 M for what more
  grains buy. Both are scenes from before the calm disk.
- **Hand-made looks**: `hubble` (dust 0.45), `webb` (0.08) and `ember-dust` (0.35), drawn at
  4K. #174 keeps dust out of the generated styles meanwhile.

`scripts/spikes/dust-web-spike.sh` runs the disk and draws it today and with the web,
`scripts/spikes/dust-web-sheet.py` lays the stills out, `scripts/spikes/dust-web-metrics.py` splits a still's
dust structure by scale against the same still drawn with no dust.

## Candidate 1: the web

**The field.** A lace in each disk's own plane, in cells of 0.18 scale lengths (1.0 kpc for
Première, held between 0.4 and 1.6 kpc): the plane is warped by a slow noise (up to 1.1 cells),
then ridged noise of three octaves, each weighted by the ridge above it, gives threads that
branch, Voronoi walls drawn each at a strength of its own give membranes that never close into a
honeycomb, and a slow noise opens clear holes. Divided by its mean. Crackle glaze, soap foam and
plain ridged veins were tried on the CPU first and read as exactly that; the mix is what reads as
dust. A quarter of the dust is kept even under it: without that, a dense clump opens onto
whatever bright knot it holds and the inner disk burns white. What is left puts 40 % of the dust
in the densest fifth of the area, a median of 0.81 of the mean and a 95th percentile of 2.2.

**Carried round, never wound up.** Each point of the lace is turned back by the disk's own angular
rate at its radius times the time since its copy rested, so the web turns with the material, the
centre faster than the edge. The rate is the equilibrium rotation curve of the galaxy
(`DiskEquilibrium.circularSpeed`) sampled at eight radii from a quarter to nine and a half scale
lengths; the probe's measured rate of the material in the middle zone sits at 0.83 to 0.97 of
the curve at two scale lengths, and the zone is centred a little further out, where the curve is
lower, so the two agree to a few per cent and the web drifts from the matter by a tenth of a
radian at most before it is renewed. Two copies run half a period apart, each fading in and out
as sin squared, so their weights always sum to one; dividing their mixed deviation by the root
sum of the squared weights keeps the contrast through the cross-fade. A copy rests unsheared a
quarter of the way into its life: both copies of any cross-fade then lean the same way, where a
rest at half life made them cross-hatch at the half-way blends. Every renewal draws the lace
from a fresh offset, so no moment repeats. The period is a quarter of a turn at two scale lengths
(54 Myr for Première, a renewal every 27 Myr): a third left long straight streaks in the inner
disk, where the shear is strongest, and a fifth made the web boil.

**Per fragment, thinner than a grain.** Each grain's splat reads the lace at the point where the
ray through each of its pixels meets the disk's mid-plane, which is the same point whichever
grain the pixel belongs to, so overlapping grains draw one web and an inclined disk shows it
foreshortened. Past 75 degrees the stretch is capped. As a wall (a tenth of a cell) shrinks from
two accumulation pixels to half of one, the lace fades to its mean rather than shimmer, so a
galaxy small in the frame gets smooth dust rather than aliased threads. Sparse grains would show the
web only inside their own blots, so a grain under the web is drawn twice as wide (its column
kept): the grains merge into one layer and the lace, not the grains, says where the dust is thin.

**Only on a disk.** The web is weighted by how intact the solver says the disk is (`1 -
disruption`, the measure that already fades the painted arms), by how near the plane a grain is
(full within 0.3 scale lengths, none past 0.8: a disk an encounter has begun to warp keeps it), by
being inside 5 to 7 scale lengths, and by the view: it fades out between 70 and 83 degrees of
inclination, so edge-on draws what it always drew. Its own pipeline (`dustWebVertex`,
`dustWebFragment`), chosen only when `dustWeb` is above zero, so a look without it draws the
same bytes as before: checked against main on the disk preset with three looks and on two frames
of scene-0031's take. (`--selftest` could not prove it: two runs of main itself differ tonight.)

## Candidate 2: finer particle dust

Grains drawn at half a star's kernel at the same count (a spike-only knob, not merged): the
same column on a quarter of the area, so fewer pixels see dust and each sees four times more.
Face-on the clumps turn to sand, the lanes thin out and the frame brightens, since
`exp(-tau)` rewards the gaps; at 1:1 it is the speckle of today, finer. More grains are the other
half of this candidate and need a run: the 8 M take of scene-0030, before its passage, draws
grains 1.6 times finer and four times denser. The speckle is finer and the dust gathers into
compact dark knots, but it is still grains, and it still shears with the matter, which no count
changes (`enc8.jpg`).

## Candidate 3: the web where the disk is intact

Candidate 1 as built is already this: the web is weighted by intactness and the envelopes, and
where they fall to zero the grains are back to their own width and their painted lane, which is
today's dust. In scene-0031 the solver starts flagging the two disks disrupted at 258 and 280
Myr and reads them fully torn at 284 and 290 Myr, before the pericentre at 304 Myr, so the web
fades out over 26 and 10 Myr, with the painted arms. Drawn on the torn disks anyway (candidate 1
strictly, a spike-only switch), at the pericentre the web lays a clean swirl over the collision,
a rotation the torn material no longer has; by 400 Myr the envelopes alone drop most of the torn
dust and it changes little.

**Takes written by `hires` carried no disk state.** The command line handed the take its
positions and centres but not the solver's `diskFrames`, so every take of the library reads as
intact on every frame (the app's own takes were fine). The painted arms never faded in a look,
an export or the editor, and the web would not either. #186 found the same while this spike ran
and fixed it in PR #193 ([director shots](director-shots.md)), so takes written from now on carry
their disk states. The encounter sheets of this spike read the disruption back from
`curves-hires.csv`, which the same run wrote correctly (`SILLAGE_DISRUPTION_CSV`, on the branch
`spike/173-prototypes` with the spike's other knobs: finer grains, the web on torn disks, the
period and the rest phase), and #198 made that the rule: a take holding no disk state reads it
from the curves beside it ([takes on disk](takes-on-disk.md)).

## What they look like

- **Face-on and at 60 degrees** (`disk-angles.jpg`, `disk-crops.jpg`): the web turns the blots
  and specks into dark filaments with tendrils, a fine brown lace over the inner disk and loops
  round clear holes; the lanes along the arms become filamentary. Measured against the same frame
  drawn with no dust, the mean dimming is unchanged (0.16 in log luminance face-on either way,
  0.23 against 0.24 at 60 degrees), but where it lives moves: 63 % of today's dust structure is
  finer than 3 px, the specks, against 45 % with the web, which puts 35 % between 12 and 48 px
  (filaments and lanes) against 19 %. Finer grains go the other way, 80 % under 3 px. The inner
  disk is brighter and less orange, since even dust reddens everything a little and a web leaves
  gaps; the lanes darker. At 60 degrees the inner filaments are stretched along the major axis by
  the shear and the foreshortening together, which is how inclined disks show their lanes.
- **Edge-on**: the same as today by construction.
- **Depth slabs**: the web writes into the same four slabs, so a star behind a filament is dimmed
  and one behind a hole is not, at the pixel; nothing else changes.
- **Télescope renderings** (`disk-looks.jpg`): Hubble shows the web best, its dust being the
  strongest; Webb's dust (0.08) is faint either way, and the glowing dust of Webb's own pictures
  is still not drawn (dust here only absorbs). `ember-dust` takes it as Hubble does.
- **Over a rotation** (`disk-rotation.jpg` and its 1:1 crops `disk-rotation-crops.jpg`, the
  camera turning at the material's rate at two scale lengths, 8 frames 16 Myr apart): today the
  dust is smooth orange arcs along the arms, where the paint lays it; the web keeps one character
  through the turn, dark filaments and tendrils gathered on the same arcs, fading and coming back
  every 27 Myr, never stretched past a quarter turn of shear.
- **The cross-fade does not show**: over 80 consecutive frames (83 Myr, three renewals), face-on
  with no film noise, the frame-to-frame change is 13.3 levels with the web against 13.1 today
  (the particles' own motion), and its largest step from one frame to the next 0.12 either way.
- **The encounter** (`enc.jpg`, `enc-crops.jpg`): before the passage the approaching disks show
  the web where today shows orange speckle; once both disks read as torn, from 290 Myr, the
  hybrid draws exactly today's dust, and the web left on draws a swirl that does not belong there.

## What it costs

Measured alone on the GPU (the lock taken, no other job running, each run redone had one
started), `Sillage.app --replay` over the whole take at 2560 x 1440 at supersample 2, the size
of the canvas: the renderer's GPU time per frame, median and 99th percentile, in milliseconds.
The last column reads the lace without widening the grains (`dustWeb` 0.001: the lace is
evaluated in full, the grains keep their width).

| | today | web | lace only |
| --- | --- | --- | --- |
| scene-0031 at 2 M, its own Webb look and director shots | 12.8 (20.7) | 19.7 (104) | |
| scene-0031, Hubble, both galaxies in frame | 22.4 (32.0) | 77.4 (89.7) | 43.4 (49.6) |
| the calm disk, Hubble, face-on, filling the frame | 23.4 (25.7) | 179.6 (192.6) | 69.2 (72.3) |

The first pair, run twice, came out within 0.1 ms. As built the web is far too dear for anything
but stills, exports and judging: the lace is about ninety hashes evaluated twice per fragment,
and the dust is dozens of grains deep on a pixel, so a face-on disk pays it dozens of times per
pixel; widening the grains so they merge then multiplies those fragments by four. In the nights'
director shots, where the galaxies are small, it is +7 ms at the median, and the 99th percentile
goes from 21 to 104 ms, on the shots that come close. Neither half is the look's: the lace is
static in each copy's own frame, so it can be baked once into a tileable, mipmapped texture and
read in two filtered samples, and it only needs paying once per pixel, not once per overlapping
grain. That is #200, and the web goes into no style before it (#197). With `dustWeb` at 0
nothing of this runs.

## Recommendation

Candidate 3, the web where the disk is intact, as merged: `dustWeb` (0 to 1, default 0, the
editor's and the panel's "Toile des poussières", `sillage-render --dust-web`). It is the only one
that draws dust as a web, it holds its structure over a turn because nothing it draws lives
longer than a quarter of one, and it gives the torn material back to the particles, which follow
the tear. Finer grains alone make sand; more grains (8 M, now the night's hires) make finer
grains, not a web. Its cost as built rules it out of the styles until #200; the look is Pierre's
call on the sheets, or in the editor on any take, where the canvas slows to a few frames a second
on a close disk with the slider up.

What it does not do: the web is not the material, so it does not tear with an encounter; it
fades out instead, as the painted arms do, and torn dust stays as coarse as the grains. And the
brighter inner disk is a real effect of clumpy dust (the same column lets more light through
in filaments than spread evenly), which a style that turns the web on may want to take back with
its brightness or white point.

Follow-ups, under #168: #200 makes the web cheap enough to ship (the lace baked, paid once per
pixel); #197 then turns it on in the shipped and the generated styles, which is also where
`StyleAuto.dustCap` goes back to nil (the #174 stopgap); #198 gives the takes already in the
library their disk state back, without which the web stays on through their encounters.

## Baked, and paid once per pixel (#200)

As merged, the web evaluated its lace, about ninety hashes twice over, in every fragment of every
grain under it, and drew those grains twice as wide. Neither is the look's, and both are gone; the
look is the same.

**The lace is baked.** It is static in each copy's own frame (only the rotation and the offset
move), so it is drawn once per device (`bakeLace`, about 30 ms on the first frame drawn with the
web) into a tile of 4096 texels a side in half floats (45 MB with its mipmaps), four samples a
texel, and a pixel reads it in two filtered samples. To tile, every lattice the lace is read off
holds a whole number of its own cells in a tile of 64 cells, so the frequencies move by 0.7 % at
most (the threads' 1.3 cycles a cell become 83/64) and the mean does not move (0.5449, against
the spike's 1/1.8366 = 0.5445). A disk's web spans about 56 cells at five scale lengths, so no
repeat shows. 64 texels a cell is about one accumulation pixel a texel on the calm disk filling a
2560 x 1440 canvas; drawn at 4K from three times closer, the threads stay as sharp as the spike's
(`disk-close.jpg`). The samples are trilinear and anisotropic over the pixel's footprint on the
plane, turned with the copy and sheared by how its rate falls with radius, so a lace finer than
a pixel fades to its mean rather than shimmer; the spike's own fade (`detail`) is kept on top.

**Paid once per pixel.** Before the frame's pass, the grains under the web draw the dust they
hand to it into a carrier of the four slabs, each slab tagged with the galaxy that filled it
(blended by maximum), at half the frame's resolution: those grains are still drawn twice as wide
so that they merge into one even layer, and a layer that smooth loses nothing at a quarter of the
pixels (0.03 levels of mean difference from the same carrier at full resolution). The frame's
pass then draws the rest of the dust as the painted strands lay it (a grain the web takes whole
draws nothing there), and one full-frame pass multiplies each slab's carrier by the web of its
disk where the pixel's ray meets that disk's mid-plane, adding it to the slab, before the stars
read the slabs back as they always did. Where two disks carry dust into the same slab of the
same pixel, the later galaxy's web serves both; on scene-0031's two disks, overlapping before the
passage, it does not show (`encounter.jpg`). Past 75 degrees the spike capped the stretch of the
web per grain; read per pixel, it is the true foreshortened plane, faded by the same envelope.

**Widening stays.** With the carrier at half resolution, the grains twice as wide cost nothing
measurable, so widening only where the grains are too sparse to merge was not needed. Drawn at
full resolution, the same carrier cost 5.5 ms on the calm disk, 4.4 of them for the widening.

**The same look.** The structure by scale of `scripts/spikes/dust-web-metrics.py`, over the frames 0,
150 and 299 of the calm disk drawn at 3840 (`disk.jpg`, `disk-crops.jpg` on the branch
`assets/200-baked-dust-web`):

| | depth | fine | mid | coarse |
| --- | --- | --- | --- | --- |
| face-on, web off | 0.152 | 0.65 | 0.18 | 0.16 |
| face-on, spike | 0.158 | 0.47 | 0.20 | 0.33 |
| face-on, baked | 0.156 | 0.48 | 0.20 | 0.32 |
| 60 degrees, web off | 0.236 | 0.55 | 0.15 | 0.31 |
| 60 degrees, spike | 0.228 | 0.40 | 0.22 | 0.39 |
| 60 degrees, baked | 0.228 | 0.41 | 0.21 | 0.37 |

The lace itself is another instance of the same field, so a given frame shows other filaments in
other places, of the same kind. Nor does the bake flicker: over 80 consecutive frames face-on with
no film noise, the mean change from one frame to the next is 11.96 levels, against 12.01 for the
spike and 11.85 with the web off. With `dustWeb` at 0 none of this runs: stills of the calm disk
(three frames, six looks) and of scene-0031 (three frames, its own director look among three)
are the same bytes as main's.

**What it costs now**, measured as above, alone on the GPU over whole takes, two interleaved
rounds that agreed within 0.1 ms. scene-0031 now reads its disk states from its curves (#198), so
the web fades out as its disks tear; the spike was measured again on it the same way, and the calm
disk's spike figure is #173's:

| | web off | spike | baked |
| --- | --- | --- | --- |
| scene-0031 at 2 M, its own Webb look and director shots | 12.8 (20.7) | 17.0 (104) | 13.0 (21.0) |
| scene-0031, Hubble, both galaxies in frame | 22.3 (32.0) | 30.9 (85.9) | 22.6 (32.3) |
| the calm disk, Hubble, face-on, filling the frame | 23.4 (26.0) | 179.6 (192.6) | 23.5 (23.7) |

Read as intact throughout, as before #198, scene-0031 cost 13.2 (21.6) and 22.9 (32.9) with the
baked web. It is now cheap enough for the canvas and the styles; turning it on there is #197.

## In the shipped and generated styles (#197)

**On wherever there is dust.** `RenderLook.styleDustWeb`, 1, is the web every shipped style that
carries dust draws: the twelve looks of `looks/` above zero (Hubble, Webb, ember, ember-dust,
amber-lanes, ink, dusk, indigo-veil, gloss, gas-whisper, observatory, dream), the five built in
and the standard look. The thirty without dust stay at 0, since the web has nothing to draw
there and its passes would still run. As with the glint (#184), a file that leaves `dustWeb` out
was written before it existed and reads as 0 (`LookFile.omittedLook`), so the scenes already in
the library keep their picture. Réinitialiser on Lumière, where the slider sits, now puts the
web back too.

**Generated styles get their dust back.** `StyleAuto.dustCap` is nil: `look --style auto`, the
night's style step and the editor's Auto draw and score each rendering with its own dust, as a
web. The cap and `--generated` stay as the lever that held it back, should the web not hold up
on a night's stills.

**Webb's dust, 0.08 to 0.2.** Auto draws what the renderings carry, so choosing the strength the
night draws meant choosing Webb's, its usual telescope pick (three takes in four below). On a
ladder of 0.08, 0.12, 0.16, 0.2, 0.25 and 0.3 with the web, face-on at the clip's size and 1:1
in a 4K still: at 0.08 the web does not show at any size, and the disk looks as it does without
dust; 0.16 shows a few threads at 1:1; 0.2 shows fine rust filaments over the blue-white disk,
which is nearer Webb's own glowing filaments than nothing; 0.3 turns the inner disk orange.
Hubble's 0.45 shows the web best and stays; at 0.2 its filaments are faint, at 0.7 heavy. Webb
at 0.2 changes none of Auto's telescope picks below. What it costs: where the solver reads a
disk as torn the web hands the dust back to the grains, as designed, and at 0.2 those grains
show more than they did at 0.08, as orange specks and a blot on a torn core.

**No exposure to take back.** Measured on the three takes' face-on frames drawn at 1920 (Hubble
and the standard look again at 3840), eight styles at their own dust, the grains against the
web, as the share of the dustless still's display luminance kept over the galaxy's body, its
brightest third and its brightest tenth:

| | body | inner third | core tenth |
| --- | --- | --- | --- |
| Hubble, scene-0031 | 0.847 / 0.839 | 0.795 / 0.782 | 0.751 / 0.728 |
| standard, scene-0031 | 0.900 / 0.893 | 0.858 / 0.846 | 0.809 / 0.786 |
| Hubble, 2026-10-25-night/scene-0023 | 0.921 / 0.918 | 0.896 / 0.890 | 0.891 / 0.883 |
| ember-dust, scene-0031 | 0.869 / 0.865 | 0.831 / 0.823 | 0.796 / 0.781 |
| the other 20 pairs | within 0.005 | within 0.008 | within 0.016 |

The web keeps from 0.1 % more to 2.3 % less light than the grains, and its mean colour is as
red (red over blue within 0.04, a little redder if anything). The spike's brighter, less orange
inner disk is a local impression: the disk is clearer between the filaments and darker in them,
and the mean does not move. So no style took its brightness or white point back.

**Auto, before and after.** On four takes filmed by the director as the night films them, main
(the cap at 0, no web) against this (the cap nil, the web on, Webb at 0.2): scene-0031 stays
Hubble (0.677 to 0.707) and void-teal; scene-0030 Webb and red-vs-cyan; scene-0044 Webb and
gold-leaf; 2026-10-25-night/scene-0023 Webb and gloss, gloss with another palette. No rendering
changed.

**What it does not fix.** Dust gathered in dense clumps on the knots stays a dark blot, web or
not, and stands out more once the orange haze around it has gone into filaments; torn disks draw
the grains' dust, coarse as before; on scene-0030's disk at 8 M the web stays faint at every
strength tried. Sheets on the branch `assets/197-dust-web-on`.

## Torn across a lane (#571)

On a disk whose gas the run has gathered into narrow lanes (sticky gas, `gasCell`), the web reads as
long smooth ribbons along the arms. The lace is the reason: it only takes a share of the dust the grains
laid, down to about 0.46 of it, so it can thin a lane but not cut it, and it has nothing to draw where no
grain lies. Two fields of a look change that, both 0 by default:

- **`dustClumps`**, the spread of the dust's natural logarithm. The smooth dust is multiplied by
  `exp(s L - s^2 / 2)`, `L` a baked field of noise, ridges, bubble walls and round knots: shells and clumps a few
  hundred parsecs across. The mean is kept, and a level of the mipmaps knows how much of the spread it
  has averaged away, so a far view holds the light of a near one.
- **`dustSpurs`**, in kpc. A pixel reads the smooth dust from where a field of turbulence took it, in the
  plane, and from further in or out along the radius on a comb of narrow teeth: ragged edges and spurs
  across the rotation, into the gaps. Four tenths of a lane's dust stay where they lie, or the arm is lost.

The tile (2048 texels, 32 cells) is baked once, like the lace, and carried round and renewed the same way. It is
calm near the bulge. The passes are separate pipelines, built the first time a look asks: the 4K still of the
look NGC 2207 had before is the same to the last bit with and without this change.

**Measured on the 8 M take of NGC 2207.** Over 24 stills 0.72 Myr apart at 1920, the mean change from one
to the next is 6.36 to 6.52 levels of 255 where the untorn look had 6.90 to 6.95: the web turns without a jump. The
24 stills took 15.5 s against 14.1 s.

**What it does not do.** CUDA draws the web untorn. A dust screen (`dustScreen`) has a structure of its own and is left to it. The clumps
are the look's, not the gas's: they do not know where the young stars are.
