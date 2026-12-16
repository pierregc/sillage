# A volume along the view for the dust's column (#582)

Part of #577 (dust in volume). Dust and light were ordered in depth through four slabs
([inside a galaxy](inside-a-galaxy.md), #355, #396): a star is dimmed by the slabs in front of it
and by a share of its own. Four is too few for dust with depth. A cloud cannot stand in front of
another inside one slab, the boundaries have had to be softened and cross-faded, and a frame near
matter is drawn twice. The [baseline](dust-baseline.md) names what that draws: a lane with a front
and a back and nothing between, a bulge all in front of its lane or all behind it.

What is built: many thin layers of view depth over a coarse grid of the frame, filled front to
back, which every star, HII region and glow reads at its own depth. Behind `look.dustVolume`, the
count of layers, 0 by default: a look or a flight that does not ask for it draws the same bits as
before. Metal; the CUDA engine follows in #586.

```json
{"version": 1, "look": {"dustVolume": 128, "dustVolumeGlow": 0.3}}
```

A flight's `inside` block may name its own `dustVolume`, 0 to keep the slabs whatever its look
says. Sheets, stills and clips are on the branch `assets/582-dust-volume`.

## What is built

**The layers.** `dustVolume` layers (16 to 512; every figure here is at 128) even in the logarithm
of the view depth, so each is as thin against its distance as the next: 0.2 kpc from 90 kpc, and
30 pc a kiloparsec from the eye when the eye is in a disk. They span the dust in the frame, from
the nearest 0.2 % of its grains to the farthest 0.2 %, widened by 2 % (`DustVolume.span`, read off
the histogram `MatterDepth` reads, so the span moves as smoothly as the camera does). The few
grains past either end lay their dust in the first layer or the last; a star in front of the
first reads none of the dust and one behind the last all of it. A frame with no flight has no
measure of its dust and spans the depths the export's stack of slabs spans, round the aim point
and as deep as the frame is wide.

**The grid** is four output pixels a cell (`DustVolume.cell`): 480 by 270 at 1080p, 960 by 540 in
4K, the same share of the frame at any size.

**Filled as the slabs are.** The grains go in through the very functions that lay them in the
frame's dust target, so that the volume holds what the frame holds: `splat` for a look without the
web (`volumeDustVertex`), `dustWeb` and `webCarrier` under it (`volumeWebVertex`, the painted
strands' share and the carried one laid once, at the wider of their two kernels, each column
kept). A grain is drawn as two points, one in each of the two layers its depth falls between, by
shares (`volumeLaid`), into a layered target of half floats, additively. `volumeFill` then goes
down each cell front to back: it eases every layer a quarter into the layer either side
(`volumeEased`) and sums (`volumeFilled`), and writes the dust in front of each layer's faces, one
face more than there are layers.

**Why two layers and the easing.** A sheet of dust thinner than a layer, with a star just behind
it, is the case #396 measured: laid in one slab, the star saw 0.8 of the sheet when it stood in
mid-slab and 0.65 when it stood on a boundary, and the boundary sweeping the disk showed. Spread
over a layer's depth by shares and eased, a sheet has the same smooth profile wherever it stands
between two faces, three layers wide, and from 90 kpc a layer is a hundred times thinner than a
slab was: what a boundary moving through a lane can change is the light of the stars within a
layer or two of the lane, not of everything behind it.

**Read at its own depth.** Whatever emits (`splatVertex`, `pointStarVertex`, `nebulaVertex`) reads
the filled volume where its point lands, between the two faces round its depth, and once more at
the far end: the first over the second is the share of the dust along its line that stands in
front of it (`volumeAt`, `volumeShare`, `volumeBehind`). That share goes where the four slab
weights went, and the fragment stage is the one every frame has: a pixel's light through that
share of the pixel's dust.

**The frame's dust target keeps the amount, the volume only the order.** The web's lace, its
clumps and spurs (#571) and the near dust's fine structure (#356) are finer than any grid worth
filling in depth: at the core of IC 2163 in Earth's view the frame's own column is 15.8 where the
grid's cell holds 3.0, the clumps having gathered the dust of a wider patch. So the volume is not
what dims the light. The dust target is filled as before, at the frame's resolution, all of it in
its first channel (`insideDustSlabs`), and a star takes of it the share the volume gives. A later
ticket's clouds can be written the same way, fine in the frame and coarse in depth.

**The glow comes from the dust that dims it.** The slabs laid the dust's glow over everything,
after the dimming: edge on, a disk's glow summed along its whole length into a white rod. Under
the volume each layer's glow is dimmed by the dust in front of it. The glow being in proportion
to the dust, that needs no walk through the layers: for a pixel whose dust has a column x, what
is left of its glow is (1 - e^-x) / x (`volumeGlowKept`), whichever galaxy each layer belongs to.
The glow's passes read the finished dust of the pixel and multiply (`volumeGlowPixel`), so the
painted strands' glow is drawn after the web's dust is resolved, not before. The HII regions' glow
in the web (#543) is dimmed the same way, as if it lay where the dust lies. `dustVolumeGlow` is
the share of the dust that dims the glow: at 1, as a star, a lane seen from above loses the
contrast the Webb looks are made of (a lane of column 2 keeps 0.43 of its glow, one of 0.5 keeps
0.79); at 0.3, the default, Earth's view keeps it and the rod is gone.

**One render.** Under the volume no stack of slabs is laid, so none is cross-faded: a frame
between `slabsWithin`'s two distances, which the slabs draw twice (#396), is drawn once, and
`slabs`, `slabsWithin`, `slabsLog` and `dustSlabs` place nothing. Each galaxy's dust goes into a
web carrier of its own at every distance (#399), no slab being there to keep two disks apart.

**A library of its own.** The volume's lines are behind `SILLAGE_DUST_VOLUME`, compiled with the
inside's (`InsidePass.volumeSource`), a third text beside the export's and the flight's: with fast
math, code that never runs still moves the roundings of a frame drawn without it
([one kernel source](one-kernel-source.md)). A look that asks for the volume with no flight is
drawn through that library with `InsideFrame.outside`: no near field, no star, no fade, the frame
the export draws but for the volume. Not drawn with it: a frame beside light tracers (a take's
pass, whose tracer grains the volume's passes do not lay), a frame drawn in parts (the canvas),
and a flight with a `dustScreen`, whose dabs lay their dust in the slabs.

**Shared kernel source.** The arithmetic is shared functions (`volumeLayerAt`, `volumeReach`,
`volumeLaid`, `volumeGrain`, `volumeWebGrain`, `volumePixel`, `volumeEased`, `volumeFilled`,
`volumeAt`, `volumeShare`, `volumeGlowKept`, `volumeGlowPixel`), which the kernel check compiles
as C++ on every run, and `InsideUniforms` ends on the volume's four values on both engines (256
bytes, `SplatUniforms` 448). What is Metal's: the four entry points (`volumeDustVertex`,
`volumeWebVertex`, `volumeFragment`, `volumeFill`), pending in `cuda/kernels.txt`, the read of the
filled volume at the end of the three vertex functions, and the glow's fragments reading the dust
target. The CUDA engine refuses a look or a flight that asks for the volume, with the ticket's
number, rather than draw the slabs unasked.

## The baseline views

The sixteen views of #580 drawn again at 4K on the film's 8 M take, frozen at 400.75 Myr, the
grains alone: nothing here adds a cloud, the web is still the flat lace of each mid-plane (#583
replaces it). The two looks of the baseline with `dustVolume` 128 are beside `draw.sh`
(`lanes-volume.look.json`, `visible-volume.look.json`):

```bash
VOLUME=1 references/ngc2207/baseline/draw.sh ~/claude-workspace/ngc2207/c562/G8M <out dir> stills
uv run --with pillow references/ngc2207/baseline/compare.py <slabs dir> <volume dir> <sheet dir>
```

`compare.py` pairs a view only where the two draws differ, at half its size, a view a row: Earth's
view, the two edges, the four close views under each look.

![The two disks edge on, slabs and volume](https://raw.githubusercontent.com/pierregc/sillage/assets/582-dust-volume/sheets/edge.jpg)

![The close views under the visible look, slabs and volume](https://raw.githubusercontent.com/pierregc/sillage/assets/582-dust-volume/sheets/close-visible.jpg)

| View | Four slabs | Volume |
| --- | --- | --- |
| Earth's view, film's look | holds | holds: the glow keeps its contrast at `dustVolumeGlow` 0.3; the core of IC 2163, white before, is a red knot (its dust has a column of 16 there, and half its stars are behind it) |
| Earth's view, visible look | the lanes read as thin threads; IC 2163's core is a pink disc of HII glow | the same lanes, a little darker where a lane lies over the far side of its disk; the core is dark, its glow dimmed by its own dust |
| NGC 2207 edge on, film's look | a white-pink rod, the glow summed along the disk | a red band of even brightness with the bulge standing over it |
| NGC 2207 edge on, visible look | a black strip of even width and darkness | a thinner brown lane, lighter towards the near edge, the bulge's near half in front of it |
| IC 2163 edge on | a white rod, or a strip with a pink disc on it | a lane across an orange disk, the bulge showing above and below |
| Arm from 4.8 kpc (1:40) | drawn twice and dissolved | drawn once; the same floor of glow, less bright where it is thickest; still a floor, the web being flat |
| Arm from 0.3 kpc, visible look | a dark streak through the arm's far end | the streak is gone: the stars it darkened stand in front of that dust |
| In the plane, along the arm, visible look | a brown smear with dark blots on the mid-plane | no smear: along that line the dust has a column of 0.9 in all, most of it in the far arm 19 kpc away, behind nearly every star of the line |
| Inside IC 2163, visible look | a black ellipse on the bulge, cut by round kernels | the bulge's near half shines in front of its core's dust, with thin dark filaments across it |
| Inside IC 2163, film's look | a white core through the lane | the same bulge under a glow that no longer saturates |

**A lane keeps its place against its bulge.** Read off the volume on the view inside IC 2163,
along the line through the bulge's centre: the dust in front is 0.05 out to 2.4 kpc, 0.7 at
5 kpc, then 5, 15 and 20 at 5.6, 6.3 and 7.2 kpc, and 22.5 past 12 kpc. The slabs handed the whole
of that to one or two slabs and laid it over every star of the bulge as one screen, which is the
black ellipse. The volume gives a star 5 kpc away 3 % of it and one 7 kpc away 90 %.

**No boundary shows.** No edge that follows a layer shows on the 32 stills, looked at on the
sheets and at full size on NGC 2207's edge-on lane, nor in the flights below. The grid's cells do
not show either: the amount is the frame's own.

**What the slabs hid.** With a true order the close views lose most of their dark dust, and not
by mistake (`starsMixedWithTheirDustAreDimmedByWhatStandsInFront` holds the volume to the closed
form for stars mixed with their dust, within 12 %): the look's dust is thin along a disk's plane
(a column under 2 on the three lines read from inside NGC 2207), it is trimmed to 0.3 of itself
round an eye inside a disk (`dustInside`, set against the slabs in #356), and what made the
slabs' lanes dark from inside was a star being dimmed by a share of the dust behind it. The
amounts of a look that asks for the volume are to be set again from inside; #583's clouds set
them anyway. With three times the dust and no trim the volume shows what it orders: clouds with
stars in front of them along the plane, filaments across IC 2163's bulge, where the slabs lay a
mask.

![Three times the dust and no trim, slabs and volume](https://raw.githubusercontent.com/pierregc/sillage/assets/582-dust-volume/sheets/strong.jpg)

## A flight through the take

What #355 and #396 found on the Mice, drawn again on NGC 2207: `probe-frozen.flight.json` and
`probe-flowing.flight.json` (`make_probe.py`), 32 s at 1080p. The camera comes down on NGC 2207's
disk from 77 kpc, enters it to 0.33 kpc from matter, crosses its mid-plane and backs away edge on
to 98 kpc, with time frozen at 400.75 Myr and with time running from 397 to 407 Myr: the approach
on which the slabs' boundaries swept the Mice's disk (#396), and the receding edge-on view on
which a lane blinked against its bulge (#355). Each is drawn with the four slabs (main) and with
the volume, and measured by `steadiness.py`:

- **pops**: the mean absolute difference of a frame to the one before, over the median of the six
  around it, as #297 looked for them. Over 2 is a pop.
- **what comes and goes within a second**: the frame in 16 by 9 boxes, each box's level less its
  mean over a second, in 8-bit levels. The camera's own motion is in it, the same for both draws,
  so the pair is also compared box by box (`--pair`): what moves in one draw and not in the other
  is the drawing's.

| | frozen, slabs | frozen, volume | flowing, slabs | flowing, volume |
|---|---:|---:|---:|---:|
| worst pop | 1.53 | 1.63 | 1.53 | 1.56 |
| frames over 2 | 0 | 0 | 0 | 0 |
| within a second, RMS | 2.36 | 1.76 | 2.40 | 1.76 |
| 99th percentile | 10.4 | 8.0 | 10.3 | 7.9 |
| largest | 43 | 18 | 45 | 22 |
| seconds to draw 961 frames | 908 | 822 | 784 | 665 |

(The frozen pair was drawn while a test run shared the machine; the flowing pair and the visible
one below had it alone.)

No frame pops in either. The five moments where the two draws differ most are all the slabs',
frozen and flowing alike: at 20.1 s, as the eye backs out of the disk, a box of the slabs' frame
swings by 42 levels (45 flowing) where the volume's moves by 9; at 19.1 s 17 against 3; at 6.4 s,
on the way in, 29 against 15. The volume's own largest swings (18 levels at 5.7 s, bottom left)
are the disk's arms crossing the frame as the camera dives: the frames either side change
smoothly.

Under the film's look the largest of the slabs' swings is not a boundary, it is the glow: as the
eye leaves the disk the web's glow comes back over everything at once and whites out the near
arm, where the volume dims it by the dust it lies in. So the same flight is drawn under the
visible look too, where nothing but the dark dust tells the order in depth.

| visible look, frozen | slabs | volume |
|---|---:|---:|
| worst pop | 1.61 | 1.64 |
| frames over 2 | 0 | 0 |
| within a second, RMS | 1.48 | 1.22 |
| 99th percentile | 6.1 | 4.9 |
| largest | 19 | 13 |
| seconds to draw 961 frames | 703 | 599 |

There again no frame pops, and of the five moments where the two draws differ most four are the
slabs': a box darkens by 17 levels within a second where the volume's moves by 2 (19.0 s), by 16
against 4 (20.1 s), by 19 against 9 (17.6 s), by 9 against 1 (10.4 s, in the disk); at the fifth
(6.6 s) each moves by 3. What crosses those boxes under the slabs is a lane drawn as one dark
band with a hard tip, every star of its slab behind it; under the volume the same dust has the
arm's stars in front of it and the box hardly moves. The measure found no sweep of the kind #396
measured on the Mice in either draw of this flight (a pulse running along a disk with nothing
moving): what it tells apart is how much of a frame's change within a second is the dust's
order, and under the volume it is less. The clips are for the eye.

The clips, the slabs on the left and the volume on the right: `clips/probe-frozen.mp4`,
`clips/probe-flowing.mp4` and `clips/probe-visible-frozen.mp4` on the assets branch, with the
baseline turn under the volume, `clips/turn-lanes-volume.mp4`.

## Bits kept without the setting

Main (c53bf33) against this branch, both on the M6, the film's look `ngc2207-webb-lanes` on the
8 M take:

- the sixteen baseline views at 4K through `views.flight.json` (the flight's library, point stars,
  the cross-faded stacks): the same bytes, all sixteen PNGs;
- frame 252 of the plain 4K export (400.75 Myr, the look's own camera, no flight): the same bytes,
  and the whole 4K video of the take the same size to the byte (151 441 657);
- the engines' fixtures and the black hole's, written again by each into a copy of
  `Tests/Fixtures`: the same bytes file for file.

On this Mac neither main nor the branch gives the stored `frames/inside-2.00s.rgba`, nor the five
files of `Tests/Fixtures/hole` (`start.bin`, `end.bin` and the three stills): both write the same
other bytes there. So of the 1 009 tests three fail here, and the same three fail on main built
from its own tree on the same machine, with the same seven issues: `metalDrawsTheInsideFrame(2.0)`,
`metalGivesTheHoleFixturesToTheBit` and `aMeasuringRunDoesNotCheckpoint`. The fixtures were not
regenerated.

## What it costs

One render of each baseline view, the GPU alone under the lock, the film's look, 8 M particles,
through `export --flight-keys`, twice over (a view's two rounds within 5 % of each other at 1080p,
within 14 % in 4K). Milliseconds:

| view | 1080p, slabs | 1080p, volume | 4K, slabs | 4K, volume |
|---|---:|---:|---:|---:|
| the turn, mean of twelve | 180 | 209 | 326 | 367 |
| the turn, least to most | 160 to 198 | 189 to 232 | 290 to 379 | 329 to 398 |
| arm from 4.8 kpc (1:40) | 237 | 136 | 550 | 306 |
| arm from 0.3 kpc | 125 | 136 | 260 | 282 |
| in the plane, along the arm | 349 | 378 | 694 | 740 |
| inside IC 2163 | 511 | 549 | 1 001 | 1 118 |

So a frame costs 7 to 16 % more, the turn 16 % at 1080p and 12 % in 4K, and the frames the slabs
drew twice cost a little over half: 0.56 of today's for the arm at 1:40. The film's 4K frame stays
well under twice today's. What is paid: the volume's own pass (every particle through the grains'
vertex function twice more, the layered target and the sum), a read of the volume for each star,
and the glow's passes reading the dust target, which makes their fragments run in order.

**By the count of layers**, Earth's view and the view inside IC 2163, one render, and the most
memory the export's process held (its peak footprint, over the sixteen views for the slabs and
for 128 layers, over seven of them for the other counts):

| layers | 1080p, Earth | 1080p, inside | 1080p, memory | 4K, Earth | 4K, inside | 4K, memory |
|---:|---:|---:|---:|---:|---:|---:|
| the slabs | 177 | 511 | 3.70 GB | 313 | 1 001 | 4.81 GB |
| 16 | 192 | 544 | 3.82 GB | 337 | 1 090 | 4.76 GB |
| 64 | 200 | 544 | 4.02 GB | 346 | 1 111 | 5.06 GB |
| 128 | 215 | 549 | 4.36 GB | 371 | 1 118 | 5.77 GB |
| 256 | 228 | 568 | 4.40 GB | 397 | 1 149 | 5.90 GB |
| 512 | 244 | 593 | 4.63 GB | 442 | 1 210 | 6.77 GB |

**Memory.** The volume's two images are half floats, a cell a layer and a cell a face: 67 MB at
1080p and 266 MB in 4K for 128 layers (`Renderer.volumeBytes`). The process holds more than
that: 0.66 GB over main at 1080p and 0.96 GB in 4K at 128 layers, 0.3 GB at 64. The rest is not
the renderer's own textures: it grows with the layers and with the grid, which points at what
Metal keeps for a pass drawn into that many layers at once. Not looked into further.

**A video.** The baseline turn at 1080p, 1 081 frames with time frozen: 256 s with the volume,
against 205 s with the slabs when #580 drew it. A second of the plain export on the look's own
camera, no flight (30 frames, encoding included): 8.2 s to 9.8 s in 4K, 5.2 s to 6.2 s at 1080p.
A plain export pays more than a flight's frame does, a fifth, since it also goes over to the
flight's library and to a web carrier a galaxy, which a flight's frame already has.

## What is left open

- **The amounts.** A look's dust was set against the slabs, where a star lost light to dust
  behind it. Under the volume the same strength gives lighter lanes from inside a disk and a
  darker core where the gas has gathered (IC 2163); `dustStrength`, `dustInside` and
  `dustVolumeGlow` are to be set again by eye, with #583's clouds.
- **Read once a point.** A splat takes the share at its centre for all its pixels. That is exact
  for a point star and close for a kernel of a few cells; a kernel a hundred pixels wide in the
  near field, across the edge of a lane in front of it, takes one share where it should take
  several. Reading in the fragment stage is two reads of the volume a fragment, which this
  ticket's budget did not need to spend.
- **The web is still a floor.** The volume orders the dust the frame has; the lace, the clumps
  and the glow they carry still lie in each mid-plane (#583).
- **Not under the volume**: a `dustScreen`, whose dabs lay their dust in the slabs (refused in
  the same `inside` block, drawn with the slabs otherwise); a take's own pass, beside light
  tracers; the canvas when it draws a frame in parts.
- **A frame with no flight** spans the depths round the aim point without measuring its dust:
  right for a look's camera aimed at the scene, coarse for one aimed elsewhere.
- **The HII glow in the web** is dimmed as if it lay where the dust lies, which holds for a disk
  and not for a region behind another galaxy's lane.
- **CUDA** (#586): the entry points, the read of the volume and the glow's passes.
