# Sillage reference

The complete description of the command line, the files and the formats. The
[README](../README.md) is the overview.

## Running it

The app and the `sillage-render` command: macOS 14 or later on an Apple Silicon Mac. The `sillage-cuda` command: Linux with an NVIDIA GPU (see [the CUDA engine](notes/cuda-engine.md)).

```bash
git clone https://github.com/pierregc/sillage.git
cd sillage
./scripts/dev.sh install   # once: Sillage.app in ~/Applications, `sillage` in ~/.local/bin
sillage                    # builds what changed, then opens the app
```

The app opens on a setup screen: add galaxies, set their masses, radii, inclinations and spins,
then start the run. Drag to orbit, scroll to zoom, `F` to fly, space to pause. Presets are
`encounter`, `merger`, `flyby` and `disk`.

`dev.sh install` copies the app to `~/Applications/Sillage.app`, where the Dock can keep it, and
links `scripts/sillage` as `~/.local/bin/sillage`. `sillage` alone rebuilds what changed,
refreshes that copy when the build changed and opens it; `sillage <command> ...` is
`./scripts/dev.sh <command> ...`, and `dev.sh open <app arguments>` passes arguments to the app.
The installed copy reads the checkout that installed it last. `./scripts/dev.sh app` alone
still builds `.build/dev/Sillage.app` and nothing else.

`./scripts/dev.sh test` runs the suite, and `./scripts/dev.sh render` writes an image sequence
without opening a window, which is how the animation above was made. Everything goes through
that script rather than SwiftPM: with only the Command Line Tools installed, no manifest will
compile. Shaders are built at runtime, so Xcode is not needed either way.

`dev.sh` rebuilds only what changed: each module, `sillage-render`, the app and the test runner
keep a hash of their sources and of what they link against in `.build/dev/*.key`, so a second
command with no change starts in a few seconds. `FORCE=1 ./scripts/dev.sh ...` or
`./scripts/dev.sh clean` rebuilds everything. The builds stay optimised (`-O`).

Every render writes a scene file beside its output, `x.png` or `x.mov` giving `x.scene.json`
(`--scene-out` picks another path). It holds the physics and nothing else: the seed, the
encounter, each galaxy's parameters and its share of the particles, but no colour and no
particle count. `./scripts/dev.sh render --scene x.scene.json --particles 5000000` replays the
same scene at any size; flags given alongside it override the file.

A look file sits beside it, `x.look.json` (`--look-out` for another path), holding everything
that decides the image and nothing that decides the physics: the render settings, the colour
of each galaxy, and the camera, fixed or left to the director. A fixed camera looks at the
centre of mass, or at `camera.center`, in kiloparsecs, when the file gives one (`--center x,y,z`
on a render), and turns from its start angles to its end ones; `camera.zoomKeys`, pairs of
progress through the take and a zoom factor, push it in and pull it back, eased from key to key. On a take the director plans its
shots from the whole story: the calmer disk filling the frame, a wide shot of the approach, the
pericentre with the two cores across the frame, the tails wide, and the survivor; about two
fifths of the clip close, joined by cuts ([the note](notes/director-shots.md)).
`look <scene> --grid --stills <dir> --base <look> --frames shots` prints the plan and draws the
middle of each shot. `--look x.look.json` draws with
it, and every look flag given alongside overrides its field. A field left out takes the value
`sillage-render` uses with no flags, so a file names only what it changes. The two files
together replay a render exactly. `looks/raw.look.json` is plain points with no effects: one fixed-size point per particle in its
galaxy's tint, drawn in a single pass (about a third of the GPU time of the full render), with
the `auto` camera, which keeps every galaxy in frame.

A generated scene draws its physics and its colours from two separate streams of the seed.
`--look-seed N` repaints `--preset contemplation --seed S` with another palette and leaves
every physical parameter where it was. Scenes drawn before the split keep their physics;
`--look-seed S`, the seed itself, gives them back their old colours too.

An encounter is described by its geometry rather than by where the galaxies start: the
pericentre distance, the eccentricity (below one bound, one parabolic, above one hyperbolic,
judged against the potential the two galaxies really exert there), the mass ratio, when the
pericentre falls, each disk's inclination and line of nodes against the orbital plane with its
spin, and where that plane lies. The scene file keeps them under `encounters`, next to the
positions and velocities they gave, which are what a replay runs from. Those are worked out
backwards: each secondary is set at its pericentre beside where its primary actually is at that
moment, then stepped back to the start through the galaxies already placed, every galaxy
pulling with the mass it holds inside the separation. The centres are then run forward together
and the passages asked for are corrected until they land. A generated scene puts its
pericentres inside the clip it is rendered for, between `--settle` and `--steps`. A bound orbit
that cannot fall in for as long as its pericentre waits is widened until it can, so the pair
still comes back, and opened to parabolic only past eight widenings each time it is placed.

`--preset free --seed S --index N` is scene `N` of batch `S` from the free generator, which
spreads a batch evenly over everything a scene can physically be: one to five galaxies, each a
spiral, a lenticular disk, an elliptical, a dwarf, a compact globular or, for 4 % of the scenes
with a companion, a lone black hole in place of the first one, with their arm count,
arm pitch, bulge and thickness, the mass ratio and the geometry of each encounter. How fast a
companion comes in is drawn for itself: two in five are captured on a bound orbit and pass early
so they come back round, three in ten fall in from rest or nearly, the rest pass at 120 to
900 km/s far out, the faster the closer ([the note](notes/approach.md)). A spiral of
three to five arms is drawn for its response rather than its Toomre Q: Q is solved for an
effective Q of 1.75 to 1.95, 1.72 to 1.76 under a scale length of 4.2 kpc, Q over what the
softening at 100 000 particles a galaxy and the disk's late thickness leave of its own pull, so a
small, soft or thick disk is drawn colder; a small two-armed spiral is drawn at 1.80 to 1.86, a
large one at the response its draw of Q gives at that softening, 1.90 at least. The scene file
keeps that response (`effectiveToomreQ`) and every run solves Q for it at its own softening
([the note](notes/lumpy-arms.md)). What changes a scene most is drawn from a Sobol sequence
shifted by the batch seed, so a batch covers the space instead of clumping; the rest comes from
a stream seeded by the scene. A candidate whose signature (galaxy count, the first two galaxies,
the first encounter) sits closer than `--spacing`, 0.3 by default, to a scene already in the
batch is passed over, and the scene file records how it was drawn under `draw`: the generator,
the batch seed, the index, the point of the sequence and each galaxy's family. The batch is
replayed up to the index, without a particle, so a scene is found again from those two numbers
alone.

A batch also holds archetypes, known interacting systems as starting points: `antennae`
(NGC 4038/9), `mice` (NGC 4676), `ring` (a head-on collision, as in the Cartwheel), `tadpole`
(UGC 10214), `polar-ring` (NGC 4650A), `minor-merger`, `compact-group` (in the style of
Stephan's Quintet) and `black-hole-pass`, a galaxy and a lone black hole of a hundredth to
three tenths of its mass, passing slowly near the plane, fast over the poles, plunging through
the centre or bound and sinking ([`docs/notes/black-holes.md`](notes/black-holes.md)). Each is a set of galaxies and encounter geometry with ranges of its own,
narrow enough that it reads as what it is named after: the Antennae are two comparable spirals,
both prograde and steeply inclined, on a bound orbit; the ring is a compact companion dropped
through a disk along its axis. One scene in four is an archetype, `--archetypes 0.4` for
another share and `0` for free draws only. Which places are archetypes follows from the share,
so every stretch of a batch holds it, each archetype comes once in every eight archetype places
in an order shuffled each time, and the free places take the free draws in order.
Four scenes in five have exactly two galaxies, a globular or a dwarf companion counting as one
and a black hole as none (`--pair-share 0.8`, `off` for the draw before it, #176). Which places
hold a pair follows from that share the same way, so every ten places hold eight pairs, and the
rounds come in two: an archetype place that holds a pair takes the six archetypes of two
galaxies in turn, any other the compact group and the black hole's pass, and the free places of
each kind take the free draws of two galaxies, or of another count, in order
([the note](notes/pairs.md)).
`--preset antennae --seed S --index K` draws the Antennae alone: their scene `K` of batch `S`,
the same one the batch draws when they come round for the `K`-th time. `draw.generator` in the
scene file names the archetype, or `free`, and the library's archetype filter reads it there. One
reference per archetype at exploration settings, five moments of each clip:
[`docs/archetypes.jpg`](archetypes.jpg).

A generated scene is judged before any particle is drawn. The galaxy centres are run alone
through the clip, in a millisecond, and the scene is refused when none of its pairs comes
closer than their disks' combined radii inside the clip, when a disk's Toomre Q leaves 1 to 3,
when two galaxies start closer than half the sum of the radii holding nine tenths of their
light, or when the frame the clip needs grows past four times the one it opens on, which is
the widest shot the director takes. A lone disk has no encounter to find and passes. `sillage-render`
prints `rejected` with the reasons and exits with status 3; `--check-only` prints the numbers
and stops, `--no-check` renders anyway, and `--check` judges a scene read from a file.
`scripts/library.sh` drops a rejected seed, logs the reason in `library.log` and draws the
slot's next seed, and ends by printing how many draws were rejected.

New here? [docs/night-manager.md](night-manager.md) is the short user guide to the whole
night batch, rating, hires, look and export workflow. To follow a night from the phone, with a
small model and an hourly routine, see [docs/night-status.md](night-status.md).

## Scene folders

A scene goes through four stages, each one command that reads and writes the scene's own
folder, so moving it on or doing a stage again needs the folder and nothing else:

```
library/<batch>/
    index.csv              the batch: one row per scene
    ratings.json           yes, no and a rating per scene
    <scene>/
        scene.json         the physics
        look.json          the image
        clip.json          how long the clip runs, where its story starts and ends, how large it is drawn
        preview.mov        the exploration clip
        thumbnail.png      one still from the middle of it, 480 px wide
        curves.csv         per frame separation, extent, stars formed, tails, disruption and centres
        interest.json      the interest score and the features it comes from
        hires.mov          the same clip at high resolution, raw, at the preview's size
        curves-hires.csv   its curves, in the format of curves.csv
        hires.json         the particle count, steps and settings it ran with, and its cost
        take.sillage       the run at full size, for the later stages (its massive particles
                           only after a massive pass, #239)
        keyframes.sillage  every particle of a full pass at a few key frames, listed in
                           keyframes.json
        .checkpoint/       a hires's last checkpoint until it ends, with its massive particles
                           as sampled: a full pass's video segments (#240), or the take, the
                           curves and the video segments of a pass that writes a take (#377)
        looks/             the looks the scene has been through, one .look.json each
        look-raw.json      the look explore wrote, once another is promoted over it
        exports/           the finished videos
```

```bash
./scripts/dev.sh explore library/2026-10-23/scene-0001 --seed 42 --index 1 --director
./scripts/dev.sh hires   library/2026-10-23/scene-0001 --particles 2000000
./scripts/dev.sh look    library/2026-10-23/scene-0001
./scripts/dev.sh export  library/2026-10-23/scene-0001
```

`explore` renders the preview, the thumbnail and the curves. In an empty folder it draws a
self-gravitating scene of a generated batch from the options given, `--seed` the batch and
`--index` the scene in it (`--preset contemplation` still draws the old way); once
`scene.json`, `look.json` and `clip.json` are there it reads them back, so running it again
with no options gives the same clip, and any option given overrides the file it belongs to.
The clip's options are `--particles`, `--width`, `--height`, `--frames`, `--fps`, `--steps` and
`--settle`. To start a scene over, empty its folder. The same stages are
`sillage-render <stage> <folder>`. On Linux, `sillage-cuda explore <folder>` runs the same
preview from the same options on the CUDA engine and leaves the same files, so a scene goes from
nothing to its take and its exports without the Mac (#430,
[cuda-engine](notes/cuda-engine.md#a-scenes-preview-430)).

**Whole stories.** `explore` does not stop at the planned frames while the scene's story goes
on: it keeps capturing at the same cadence until the story is over, up to 2 Gyr of simulated
time (`--story-cap <Myr>`, 0 to stop at the planned frames). The story starts 150 Myr before the
first collision and ends once no pair will come closer again before the cap and tails, extent
and disruption have stayed quiet for 150 Myr, or at the latest 400 Myr after the last pair was
inside its reach. `clip.json` keeps the frames that ran and the story's frames and
megayears, with `complete` false for a story still going at the cap.
`sillage-render story <scene or batch folder>` judges curves already written the same way. The
detector and its measured thresholds are in
[docs/notes/whole-stories.md](notes/whole-stories.md).

**One galaxy alone.** `sillage-render probe-disk <scene.json or scene folder> <galaxy index>` takes
one galaxy out of a scene, star for star, runs it alone for `--myr` (1000) at the scene's own
softening and step for `--particles`, and writes one line a frame of what its disk is doing:
radii, dispersions, Fourier amplitudes by zone, pattern speed, coherence, lumpiness, where its
nucleus and the solver's centre are, next to a two-pane clip in the disk's own frame and in the
app's. `--clumpiness`, `--toomre-q`, `--arm-strength`, `--arm-count`, `--disk-mass-fraction`,
`--disk-thickness` and `--dissipation` override the galaxy for a sweep, `--effective-q` solves
its Toomre Q for a response as the generators do (a disk whose scene file holds one is solved for
it at the run's softening), `--softening` overrides the scene's, and
`scripts/probe-report.py` lays runs side by side. The columns and how to read
them: [docs/notes/calm-disk-probe.md](notes/calm-disk-probe.md).

**What star formation reads.** `--sf-leaves <file>`, on `probe-disk` or on any run, writes after
each frame what the next step's star formation pass reads on the leaves of the tree, summed: the
gas left, the density and compression terms in stars a megayear, and how the gas spreads over
the convergence of the flow. `scripts/sf-leaves.py` lays runs side by side, window by window
([docs/notes/star-formation.md](notes/star-formation.md), #306).

### High resolution

`hires` runs the scene again from its `scene.json` at `--particles` and writes `take.sillage`,
`hires.mov`, `curves-hires.csv` and `hires.json` beside the preview without touching it. Without
`--particles` it draws what a night draws (#243): 8 M of which 2 M carry the mass (`--massive`,
below), or this Mac's maximum when that is lower. Given a batch folder instead of a scene, it
runs every scene marked yes in `ratings.json`, one after another, skipping those already done at
that size. It saves itself about every hour (`--checkpoint-every <minutes>`, 0 for none) and
`--resume` picks it up after a restart, to the bit ([docs/notes/checkpoints.md](notes/checkpoints.md), #377).
`--no-video` writes the take, the curves and `hires.json` without `hires.mov`, for a run that
only wants its take (#378). On Linux, `sillage-cuda hires` runs the same pass on the CUDA engine,
from the same scene folder and with the same options, and leaves the same files
([docs/notes/cuda-engine.md](notes/cuda-engine.md#the-pass-that-writes-a-take-378)).

Only the particle count and what follows from it change. The geometry is the scene file's. The
step scale is 3.5 whatever the preview explored at (#225), unless `--dt-scale` overrides it.
Softening follows the interparticle spacing, so the step shrinks as the count grows, and a disk
drawn for its response (`effectiveToomreQ` in the scene file) is given the Toomre Q that keeps
that response at the new softening, so it answers as in the preview (#181). `clip.json`'s `steps` and
`settle` are step counts at the preview's size: run as they are, they would show a shorter stretch
of the encounter. They are turned into megayears and back, with a whole number of steps per
frame, so every frame lands at the time the preview showed it and only the settle is rounded to
the nearest step. Only the story is captured: what comes before it is settled through, and
nothing after its end is run. `--frames N` runs the first N frames of it at the same cadence,
for a quick look.

`--massive M` draws the scene at `--particles` and gives the mass to about M of them, the others
light tracers that follow the same orbits in the field of the massive ones (#187,
[docs/notes/light-tracers.md](notes/light-tracers.md)). The softening, the step, the settle
and the Toomre Q a disk is solved for are M's, and the dark matter is sampled at M's count; the
tracers walk at the scene's opening angle, so `--theta-tracers` is refused. `hires.json` keeps
`massive` beside `particles`, and a record without it is a run in which every particle carried
mass. A night draws 8 M from 2 M (#211): the texture of 8 M for about a third of a real 8 M's
time. `--particles N` without `--massive` is a real N, every particle carrying mass.

**Step schedules** (#312). A hires takes a coarser step where nothing fast happens: twice its
step through the settle, up to its first captured frame, its own step through the story, and
twice again from 100 Myr after the last engagement, the merger or the parting, read off the
preview's curves as the automatic pace reads it (`StoryPace.Engagement`). The run judges its own
centres as it goes: it keeps its own step while one of its pairs is engaged and for 100 Myr after,
whatever the preview did, and comes back to it if a pair engages again, the settle included.
Every switch falls on a frame boundary, settle included, and the coarse step is a power of two
times the run's own that divides a frame's steps, so the captured frames keep their cadence in
megayears. The leapfrog stays whole across a switch: a massive particle closes the old step with
its half kick and opens the new one with its own; a light tracer, which opened the next step
already, gets the difference. `--dt-schedule` chooses:

- `story[:<before>[:<after>[:<margin>]]]`, the planned schedule, `story:2:2:100` by default
  (`StepSchedule.standard`): `story:4:2` steps four times coarser before the story, `story:1:2`
  only in the aftermath;
- `off`, the run's own step throughout, today's bits;
- `<Myr>:<scale>,...`, entries followed as written, without judging: `0:4,162:1,610:2` steps four
  times coarser up to 162 Myr, at the run's own step to 610, then twice as coarse.

`hires.json` keeps the schedule (`stepSchedule`, with its `margin` when the run judges), the
steps run (`stepsRun`, against `settle + steps` of the run's own) and every switch
(`stepSwitches`: the step of the run's own, the time, the scale and the captured frame). A full
pass follows its massive pass's switches to the bit whatever it is asked (`--dt-switches`, which
`hires` passes down), and so does a run resumed from its checkpoint, whose solver state keeps the
step in force and whose identity the switches are part of. The cost model, the queue and a
night's plan price a hires at the steps its schedule plans. Measured in
[variable time](notes/variable-time.md).

The maximum is a setting of the machine, `SILLAGE_MAX_PARTICLES`, not of the scene; asking for
more is refused. It defaults to ten million on the M4 Max with 36 GB, the most measured, and
`hires` prints how long a run should take before it starts, from the cost model (`costs`), or
at 62 ns per visible particle per step before any run (150 ns before the opening angle of 0.9,
#166), and 21 ns per light tracer per step on top of the massive particles' (#187, #241).

Measured on a two-disk flyby explored at 400 000 particles (batch 20261024, scene 1, 700 Myr
over 900 frames at `--dt-scale 3.5`). Live halos add one and a half times the visible count to
what is simulated. 5 M and 10 M ran the first 60 and 30 frames and are extrapolated, with the
10 % the cost of a step climbs over the clip at 1 M and 2 M.

| particles | step | steps | clip | peak memory | every frame | take, 1 in 4 |
| --- | --- | --- | --- | --- | --- | --- |
| 400 000 (preview) | 0.111 Myr | 400 + 7 200 | 7 min | | | |
| 1 M | 0.068 Myr | 650 + 11 700 | 30 min | 6.5 GB | 5.4 GB | 1.4 GB |
| 2 M | 0.049 Myr | 900 + 16 200 | 85 min | 11.4 GB | 10.8 GB | 2.8 GB |
| 5 M | 0.044 Myr | 1 000 + 18 000 | about 4 h | about 13 GB | about 27 GB | about 6.8 GB |
| 10 M | 0.044 Myr | 1 000 + 18 000 | about 8 h | about 16 GB | about 54 GB | about 13.5 GB |

The step stops shrinking past about three million, where it reaches the solver's floor. Memory
stays bounded because the take holds a quarter of the machine's memory (`--take-memory`, in MB)
and carries on in a scratch file past that; it needs twice the take's size on disk while it is
being written. The pericentre lands within a frame of the preview's at every size (223.2 Myr in
the preview, 224.0 at 1 M, 223.2 at 2 M), and the last frame within 0.1 Myr, the drift of the
solver's single precision clock.

The take keeps one frame in four (`--take-interval`, 1 to keep them all), and whatever draws it
again, the export or the application, draws the other three through a cubic between the kept
frames, its tangents taken from the frames on either side. A take written before the interval
existed reads as before. Measured on the 2 M take above, a frame every 0.89 Myr, against the
frames the interval dropped:

| interval | take | half the stars within | 99 % within | inside 1 kpc of a centre, half within |
| --- | --- | --- | --- | --- |
| 1 | 10.8 GB | | | |
| 2 | 5.5 GB | 0.008 kpc | 0.14 kpc | 0.03 to 0.08 kpc |
| 4 | 2.8 GB | 0.012 kpc | 0.44 kpc | 0.17 to 0.28 kpc |
| 8 | 1.4 GB | 0.043 kpc | 1.1 kpc | 0.4 to 0.7 kpc |

What does not follow is the nuclei, where an orbit takes a few megayears and is already only
sampled a few times per turn at every frame. Past two kiloparsecs from a centre, at 1 in 4, half
the stars are within 0.01 kpc of where they were. Rendered at 1920 x 1080 with the whole
encounter in frame, stills at 1 in 4 and 1 in 8 cannot be told apart from every frame, even
zoomed twice on a nucleus. The export draws the 900 frames in the same 14 s whatever the
interval. Played back at 2560 x 1440, the blend takes 0.4 ms at 2 M and 2 ms at 10 M either way,
and a whole frame takes 15.3 ms at 1 in 4 against 14.2 ms with every frame.

Compressing the positions as well was measured and left out. On top of 1 in 4, zstd on each
frame alone saves another 29 %, and predicting each frame from the two before it 47 %, but the
second decodes only in order, and both would give up the memory-mapped random access playback
and export rely on, for a smaller saving than the interval already makes.

Since #237 a take holds each position in 21 bits an axis, eight bytes a particle a kept frame
where the tables above count six: a third more, about 3.7 GB for the 2 M take at 1 in 4, for a
step 32 times finer between the positions it tells apart, 0.38 to 1.54 pc over an 8 M hires
whose 16-bit twin had 12.2 to 49.1 pc (see [takes on disk](notes/takes-on-disk.md)). Takes
written before keep their 16 bits and play as before, at the same speed.

The take also carries what each disk is doing, the plane it turns in and how much of it an
encounter has torn, which is what fades its painted arms. Takes `hires` wrote before #186 hold
none: whatever draws one reads each disk's disruption, frame by frame, from the
`curves-hires.csv` the same run wrote beside it, in the plane the disk was laid down in (#198).

### Looks

```bash
./scripts/dev.sh look library/2026-10-23/scene-0001 --style auto
./scripts/dev.sh look library/2026-10-23/scene-0001 --promote standard-vivid
```

`look` draws the take, `take.sillage` from `hires`, with no solver. `--promote <name>` makes a
look of the repository's `looks/` (observatory, dream, gloss, ink, ember and some thirty more)
the scene's `look.json` for the export, moving the raw one explore wrote to `look-raw.json` the
first time; a later promotion replaces the earlier one, which stays in the scene's `looks/`.
The looks that carry dust draw it as a web of filaments in each disk's plane, carried round by
the disk and renewed, and handed back to the grains where an encounter tears the disk (`dustWeb`,
#197, [the note](notes/dust-web.md)); a `look.json` written before keeps its grains.

Under a `dustWeb`, `look.dustClumps` breaks the filaments across a lane into shells and clumps (the
spread of the dust's logarithm, its mean kept; 0.5 to 1 on a lane of gathered gas) and
`look.dustSpurs` throws dust out of the lanes into the gaps between two arms, in ragged edges and
spurs, as far as that many kpc. Both are 0 by default, which draws the web as it was, and Metal only
(#571, [the note](notes/dust-web.md)).

Two options draw what a mid-infrared picture shows ([the Cartwheel](notes/cartwheel.md)):
`look.dustGlow` draws the dust a second time into the light, in proportion to what it holds, in
`look.dustGlowColour` (linear sRGB, coral by default), on top of what it absorbs, and under a
`dustWeb` the web's filaments glow as well ([NGC 2207](notes/ngc2207.md)); `galaxyCount`
at the top of a look file lays that many galaxies behind the field stars, small, faint and mostly
orange, at constant surface brightness, so a narrower field shows them larger and no brighter.
Both engines draw them, CUDA since #456.

`look.nebulae` draws each young knot's HII region as a cloud of red gas around it, in the light and
behind the dust in front, a few tens for a cloud as bright as Hubble's; 0, the default, draws none.
`nebulaSize` is its radius once grown in kpc (0.15), `nebulaMyr` the megayears its light fades over
(5), `nebulaColour` its colour in linear sRGB. Both engines draw it
([star forming regions as nebulae](notes/star-forming-nebulae.md)). Finer regions (#543):
`nebulaSizes` spreads their sizes, each between 2^-w and 2^w times `nebulaSize`; `nebulaStretch` strings
a region's puffs along its disk's rotation, that many radii either way, thin across; with either, a
region's light rises over the first third of its life rather than arriving whole. `nebulaSeconds` holds
a region on screen that many seconds of video at least when an export's time runs fast: its life is
widened to the megayears the video crosses in that time and its light lowered as much (0, the default,
leaves `nebulaMyr` as it is). `nebulaWeb` lights the dust web's gas round young knots in the nebula's
colour, at that strength, so regions follow the filaments; Metal only. `nebulaFloor` is the glow a pixel
of it needs before it shows, taken off what it has, so a burst's thin haze of young knots everywhere
lights nothing; `nebulaCeiling` the most it gives a pixel, approached softly (0, the defaults, none).
`nebulaCrowd` lowers all of it in an export while more knots are young than the take usually has (the
median over its frames of those formed within `nebulaMyr`): by (usual / young) to that power, so a
burst stays as sparing as a quiet moment, which keeps its regions as they are. A flight's export fades
the web's glow as the eye comes within 3 kpc of the matter, gone under 0.5: from inside a disk its coarse
targets draw it as blotches a kiloparsec wide. `nebulaNear`, in kiloparsecs, fades the puffs as well
from that distance to a quarter of it, so a dive leaves the regions behind before it reaches them.

`look.dustReddening` sets how much more the dust takes from blue and green than from red: 1, the
default, is the reddening every look drew with before (extinction 1, 1.22 and 1.52 times red's
in red, green and blue), 0 grey dust, above 1 browner lanes, the excess over red scaled. The
Sombrero's lane, a brown veil over a bright disk, takes about 1.6 (#478).

`sky` at the top of a look file draws a deep sky behind every slab of dust (#512): field stars,
the brighter with four diffraction spikes fixed to the frame, and small galaxies, worked out per
pixel from a seeded hash of the direction, so the sky stays put as the camera turns, flies and
pulls out, with no parallax and no buffer. `{"brightness": 0.07}` lands the counts of Hubble's
frame of the Sombrero (about 1,000 sources a megapixel of sky above 12 in 8 bits, 100 above 100)
in a 4K still framed as Hubble; `fieldOfView` and `height` are that reference view, `density`,
`galaxies`, `spikes`, `spikeAngle`, `starWidth` and `seed` shape it. A coarser pixel sees each
object fainter by its solid angle, so a 1080p frame is the 4K one reduced; `depth` above 2 thins
a view wider than the reference further, and from inside a disk the sky is gone. `turn` below 1
shows only that share of the camera's turns, rolls included, from the view `anchor` (with
`anchorUp`): a telephoto orbiting a galaxy then sees the sky drift rather than race past (the
Sombrero film takes 0.025). `bloom` below 1, in a flight's frames, keeps that share of the sky's
light out of the look's bloom, which otherwise lays its every level round a bright star as a wide
cone; `halo` gives each star a soft halo of its own instead, that share of its light, `haloWidth`
(3) times its core's width (the film takes 0, 0.1 and 3). `dither` lays
triangular noise of that many 8-bit steps on the frame before it is written, so a faint halo is
not cut into bands.

`look.dustWidth` widens the dust grains' kernels against the tree's, as `youngWidth` does a
young star's: a thin sheet of grains drawn wider reads as a veil rather than as the grains or the
threads they lie on (#478). 1, the default, draws as before.

`look.dustVolume` orders the dust in depth through a volume along the view in place of the four
slabs: that many thin layers of view depth (16 to 512; 128 is a fair count) over a coarse grid of
the frame, which the grains fill as they fill the slabs and which every star, HII region and glow
reads at its own depth. A lane keeps its place against its bulge from every angle, no boundary
moves through the matter, and no frame is drawn twice to cross-fade two stacks of slabs.
`look.dustVolumeGlow` (0.3) is the share of the dust in front of it that dims the dust's glow:
1 as it dims a star, 0 none, as the slabs draw it. A flight's `inside` block may name its own
`dustVolume`, 0 to keep the slabs whatever the look says. 0, the default, draws the same bytes
as before. Metal and CUDA (#582, #586, [the note](notes/dust-volume.md)).

`look.dustClouds` (0, off) draws the dust as clouds born on the take's gas, in the volume and in
place of the flat web's lace, clumps and spurs; it needs `dustVolume`. Its value scales their
dust, 1 being the same gas's amount as the cloud spike's. The clouds are read from
`<scene>/clouds/`, written once by `scripts/dust-clouds.sh <scene> --myr 380:460` (or
`--frames`, `--all`) for the stored frames the export crosses; the export says so when they are
missing. Metal and CUDA (#583, #586,
[the note](notes/dust-clouds.md)).

`look.dustBubbles` (0 to 1, default 0) gradually fades dust absorption and emission near
young stars. It needs `dustClouds` and `dustVolume`, on either engine. A flight with
`inside.starGroups` gathers coeval stars in a complex into a single source. At 1, separate
HII puffs are off. Use `dustGlow` for heated dust and `nebulae` for extra emission from
the clouds. See [bubbles in NGC 2207](notes/dust-bubbles.md) for the flights.

A scene's palette can be chosen on its own: `look <scene> --palette auto` scores a fixed
number of palettes drawn from the scene's seed and puts the best in `look.json`, promoted as
above, so the same scene always gets the same palette. `--palette <family>` does the same inside
one family, `--palette <file.palette.json>` takes a palette as it is (a `Palette` as `look.json`
records it, or just `{"colours": [[r, g, b], ...]}` in linear sRGB), and `--world telescope|free`
picks the colour world (free by default). `--base` starts from another look instead of the
scene's, and `--generated` holds its dust to `StyleAuto.dustCap` as Auto does (below), which is
how the night promotes a style it is given by name. `palettes <scene> --best 3` draws the three
best-scored palettes of the scene on a frame of its take, the score under each; see
[the note](notes/palette-score.md).

Palettes worth keeping live in `palettes/<name>.palette.json`, saved by the heart in the style
editor; `--palette <name>` takes one by its name and Auto adds the ones that fit to its
candidates. See [the note](notes/favourite-palettes.md).

`look <scene> --style auto` chooses the rendering and the palette together, on the picture:
every rendering of the world (`--world`, else the world of the scene's look) is drawn with the
scene's best palette on three key frames at the clip's size, then the four best renderings with
the next three palettes, and each frame is scored on its pixels (clipped highlights, exposure,
colourfulness, how far apart the galaxies are drawn, sky noise and, in the telescope world, the
reference colours). The best pair is promoted, keeping the scene's camera unless `--camera
<mode>` names one (the night names `director`); `--keep` only writes
`looks/auto-<world>.png` (the best three) and `looks/auto-<world>.json` (every pair's score). It
takes about 2 s in the telescope world and 8 s in the free one at 2 M particles; see
[the note](notes/frame-score.md). Every rendering is drawn and scored with the dust it
ships with, its own drawn as a web since #197 (`StyleAuto.dustCap`, nil; #174 held it back); see
[the night manager](night-manager.md#the-night-recipe).

Palettes give each galaxy a ramp of colours (core, disk, outskirts, young stars, knots) unless
`--single` asks for one colour per galaxy, on `look`, `export` and `palettes`; the style editor's
Multicolour switch and the night's `style.multicolour` do the same. See
[the note](notes/multicolour-palettes.md).

`export <scene> --palette auto|<family>|<file> [--world telescope|free]` draws that one export
with another palette, as `look --palette` would, and leaves the scene's `look.json` alone.

In the library, **Choose style** on a scene
that has a take opens the style editor: the take plays in the canvas with a transport bar under
it, and an inspector holds four sections. **Rendering** offers the 42 looks of `looks/` as
renderings, each a thumbnail of the frame on the canvas drawn with it and the current palette,
drawn again past a tenth of the take, on a new palette or with the button beside the title,
and fitted between the canvas's frames so it keeps its frame rate: a click puts a look's light,
instrument and buffers on the picture and keeps the palette and the camera, **Apply with
its colours** takes its palette too. **Palette** has a Telescope
/ Free switch, one swatch per galaxy (a click opens a colour picker, a lock keeps that colour
through any new palette), six proposals from the generator with their score, **More
palettes**, and **Auto**, which draws three key frames with every rendering of the world and
applies the best rendering and palette (`--style auto` below). **Camera** sets the plan's mode,
zoom and rotation over the clip. The canvas draws through the plan in every mode, in the clip's
shape, exactly as the export frames it at the playhead: the auto camera eased from the first
frame, the director's planned shots, the immersed director and the light it modulates.
Dragging on it turns the plan and the wheel zooms it, so a framing made there is the one saved
and exported; the director's wide shots follow it and its close ones turn to face them, and the
immersed director only takes the zoom. **Fine settings**,
folded, hold Light, Instrument, Detailed rendering (starfield, bloom levels, supersampling, plain
points, which rebuild the renderer) and the whole camera plan, each with **Reset**;
**View through the plan**, unticked, gives a free view the export does not keep. The top bar says
**Modified** when the style differs from `look.json`, holding ⌥ or **Before / After** shows the
saved style for as long as it is held, **Cancel** puts it back, and **Use for scene**
(⌘S) promotes it as `--promote` does, after which **Export…** opens the export sheet. File > Open
takes any take (⌘O) and any look file (⇧⌘O) over the picture, ⇧⌘S saves the look anywhere, and
outside the editor ⌘S writes it back where it came from. A file opened and saved untouched is
the same file; see [the note](notes/style-editor.md). The transport bar has a Pace beside its
speed (#311): the take's own, Auto, or a track file of the scene's `exports/`. With one, the
playhead plays at the track's speed, the bar says it (x1.0 in a collision, x4.6 in the settling)
and the scrubber draws the speed along the take, between its first and last moment in
megayears, dashed at x1.
`Sillage.app --lookcheck <take> [look]` checks all of that headless and times scrubbing;
`Sillage.app --thumbcheck <take>` times the thumbnails and the canvas beside them;
`Sillage.app --pacecheck <scene folder> [--out <folder>] [--export]` plays the take along Auto,
draws the scrubber and the export sheet at Auto into pictures and, with `--export`, runs that
export through the queue and compares its length with the queue's count.

### Export

```bash
./scripts/dev.sh export library/2026-10-23/scene-0001                     # exports/1080p.mp4
./scripts/dev.sh export library/2026-10-23/scene-0001 --preset 4k --fps 60
./scripts/dev.sh export library/2026-10-23/scene-0001 --preset vertical --look dream --start 4 --duration 15
```

`export` draws `take.sillage` with the scene's `look.json` into `exports/<preset>.mp4`, HEVC
in an MP4 by default, frame by frame and as fast as the GPU goes. The presets are `1080p` (1920 x 1080, the
default), `4k` (3840 x 2160), `vertical` (1080 x 1920), `square` (1080 x 1080) and `whatsapp`
(see below); the others get six bits a pixel
a second of HEVC, twelve of H.264, since a galaxy is mostly faint gradient that a lean bit rate bands. `--width`,
`--height` and `--bitrate` (Mbit/s) override the preset, `--start` and `--duration` (seconds) cut
the clip, and `--fps` defaults to the rate the take was captured at; any other rate draws the
moments between captured frames through the same cubic the take's skipped frames use, and the
camera between the two captured frames around them. `--look` takes a file, a look kept in
the scene's `looks/` by name or a catalogue look, `--take` another take and `--out` another path.

`--speed <x>` plays the take at a constant speed, from 0.25 to 16, in captured frames per video
frame at the captured rate: 2 shows every other captured frame and lasts half as long, 0.5 draws
a frame between each two. `--speed <file>` follows a time track kept in a `.time.json` (format in
[time that runs faster](notes/variable-time.md#the-track-file)): speeds at moments of the take,
held until the next and ramped by no more than a doubling or a halving over a second and a half
of video (`ramp` in the file, 1.5 when absent, 0 for none), a speed for every captured frame, or a
flight's keys of video seconds and megayears. `--speed auto` is the pace that follows the story
(below).
`--start`, `--duration`, `--fps`, `--stills`, `--still-frames` and the previews count in the
video's time, the cameras move in it and look at the take's moment, and the track used is
written beside the video as `exports/<name>.time.json`; the export's second line gives the
video's length and the span of the take it shows. Without `--speed`, and with `--speed 1`, every
frame is the one it always was.

```bash
./scripts/dev.sh export library/2026-10-23/scene-0001 --speed 2
./scripts/dev.sh export library/2026-10-23/scene-0001 --preset 4k --speed pace.time.json
```

**Which exports run where.** On Linux, `sillage-cuda export <scene folder | take>` draws the same
video on the CUDA engine (#429), in segments that `--resume` carries on from and `--part k/n`
shares between GPUs: the presets, `--width`, `--height`, `--fps`, `--start`, `--duration`,
`--codec`, `--bitrate`, `--look`, `--take`, `--framing`, `--stills` and `--still-frames`, and
`--speed` as a number, a `.time.json` or the story pace with `--slow`. What stays the Mac's: the
visual pace, which draws the take small with Metal first (its `.time.json`, written beside the
Mac's video, is given to `--speed` instead), the words over a video (#317, refused, or left out
with `--no-overlay`), the previews (`--format webp|gif`), `--palette` and `--dump-targets`.
[cuda-engine](notes/cuda-engine.md#a-takes-video-429).

**Flights (#295).** `--flight <name>` draws the camera path kept in the scene's
`flights/<name>.flight.json` (or `--flight <file>.json`) instead of the look's camera plan: keys at
seconds of the video, each placing the eye and the aim (in kiloparsecs, or anchored on a galaxy),
the field of view, a roll and an exposure trim, and pinning the take's time where it gives `myr`;
two keys at one moment freeze time between them while the camera moves on. A key with
`"look": true` is the camera the export draws without a flight at that moment, so a flight can open
on the scene's framing. A key with `"pace": "nearness"` times the eye from it to the next key so
that its speed follows the distance to the nearest matter (#406): a dive that keeps slowing. The video lasts to the last key and is written as
`exports/<flight>-<preset>.mp4`, beside the plain exports; colours, kernels and the rest come from
the look as ever, `--fps`, `--preset`, `--codec`, `--stills`, `--still-frames` and the previews
work as without a flight, and `--speed` does not go with it. `--flight-keys <dir>` draws only the
frame at each key, as PNGs, and encodes nothing: a flight seen in seconds; with `--flight-at
<s,...>` it draws those seconds of the flight instead. `--flight-stills <dir> --flight-at <s,...>`
draws those seconds as `sillage-cuda still --flight --seconds` does, the renders of a frame's
shutter and the grain of its video frame, under the same names, so `scripts/still-pairs.py` sets
the two engines' frames side by side (#513). `sillage-render flight
<scene> --at <myr,...> [--look <look>]` prints, at those moments, each galaxy's centre and disk
axes and the export's camera, which is what keys are written from; `--arms <kpc,...>` adds where
each disk is densest at those radii, an arm to fly into. Format, interpolation and a worked example
in [flights](notes/flights.md). On Linux, `sillage-cuda export <scene folder | take> --flight <name>`
draws the same video on the CUDA engine, in segments that `--resume` carries on from (#382,
[flights](notes/flights.md#the-export-on-cuda)).

**Flying a flight in the app (#298).** Over a take of a scene, free flight (`F`) has Record (`R`),
which keeps the camera and the playhead as a flight (a pause is a freeze, moving the playhead ends
it), `K` for a key by hand, `[` and `]` for a step of the throttle down to 5 pc/s, and a banking
toggle; the scene's flights are listed in the panel to play, rename or delete, and Video… offers
them, as the queue's `--flight`. [flights](notes/flights.md#in-the-app) has the rest.

**Inside a galaxy (#297).** A flight's camera comes within a parsec, and near matter its frames
are drawn for it: nothing is cut at the near plane, a capped kernel does not flare, the near
particles turn into point stars (128 each), the dust is ordered in depth from the eye, the exposure
follows by itself and a fast pass is averaged from several renders. All of it is keyed on distances,
so the photograph a flight leaves from stays the export's, and an export without a flight draws
the same bytes as before. The file's optional `inside` block sets each piece; the export's last
lines say what the flight took. What each does and costs in
[inside a galaxy](notes/inside-a-galaxy.md). Its `neighbours` (0 by default) widens the kernels
that show alone at mid distance, where a sparse stretch of a disk reads as blobs
([lone kernels](notes/lone-kernels.md)). Its `dustSlabs` (0 by default) lays the dust's slabs on
the dust grains in the frame rather than on all the matter, the four together that many times the
grains' depth, for a ring of dust inside a wide bulge (#479,
[flights](notes/flights.md)). Its `dustScreen` (absent by default; Metal and CUDA) draws one galaxy's
dust from a polar tile laid in its plane rather than from where its grains stand:
`{"tile": "ring.tile.json", "galaxy": 0, "rest": 12, "depth": 0.45, "law": {"diffuse": [0.55,
1.47, 10], "rim": [0.7, 1.2, 0.25], "rimRadii": [6.09, 6.86]}}`. The tile (a JSON naming `width`
azimuths from -pi to pi, `height` radii between `radii`, and `data`, raw little-endian floats) is
the dust's column across the plane, read where each pixel's ray meets the mid-plane at every
angle and turned by the disk's rotation from `rest` (megayears); `depth` scales it; the grains
only share it among the slabs. `law` sees it through a colour law whose shares of the green
depth tend to one in thick dust, the rim within `rimRadii` with its own (#506,
[the Sombrero's dust screen](notes/sombrero-dust-screen.md)) Its `dabs` draws the column from round dabs carried by the rotation
instead of the tile, through the tile's lut, with an optional `smooth` share and `rings` (#508);
`volume` lets the dabs lay the column themselves, in the slabs where they lie along the ray, below
the eye height `volumeHeight` (kpc), `fade` (pc) thins it round the eye and `grazing` hands the
band near the plane to the dabs when the eye is in the layer; `grazingHeight` (kpc) hands it to them
from that eye height down, and `softSlabs` lays their dust in the frame's own slabs, spread over a
slab's depth as the grains' is, `slant` caps the slant column a line reads at so many times the
vertical one and `holeFade` (kpc) fades the band read at its edges in from the ring's inner radius
(#511). The inside settings' `slabsLog` dissolves the eye's slabs
into the matter's by the logarithm of the nearness between `slabsWithin`'s two distances.

```bash
./scripts/dev.sh render flight library/2026-11-04/scene-0067 --at 400,520,560 --look photograph
./scripts/dev.sh export library/2026-11-04/scene-0067 --look photograph --flight dive --flight-keys out/dive
./scripts/dev.sh export library/2026-11-04/scene-0067 --look photograph --flight dive   # exports/dive-1080p.mp4
```

**Automatic pace (#309, #311).** `--speed auto` plays the collision at its own pace and the
settling faster: the story pace at 4 with a top of 8 (`PaceSpec.auto`, the one place that says
what Auto is), which keeps the frames up to the last moment a pair is engaged at 1x and speeds the
aftermath up to 4 or 5x, shortening a video by a fifth on average. It is read off the take's
curves when the export starts and written beside the video as a track of a speed per captured
frame (`exports/<name>.time.json`), which can be edited, or replaced by a few keys, and drawn again
with `--speed <file>`. The same word goes to a night's `speed`, to `hires --pass full --speed auto`
(read off the massive pass's curves) and to the app's Speed. The pace's other names are what Auto
was chosen among, and stay for trying them; `--slow <from>:<to>:<speed>` (megayears of the take)
holds a stretch of any of them to at most that speed.

- `story[:<pace>[:<top>]]` reads `curves-hires.csv` (or `curves.csv`, whichever starts and ends
  where the take does): the largest change of the tails, the extent and the disruption over the
  150 Myr around each frame, in `Story`'s thresholds, with the extent left out once the pair is
  past its reach. Frames up to the last moment a pair is engaged (or has not yet merged), and
  frames where stars form at more than twice their level before the story, play at 1x; elsewhere
  the speed is `<pace>` over the activity, from 1 to `<top>` (4 and 8 when absent).
- `visual[:<top>[:<busiest>]]` draws the take at 256 wide with the export's camera, one drawing
  per megayear of the take, measures the mean change of the log luminance between drawings, and
  sets the speed that keeps the change per frame of video at what the busiest quarter of the
  frames (`<busiest>`, 0.25 when absent) has at 1x, from 1 to `<top>` (8 when absent).

`sillage-render pace <scene folder> --speed <name> [--slow ...] [--look <look>] [--out <file>]
[--csv <file>]` writes the track without drawing the video (the visual pace still draws its
256 pixel pre-pass), to be read by `export --speed <file>`, and prints the length of the video it
gives; `--csv` adds the video's time against the take's, and the pace's own trace beside it as
`.trace.csv`.

`--codec hevc|h264|prores` picks what the frames are compressed with, all on the media engine:

| codec | file | for | rate |
| --- | --- | --- | --- |
| `h264` | `<preset>-h264.mp4` | plays everywhere, older devices included | twelve bits a pixel a second |
| `hevc` (default) | `<preset>.mp4` | about half the bytes of H.264, tagged `hvc1` for QuickTime and iOS; compared by eye on a 4k clip, no visible difference | six bits a pixel a second |
| `prores` | `<preset>-prores.mov` | editing: ProRes 422 HQ, 10 bit | fixed by the size |

`--bitrate` steers H.264 and HEVC, `--quality` (0 to 1) replaces it with what the picture needs;
ProRes takes neither. The quality scale is steep, not linear: on a 10 s 1080p clip HEVC goes from
1 MB at 0.5 to 9 MB at 0.6, 27 at 0.65, 91 at 0.7 and 126 at 0.75, and the grain of the look
decides where a given picture lands, so try it on the take.

Every video leaves with the licence in its metadata: `Copyright <year> Pierre Gunet-Caplain, CC BY
4.0 (https://creativecommons.org/licenses/by/4.0/)`, the author, a title and description naming
the scene as `<batch>/<scene>`, and the creation date. A movie (ProRes) keeps them as QuickTime
keys, which Finder,
`mdls` and `ffprobe` show; an MP4 keeps them as user data atoms, which `AVAsset` reads back
(`ffprobe` and Spotlight skip those in an MP4, whatever wrote them).

The camera is replayed from the take's first frame exactly as the look stage replays it, through
the same code, so a style editor frame and the same frame of the export are the same picture.
Every frame is drawn straight into a pixel buffer of the encoder's pool, a BGRA Metal texture
over it, and compressed on a queue of its own while the next one renders; `explore`'s preview
goes through the same writer. Stars, spikes and kernels are
sized in pixels, so a 4k export shows them finer than a frame drawn at the clip's size.

Measured on the M4 Max with a 2 M take of 300 frames and the standard look, nothing else
running, the same over two runs:

| preset | frames a second | real time | file |
| --- | --- | --- | --- |
| 1080p | 36.9 | 1.23x | 31.8 MB |
| 1080p at 60 fps | 36.9 | 0.62x | 31.5 MB |
| 4k | 19.2 | 0.64x | 127.3 MB |
| whatsapp | 51.6 | 1.72x | 5.1 MB |

At 1080p 24 of the 27 ms a frame are the renderer's own GPU time, at supersample 2; expanding
the take and the smoothing field take the other 3, and handing the frame to the encoder costs
nothing that shows. A 400 k take exports at 110 frames a second at 1080p and 43 at 4k.

The codec changes the file, not the time: the encoders keep up with the renderer. On a 150 k take
of 300 frames (10 s), one export at a time:

| codec | 1080p | | 4k | |
| --- | --- | --- | --- | --- |
| | frames a second | file | frames a second | file |
| h264 | 202 | 31.9 MB | 77 | 127.6 MB |
| hevc | 205 | 15.9 MB | 77 | 63.9 MB |
| prores | 201 | 282 MB | 78 | 1126 MB |

#### Overlay

```bash
./scripts/dev.sh export library/2026-10-23/scene-0001 --overlay all                # title, clock, scale bar, captions
./scripts/dev.sh export library/2026-10-23/scene-0001 --overlay clock,scale
./scripts/dev.sh export library/2026-10-23/scene-0001 --overlay overlay.json --preset vertical
```

Five elements can be written over the picture (#317), each off unless asked, so an export that
asks for none draws the frames it always drew:

- **A title** over the first five seconds, fading in and out at the bottom left: the scene's
  name, or for a generated scene (named `Archetype` or `Free`) "A collision of galaxies", and a
  line under it saying how many galaxies, of what kind and how large ("Two spiral galaxies, each
  about 120,000 light years across", from twice the radius where each disk's light ends). It holds
  for less when the first passage's caption comes early, two seconds at the least.
- **A clock** in millions of years at the bottom right, from the take's first frame, or from the
  first passage, negative before it. It reads the take's time at each frame, so it follows any
  time track and stops where time stops. It counts in steps of 1, 2, 5, 10, 20, 50... million
  years, the one that changes about three times a second at the video's usual pace.
- **A scale bar** under the clock: a length of 1, 2 or 5 times a power of ten (light years, or
  kiloparsecs), measured at the depth of the camera's target, between a tenth and a quarter of
  the frame's width. It keeps its length while it stays in that range; when it leaves it, the new
  length fades in over 0.8 s as the old one fades out, each drawn true. A cut changes it at once.
  Its lengths reach down to a light year (or a parsec), so it still has one inside an arm (#407).
- **The eye's speed**, with `"speed": true` in `scale` (#407): a line between the clock and the
  bar's label, "6,500 light years a second" (parsecs or kiloparsecs a second with the kiloparsec
  unit), the camera's speed a second of video averaged over half a second. It is said on a ladder
  of 1, 1.5, 2, 3, 5 and 7 times a power of ten and changes only when the speed moves a third off
  the number shown, so it does not blur; it fades out while the eye covers less than half a per
  cent of the frame's width a second and back in when it moves.
- **Captions** at the story's events, in the title's place, one at a time: the approach, the first
  passage, the tails, the return (the second passage) and the merger, found on the take's own
  centres and the share of stars in tails of `curves-hires.csv` (see
  [the note](notes/overlay.md)). Each fades in over 0.7 s, holds 2.8 s and fades out over 1 s, a
  little before its moment for a passage. One that would overlap the title or another waits for
  it to go, 1.5 s at most, or is left out: the passage, then the merger, the tails, the return and
  the approach keep their place.
- **Cues** at given seconds of the video (#593), only from a file: `{"at": 12, "text": "An open
  cluster"}`, in the title's place, fading in at `at`, holding `seconds` (2.8 by default) and
  fading out as a caption does; a `subtitle` sets a smaller line under it as under the title. They
  say what a flight shows when the story has no event to give: a story's caption due during one
  waits for it or goes, as for the title, and two cues that overlap are both drawn, with a line in
  the log.

A flight drawn in pieces (`--start`, `--duration`) wears in each the words the whole flight's video
wears there, its fades, cues and speed included, so the pieces join; a take's clip cut with `--start`
keeps its own words, its title at its start.

`--overlay` takes `all`, a list of elements (`speed` is the scale bar with the speed), or a file. Otherwise the scene's `overlay.json` is
used, and otherwise the look's `overlay` field; `--no-overlay` draws none. The full pass of a
hires draws the scene's overlay into its videos through the same code. The file:

```json
{
  "title": {"text": "The Mice", "subtitle": "Two spiral galaxies colliding", "seconds": 4},
  "clock": {"from": "passage", "corner": "top-right"},
  "scale": {"unit": "kiloparsecs", "speed": true},
  "captions": {"passage": "Through each other", "approach": ""},
  "cues": [{"at": 12, "text": "An open cluster", "subtitle": "drawn from the run's young stars", "seconds": 4}],
  "size": 1.2,
  "opacity": 0.8,
  "font": "AvenirNext-Regular",
  "texts": "fr.json"
}
```

An element is on when it is named, `{}` with its defaults. `from` is `start` or `passage`;
a clock's `zero` is instead the take's
time, in Myr, it counts from, negative before, and `atZero` what it says there ("today");
`corner` is `top-left`, `top-right`, `bottom-left` or `bottom-right`; `unit` is `light-years` or
`kiloparsecs`. A caption given a text says it instead of the default, and an empty one removes
it. `size` scales every element, `opacity` is the white's at its strongest (0.9), `font` a
PostScript name (the system's at a light weight by default). A field this build does not know is
an error, as in a look.

Every word comes from one table, `OverlayTexts`, in English. Another language is a file of the
same fields named by `texts`, relative to the scene folder; a field it leaves out is read in
English:

```json
{
  "title": "Une collision de galaxies",
  "subtitleEach": "{count} galaxies {kind}, chacune d'environ {size} années-lumière",
  "counts": ["Aucune", "Une", "Deux", "Trois"],
  "kinds": {"spiral": "spirales"},
  "clock": "{n} millions d'années",
  "lightYears": "{n} années-lumière",
  "lightYearsPerSecond": "{n} années-lumière par seconde",
  "thousands": "\u202f",
  "captions": {"passage": "Elles se traversent", "merger": "Elles n'en font plus qu'une"}
}
```

The text is white without a box, under a soft dark halo, drawn after the tone curve, the bloom
and the grain and at the video's own size, so it is never blurred or grainy and 4k text is set at
4k. Sizes follow the frame's short side; a 9:16 or square video is watched on a phone and gets
them a quarter larger, its title and captions at the top and its clock and bar at the bottom left,
clear of what Shorts, Reels and TikTok draw down the right and over the bottom fifth. It costs
0.7 ms a 4k frame on the CPU. On the CUDA engine the full pass refuses an overlay: the text is
set with Core Text, which Linux does not have.

#### Previews

```bash
./scripts/dev.sh export library/2026-10-23/scene-0001 --format webp                  # exports/preview.webp
./scripts/dev.sh export library/2026-10-23/scene-0001 --format gif --max-size 5MB
./scripts/dev.sh export library/2026-10-23/scene-0001 --format webp --preset square --width 480 --start 3
```

`--format webp` or `gif` writes a looping animation instead of a video, from the same take, look
and camera, each frame drawn by the same renderer and read back rather than decoded from a video:
960 wide at 16 fps for 8 seconds by default, the size of the README's own animation, with
`--width`, `--height`, `--fps`, `--start` and `--duration` as for a video and `--preset` giving
only the proportions. `--max-size` (`5MB`, `800KB`, megabytes without a unit) draws it again
narrower until it fits, down to 320 wide, then at a lower frame rate, down to 10 fps.

ImageIO reads WebP but does not write it, so WebP goes through `img2webp` from libwebp
(`brew install webp`), lossy at `--quality` 0.8. GIF needs nothing: ImageIO spends its palette
on the bright cores and leaves the faint tails in a few flat steps, and given one palette for
every frame it merges them into one of its own, sixteen colours deep. Here the palette is cut
from the whole animation by median cut at full precision, weighted by how many pixels a colour
covers so the dark levels a galaxy is mostly made of keep a colour each, every frame is mapped
onto it with Floyd Steinberg dithering, and the file is written by hand, one global table and
LZW, so nothing quantises it again.

Measured on the M4 Max with a 150 k take and the standard look, 8 seconds at 16 fps, 128 frames
drawn in 0.5 s; the error is the mean gap, in levels out of 255, between 4 x 4 blocks of the
source frame and of the file read back, over the faint blocks (brightest pixel under 40) and the
others:

| file | size | written in | faint error | bright error |
| --- | --- | --- | --- | --- |
| WebP, quality 0.8 | 11.4 MB | 5.9 s | 1.06 | 1.55 |
| WebP, quality 0.6 | 5.8 MB | 5.3 s | 1.40 | 2.17 |
| WebP, `--max-size 5MB` | 4.6 MB, 604 wide | 8.7 s | | |
| WebP without grain | 0.9 MB | 2.1 s | | |
| GIF | 62.7 MB | 1.6 s | 0.14 | 0.57 |
| GIF through ImageIO's own palette | 40.0 MB | 1.3 s | 0.47 | 0.75 |
| GIF, `--max-size 5MB` | 4.1 MB, 320 wide at 10 fps | 3.1 s | | |
| GIF without grain | 26.6 MB | 1.6 s | | |

The grain is most of every file: noise compresses badly in both, and in a GIF not at all. WebP
halves the chroma, which blurs the grain and tints the faint halo, where the dithered GIF keeps
both; but the GIF weighs five times as much, so WebP stays the default and a GIF wants a narrow
`--max-size`. img2webp's slowest method saves 8 % for fifteen times the time and is not used.

### Fidelity

Whether a scene picked at the exploration size is the same scene at millions, measured on ten
scenes of batch 2110 (two to five galaxies, the Antennae, a polar ring and a compact group among
them), each replayed at 50 000, 200 000 and 500 000 particles a galaxy and two at a million:

```bash
scripts/fidelity.py run    library/2026-10-24-fidelity/scene-0007 --per-galaxy 50000,200000,500000
scripts/fidelity.py report library/2026-10-24-fidelity
```

`run` replays the scene through `hires` into `<scene>/.fidelity/<size>/`, and keeps only the
curves and the density maps: `--density` counts the stars on a fixed grid around the centre of
mass at eight instants, the same grid at every size. `report` compares every replay with the
largest, into `.fidelity/fidelity.json`: the centres' tracks, which `curves.csv` now carries,
the closest passage, the tidal fraction, and the share of stars that two maps put in the same
cells. Against the largest replay:

| per galaxy | centres apart | pericentre | tidal fraction, end | stars in the same place, end |
| --- | --- | --- | --- | --- |
| 50 000 | 0.5 to 3.6 kpc | within 1 Myr on 8 of 10, 11 Myr at worst | within 0.03 | 0.24 to 0.88 |
| 200 000 | 0.6 to 2.9 kpc | within 1 Myr on 7 of 10, 5 Myr at worst | within 0.04 | 0.54 to 0.94 |
| 500 000, against 1 M | 0.4 and 0.6 kpc | the same frame | within 0.01 | 0.77 and 0.81 |

The large scale holds at 200 000: the same passages at the same time and distance, the same
amount in the tails. The detail of the tails does not hold at any size, since even 500 000 and a
million part ways on a fifth of the stars by the end of the clip, and 200 000 comes within a
tenth of that floor on eight scenes of ten. At 50 000 the centres still go the same way, but the tails of one scene
of ten come out unrecognisable (a quarter of the stars in the same place), so a quick batch finds
encounters and a night batch judges them. Run again at its own size, a scene comes back within
0.15 kpc, so the differences are the particle count and not the run.

`--dt-scale 3.5` holds at high resolution: halving the step at 500 000 a galaxy moves the centres
by less than 0.01 kpc and leaves 98 % of the stars in the same place, for twice the time.
Doubling it does not hold for a hires: at 8 M drawn from 2 M, 7 keeps the passages, the merger,
the tails and the stars formed, but parts ways on the compact knots past the encounter's own
chaos, so hires stays at 3.5 and only exploration runs at 7
([the note](notes/doubled-step.md), #225). The 15 % fewer stars #225 saw at 7 were the curves
losing the first step of every frame (#306).

### Where the repository is found

The app and `sillage-render` read `looks/`, `palettes/`, `references/telescope`, `library/` and
`scripts/explore-batch.sh` from the repository, not from the path they were compiled from, so a
build made in a worktree keeps working once the worktree is removed. The root is, in order,
`SILLAGE_ROOT`; the one `dev.sh` writes into the app's `Info.plist` (`SillageRoot`) and into
`sillage-root` beside `sillage-render`; then the checkout the sources were compiled from. When
none of them holds a checkout, the CLI stops and the style editor shows what is missing and how
to set `SILLAGE_ROOT`, instead of offering a short catalogue. A queue or a night runs
`explore-batch.sh --bin PATH` with its own `sillage-render`, not the one built in the checkout the
script sits in.

### The command line

`sillage-render --help` prints the commands, and `sillage-render <command> --help` the usage and options of one. Each option comes with one line on what it does, its unit and its default (`OptionHelp.swift`, #464), and a test refuses an option without one. `sillage-cuda` holds its commands to tables of the same kind (`CUDACommands.swift`, #465), sharing `sillage-render`'s where a command is the same, so a mistyped option is refused before a run on a rented GPU starts. `sillage-render fields` prints every field of a look file, what it does, the value a file that leaves it out gets and the range the looks of `looks/` use; a test holds it to `LookFile`, `RenderLook` and the camera plan. `explore`, `hires` and `export` take `--summary <file>` (or `-`, the last line of the output) on both engines: a JSON object written as the command exits, with the command, the engine, the exit status, the error, the seconds and the files written in the scene folder and at `--out` (#466). The options of every command are held in `Sources/SillageRender/RenderCommands.swift`: an option nothing reads, a value that does not parse (`--particles 2M`) or a stray word is refused with a message, the command's usage, and exit status 2, before anything renders. A test holds the tables to the options the sources read. With no argument at all, `sillage-render` still draws its default render.

`sillage-render explore <folder>` alone takes the batch's defaults: 960x540, 900 frames at 30 fps, a step scale of 7 and `--span 700` (Myr, as many steps as cover it at the scene's step, a whole number a frame). `--steps` or `--span` says how long, and a folder explored before keeps its own clip. Each command lives in its own file under `Sources/sillage-render/`; `main.swift` holds the dispatch and the plain render.

### Photo match

How well a take overlaps a real picture, and the moment and the view where it overlaps best
(#320). Two steps on the CPU, on the Mac or on Linux: the picture reduced to a map of its
extended light, then the search over the take. [The note](notes/photo-match.md) has the method
and the numbers.

```bash
scripts/photo-match.py picture out/ground-images/antennae-ls.jpg   # writes antennae-ls.map.json beside it
sillage-render match library/2026-11-20/scene-0004 out/ground-images/antennae-ls.map.json
scripts/photo-match.py sheet library/2026-11-20/scene-0004/match/antennae-ls.sheet.json
```

`picture` reads the image at 1 200 px wide, masks the compact sources (foreground stars, their
spikes and bleed trails, small background galaxies) outside the galaxies' bodies, bins it to
256 px wide (`--width`), removes the sky and writes the light, its depth in decades and, when
given, the nuclei: `--nuclei x,y,x,y` in fractions of the image width, x right and y down, or
`--marks <id>` from `references/telescope/marks.json`. `--preview <png>` draws the map with the
masked bins in red, to check the mask by eye; `--out` names the map.

`match` takes a scene folder and a map; `sillage-cuda match` is the same on Linux.

| option | |
| --- | --- |
| `--at <myr>` | the moment to start from; the search looks `--within <myr>` either side (150) |
| `--view <e,a[,r]>` | the direction to start from: the look camera's elevation and azimuth, and the roll on the picture, in degrees; the search looks `--span <degrees>` around it (45) |
| `--kpc-across <kpc>` | the picture's width in kiloparsecs, when its distance is known: the scale is held and the moment comes out sharper |
| `--stars <n>` | stars projected a frame in the fine pass (200 000) |
| `--ceiling <decades>` | the level, below the reference light, above which the bodies count as flat (-1) |
| `--measure` | `isophotes` (the default), `correlation` or `balanced`, as the note compares them |
| `--take <file>` | another take than the folder's |
| `--fresh` | ignore the folder's earlier match for this picture |

With neither `--at` nor `--view` and no earlier match, it looks over the whole take and every
direction: about a minute for 200 frames on four cores. It writes in the folder's `match/`:

- `<picture>.json`: the score, the moment (`megayears`, `storedFrame`, `capturedFrame`) and the
  view (`elevation`, `azimuth`, `roll`, `kpcPerWidth`, and `origin`, where the scene's origin
  lands on the picture in fractions of its width). The next match of the same picture starts
  from it, 30 degrees and 100 Myr around, unless `--fresh`.
- `<picture>.sheet.json`: both maps and the score along time (the direction held, the placement
  fitted again) and along each angle (all else held). `photo-match.py sheet` draws the picture,
  the take from the best view, the two overlaid and the four curves into a PNG beside it.

### Exploration batches

```bash
scripts/explore-batch.sh --scenes 50 --hours 8          # a night: the particle count is worked out
scripts/explore-batch.sh --scenes 20 --per-galaxy 50000  # quick: about twenty seconds a scene
scripts/explore-batch.sh --out library/2026-10-24        # picks a stopped batch up where it was
```

`explore` over the free scenes of one batch, several at once, raw look, self-gravitating,
30 s at 960x540. Each scene is explored in a hidden folder, `.scene-0001`, and renamed into
place once its clip, thumbnail and curves are written, so the library shows it the moment it
is done and never halfway; a folder that exists is a scene that is finished. A rejected draw
leaves no folder, a row in `index.csv` and its reason in `batch.log`; the batch moves on to the
next index. The scene log is in `.logs/`.

**Reproducible and resumable.** Scene `n` is `--seed S --index n` of the free generator, and
nothing else goes into it: the order scenes finish in does not matter. The batch's settings go
to `batch.conf` on its first run and are read back on the next, so `--out` alone resumes it;
a different seed or size given to a batch already started is refused. Scenes in flight when it
stops are started again. A batch started before the pair share has none recorded and goes on
with the draw it started with.

**The clip shows the encounter.** A step seven times the recommended one (`--dt-scale 7`,
#225, 3.5 before), 375 steps to settle, which is the first 150 Myr, where a sampled disk's first
radial excursion has peaked (#167), and then
as many steps as cover `--span`, 700 Myr by default: a step is shorter the more particles a disk
holds, so the step count is worked out per scene. The generator puts the first pericentre at
least 150 Myr into the clip, and `explore` runs on past the span while the story goes on, so the
budget plans for spans longer by the share measured in #123 and `index.csv` keeps the frames and
steps that actually ran. The clip of #41, 900 steps at the generator's
own scale, covers 40 Myr, which is one passage and no tails.

**The particle count.** `--per-galaxy`, 50 000 by default, times the scene's galaxy count. With
`--scenes` and `--hours` together and no `--per-galaxy`, the batch picks the largest count for
which its first sixteen scenes, costed at the measured rate, fill 85% of the hours; the rest is
for rejected draws and the scenes in flight at the deadline. `--hours` stops it either way.

**Several at once.** A scene is mostly waiting on the GPU, and another one fills the gaps.
`--benchmark` runs the same scenes one to four at a time and prints the wall clock per scene
finished. On the M4 Max, twelve scenes at 50 000 a galaxy over 175 Myr:

| at once | s per scene | each scene | ns per particle step |
| --- | --- | --- | --- |
| 1 | 29.7 | 27.8 | 143.6 |
| 2 | 25.2 | 42.6 | 118.4 |
| 3 | 23.8 | 59.1 | 111.0 |
| 4 | 22.1 | 78.3 | 101.2 |

At 400 000 a galaxy, eight scenes over 50 Myr, the GPU is already full with one scene and a
second only fills the pauses between steps: 186.5 s per scene alone, 176.5 with two, 176.6 with
three, and four took the same 1 413 s of wall clock as three. Four costs nothing there and wins
a quarter at the small sizes, so four is the default. The budget costs a scene at the night's
rate, 126 ns per particle step, which overestimates the small sizes a little. For 50 scenes in 8
hours it comes out at 200 000 a galaxy, about 390 s a scene, which is 550 000 visible particles
for the average scene of 2.8 galaxies.

On another Mac, run `--benchmark` and set `DEFAULT_JOBS` and
`NS_PER_PARTICLE_STEP` at the top of the script, or `SILLAGE_JOBS` in the environment. The
batch ends by printing the mean wall clock per scene finished and per scene run.

`scripts/library.sh` is the older batch, flat and with the full look; it stays for now.

### Interest score

Where to start looking in a batch, from the curves alone: no extra simulation, no image
analysis, and never a filter. Each frame of `curves.csv` adds the closest pair of centres, the
tidal fraction (the share of every 64th drawn star farther than 1.5 disk radii from every
centre: tails and bridges) and each disk's disruption from the solver's `DiskState`.
`scripts/interest.py` turns them into the scene's features, the closest approach and when it
happens, the peak tidal fraction, the burst ratio (peak over median star formation, smoothed
over 15 frames), the final disruption and whether the passage falls inside the clip, and into a
score from 0 to 1, a hand weighted sum with the weights in `WEIGHTS` at the top of the script.

The batch scores each scene as it lands, into `interest.json` and the `score` column of
`index.csv`, and ranks the batch once it is done (`rank`, 1 first). The library sorts by it.
`scripts/interest.py library/2026-10-24` scores and ranks a batch again, after the weights
change for instance.

Once enough scenes carry a rating, `scripts/interest.py --fit library` fits the weights to the
ratings by least squares and compares how well each set ranks the scenes (Spearman, each scene
predicted by weights fitted without it). It prints the fitted weights, and they replace the
hand ones only if they rank better.

### The library

The application opens on its library (⌘L from anywhere; the sidebar also holds Nights and the
Workshop, where scenes are set up by hand) and shows every
scene under `library/`, both scene folders and the older flat batches, and picks up new
scenes as they are written. The grid shows stills; only the scene under the pointer, the
selected one or the enlarged one plays its clip. Under each scene, yes, no and a rating from
0 to 10, each saved in one click to the batch's `ratings.json`; clicking a lit button takes it
back. Keys: arrows to move, `Y` and `N`, digits for the rating (`1` then `0` for ten), delete
to clear, space to enlarge, escape to close. Sort by batch, rating, score or date, filter by choice,
rating, batch and archetype.

```json
{ "version": 1, "scenes": { "scene-0001": { "choice": "yes", "rating": 8, "updated": "2026-10-24T06:00:00Z" } } }
```

The scenes kept for the next stage are
`jq -r '.scenes | to_entries[] | select(.value.choice == "yes") | .key' ratings.json`.
A scene's page moves it on without a terminal. **Compute** on High resolution queues a
`hires` job at a size, drawn as a night draws it: past 2 M, 2 M carry the mass and the others
are light tracers (`--massive`, #222). Auto is a night's 8 M, or the most particles that end
before seven in the morning behind the queue, and each size says how many carry the mass. A real
count, every particle massive, stays on the command line: `sillage-render queue add hires
<scene> --particles N`, without `--massive`. **Export…** opens a sheet of presets to tick
(1080p, 4K, Vertical, Square, WhatsApp, animated WebP, GIF, with codec, range, frame rate and
style under Advanced), a Speed above them (x0.25 to x8, Auto, or a track file; the sheet says how
long the video comes to), each ticked card one `export` job. A speed other than x1 writes a file
of its own (`4k-auto.mp4`, `4k-x2.mp4`), and the queue counts its frames from the track. Both say how long each job takes and
when it will be ready, queue ahead included. A job waiting or running shows on its stage with
its progress and Cancel. Redoing a stage touches nothing else: another format, style or range
writes a new file, while the same export after a new take replaces its own. Kept and
Ready do the same for every scene they list, and the Workshop's Video… opens the sheet for a
take of a scene folder.

`Sillage.app --librarycheck` drives the whole window model through a library it builds on disk.

## The physics

Two solvers share one scene description, one particle buffer and one renderer. **Restricted**
moves massless test particles through rigid analytic potentials, following Toomre and Toomre
(1972), at O(N); it raises the bridges and tails cheaply, which is useful while framing a shot.
**Barnes-Hut** gives the particles mass and a tree built in Morton order and traversed on the
GPU, at O(N log N). Dark halos become particles too, so an infalling companion
raises a wake that drags on it, and the disks grow their own bars and arms. The images above
use Barnes-Hut.

**Integrator.** Kick drift kick leapfrog in both solvers, at a fixed step. The step and the
force softening are derived from the scene rather than exposed: softening is 1.5 times the mean
interparticle spacing of the sparsest disk, capped at 1 kpc, and the step is short enough that a
particle crosses well under one softening length per step.

**Units.** Lengths in kpc, masses in 10^10 solar masses, G = 1. The derived velocity unit is
207.4 km/s and the time unit is 4.71 Myr.

**Parameters.** Per scene: particle count, opening angle, halo particle ratio. Per galaxy:
mass, scale radius, truncation, thickness, Toomre Q, inclination, position angle and spin.

**A disk under a large bulge.** The disk's random motions and its drift behind the circular speed
are worked out from a surface density that counts the whole stellar mass, the bulge's included:
right to a tenth under a small bulge, four times too dense under one of three quarters, whose
disk is then launched hot and a fifth slow and falls inward (the Sombrero's ring went from 6.7 to
4.7 kpc in 166 Myr). A galaxy of `scene.json` that carries `"bulgeApart": true` has them worked
out from the disk's own surface density, and the rotation curve it is launched on counts the
bulge as the flattened body it is drawn as, which pulls a tenth harder in its plane than a sphere.
A scene without the field samples what it always did (#482). A bulge is cut at six of its scale
radii, its mass kept inside, an edge no ordinary exposure shows; one that is most of the galaxy's
light and drawn bright shows it, and `"bulgeReach": 9` moves the cut out to nine and fades the
bulge from four tenths of that reach to nothing at it, so it has no edge at any exposure; the
rotation curve counts the faded body. `"nucleus": 0.006` gathers that share of the bulge's stars
in a nucleus a fiftieth of its scale radius across, the point of light at the centre that a
Hernquist cusp alone draws as a glow: old stars, compact and three times slower than the bulge's,
drawn as stars of the bright compact minority so that a look's `bulgeWidth` does not spread them
and its `glint` sets their light with the disk's. `"recentStars"`, 0 to 1, is how much of the
disk's recent star formation is kept: a disk is drawn with a fifth of its stars under 900 Myr
old where its pattern stands and ages down to 60 Myr everywhere, and those, many times brighter
for their mass, stand out of an old galaxy's disk as points of light, reddened where they shine
through its dust. At 0 no disk star is younger than a gigayear, the old disk of an early type;
the positions and motions drawn are the same to the bit, only the ages change. The knots of
`starFormingFraction` are not touched.

**How much the gas forms.** A top-level `"starFormation"` in `scene.json` is a factor on the
star formation's efficiency per free-fall time: 0 forms nothing, so every grain of dust stays
dust for the whole run; absent, the run forms as it always has, to the bit. The Sombrero's cold,
dense threads of dust formed a third of their grains into stars within 450 Myr, each drawn as
a bright knot along its thread; the galaxy's ring forms almost nothing, so its scene takes 0
(#478). Metal and CUDA alike.

**Where the gas forms.** A top-level `"starFormationRule"` in `scene.json`,
`{"densityShare": 0, "compressionBoost": 20, "compressionFloor": 45}`, weighs the two terms of the
rate per free-fall time, `densityShare + compressionBoost * compression`: Schmidt's law at
`densityShare` 1 (the default, with the boost 3 and the floor 45 every scene has), stars only
where the gas converges faster than the floor at 0, as a shock-driven rule does. Each field left
out keeps its default; absent, the run forms as it always has, to the bit. The Antennae's sweep
of #546 takes `{"densityShare": 0, "compressionBoost": 20, "compressionFloor": 20}`, the knots then
forming along the arcs and the bodies' edges rather than in the nuclei (#542). A fourth field,
`"thresholdDensity"`, is the density below which nothing forms (0.03, in code units of mass per
cubic kiloparsec): a wide disk whose gas is thin outside its centre forms nothing along its outer
arms at the usual threshold (#561). Metal and CUDA alike. A fifth, `"gasCell"`, changes the density
the rule reads: left out or 0, the leaf's own, its stars and its gas over the leaf's volume; at 64,
say, the unformed gas alone, over the smallest cell of the tree around the leaf that holds that many
gas particles. The first follows the stars' disk and so the nuclei; the second follows the gas, its
lanes along the arms when the scene's `"stickyGas"` gathers it there. The threshold and
`densityShare` are then the gas's own: a gas lane is ten to a hundred times thinner than the
baryons of a leaf, so both are set anew (0.003 to 0.01, and a share of 10 or so, in the notes of
NGC 2207). The compression term is unchanged. Metal and CUDA alike (#561, #447).
A sixth, `"cluster"`, groups the births: left out or 0, each gas particle forms on its own draw, and
an arm's young stars bead along its lane one by one; at 0.4, say, space is cut into cubes 0.4 kpc
wide, on a grid moved at random each step, and a cube that draws a cluster forms the gas near its
centre in that one step, all of it at the centre and none past the ball the cube holds. A cube
draws as often as keeps each particle's chance, so the rule forms the same stars a megayear, in
clumps under that width with a hole in the gas where each formed. A cluster holds a fifth of its
cube's gas, a few particles in a thin outer arm and hundreds in a nucleus, which then forms in
bursts. A seventh, `"clusterStars"`, is the most particles a cluster forms, about: where the gas is
dense enough for a cube to form more, the cubes are halved until it does not, so a cluster holds
between an eighth of that count and all of it, in a smaller clump the denser the gas. It reads the
density the rule reads, and is meant for a rule with a `"gasCell"`: a leaf's own is too uneven to
set a size on. Both are in massive particles, so a count of particles changes what a width holds
(#570). Metal and CUDA alike, light tracers included.

**A ring of dust.** A galaxy's dust is drawn along its arms, on an exponential half again as long
as the stars'. A galaxy of `scene.json` that carries
`"dustRing": {"radius": 9, "width": 1.2, "share": 1}` has it gathered at one radius instead, the
dark brim of the Sombrero: `radius` and `width` in kpc, the ring's mean radius and the spread of
its grains about it (one standard deviation), `share` the part of the dust that stands in the
ring, 1 when left out, the rest drawn as without one. The grains keep their strands, their thin
layer and their grain, the stellar disk's truncation does not fade them, and the rotation curve
the disk is launched on counts the ring's gas where it stands. A scene without the field samples
what it always did (#475). With `"innerWidth"`, also in kpc, the ring is a disk of dust that
thickens to its rim: `innerWidth` is the spread inside the radius and `width` the spread outside
it, so `{"radius": 8, "width": 0.5, "innerWidth": 3}` is sparse over the inner half, densest at
8 kpc and gone by 9.5. `"young"`, 0 to 1, is the share of the galaxy's star-forming regions that
stand on the ring's strands, the blue knots along a lane. `"thickness"`, in kpc, is the scale
height of the ring's layer, launched with the vertical motion that holds it, where the dust's
usual layer is 0.45 of the disk's thickness: a lane seen nearly edge on shows its threads only if
its layer is thinner than they stand apart. `"threads"`, a count, draws
the ring's dust as that many threads in place of short strands. Two thirds run along the ring for
35 to 140 degrees, 4 to 26 parsecs across at a scale length of 2.2 kpc, and wander and kink in radius as they go; a
third are spurs, short, steep and trailing, that cross from one lane to the next; a few threads
are heavy lanes and most are wisps. Each is lifted off the plane by a wave that runs along it,
one to two kiloparsecs long and about as high as the layer, and its grains go round cold, on
circles, with none of the stars' random motion in the plane and each at its own phase of the
swing through it (`DiskEquilibrium.verticalFrequency`), so the weave holds for tens of megayears
where threads lifted and let go together fell through the plane at once after twelve. The ring's
young stars stand in one tight knot on each long thread of its rim.
Forty to a hundred read as threads seen nearly edge on; many more close into a band. Left out,
the ring is as wide either side, bears no young stars of its own, keeps the usual layer and its
strands, and samples as before (#480).

`"sheet"`, a share from 0 to 1, lays that much of the ring's dust as one continuous layer in place
of threads or strands: grains drawn in the ring's own profile and kept or dropped by a cloud
field, value noise at several scales with no period, read along trailing spirals that a slower
noise bends, with puffs of no direction over it. The clouds stand as a lognormal about the mean,
and from one inner width inside the radius to two and a half only the densest are left, so the
sheet ends in wisps. Its grains are launched cold on circles, its layer is `thickness` at the rim
and a third of it inside, rippled, each grain at its own phase of the swing. `"cotton"`, from 0 to
1 and 0.6 when left out, is how uneven the sheet is: 0 is a smooth ring. Left out, no sheet, and
the ring samples as before. A first version, to be tuned on the dust bench
(`docs/notes/sombrero-dust-sheet.md`).

### Known limits

- Single precision throughout: positions, velocities and forces are all 32 bit floats.
- No hydrodynamics. No gas, no pressure, no shocks. The dissipation time is a relaxation term
  standing in for the gas that keeps a real disk cool, not a fluid solver.
- Star formation decides how a region is drawn and nothing else. It never feeds back into the
  forces.
- The step is fixed for the whole run rather than adaptive, so a deep pericentre is integrated
  no more finely than the approach.
- In restricted mode the halos are rigid and follow their galaxy, which does work on the
  system, so the pair never actually merges. The suite checks that live halos conserve momentum
  considerably better.
- None of this has been compared against a published simulation. The tests check internal
  consistency, equilibrium and conservation, not agreement with anyone else's results.

## Layout

```
Sources/SillageCore/     physics, no rendering dependency
Sources/SillageRender/   Metal solver, splat renderer, camera
Sources/SillageApp/      SwiftUI setup screen and live view
Sources/sillage-render/  headless PNG renderer
```
