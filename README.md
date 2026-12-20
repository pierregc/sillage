# assets/593-proof

The heavy files of #593 (the proof: the inside of a galaxy with everything on). `docs/notes/inside-proof.md`
on `main` says what was found; `references/milky-way/inside/draw.sh` draws the skies and
`references/ngc2207/proof/make_dive.py` writes the dive.

- `skies/`: #588's ten skies drawn again with everything of #577 and #578 on (`SKY_LOOKS=-proof`, the inside
  block with `starField`, `starGroups`, `globulars` 300 and `openClusters` 0.5), equirectangular 4000 x 2000
  in each disk's galactic coordinates, each with the `.json` of its place.
- `sheet.jpg`, `sheet-stars.jpg`, `sheet-centre.jpg`, `dark.jpg`: as on `assets/588-whole-sky`, the skies
  beside Gaia's map and ESO's panorama. `before-after-centre.jpg`: the centre of each sky in visible light, #588 on the left, now on
  the right. `figures.json`: #587's figures of the ten skies.
- `diag/`, `diag.jpg`: `calm-arm` at 720 pixels a face with one part off at a time, each with its seams
  (the note's table; #608).
- `skies-volume/`: `calm-arm` under the proof's looks without the clouds (`SKY_LOOKS=-volume`).
- `dive/`: the dive's 22 keys in 4K under the film's look (`references/ngc2207/baseline/lanes-clouds.look.json`),
  named by their second, and `sheet.jpg` of all of them.

Credits: Gaia's map ESA/Gaia/DPAC, acknowledgement A. Moitinho, CC BY-SA 3.0 IGO (the sheets that show it are
shared under the same licence); the panorama ESO/S. Brunier, CC BY 4.0; Gaia DR3's counts ESA/Gaia/DPAC.
