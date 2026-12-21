# Flights

#295, part of #294. An export's camera used to be a function of the take: the look's camera plan
at each captured frame (`ShotReplay`). A flight gives the video a camera path of its own, written
by hand as keys at seconds of the video, over a time track of its own (#305's
`TimeTrack(times:)`), so the camera keeps moving while the take's time runs, slows, stops and
starts again.

```bash
./scripts/dev.sh render flight <scene> --at 300,430,452,520 --look photograph   # coordinates to write keys from
./scripts/dev.sh render flight <scene> --at 452 --look photograph --arms 6,9    # and where the arms are
./scripts/dev.sh export <scene> --look photograph --flight dive --flight-keys out/dive   # one PNG a key, in seconds
./scripts/dev.sh export <scene> --look photograph --flight dive                  # exports/dive-1080p.mp4
```

## The file

`flights/<name>.flight.json` in the scene folder, or any path ending in `.json`. Versioned and
strict as `LookFile` is: a field this build does not know is an error, and so is a key that
cannot be read the one way it means.

```json
{
  "version": 1,
  "near": 0.001,
  "inside": {"stars": 128, "exposure": 0.16, "subframes": 8},
  "keys": [
    {"at": 0, "myr": 300, "look": true},
    {"at": 10, "myr": 430, "eye": [-10, -50, 110], "aim": [-0.5, -1, 0.3]},
    {"at": 14, "myr": 452, "eye": [-25, -32, 62]},
    {"at": 26, "eye": {"galaxy": 0, "offset": [0, -14, 9], "disk": true}, "aim": {"galaxy": 0}, "exposure": -1.5},
    {"at": 33, "myr": 452, "eye": {"galaxy": 0, "offset": [6, 2, 4], "disk": true}},
    {"at": 46, "myr": 620, "eye": [0, -110, 120], "aim": [2, -1, 0], "exposure": 0}
  ]
}
```

- `at`: seconds into the video. The first key is at 0, and the video lasts to the last.
- `myr`: the take's moment then. Required on the first and the last key; on any other, it pins
  time there, and a key without it leaves time to the cubic through the others. Two keys with
  the same `myr` freeze time between them. A moment outside the take is refused with the take's
  span.
- `eye` and `aim`, in kiloparsecs: a point `[x, y, z]` fixed in the world, or a point carried by a
  galaxy, `{"galaxy": 0, "offset": [x, y, z]}`, the offset from its centre in the world's axes or,
  with `"disk": true`, in its disk's: x and y in its plane, z along its spin. `aim` may be
  `{"galaxy": 0}` alone, the centre; an eye on a galaxy needs an offset. A key that gives one of
  the two keeps the other from the key before.
- `"look": true`: the camera the export draws at that moment without a flight (eye, aim, field of
  view and roll from the look's camera plan). Between two look keys the camera *is* the look's,
  moving as it moves, so a flight opening on two look keys draws exactly the plain export's frames
  there, then flies off.
- `fov` (radians, vertical, as `Camera`'s), `roll` (radians about the line of sight, positive
  turns the camera anticlockwise, so the picture clockwise), `exposure` (stops, below). A key
  without one keeps the value before; the first key starts from 0.6, 0 and 0.
- A key with none of `eye`, `aim` and `look` only pins time, and may not carry `fov`, `roll` or
  `exposure`.
- `"pace": "nearness"` (#406): the eye's speed from this key to the next follows the distance to
  the nearest matter (below). It goes on a key with `eye` and `aim`, never a look key, and the
  next key that places the camera must not be a look key either.
- `near`, for the whole file: the camera's near distance in kiloparsecs. A flight's camera takes a
  parsec when the file gives none (#297); every other camera keeps its kiloparsec. Particles fade
  out before it rather than being cut (below).
- `inside`, for the whole file: what the frames are drawn with once the camera is near matter
  (#297, "Inside a galaxy" below). Every field is optional and the block itself is; absent, the
  settings Pierre chose on #296's frames.

**Round a black hole close up (#335)** a flight is the same file with two differences: its keys
give `time`, the hole's moment in its own time units, in place of `myr`, and its points are
fixed in the world, in Schwarzschild radii round the hole. A file gives `myr` or `time`, never
both; galaxy anchors and `inside` are refused there, and an export of galaxies refuses a file
that gives `time`. Three samples come with every new close up
([the close up's note](black-hole-close-up.md#cameras-that-fly-335)).

## Where to read coordinates

`sillage-render flight <scene> --at <myr,...> [--look <look>]` prints, at each moment, every
galaxy's centre and disk axes as the take holds them, and the camera the export draws there with
that look, as a key ready to paste. The take's curves (`curves-hires.csv`, `separation_kpc`, `x_0`
to `z_1`) find the moments worth a key: the first passage is where the separation is least.

The centres are the ones the take holds, the same the painted arms and the director's framing use.
After a merger they can sit out in the debris (`docs/notes/director-shots.md`): a camera anchored
on a galaxy that has merged follows a point that may no longer be its light's middle. There,
`ShotPlan`'s measured core (`LightMeter`, a shrinking sphere) is the better anchor; a flight takes a
world point read off a still instead, until a key asks for it often enough to be worth a field.

The disk axes are the disk states the take holds (`DiskFrame`'s plane carried from the natal
pair), or the natal plane for a take written before disk states were kept.

`--arms <kpc,...>` adds, for each galaxy and each radius, the place on that circle of its disk where
the emitting particles within 300 pc of its plane are densest (over nine degrees of the circle), as
a point ready to paste, `{"galaxy": 0, "offset": [-7.42, 5.10, 0.00], "disk": true}`, with how many
times the circle's mean it holds: an arm to fly into. On the Mice at 452 Myr the tidal arm of
galaxy 0 holds nine times its circle's mean at 9 kpc.

## Interpolation

**Eye and aim** run through the keys against the video's time, as a cubic Hermite curve between
each two keys whose velocity at a key is shared by the curves on either side, so the path passes
through every key and its velocity is continuous there. The velocity at a key is the centripetal
Catmull-Rom tangent (Barry and Goldman's, the knots spaced by the square root of each chord), which
is what keeps a spline through uneven keys from looping, taken from the spline's own parameter to
seconds at the harmonic mean of the rates on either side, and held under three chords per interval
on each side: past that a cubic overshoots, and a key where the camera stops (two keys at one
point) gets a velocity of zero. The first and last keys are at rest, so a flight eases in and out.
A plain non-uniform Catmull-Rom against the video's time was the obvious other choice; it loops
between close keys far apart in time, which is exactly a camera parked during a freeze.

**Anchors** are placed at each frame's own moment: every key's point is worked out where its
galaxy is at that frame, and the curve runs through those. A path whose keys are all on one galaxy
is therefore the same path in that galaxy's frame, carried along with it; a world key stays put.
While time is frozen nothing moves and an anchored key is a fixed point.

**Field of view, roll and exposure** are eased between keys (smoothstep: still at each key), the
field of view on the logarithm of the tangent of its half angle, so a zoom feels even. With
`"ease": "through"` at the top of the file (#544) they run through the keys instead, on a monotone
cubic (Fritsch and Butland's slopes against the video's seconds): they keep moving across a key, never
overshoot one, and stop only where the keys around a key both go the same way or at either end. This is
for dense keys written by a planner, whose bank eased to a stop every sixth of a second would pulse;
two keys holding one value still hold it. A key may also give `up`, the camera's up in the world's
axes: between two keys that both give one, it is eased as the roll is, component by component, squared
to the line of sight, and the world's z, the roll and the horizon rules below play no part, so a planned
flight that carries its own up holds it looking straight up or down. Elsewhere the roll decides, which
such a key therefore gives too, consistent with its up where the world's z is clear.

**Up.** The world's z, turned by the roll about the line of sight, exactly, wherever the camera
looks more than about 18 degrees off the vertical (`Flight.clear`, |forward . z| 0.95). Nearer the
vertical the world's z stops defining a horizon, so the up vector is carried from the frames before
by the smallest turn that follows the line of sight, wholly so within 6 degrees (`Flight.pole`), and
turns back to the world's z at up to half a turn a second (`Flight.righting`) once clear. A camera
looking straight down neither flips nor spins; one that goes over the top comes out upside down and
rights itself within a second. The carried vector is sampled once at 240 a second of video when the
flight is resolved, so any frame can be asked in any order.

**Paced by nearness** (#406, recommendation 2 of `immensity-inside-an-arm.md`). A star at
distance d crosses the frame at a rate set by v / d, so an eye held at a set share of the
nearness each second keeps the near field drifting at one rate on screen from far out to inside an
arm, and a dive never stops slowing: the viewer reads the scale in how long it keeps slowing. A
key with `"pace": "nearness"` keeps the path it has without it, eye, aim, roll and field of view
alike, and times the eye along it so that its speed is the nearness times a share, the share that
keeps the stretch's seconds. Consecutive paced keys make one run with one share, and the keys
inside it are passed through, not at their `at`. Over `Flight.paceRamp` (1 s, a quarter of the run
at most) at either end the speed eases from the one the path has there, none at the flight's own
ends, so nothing jolts. Time, the take's moment, still runs through the keys' `at` as before.

The nearness is measured once, as the flight is resolved, on the take's own particles (the framing
take's, decoded on the CPU as `Recording.positions(at:)` does) at 48 places a stretch, each at its
captured frame nearest its moment, and taken between them on the logarithm; `Flight.pacings` holds each run's
share. From 20 kpc down to 250 pc above a disk in 10 s the share comes out at about half the
nearness a second (`FlightTests`); the note's 15 s dive to an arm is about a third. A flight
without `pace` is unchanged, to the bit.

**Time** is #305's track through the keys that give `myr`: Fritsch and Carlson's monotone cubic,
so it slows into a freeze, holds, picks up out of it, and never runs backwards
(`docs/notes/variable-time.md`). A frame at the same captured position as the one before reuses
its expanded positions and its smoothing (`TakeExport.expansions`), so a frozen stretch costs the
drawing only.

## Exposure

`exposure` multiplies the look's brightness by 2^stops and the stretch by 2^(1.46 stops), floored
at 0.09 of it: contemplation's closeness trim (`Cinematographer.modulated`) moves brightness as
closeness^1.3 and the stretch as closeness^1.9, because the logarithmic stretch is what saturates
when a disk fills the frame, and this is the same law in stops. Up close a disk needs -1.5 to -2.5
(the worked example below); without it the frame turns to the white paste contemplation measured.

A flight also has an **automatic exposure** (#297): from the photograph to the inside of an arm
the frame brightens by up to five stops within seconds, which no trim written by hand follows. It
is a second trim, by the same law without the floor, that only ever darkens: the frame's mean
luminance (linear, of the 8-bit picture) is held under `inside.exposure`, 0.16 unless given, and a
frame already under it is left alone. It is solved every quarter of a second along the whole
flight before the first frame is drawn, by a renderer of its own (`TakeExport.measureTrims`,
two to four draws a moment), and eased under a raised cosine `inside.exposureEase` seconds wide
either side (1 s), so it anticipates a dive as much as it follows it. On the look's own camera
there is none: at a look key and between two of them the frame is the export's, and when the
photograph itself is brighter than the target, the target is raised to it. The keys' `exposure`
stays on top. A look that measures its exposure on the frames (#340) measures it on the flight's
look keys, or on its first frame without any: measured along the whole flight, the inside of a disk
would darken the photograph.

## Inside a galaxy

#297, from #296's frames (`docs/notes/inside-a-galaxy.md` has them, the numbers and what each
piece costs). A flight's frames are drawn by a Metal library of their own, the renderer's text
with `SILLAGE_INSIDE` defined, so that an export without a flight compiles and draws what it
always did, to the bit. What that library adds is keyed on distances, and far from any matter it
adds nothing: on the photograph's framing a flight's frame is the export's within a level in 255.

- **Near plane at a parsec**, and a particle fades to nothing over the last three kernel lengths
  before it (`fade`), so nothing is cut and nothing pops.
- **No flare.** A kernel the look's ceiling caps keeps the surface brightness of its own size
  in the near field, for stars and for dust.
- **Point stars** (`stars`, 128 a particle): the light of a near particle goes over from its splat
  to a few bright stars over a crowd of faint ones (`starShare`, rank to minus one, each drawn
  around its rank's share from a Pareto tail of index `starTail`, 1.5), scattered evenly through
  its kernel and thinning past it (`starSpread`, in kernel lengths), coloured around its
  population (`starColours`), about a mean of 4800 K for an old star and 9000 K for a young
  one (`starOldK`, `starYoungK`; a cooler young mean keeps the young stars near the eye soft
  white rather than blue, as the Sombrero's flight does, #478). The cross-fade runs from `starFrom` to `starFull` of the kernel
  ceiling (0.05 to 0.2, of a frame 1080 high), in the near field only. Since #357 a particle whose
  kernel covers more than `nearFrom` of the frame's height (0.3) stands for more stars, as the
  square of its size, up to `nearStars` (4096); a star is `starSize` pixels of a frame 2160 high
  (1.5), its light shared among the pixels its box touches, and held under `starPeak` (2) times
  what the tone curve takes to white, so that it stays a point.
- **Near stars as points** (#510, Metal only): the look's bloom spreads a near star's light in four
  layers, a halo ten times the star's width (20 px round a 2 px star in the Sombrero's dive).
  `starBloom` (1) is the share of the point stars' light the bloom takes: the frame is resolved
  for the bloom once before the stars are drawn and once after. Nothing else in the frame
  blooms less, and a frame with no point stars, as every view from outside, is the same.
- **A real field** (#590, [star-field.md](star-field.md)): `"starField": true` draws each
  particle's brightest eight stars as a population's brightest are, far apart from one particle to the next
  (`starBright`), leaves `starGlow` (0.8) of its fainter stars' light in its glow, gives the light the cap takes
  from a star past `starHaloFrom` (3) times it back as a halo of at most `starHaloMost` (12) times its point
  (`starHalo`, `starHaloSize`), and colours each star by its own temperature, drawn from its population's mix
  with red giants among the old (`starGiants`), through a camera balanced at `starWhiteK` (6000 K) at `starHue`
  (0.35) of a blackbody's strength, the look's palette tinting at `starTint` (0.1); the near particles' glow
  takes its population's colour too. Off, every frame is drawn as before, to the bit.
- **Young stars in their groups** (#589, [star-groups.md](star-groups.md)): `"starGroups": true` draws
  each young particle, its light and its point stars together, where the complex and the association it was born
  in stood, carried by the gas's mean flow, and its kernel `groupTight` (0.15) as long at birth: the run's warm gas
  scatters stars born together hundreds of parsecs apart in a few megayears, real ones stay in groups for tens.
  The pulls (`groupPull`, 0.85 then 0.8) fall by e over `groupLife` (60 and 25 Myr), the kernel loosens back over
  `groupLoosen` (30 Myr) and the particle returns to its own place over `groupRide` (60 Myr). Needs the take's
  `groups` folder, which `scripts/star-groups.py` writes; an export refuses a moment it does not hold. Every
  frame of the flight draws the young particles there, from far as from near, so nothing moves as the camera
  comes in. Off, every frame is drawn as before, to the bit.
- **Staggered births and group motion** (#585, [bubbles](dust-bubbles.md)). `birthMyr` (0 to 50 Myr)
  spreads the rise of each new population's light over that interval. Each point star has a
  repeatable delay. With `starGroups`, `groupHold` (0 to 150 Myr) keeps stars born together
  in one complex moving together. They start to disperse at that age or three quarters of
  the age covered by the groups file, whichever comes first. Both controls default to zero.
- **Globular and open clusters** (#591, [star-clusters.md](star-clusters.md)): `"globulars": 300`
  draws 300 globular clusters round the galaxy with the most light and as many for their light round the others,
  on old bulge and outskirt particles chosen once so that they stand from the centre as the Milky Way's do, scaled
  by the disk, each a ball of `globularSize` parsecs (6, spread by a quarter of a dex) holding its part of
  `globularShare` (0.001) of its galaxy's light, and near, the stars of as many particles as its light holds.
  `"openClusters": 0.5`, with `starGroups`, draws that share of the associations its young stars crowd as open
  clusters: all their stars gathered at their founder's place in a ball of `openClusterSize` parsecs (4), until
  the founder's groups let it go. Off, every frame is drawn as before, to the bit.
- **Held kernel lengths** (#510): each frame's kernel lengths are eased between the trees of the
  captured frames either side, and a tree built again gives a particle another length; the
  stars scattered over it drift one way across a captured frame and turn at the next, a
  quarter of them back the way they came (measured in #510). `heldLengths` (a moment in megayears) draws every frame with the lengths of
  the captured frame nearest it, so each star keeps its place round its particle. For a flight
  over a megayear or two, on a whole take.
- **Young stars in clusters** (#405, recommendation 1 of `immensity-inside-an-arm.md`): stars are
  born in clusters and associations that come apart over tens of megayears (Lada and Lada 2003,
  Grasha et al. 2017), so a particle with a real age puts `clusterShare` (0.8) of its stars in
  `clusters` (4) clusters of its own, laid in its kernel as its stars are, each a Plummer sphere
  of radius `clusterBirth` (3 pc) at birth growing by `clusterGrowth` (1 pc) a megayear. Once a
  cluster is as wide as the stars' spread (about 50 Myr for a kernel of 50 pc) the stars stand
  where they stand for an old particle, to the bit, so the old field and its look are unchanged
  and the blue stars come in knots along an arm. The age is the splat's: what the run formed
  ages as it goes, a sampled star keeps the age it was drawn with. `clusters: 0` turns it off.
- **The near field** (`field`, `[3, 8]` kpc of view depth): all of the above applies wholly nearer
  than the first distance and not at all past the second.
- **Dust slabs from the eye** once inside (`slabs`, `[0.3, 1.5, 7.5]` kpc), soft; farther out,
  soft too, laid on the matter in the frame, each slab three quarters as deep as that matter
  (#355); they slide from one layout to the other as the eye comes within `slabsWithin`
  (`[1.5, 6]` kpc) of matter. On the look's own camera the slabs are the export's, around the aim
  point and hard, and they go over to the matter's in the second after it.
- **Slabs on the dust** (`dustSlabs`, 0 by default, #479): a positive value lays the slabs past
  the near field on the dust grains in the frame alone, the four together that many times the
  grains' depth (second to ninety-eighth percentile), so that they just cover the dust. On all
  the matter a bulge 30 kpc deep makes each slab 22 kpc deep, and the far side of a ring of dust
  inside it shades the core; on the dust the slabs are as deep as the ring. With no grain in the
  frame they fall back on the matter. 1.2 suits the Sombrero.
- **A volume in place of the slabs** (`dustVolume`, absent by default, #582): that many layers of
  view depth, which the grains fill and every star reads at its own depth
  ([the note](dust-volume.md)). Absent, the look's `dustVolume` decides; 0 keeps the slabs
  whatever the look says. Under it `slabs`, `slabsWithin`, `slabsLog` and `dustSlabs` place
  nothing, and a frame between two stacks is drawn once. Not with a `dustScreen`. Metal only.
- **The dust web's lace is carried through the dust layer's depth** as the eye comes within
  `web` (`[1, 2]` radii, seven scale lengths each) of a disk (#354): a pixel's lace is its mean
  along the stretch of ray inside the layer, so it evens out where the rays graze the plane, with
  no angle at which it stops.
- **The near dust** (#356): in the near field a grain's opacity is shaped by a log-normal noise
  in three dimensions laid in its galaxy's frame (`dustFine`, its log spread, 1.75; `dustCell`,
  0.12 kpc along the disk's plane and half that across it), filaments and clumps finer than the
  grain that hold still as the camera moves. The dust of a disk the eye is in is multiplied by
  `dustInside` (0.3) as the eye comes within `dustWithin` (`[0.5, 2]` kpc) of matter: seen along
  the plane from inside, the look's lanes were three to ten times a real one's.
- **The near glow as a haze**: a look's `dustGlow` draws the grains a second time into the light,
  and a galaxy has about a sixth as many grains as stars, so at the size where the stars go over
  to points the grains stood out as blobs (the Cartwheel's dives). In the near field a grain's
  glow is drawn up to `glowHaze` times wider, its light kept, over the stars' own cross-fade
  (`starFrom` to `starFull`), and `glowFade` of it taken away there; 1 and 0, the defaults, draw
  it as before. The Cartwheel's film flies with 5 and 0.5. Under a `dustWeb` the web's own
  glow is drawn once per pixel and has no haze to spread; the painted strands' grains glow
  without it too ([NGC 2207](ngc2207.md)).
- **Kernels that show alone**: at mid distance, past the near field, the particles of a sparse
  stretch seen face on are disks of their own, the glow's grains most of all. With `neighbours`
  (0, off, by default; the Cartwheel's film flies with 16) such a kernel is widened until it covers
  that many particles of its kind in projection, its light kept: a star's between `loneFrom` and
  `loneFull` pixels on screen (1.5 and 4, of a frame 2160 high), a grain's glow at any size, at
  most `loneWidest` (120) wide, a star brighter than its neighbours as much wider as it takes to
  stand no higher than they do. `lonePoints` keeps that share of those stars as points instead,
  the bright ones first: the dial from a milky field, 0, to a sharp one, 1
  ([lone kernels](lone-kernels.md)). A kernel the look's ceiling caps is widened from the
  ceiling, and a young particle keeps its width nearer than half the near field's first distance (#610).
- **Motion blur**: while the shutter is open (`shutter`, half of the frame's interval) a point
  star is drawn as the streak it leaves, and the frame is averaged from up to `subframes` renders
  (8), one for every four pixels the near matter crosses meanwhile, each drawing its share of
  every streak: one unbroken line a star, not a row of dots. A camera at rest, farther from matter
  than the near field reaches, or on the look's own path draws the frame once, as a still. The
  renders share the frame's moment of the take: only the camera moves.
- **Kernel lengths eased in time**: a flight's kernels are read off trees built at the take's
  captured frames and taken between them, so that time running a hundred times slower does not
  make them shimmer.

"Near matter" is measured, not written: the distance from the eye within which a ten-thousandth
of the drawn particles lie (`Nearness`, 800 of 8 M), which cannot change faster than the eye moves.
The export's last lines say what a flight took: the nearest it came, the deepest trim, the most
renders a frame was averaged from and the most particles drawn as stars.

The point stars are set against the frame's height (#357): a flight drawn in 1080p has the stars
of the same flight drawn in 4K and scaled down, as many and as fine. The look's own sizes, its
kernel ceiling among them, are output pixels still, so the dust's grains are finer in 4K.

**Speed is the author's.** A star at distance d crosses 1 750 x v / d pixels a frame in 1080p
(v the eye's path in a frame): at 2 pc a frame the stars 300 pc away drift by a dozen pixels and
the nearest streak past, at 5 the whole near field streaks, at 50 it is a tunnel of lines. Keys
50 to 150 pc of path apart for every second of video are a drift to a glide among the stars. Time
near matter wants a hundredth of the take's speed or less: at a tenth the nearest stars dart from
their own motions. The export's last line gives both, the most the eye moved in a frame within a
kiloparsec of matter and, when time ran faster than that there, how fast.

## The export

`export --flight` resolves the flight once per size (`TakeExport.makeFlight`): a look key asks the
look's camera through a `ShotReplay` without a track, in the order of the take's time, as a
replayed camera must be asked, and keeps the cameras of every captured frame a stretch between two
look keys crosses. Each frame then takes its moment from the flight's track, the arms, time and
exposure there through `TakeFraming` (the look's per-shot changes, which only the immersed camera
has, are not applied), and the camera from the flight. The look's camera plan is ignored but for
look keys, and the export says so. The video is `exports/<flight>-<preset>.mp4`, beside the plain
exports; `--speed` does not go with a flight, which has its own time.

`--flight-keys <dir>` draws only the frame at each key as a PNG and encodes nothing, and prints
what the GPU took for each; `--flight-at <s,...>` with it draws those seconds of the flight
instead of its keys (#353). A still is one render at its own exposure, solved for that moment
alone: the video's frame there is eased with its neighbours and may be averaged from several
renders.

`Flight`, `FlightFile` and `FlightTake` are portable Swift beside `TakeFraming`, built by
`scripts/linux.sh`, so the CUDA engine's stills (#277) and full pass (#278, #300) can follow a
flight by asking `Flight.shot(atSeconds:look:)` and `Flight.captured(atSeconds:)`.

## The export on CUDA

#382, part of #375. `sillage-cuda export` draws a flight's video on a Linux machine, on the take
it holds:

```
scripts/linux.sh tool
.build/linux/sillage-cuda export <scene folder | take> --flight <name | file> \
    [--look <look>] [--preset 1080p|4k] [--framing <take>] [--resume]
```

Given a scene folder it reads the folder's take, look and captured rate and writes
`exports/<flight>-<preset>.mp4`, as the Mac does; given a take alone, `--look` and `--out` say
the rest, and `--rate` when no `hires.json` or `clip.json` lies beside it. `--take`, `--width`,
`--height`, `--fps`, `--start`, `--duration`, `--codec`, `--bitrate`, `--stills` and
`--still-frames` are the Mac's. The video is encoded by ffmpeg (`FFmpegVideo`).

**One flow for a flight's frames.** What decides a frame is `FlightFrames`
(`Sources/SillageRender/FlightFrames.swift`), portable Swift that knows no engine: the camera
and the moment from `Flight`, where the frame reads the take (among a key-frame take's own
frames with `--framing`, #379), the look and the painted arms through `TakeFraming`, the
nearness and the matter's depth, the renders a frame's shutter passes, the report, and the
exposure: the scale of a look that measures its own on the look keys (#340), the target, and the
trim solved every quarter second of the whole flight and eased. An engine gives it a
`FrameStage`: the renderer's settings, the take's positions at a place with their eased kernel
lengths, the grain, and a render read back. `CUDATakeStills` is the CUDA engine's stage, and
`sillage-cuda still --flight` goes through the same flow. `FlightFrames` follows `TakeExport`
line for line, but `TakeExport` does not call it yet: a cloud session cannot check Metal's bytes,
so the Mac moves onto it in #426. Until then a change to a flight's frames is made in both.

**Drawn in segments, kept as they come.** A flight of an hour on a box that can be taken back
must not start again. The video is drawn in segments of whole files, a second of video each by
default (`--segment-frames`), in `.<name>.segments` beside the output:

- `plan.json`: what the export is (the take's name, size and counts, the digests of the look and
  of the flight, the size, the rate, the part of the flight, the codec) and the exposure of the
  whole flight, floats written as their bits. It is measured once, by the first run, whatever
  part of the flight that run draws, and every later run draws under what is written.
- `segment-NNNNN.mp4`, moved into place once ffmpeg has closed it with every frame, and
  `segment-NNNNN.json` beside it: the frames it holds, a digest of them as drawn, what they took
  of the inside of a galaxy, the device.

A run that finds every segment joins them without encoding again (`FFmpegVideo.join`, which
counts the frames), moves the video into place and removes the folder. A run that stops, killed,
out of memory or with its box, loses the segment it was drawing. `--resume` draws the segments
that are missing and joins; it refuses a folder whose plan is another export's and says what
differs. Without `--resume` an export starts again from nothing. A resumed video is the video of
a run that never stopped, frame for frame and byte for byte on the CPU target. With `--resume` a
video that is whole, and no older than its take, look and flight, is left as it is: the same line
can run again each time a box restarts.

**Several GPUs, or several boxes, on one video.** `--part k/n` draws one segment in n and keeps
the others' as `--resume` does: `--part 1/2 --device 0` and `--part 2/2 --device 1` side by
side draw one video, and the part that finds every segment drawn joins them. Each GPU takes one
export: #283 started eight draws on one 24 GB card, five ran out of its memory and the three left
slowed one another to 350 s a frame. After its first segment an export prints what it holds on
the device, what is free and how many more would fit; out of memory, it says so with those
numbers and keeps its segments.

**Before the video is paid for.** `--flight-keys <dir>` draws the frame at each key as a PNG,
each at its own exposure, and `--flight-at <s,...>` those seconds instead, as on the Mac.
`--width 960 --height 540` draws the whole flight small. A still is drawn the same whatever was
drawn before it in the same run.

**The words over the picture** (#317) are the Mac's: Core Text sets them. An export whose look,
scene folder or `--overlay` asks for them is refused, and `--no-overlay` draws it without.

**What it costs is not measured.** #283 drew 4K stills from inside an arm in 50 to 110 s on an
RTX 3090, where the M4 Max takes 94 to 360 ms a render. `--profile` waits for the device after
each phase and prints where the time went, the exposure's pre-pass apart from the frames, and
`--large-splats <pixels>|off` chooses how large splats are drawn
([cuda-engine.md](cuda-engine.md#a-flights-video-382)). #424 runs both on a rented card before
any flight is drawn there, and #425 makes a render fast.

## Key frames and visits

#379, part of #375. A take holds the massive particles; light tracers are kept only at a full
pass's key frames (`keyframes.sillage`, #239), every drawn particle at each. A flight near matter
wants time frozen or at a hundredth of the take's speed (`docs/notes/inside-a-galaxy.md`,
"Motion"), so a few frames kept whole around a chosen moment are all a visit needs, and a flight
can be drawn from them at 50 or 100 M while it is flown and framed on the massive take.

```bash
./scripts/dev.sh render hires <scene> --particles 50000000 --massive 8000000 --pass full \
    --key-frames-at 388.114 --key-frames-span 10 --stop-after-key-frames     # keyframes.sillage
./scripts/dev.sh render take extract <take> --at 388.114 --span 10 <out.sillage>
./scripts/dev.sh export <scene> --look photograph --flight visit \
    --take <scene>/keyframes.sillage --framing <scene>/take.sillage
```

**Key frames where asked.** `hires --pass full --key-frames-at <Myr,...>` adds, to the frames
`KeyFrames.pick` chooses, the captured frame nearest each moment, and `--key-frames-span N` the
`N - 1` captured frames after it (one by default), each with the role `chosen` in
`keyframes.json`. A moment outside the clip is refused with the clip's span. Both options are in
the checkpoint's command line, so `--resume` (given them again) keeps the same frames, and the
frames taken before a restart stay on disk as before (`docs/notes/checkpoints.md`).
`--stop-after-key-frames` ends the run once the last frame asked for is kept: the key frames are
written and committed, the videos are dropped and `hires.json` keeps its massive pass alone. It
is how the frames of a moment early in a long run come without the rest. `sillage-cuda hires`
takes the three options, through the same `FullPassRun`.

**An extract of a take.** `take extract <take> --at <Myr,...> [--span N] <out.sillage>`, in
`sillage-render` and `sillage-cuda` alike (`TakeExtract`, portable): the stored frame nearest each
moment and the `N - 1` stored frames after it, written as a take of their own with their centres
and disk states, the positions copied as they are stored. Read back it gives the frames it was cut
from to the byte, and an extract of a whole run's key frames is, to the byte, the key frames of
the same run cut short after them. It is how a few frames of a large take made on a rented box
come back without the rest.

**A visit drawn from them.** `export --flight <file> --take <key frames or extract> --framing
<massive take>`: the take's frames are placed in the framing take's run by their moments
(`HeldFrames`), and the video is played in the framing take's captured frames, so the flight's
`myr`, its look keys, the arms, the centres and the exposure are the massive take's. Frames as far
apart as the massive take's stored frames or less (four captured frames in a hires) join in a run
that time may flow through: between two of them the positions are the cubic a take draws between
its stored frames, its tangents taken from that run alone (`Recording.blend(atStored:within:)`:
the chord for two frames, the frame itself for one), and the kernel lengths are eased between the
take's own frames as #297 eases them. A frozen visit gives the same `myr` to its first and last
keys; a slow one runs it across a run of frames. Any moment of the flight outside the frames held
is refused before anything is drawn, with what the take holds (`388.114 Myr`, `388.114 to 395.240
Myr (10 frames)`); a moment typed to three decimals of a megayear still lands on its frame. Such a
take is drawn only along a flight.

**Authoring** stays on the massive take, in the app (#298) or by hand: its massive particles are
the key frames' to the bit, and the tracers follow the same distribution, so a path flown at 8 M
holds at 50 M. On the README run of the Mice (8 M massive, 50 M drawn) the same frozen flight finds
the nearest matter 159 pc from the eye on the 8 M take and 160 on the 50 M key frame.

**On the Mice**, the README run's full pass cut short after frames 115 to 124 (`--key-frames-at
388.114 --key-frames-span 10 --stop-after-key-frames`) took 4 h 34 min on the Mac and left 11
frames, 5.8 GB. Drawn from them, a frozen flight on frame 115 and a slow one from 388.114 to
395.234 Myr over 30 s (a hundredth of the take's speed) go into an arm of galaxy 0 as the same
flights do on the 8 M take, the same lanes in the same places, finer (sheets on branch
`assets/379-visits`, `docs/spikes/key-frames-379/`). The same slow flight to 396.5 Myr is refused:
"the take holds only 297.140 Myr, 388.114 to 395.234 Myr (10 frames)".

**Sizes.** A key frame weighs eight bytes a drawn particle (64 MB at 8 M, 400 MB at 50 M, 0.8 GB at
100 M), and the take holds the particles' attributes once beside them (28 bytes each, 1.4 GB at
50 M): the README run's five key frames are 3.4 GB, thirty seconds at a hundredth of the take's
speed (ten frames) 5.4 GB at 50 M and 10.8 GB at 100 M.

**What a visit costs**, measured on the Mac (M4 Max) alone on the GPU, with #357's stars: the
frozen flight's stills on the README run's approach (388.1 Myr), from far off to inside an arm of
galaxy 0, one render each (a video frame takes up to `subframes` of them, 4.7 on average in
#297's dive).

| | 1080p | 4K | point stars a render | peak memory |
| --- | ---: | ---: | ---: | ---: |
| 8 M, the massive take | 36-116 ms | 62-263 ms | 23 M | 4.6-5.7 GB |
| 50 M, the key frame | 181-377 ms | 295-843 ms | 66 M | 16.8-17.5 GB |

There are no 100 M key frames yet (they wait for a rented full pass, #381). From 8 to 50 M a
drawn particle added about 290 bytes to the peak (the positions, the eased kernel lengths of two
frames and a scratch frame, the renderer's own buffers), so a visit at 100 M would peak near
31 GB: a 32 GB Mac does not hold it, whose GPU may use about three quarters of its memory. 50 M
holds on one.

**Point stars and the count.** A frame lists its stars in at most 16 M entries of eight
(`InsidePass.mostEntries`, 128 M stars), particles in index order, so a frame that asks for more
loses the stars of its last particles. At 50 M with the default 128 a particle, a render inside the
arm asked for 66 M: it holds, at three to five times the 8 M frame's time. At 100 M the same frame
would ask for about 130 M and pass the list: a visit at 100 M sets `"inside": {"stars": 64}`, the
same light in half the points a particle over twice the particles. Fewer stars buy little time: at
50 M, 64 a particle draw 36 M stars and 32 draw 20 M (the 8 M frame's count), and the render inside
the arm goes from 181 ms to 148 and 138 in 1080p (295 to 248 and 215 in 4K), while the frames from
farther off cost the same: what a 50 M frame pays for is its particles, not its stars. `Nearness` (the distance that
holds a ten-thousandth of the drawn particles) measures matter, not particles: 159 and 160 pc at
8 and 50 M on the same frame, so it holds at any count.

## In the app

#298. The app flies already (`FlyCamera`, `docs/notes/fly-camera.md`); over a take of a scene it
also records the flight, plays it back on the canvas and hands it to Video… (the Camera section's
Flights, beside free flight). Nothing is written by hand: `flights/<name>.flight.json` is the
file above, with world points for the eye and the aim.

| key | does |
|---|---|
| `F` | free flight, from the view on the canvas (the plan's camera when the canvas follows it) |
| `W A S D`, `Space C`, `Q E`, arrows, drag, `⇧` `⌃` | fly, as before; `←` now turns left |
| `[` `]` | one step down or up the throttle: 5, 10, 20, 50 pc/s, 0.1, 0.2, 0.5, 1, 2, 5 ... 4 000 kpc/s |
| scroll | the throttle, continuously, from 5 pc/s to 4 000 kpc/s (it stopped at 2 kpc/s before) |
| `R` | Record, Stop |
| `K` | a key where the camera and the playhead are |

**Record.** The camera (eye, aim, field of view, roll) and the take's moment are sampled at every
frame the canvas draws, in real time, and laid on a grid of 30 a second when the recording stops.
A paused playhead is a freeze in the flight; playing again lets time run at the play rate.
Anything that moves the playhead, the slider, Restart or the take looping, ends the recording
there and keeps what it has: a flight's time never jumps. Leaving free flight ends it too. Record
from orbit starts free flight from the view on the canvas, so nothing jumps.

**Smoothing and keys** (`FlightRecorder`). Eye, aim, roll and field of view are smoothed under a
raised cosine half a second wide, which takes the hard starts and stops of held keys out; the
moment of the take is left as it was. The keys are then chosen against the flight they make, not
against a stand-in: the grid is cut every second (and where a freeze starts and ends), a flight
is made of those keys, and wherever it is further from the smoothed recording than the tolerance
it gets a key at the worst sample of that stretch, never closer than a tenth of a second, until
none is. So a straight stretch keeps a key a second, a bend, a freeze's edges or a camera moving
within a few parsecs of the stars come closer. The tolerance is

- the eye: half a percent of the distance to the nearest matter (`Nearness`, which the canvas
  measures anyway while flying; the distance to the aim when it is not known), never finer than 0.2
  pc;
- the line of sight 0.002 rad, the roll 0.02 rad, the field of view 1 % on the tangent of its half
  angle;
- the moment a quarter of a captured frame.

Roll and field of view are eased from key to key (smoothstep), which the smoothed recording is
not: a steady turn asks for more keys than a straight line. The aim is not a kiloparsec ahead of
the eye, as `FlyCamera` aims in orbit: it is as far ahead as the nearest galaxy's centre, so that
the dust's depth slabs, which are centred on the aim, are ordered as an export's are. The result
is written as the scene's next `flight-N`.

**Keys by hand.** `K` adds the camera and the playhead as a key, its `at` after the last by the
distance flown at the throttle's speed (the boost keys do not count), by the turn of the view at
0.8 rad a second when that is longer, and never under half a second. A path can be set paused,
with time frozen between two keys at one moment; time cannot run backwards from one key to the
next (the key is refused, with the two moments). Save path writes it as `path-N`, as it is, with
no smoothing: the keys are the ones chosen.

**Banking** (a toggle, off at first): the roll follows the view's turn about the vertical,
0.35 rad of bank for each rad a second, 0.6 at most, eased over a third of a second, and levels
when the turn stops. It is the roll a flight key writes, so a recorded bank is exported as flown.

**Play.** A flight plays on the canvas by its own time: the camera its keys give, the playhead
where its time puts the take (`SimulationModel.setPlayhead`), so the window shows what the
export draws; the slider scrubs it and Pause holds it. A key or a drag takes the controls from it
where it is, and so does its end. The canvas draws near matter as the export draws a flight, the
near plane at a parsec, the capped kernels without flare, point stars and the dust slabs from the
eye (`Renderer.inside`, set while the eye is within 12 kpc of matter and nil past it, where the
frame is the one drawn without it), and darkens the frame as the automatic exposure does, from the
frame itself rather than from a pass over the whole flight (`InsideExposure.Live`): a trim in
stops, eased, that only ever darkens, held to the file's `inside.exposure`. What the window does
not do is the motion blur (a frame is drawn once), the eased kernel lengths and the exposure's
anticipation of a dive, so a fast pass near the stars looks sharper there than in the video.

**Not built.** A draft quality while flying (less supersampling, the full one paused): the window
draws a frame near matter in the time #297 measured for an export's, a few tens of milliseconds at
the arm's edge to a few hundred in the bulge at 8 M, and the canvas's pixels are fewer than the
video's. It waits for a take of 8 M flown by hand to say whether it is needed.

**Video….** The export sheet lists the scene's flights next to the scene's own camera. A flight
chosen sets the video's length, the Speed row does not apply, and the job is the queue's export
with `--flight <name>`, written as `exports/<flight>-<preset>.mp4`. Its forecast counts a frame at
0.8 s in 1080p (the demo flight of #297 below, 2 521 frames in 34 minutes), scaled by the pixels:
a flight's frames cost ten or twenty times a plain export's.

## A worked example: the Mice

The README's Mice take (`scene-0067` of the 2026-11-04 batch, 8 M drawn), with the `photograph` look.
From the curves the pair is 68 kpc apart at 297 Myr and closest, 13 kpc, at about 452 Myr.
`flight --at 300,452 --look photograph --arms 8,9,10` gave the photograph framing (eye 178 kpc
above and south of the origin, aim the origin, 0.6 rad), the centres and spins, and galaxy 0's
tidal arm at 452 Myr: nine times its circle's mean at `[-7.42, 5.10, 0]` in its disk's axes,
running out towards `[-7.93, 6.09, 0]`. In those axes the companion's centre is at about
`[-12.3, 4.0, -0.4]`, five kiloparsecs past the arm and almost in the plane.

- 0 to 4 s, two look keys from 300 to 360 Myr: the photograph export itself.
- 4 to 12 s: in from 178 to 55 kpc above galaxy 0, time slowing into 452 Myr.
- 12 to 70 s, time frozen at 452 Myr, every key in galaxy 0's disk axes. Down across the disk to
  1.3 kpc above the bulge, the companion rising over the dust (30 s); into the arm, 80 pc above
  the plane, looking along it (42 s); a glide of 1.6 kpc along the arm in 12 s, 4.6 pc a frame,
  the near field streaking past; a drift of 440 pc in 8 s while the camera turns to the
  companion (62 s); up to 2.5 kpc above the plane, looking back at the bulge edge on (70 s).
- 70 to 84 s: out to 160 kpc while time runs again, to 620 Myr.

The whole file, `flights/dive.flight.json`:

```json
{
  "version": 1,
  "keys": [
    {"at": 0, "myr": 300, "look": true},
    {"at": 4, "myr": 360, "look": true},
    {"at": 12, "myr": 452, "eye": {"galaxy": 0, "offset": [10, -30, 45], "disk": true}, "aim": {"galaxy": 0}},
    {"at": 18, "eye": {"galaxy": 0, "offset": [6, -14, 12], "disk": true}, "aim": {"galaxy": 0, "offset": [-3, 2, 0], "disk": true}},
    {"at": 24, "eye": {"galaxy": 0, "offset": [3, -6, 4], "disk": true}, "aim": {"galaxy": 0, "offset": [-7.42, 5.10, 0], "disk": true}},
    {"at": 30, "eye": {"galaxy": 0, "offset": [-1, 0.5, 1.3], "disk": true}, "aim": {"galaxy": 1}},
    {"at": 36, "eye": {"galaxy": 0, "offset": [-4.5, 3.0, 0.4], "disk": true}, "aim": {"galaxy": 0, "offset": [-7.42, 5.10, 0], "disk": true}},
    {"at": 42, "eye": {"galaxy": 0, "offset": [-6.3, 3.9, 0.08], "disk": true}, "aim": {"galaxy": 0, "offset": [-7.93, 6.09, 0.05], "disk": true}},
    {"at": 54, "eye": {"galaxy": 0, "offset": [-7.42, 5.10, 0.05], "disk": true}, "aim": {"galaxy": 0, "offset": [-8.5, 7.2, 0.1], "disk": true}},
    {"at": 62, "eye": {"galaxy": 0, "offset": [-7.6, 5.5, 0.06], "disk": true}, "aim": {"galaxy": 1}},
    {"at": 70, "myr": 452, "eye": {"galaxy": 0, "offset": [-10.5, 7, 2.5], "disk": true}, "aim": {"galaxy": 0}},
    {"at": 78, "myr": 520, "eye": {"galaxy": 0, "offset": [-10, -60, 45]}, "aim": [1, -1, 0]},
    {"at": 84, "myr": 620, "eye": [0, -110, 120], "aim": [2, -1, 0]}
  ]
}
```

Drawn in 1080p at 30 fps: 2 521 frames in 34 min (1.2 a second), 123 MB of HEVC. The export's
last lines: nearest matter 165 pc from the eye, exposure down by up to 3.6 stops, up to 64 M point
stars a render, up to 8 renders a frame (11 797 in all), the eye moving up to 50 pc a frame within
a kiloparsec of matter (on the way into the arm). #295's first version of this flight stayed 3.5 kpc
above the disk with trims of -1.5 to -2.5 written by hand; this one writes none.

**The same flight with time flowing.** `dive-flowing.flight.json` keeps the keys and lets time run
from 452 to 456.8 Myr between 12 and 70 s, about 1/285 of the take's speed. The tidal arm turns by
2.7 degrees a megayear meanwhile (`--arms` at 452, 454 and 456.5 Myr), so each key in the disk's
axes is turned about the spin by the share of 12.9 degrees the arm has turned by then: the path
stays in the arm while the companion drifts three kiloparsecs across the sky.

Seen on the key stills first (`--flight-keys`, 13 keys in 1080p in a few seconds): an earlier
version aimed at the companion for the whole glide, and its core filled the frame for sixteen
seconds; aiming along the arm is what puts the camera among the stars.
