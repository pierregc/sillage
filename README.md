# assets/588-whole-sky

The heavy files of #588 (the whole sky from inside a Sillage galaxy, beside Gaia's): `references/milky-way/`
on `main` holds the tools (`tools/wholesky.py`, `inside/draw.sh`), the looks and the figures,
`docs/notes/whole-sky.md` what was found.

- `skies/`: the ten skies, equirectangular 4000 x 2000 in each disk's galactic coordinates, each with the
  `.json` of its place (scene, moment, radius, azimuth, look, the disk's axes, the frame, the seams). Five
  places (`calm-inner`, `calm-arm`, `calm-between`, `calm-third` on NGC 2207's disk alone at 8 M, 329.9 Myr;
  `ngc2207-arm` on the film's take at 400.75 Myr), two looks (`visible`, `stars`). `wholesky.py draw` gives the
  same pixels again; the six faces of each are not kept.
- `sheet.jpg`: Gaia's map, ESO's panorama, Gaia's counts drawn in linear light, then the five skies in visible
  light, one above the other. `sheet-stars.jpg` the same with the skies as Gaia counts, stars only;
  `sheet-centre.jpg` the centre of each, 120 by 40 degrees; `dark.jpg` the dark clouds `sky.py` finds on each.
- `ring-calm.jpg`, `ring-ngc2207.jpg`: each disk face-on with the circle the eyes stand on and the densest
  (orange) and faintest (green) places of its light.
- `figures.json`: the same as `references/milky-way/inside/figures.json`.

Credits: Gaia's map ESA/Gaia/DPAC, acknowledgement A. Moitinho, CC BY-SA 3.0 IGO (the sheets that show it are
shared under the same licence); the panorama ESO/S. Brunier, CC BY 4.0; Gaia DR3's counts ESA/Gaia/DPAC.
