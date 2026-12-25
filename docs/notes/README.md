# Working notes

Design history and measurements behind the code: what was tried, what was measured, and why
things are the way they are. Moved out of the local `CLAUDE.md` so it is not loaded into every
session. Read the note for an area before changing it.

## Workflow and the machine

- [`dev.sh check` is the gate, and GitHub checks Linux](no-ci.md): why no workflow builds the Mac's code, what the free Linux workflow checks and what it does not (#281)
- [This machine](this-machine.md): no Xcode, broken SwiftPM, the app's verification modes
- [Long runs](long-runs.md): memory, divergence, measuring under contention
- [A run stops when nobody is watching it](app-nap.md): App Nap, `beginActivity`, `--soak`
- [Keeping the machine usable](machine-usable.md): visible particles first, utility queue, force chunks
- [Renting an NVIDIA GPU for the big runs](gpu-rental.md): the providers compared, renting step by step, a forgotten box bounded, who drives it, what 200 M and a billion would cost on each card (#270)
- [The portable Swift on Linux](linux-build.md): `scripts/linux.sh`, what is skipped and why, `simd` on Linux, what the Mac and Linux give for the same sample (#272)

## Solver

- [A float cannot count past sixteen million](float-node-ranges.md): `BHNode` ranges, reading a crash report
- [A step was serial, and the overlap is not free](step-overlap.md)
- [Why a step no longer gets slower](step-cost-growth.md)
- [Quadrupoles, and why the orbit chose the angle](quadrupoles.md)
- [The tree on the GPU](gpu-tree.md): and the gap the frames were using
- [Encounters placed from their pericentre](encounters.md)
- [Four scenes in five are pairs](pairs.md): the pair share by place, the pick slots, batches started before
- [How fast a companion comes in](approach.md): the approach drawn for itself, captured pairs kept bound, what the eccentricity draw gave (#252)
- [Whole stories](whole-stories.md): when a scene's story is over, and how long clips run
- [A doubled step](doubled-step.md): 7 against 3.5 on one whole story at 8 M, why hires stays at 3.5 and exploration runs at 7 (#225)
- [A black hole outside the tree](black-holes.md): its own softening, the step, energy across the mass range
- [Another language would not make a step faster](solver-language.md): GPU against CPU, Swift against C, the opening angle explore and hires run at
- [Light tracers](light-tracers.md): drawing 8 M for the price of 2 M, what stays on the mass, star formation without a leaf, 32 bytes a tracer (#238)
- [A cell around the particle](cells-around-the-particle.md): the walk opens every cell that holds the particle, how often the old one did not and what it cost (#221)

## Physics and galaxies

- [Star formation, and why density alone gives no burst](star-formation.md)
- [One age per particle](one-age-per-particle.md)
- [A galaxy that keeps its colour](galaxy-colour.md)
- [Several colours per galaxy](galaxy-colours.md): the mapping per world, blend, birth radius
- [Several colours per galaxy, in the generator and the editor](multicolour-palettes.md): the switch, the ramp limits, the scores
- [What was actually cooking the disk](disk-heating.md)
- [Why a disk keeps its arms](spiral-arms.md)
- [The calm-disk probe](calm-disk-probe.md): `probe-disk`, one galaxy alone, its own frame, the columns and how to read them
- [Why a generated disk takes several turns to settle](disk-settling.md): spike #170
- [Why settled arms stay lumpy and wobbly](lumpy-arms.md): spike #171, the small spirals and the response drawn for them and kept at every count (#181, #249), and a steady spiral drive (#180)
- [Why a merged disk stays merged](merged-disk.md)
- [When the painted arms fade](painted-arms-fade.md): the disk's layer rather than its thickness, measured on seven takes (#210)
- [A breathing core, and a bulge with no edge](breathing-core.md)
- [Old stars seen edge-on and face-on](old-stars-by-angle.md): the outskirts' light, no young stars in the bulge
- [Why the red went out](red-population.md): and what a constant population costs
- [Star forming regions as nebulae](star-forming-nebulae.md): #529, a cloud of red gas round each young knot, from far and from inside, on both engines
- [Gas in filaments](gas-filaments.md): and which frame a dust lane lives in
- [Gas that dissipates](gas-that-dissipates.md): a study on paper of what it would take for the gas to lose energy, why the Mice's lanes go out by 620 Myr, what the drawing alone, sticky gas on the tree's cells, isothermal SPH and what lies beyond would each give and cost, and a spike with its criteria
- [Sticky gas on the tree's cells: the spike](sticky-gas.md): the note's rule tried on the Mice, why it flattens a quiet disk, the collision along one line and the pressure floor that replace it, what the gas then does at the nuclei and in the tails, and the cost
- [What Hubble and Webb pictures are made of](telescope-colour.md): reference colours for the Telescope world
- [Scoring a palette, and the Auto palette](palette-score.md): the five parts, the reference tones, what Auto picks
- [A frame that passes for a photograph](a-frame-that-passes-for-a-photograph.md): the six cues taken in order on an 8 M take against deep ground photographs, `scripts/photo-ruler.py`, the `photograph` look, what settings cannot do and what the telescope scores reward (#315)
- [Exposure per scene](exposure-per-scene.md): a look's brightness and stretch measured on the frames it draws, so every scene lands its median and its top where `photograph` set them, held over a video (#340)
- [A kernel width per population](kernel-width-per-population.md): the young stars drawn wider than the old ones, four look fields compiled into Metal only when a look asks, what it does to the photograph look's grain and what it costs (#339)
- [A black hole close up](black-hole-close-up.md): spike #314, a cloud torn apart in the hole's own units, gas that sticks where the stream crosses itself, the light bent per particle from a table, what it costs and what it risks; the exports (#332); lens tables over camera distances and the thinned further images (#333)

## Capture and playback

- [A long capture keeps every frame](long-capture.md): spilling to disk instead of thinning
- [Takes on disk](takes-on-disk.md): `RecordingFile` format and memory peaks, the curves a take without disk states reads them from, 21 bits an axis since version 7 (#237), the header's keys sorted so a run writes the same bytes (#281)
- [What a played-back frame costs](playback-frame-cost.md): `SnapshotStream`
- [Two things that made a replay a slideshow](replay-slideshow.md): `--replayswitch`, `--replay`
- [Checkpoints: a long run that survives a restart](checkpoints.md): what the solver keeps and rebuilds, segments joined without encoding, the run's identity, the cost at 8 M and 200 M (#240); the pass that writes a take: its take on disk as it is taken, a journal of its frames replayed on resume, what a checkpoint costs at 20 M particles (#377)
- [Previews at 200 M](200m-preview.md): an hour at 200 M drawn on 2 M massive, then at 100 M on 8 M (20 M with their halo), what they cost, why the shapes are the massive count's, a whole story extrapolated (#241)
- [The videos drawn during the hires run](render-during-hires.md): two passes, the massive part repeated to the bit, the take's exposure, frame for frame against `export`, what drawing costs (#239)
- [Time that runs faster when nothing happens](variable-time.md): where a story's simulated time goes, a time track for exports, a pace read off the curves, why a faster video is not a cheaper run, a coarser step before the story and late in the aftermath, tracers on their own steps

## Rendering and the app

- [The picture is not free](the-picture-is-not-free.md): on-demand preview
- [What the window costs](what-the-window-costs.md)
- [Two scintillations, and which slider reaches which](scintillation.md): `--flicker`
- [Flying rather than orbiting](fly-camera.md): `FlyCamera`
- [Flights](flights.md): camera paths for exports, written by hand or flown in the app and recorded, eye and aim on a spline against the video's time, anchors on galaxies, look keys, time frozen while the camera moves (#295, #298)
- [A camera that flies like a ship](ship-flights.md): spike #474, what makes a flight written as keys robotic, measured on the Cartwheel's and NGC 2207's films, a ship's four rules flown by a prototype, what they cost, plain words as places and manoeuvres, and the bricks to build
- [Inside a galaxy](inside-a-galaxy.md): spike #296 and what #297 built from it for flights, the near plane, capped kernels, point stars, dust slabs from the eye, automatic exposure, motion blur and what they cost inside a disk at 8 M; and why two disks that cross cut each other in #297's flight (#353: the matter, not the drawing); the dust lace carried through the dust layer near a disk in place of #297's flattening (#354); a flight's slabs of dust laid on the matter in the frame, soft at every distance (#355)
- [Kernels that show alone](lone-kernels.md): why the particles of a sparse stretch read as blobs at mid distance, the glow's grains most of all, and a flight's `inside.neighbours`, which widens such a kernel until it covers its neighbours in projection
- [A match that is measured](photo-match.md): a real picture reduced to its extended light, the take as a histogram of its stars, the score (isophotes against correlations), the search, the mirror, the floor an archetype gets on the Antennae and the Mice (#320)
- [Twenty galaxies to reproduce](twenty-galaxies.md): the shortlist for named scenes, why each, which have a published model of the very object, tiers A to C, the pictures and their licences in `references/catalogue/`
- [The Cartwheel, reproduced](cartwheel.md): ESO 350-40 from its published measurements, a compact intruder, the match that places the freeze, the flights and the split screen with Webb's picture
- [The Antennae, reproduced](antennae.md): NGC 4038/9 from Karl et al. 2010 and Privon et al. 2013, Toomre and Toomre's angles and the papers' views tested against Sillage's (#521, #523)
- [NGC 2207 and IC 2163, reproduced](ngc2207.md): Struck et al.'s grazing encounter from two grids of 54 previews, the match held to after the passage, the dust glow drawn in the web's filaments, one continuous flight
- [The Sombrero, reproduced](sombrero.md): a lone galaxy with a ring of dust threads, the fields each fault needed, the wrong turns and the rule they teach (#478), the 4K film drawn in pieces on a frozen engine (#509)
- [The Sombrero's dust bench](sombrero-dust-bench.md): the plan for a procedural dust sheet, a bench that tunes it without the galaxy, and the steps (#478)
- [Reproducing a known galaxy](reproducing-a-galaxy.md): the order that worked for the Cartwheel, NGC 2207 and the Sombrero, what changes for a pair, the traps on one screen
- [The model, and why it is still one file](simulation-model.md): `SimulationModel`
- [Contemplation](contemplation.md): `--cinema`, `treeReuse`, frame pacing
- [Favourite palettes](favourite-palettes.md): `palettes/`, the heart, where favourites come first
- [The style editor](style-editor.md): renderings, palettes and locks, Auto, Before / After
- [Making a galaxy read as matter rather than as a graphic](galaxy-as-matter.md)
- [Gigantism](gigantism.md): why a render reads as sand, the compact minority, the kernel in projection, what more particles cost
- [A web of dust that turns without tearing](dust-web.md): spike #173, the web carried round and renewed, finer grains, the web where the disk is intact; #200, the lace baked and paid once per pixel; #197, on in the shipped and generated styles; #571, torn across the lanes, with spurs into the gaps
- [A volume along the view for the dust's column](dust-volume.md): #582, many thin layers of view depth over a coarse grid in place of the four slabs, what the baseline views and a flight through NGC 2207 show with it, and what a frame costs
- [Dust clouds born on the gas, drawn by the engine](dust-clouds.md): #583, the spike's third way in the
  engine behind `look.dustClouds`: what a cloud takes from the run, how it is drawn into the volume in place
  of the flat web, the measures of #579 on it, what a frame costs and what is left.
- [The tools that prepare a take, in C++](prepare-a-take.md): what writes the clouds and the star groups beside a take
  in seconds a stored frame, where the Python's minutes went, and how the two were compared.
- [Bubbles around young clusters](dust-bubbles.md) covers #585, how young clusters light up,
  how nearby dust fades and five flights through NGC 2207.
- [The dust as the engine draws it today](dust-baseline.md): #580, NGC 2207 at the frozen moment turned round and entered under two looks, the faults by angle and by cause, and the one-line command that draws the views again
- [Real dust from every angle, and what tells it from a procedural one](dust-references.md): references from above, edge on, from inside and in 3D, figures that read repetition, symmetry, sameness and the rest, adversaries that prove each one, the six Sombrero rings separated and the web not, and what no figure sees (#579)
- [Clouds that do not look procedural: three ways side by side](dust-clouds-spike.md): spike #581, off the engine: the take's gas is too warm to carry anything fine, so dust rides its mean flow; clouds born on the gas with a life, a field with no tile, and both, drawn in a volume from every angle at two moments; the figures of #579, the 3D figures, what holds over 19 Myr, what each costs a pixel, and the blind sheets for the pick
- [Ten times the particles](ten-times-the-particles.md): fifty million a galaxy, what it looks like, the softening floor, the halo, the take's grid, tracers
- [The Milky Way from inside, in numbers](milky-way-reference.md): Gaia's sky and ESO's panorama as the reference for the inside of a galaxy (#587), Gaia DR3's counts by direction, magnitude and colour, the figures a whole-sky frame is read by (band, dark clouds, clustering of bright blue against faint red, range of brightness, colours), the check on blurred, dimmed and colourless copies, and what in Gaia's sky comes from where the Sun stands
- [The whole sky from inside a Sillage galaxy](whole-sky.md): #588, six views from an eye stitched into Gaia's projection with one command, a calm disk at 8 M and NGC 2207 at the frozen moment beside Gaia's map and ESO's panorama, what the eye sees first, the gap split by the ticket that should close it, and the order of the tickets that follow
- [Point stars with the brightness and the colours of a real field](star-field.md): #590, a flight's `starField`: each particle's brightest stars drawn as a population's are, its faint ones melting into its glow, a bounded halo for the brightest, colours from each star's temperature through a camera's white with the palette tinting; the film's dive and #588's skies before and after against Gaia's figures
- [Young stars in the groups they were born in](star-groups.md): #589, a flight's `starGroups`: young particles drawn where their complex and their association were born, carried by the gas's mean flow, tight at birth and let go of as they age; the groups read off the take by `scripts/star-groups.sh`, the western arm's sky against ESO's photograph, a dive with and without, stills 5 Myr apart and what a frame costs
- [Globular clusters round a galaxy, open clusters in its disk](star-clusters.md): #591, a flight's `globulars` and `openClusters`: old particles chosen once to stand as the Milky Way's clusters do, each a ball of a few parsecs that draws, near, the stars of as many particles as its light holds; the associations of #589 that their stars crowd gathered bound at their founder's place; stills round a quiet spiral and NGC 2207's remnant, a 4K fly-by into one, the view from inside an arm and what a frame costs
- [The proof: the inside of a galaxy with everything on](inside-proof.md): #593, #588's ten skies drawn again with everything of #577 and #578 beside Gaia's and ESO's, the figures before and after, why the clouds break a whole sky from inside an arm (#608), an 86 s dive into NGC 2207's western arm in 4K with words on screen (`cues`), and what still gives the drawing away, each with its ticket
- [Immensity inside an arm](immensity-inside-an-arm.md): a study on paper of how far the counts can go now that a flight enters an arm, simulated particles against the point stars of #357, the real spacing of stars and what a 4K frame can hold, why larger galaxies would change nothing and what gives the sense of scale, the halo's share against the literature, what a take weighs past 8 M and how to store less, tracers and their randomness
- [Director shots that fill the frame](director-shots.md): `ShotPlan`, the cuts, the core and plane measured on the take, the disk states takes never carried
- [Words on the picture](overlay.md): the title, the clock, the scale bar and the captions, where they are asked, how the story's events are found, why after the post-processing and on the CPU, why not on CUDA (#317)

## The CUDA engine (#269)

- [The CUDA engine](cuda-engine.md): its layout and C API, how to build and test it, the CPU target and what it cannot run, what an entry point does and what the shared MSL does, the tests waiting for #283 (#273); the renderer's particle passes as kernels, the frame plan both renderers execute, the fixed point accumulation and the comparison with Metal (#276); the post-processing's plan and kernels, the film grain's hash, `sillage-cuda still` and the stills against Metal's (#277); the black hole close up's run and splat, `sillage-cuda black-hole still` and its measures against Metal (#336); the pass that writes a take on CUDA, `sillage-cuda hires` without `--pass full`, its checkpoints and its comparison with the Mac's massive pass (#378)
- [One kernel source for Metal and CUDA](one-kernel-source.md): how to change the engine from now on, what the shared MSL may hold, `msl_compat.h` and the CPU target, `cuda/kernels.txt`, what the Mac's check, the workflow and a GPU session each catch, why Swift and Metal stay (#281)
- [The tracer walk from its MSL text, on CUDA and on the CPU](cuda-walk-spike.md): spike #271, no line of MSL changed, what `msl_compat.h` and `cuda_cpu.h` do, float literals are doubles, the walk dump's format, the accuracy against Metal
- [Whole scenes on rented GPUs, and more stars from inside](scenes-on-rented-gpus.md): a study on paper of the take pass in a flow both engines run, its checkpoints, a scene on an interruptible rented box, what each route costs on the M4 Max and on a 5090, and the three levers on the stars seen from inside (the drawing, more massive particles, light tracers on today's massive set)
- [CUDA as a compute platform](cuda-platform.md): who asks a box for work (the Mac, a workflow that rents a box for one job, the provider's API from a cloud session), where takes live between sessions, and how a take that travelled is checked (#427)

## State

- [State and known limitations](state-and-known-limitations.md): standing gaps, time step and traversal measurements
- [What would give Sillage its dimension](next-dimension.md): why a frame does not read as a galaxy, measured against Hubble's Antennae, the published orbits a named scene needs, the open tickets sorted by what a viewer sees, and ten recommendations ranked by what they show for what they cost
