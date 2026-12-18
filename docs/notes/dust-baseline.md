# The dust as the engine draws it today, NGC 2207 turned round and entered (#580)

Part of #577 (dust in volume). The baseline every later ticket of the epic draws again: the same
views of the frozen moment of the NGC 2207 film, to be put beside the references of #579 and
beside each step's result.

The first step drawn again on them is the volume along the view that replaces the four slabs
(#582, [the note](dust-volume.md)): `VOLUME=1` before `draw.sh` draws the views with it.
`CLOUDS=1` draws them with the dust clouds born on the gas too (#583, [the note](dust-clouds.md)).

## The views, in one line

On the 8 M take of the film (`~/claude-workspace/ngc2207/c562/G8M` on Pierre's Mac, frozen at
400.75 Myr):

```bash
references/ngc2207/baseline/draw.sh ~/claude-workspace/ngc2207/c562/G8M <out dir>          # all
references/ngc2207/baseline/draw.sh ~/claude-workspace/ngc2207/c562/G8M <out dir> stills   # the 32 stills
uv run --with pillow references/ngc2207/baseline/sheet.py <out dir> <sheet dir>            # the sheets
```

It writes `lanes/` and `visible/`, the sixteen views at 4K under each look (one PNG a key of
`views.flight.json`, named in `views.json`), and `turn-lanes.mp4`, the whole turn at 1080p with
time frozen (`turn.flight.json`, 36 s). Each step takes the GPU lock. On the M6 the 32 stills take
about a minute, the turn 3 min 25 s (1081 frames, 5.3 a second).

- **The turn**, twelve views 90 kpc from the pair, about the picture's horizontal through it, so
  the two galaxies stay side by side: Earth's view (0 degrees), tipping south, NGC 2207 edge on
  (86), IC 2163 edge on (142), behind the pair (183), both edges again from the other side (266,
  318). `make_flights.py` writes both flights; rerun it after changing a view.
- **Close**: NGC 2207's outer arm with the film's camera at 1:40 (4.8 kpc off the plane, not the
  3 the ticket guessed); the same from 0.3 kpc; in the mid-plane on the arm looking along it;
  6 kpc out in IC 2163's plane looking at its bulge.
- **Two looks**: `ngc2207-webb-lanes`, the film's, and `baseline/visible.look.json`, the same with
  no dust glow and full reddening, since the red glow hides what the dark dust does.

Drawn with `main` after #574, whose torn web (`dustClumps`, `dustSpurs`) is in the film's look; the sheets Pierre first judged were drawn just before it, and the faults below hold on both (the torn web breaks the lace into rags but gives it no depth, and the pink dots of close-0 are smaller patches, still flat). The film itself came from #576 (not merged when this was drawn), whose two
inside fields that trim the glow (`glowInside`, `glowWithin`) the flights leave out; everything
else is the film's.

**IC 2163's axes.** `sillage-render flight --at 400.75` prints a spin for IC 2163 that is 24
degrees off its visible disk: the edge-on views it predicts (118 and 298 degrees) still show an
open ellipse. The galaxy's spin summed over the torn whole is not its inner disk's. The two edges
were measured on a sweep every 4 degrees, and the view inside IC 2163 stands on the measured
edge-on line, in world points. A flight anchored with `"disk": true` in IC 2163 at this moment is
therefore tilted by as much: worth knowing before writing one, and a reason for a later ticket to
take a disk's axes from its inner stars or gas.

## What is wrong, by angle

The sheets: `turn.jpg` (the turn, the film's look), `close.jpg` (the close views under both looks),
`pairs.jpg` (every view under both looks), on `assets/580-dust-baseline` with every still at 4K.

![The turn](https://raw.githubusercontent.com/pierregc/sillage/assets/580-dust-baseline/turn.jpg)

![The close views, both looks](https://raw.githubusercontent.com/pierregc/sillage/assets/580-dust-baseline/close.jpg)

| View | What is wrong | What draws it |
| --- | --- | --- |
| Earth's view and up to 60 degrees, film's look | Holds: lanes, lace and red glow read as in the picture | the web on the mid-plane, seen as it was made to be |
| Same, visible look | The lanes are thin, broken dark threads with no width or soft edge; the star forming regions are flat pink discs of one size dotted along the arms | grains as round kernels at the web's lanes; the nebula dabs, which the glow hid |
| Edge on, either disk, film's look | The disk is a single white-pink rod: no lane, no thickness, nothing rising above the plane | the glow summed along the whole disk's length; the web is a sheet of no thickness |
| Edge on, visible look | The lane is a black strip of even width and even darkness, straight from end to end, with no filaments above it and no light leaking through | four slabs give a lane only a front and a back; the web's sheet has no height; every grain the same opacity profile |
| Oblique, 100 to 150 degrees | The lanes and lace foreshorten as a drawing on a plate would: no lane hides the arm behind it, no relief at the disk's edge | the web is a texture in the disk's plane |
| Arm from 4.8 kpc (1:40), film's look | The red zone is a smooth glowing floor with soft round lumps; nothing in front of anything | the glow and the web laid on the plane; grains as kernels hundreds of pc wide |
| Same, visible look | The arm almost vanishes: a grey haze with a row of pink discs; no dust silhouette | with no glow nothing draws the arm's gas, and its dust is too thin at a grazing angle to darken the haze |
| Arm from 0.3 kpc | The arm is a flat band seen edge on, its far end a bright needle | the web's sheet seen at its edge |
| In the plane, along the arm | A bright horizontal line and a pink spray above it; under the visible look a brown smear; no clouds one behind another, no gaps between them | four slabs along tens of kpc of view; no cloud has a size of its own below a grain's kernel |
| Inside IC 2163, film's look | The bulge shines through the lane as if the lane were behind it | the glow is added after the dimming; the lane and the bulge fall in one slab |
| Same, visible look | A black ellipse sits on the bulge with a ragged edge of round bites: the dust is a solid mask cut by the kernels, not a lane with depth | all the gas in front of the bulge summed into one or two slabs and applied as one screen; each grain a round kernel |

## By cause

- **The web as a floor** (`docs/notes/dust-web.md`): every oblique, grazing and inside view. It is
  a pattern of no thickness on each disk's mid-plane: from above it is the lace of the picture,
  from the side a line, from inside a floor.
- **The four slabs** (`inside-a-galaxy.md`): edge on and inside. A lane has a front and a back
  and nothing between; the bulge of IC 2163 is all in front of or all behind its lane, never
  partly.
- **The grains' round kernels**: the ragged rims of the lanes and of the mask over IC 2163's
  bulge, and the lumps on the floor at 1:40. Below a kernel, hundreds of parsecs here, no cloud
  has a shape.
- **The glow**: it makes the film's look hold from above and hides every fault of depth; edge on
  and inside it turns the disk into a glowing rod or floor. Drawn after the dimming, it is never
  behind anything.
- **The nebula dabs** (seen only under the visible look): discs of one size, flat, the same from
  every angle.

## What Pierre said (2026-12-16)

- **The round pink dots are what bothers him**, close-0 under the visible look: too regular, too
  round, like baubles on a garland. They have to be broken up, less geometric, less round, or
  much more diffuse. These are the nebula dabs, which the film's glow hid; any look without the
  glow shows them, so the epic's bubbles and nurseries should replace them, not add to them.
- **Towards the hearts of the galaxies the point stars are too sharp**: white in NGC 2207,
  yellow in IC 2163, a field of dots. The word he gave is *milky*: blurred into a glow, as the
  Milky Way looks in the night sky, not dots or dotted lines. This belongs to #578 as much as
  to the dust.
- **The turn at this distance is not bad**: unzoomed, the clip holds. Nothing else on the turn
  sheet shocked him. The views that matter most are therefore the close ones under a look with
  no glow, and the cores seen from inside.
- `pairs.jpg` did not read: sixteen views twice over at a small size say nothing on their own.
  Later sheets should pair a view only where the two looks differ, at a size that shows it.

## Does a turn round the frozen pair hold?

From Earth's view to about 60 degrees off it, under the film's look, yes: a sober film can turn
that far. Edge on and from behind at a grazing angle it does not, under either look. Under the
visible look nothing holds but the face-on view.
