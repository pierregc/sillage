# Clouds that do not look procedural: the sheets and stills of spike #581

Three ways to make dust in volume, drawn off the engine on NGC 2207's 8 M take at 400.75 Myr and 19 Myr later.
What they are and what was found: `docs/notes/dust-clouds-spike.md` on `main`; the tools: `references/dust/clouds/`.

## The sheets

The three ways are named A, B and C. **`key.json` says which is which: read it after looking.**

| file | what |
| --- | --- |
| `blind-<view>.jpg` | a real picture at the same kind of angle, today's engine at the same view and the starlight alone, above A, B and C |
| `later-<view>.jpg` | A, B and C at 400.75 Myr above the same 19 Myr later |
| `glow.jpg` | the dust's own glow in red, beside the film's look |
| `closeups.jpg` | crops at one pixel for one |

Views: `above` (Earth's view), `above-near` (NGC 2207's arms 6 kpc from its centre, 7 kpc across), `grazing` (the
arm at 1:40 of the film), `edge` (NGC 2207 edge on, the pair 90 kpc away), `edge-near` (its lane, 14 kpc across),
`inside` (in the mid-plane on the outer arm), `inside-ic2163`, `inside-arm` (in the dust layer 6 kpc from the
centre).

## The rest

- `stills/<view>/<401 or 420>/`: every still at 1920 x 1080: `none` (the starlight alone), `clouds`, `field`,
  `both`, and each with its glow (`-glow`).
- `engine/visible`, `engine/lanes`: today's engine at the spike's own three views, 4K.
- `pictures/clouds-581/`: the frames the figures of #579 were read on (`references/dust/targets.json`).
- `cube/`: each way's dust in three boxes of the disk (1.6 x 1.6 x 0.6 kpc), summed from above and from the side.

## Credits

The real pictures on the sheets are their publishers', shown with their credit, CC BY 4.0: NGC 2207 and IC 2163
(NASA, ESA, CSA, STScI); the Sombrero (ESA/Hubble & NASA, K. Noll); NGC 4565 (ESA/Hubble & NASA); NGC 891
(ESA/Hubble & NASA. Acknowledgement: Nick Rose); the Milky Way (ESO/S. Brunier).
