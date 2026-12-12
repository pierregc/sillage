# NGC 2207 and IC 2163, the spin work of #472: handoff

State on 2026-12-12. Kept so that the search can be taken up again from here or from scratch.

## Where things are

| What | Where |
| --- | --- |
| Tools, note, table | PR #553, branch `ngc2207-spin`: `references/ngc2207/`, `docs/notes/ngc2207.md`. Open, the Linux workflow green, not merged: waiting for Pierre |
| Scenes, matches, curves, matched frames, picture map | this branch |
| The five 500 k takes (3.4 GB) and the logs | Pierre's M6 Mac only, `~/claude-workspace/ngc2207/` (`lib/sweep/<scene>/take.sillage`). Four minutes a scene to make again |
| Worktree of the PR, with a built `sillage-render` | same Mac, `~/claude-workspace/sillage-wt-472` |

`sheet-spin.jpg` has the picture and the five scenes; `ic2163-crops.jpg` IC 2163 alone: the picture, 0, then 0.5 and 1.0.

## Asked, and not asked

Step 1 of #472: previews whose two galaxies turn the picture's way. No 8 M take, no 4K, no rented GPU
before Pierre has chosen a scene. His pick among grid 2's previews was line of nodes 0. He has not yet
answered on the scene nor on the merge.

## Measured

All five scenes: ratio 0.55, pericentre 16 kpc at 260 Myr, e 0.9, inclinations 0.85 and 1.05 rad, NGC 2207's
line of nodes 0, the same seed. Only IC 2163's line of nodes changes.

| IC 2163's line of nodes | score | after the passage | spin NGC 2207, IC 2163 | orbit | NGC 2207 | IC 2163 | IC 2163 behind by | nuclei apart |
| ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| -0.5 | 0.582 | 77 Myr | -0.83 +0.92 | 58° | 34° | 22° | 19.6 kpc | 17.6 kpc |
| 0 | 0.616 | 21 Myr | -0.92 +0.93 | 71° | 24° | 22° | 9.0 kpc | 12.9 kpc |
| 0.5 | 0.644 | 27 Myr | -0.88 +0.92 | 74° | 28° | 22° | 7.3 kpc | 14.8 kpc |
| 1.0 | 0.650 | 32 Myr | -0.87 +0.94 | 74° | 30° | 21° | 8.6 kpc | 15.2 kpc |
| 4.19, the film of #458 | 0.630 | 33 Myr | -0.81 **-0.72** | 83° | 36° | 44° | 10.7 kpc | 14.7 kpc |
| Struck et al. 2005, as the note quotes it | | 280 Myr | - + | near 0° | 35° | 40° | behind | 14.5 kpc |

Spin: the share of the disk's axis towards the viewer, + counter-clockwise. Angles: from face on, on the sky, at the
matched moment (`tools/geometry.py`).

- The picture's senses were read by eye from its trailing arms: NGC 2207 clockwise, IC 2163 counter-clockwise. They
  were not checked against a published velocity field.
- The particles' motion between two stored frames (`tools/motion.py`) agrees with the axes on 0, 0.5, 1.0 and 4.19.
- The take at 4.19 was made again from its parameters: the scene file comes back identical, the score 0.630 for 0.633.

## Judged, not measured

0.5 was recommended over 1.0: its body and single tail look closest to the picture, while 1.0 splits the tail in two.
Their scores differ by 0.006, under the 0.04 by which grid 2's scores moved when only the bulges changed.

## Open

- **The orbit is seen close to edge on**, 71° to 74° in the scenes that score best, where Struck's is nearly face on.
  The spin rule does not catch it: the right senses come from the two disks' own tilts. The moment is also ten times
  earlier than his. These scenes look like the picture; they do not reproduce the published encounter.
- Never varied: NGC 2207's line of nodes, the orbit's own orientation, the seed. IC 2163's inclination was not varied
  again with the new lines of nodes, nor the range from 1.0 to 2.09.
- The score does not see the senses, nor does it punish the wide arms below the pair that the picture lacks.
- `./scripts/dev.sh check` does not pass on that Mac (M6, Swift 6.4): the formatter's configuration, the SwiftUI macro
  plugin, and three tests, `metalDrawsTheInsideFrame`, `metalGivesTheHoleFixturesToTheBit` and
  `aMeasuringRunDoesNotCheckpoint`. The cause was not looked for; the PR changes no Swift.

## Run it again

The scripts expect `~/claude-workspace/ngc2207` with `tools` a link to the checkout's `references/ngc2207/tools`,
`logs/`, `lib/sweep/`, and in `ref/` the map twice, as `ngc2207.map.json` and `ngc2207-free.map.json` (here in `map/`),
with the picture as `heic2414a-large.jpg` (`references/catalogue/images/heic2414a.jpg`). Python needs numpy and Pillow.

```bash
n=o-r0.55-q16-e0.9-i0.85-j1.05-w0.5
python3 tools/make_scene.py lib/sweep/$n 0.55 16 0.9 0.85 1.05 0 0.5 260 0.14 0.1
tools/check.sh lib/sweep/$n      # explore at 200 k, run at 500 k, under the machine's GPU lock
tools/match.sh lib/sweep/$n      # both matches, the row, the spin rule (status 3 when it fails)
tools/sheet.sh out/sheet.jpg $n
TOOLS=$PWD/tools python3 geometry.py lib/sweep/$n   # geometry.py and motion.py are in this branch's tools/
```

Do not edit a line of nodes in a placed `scene.json`: nothing moves, the disks stand by `positionAngle`. Use
`make_scene.py`.

Picture: NASA, ESA, CSA, STScI (CC BY 4.0).
