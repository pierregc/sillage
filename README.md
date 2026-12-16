# assets/587-milky-way

The heavy files of #587 (the Milky Way from inside, in numbers): `references/milky-way/` on `main` holds the
tools, the targets and the credits, `docs/notes/milky-way-reference.md` what was found.

- `pictures/`: `eso0932a.tif` and `eso0932a.jpg` (ESO/S. Brunier, CC BY 4.0), `Gaia_EDR3_flux_cartesian_4k.png`
  (ESA/Gaia/DPAC, acknowledgement A. Moitinho, CC BY-SA 3.0 IGO), `Gaia_EDR3_nsrc_cartesian_8k.png`
  (ESA/Gaia/DPAC, acknowledgement A. Moitinho and M. Barros, CC BY-SA 3.0 IGO), `gaia-linear.png` (drawn by
  `tools/catalogue.py` from Gaia DR3's counts). The 16k Gaia map (247 MB) is served by ESA only.
- `data/`: Gaia DR3's counts from ESA's archive (`tools/gaia.py`, ESA/Gaia/DPAC) and the Yale Bright Star
  Catalogue, each with the query that made it.
- Sheets: `references.jpg` (every picture with its credit), `dark.jpg` (the dark clouds the tool finds),
  `copies.jpg` (the references and their blurred, dimmed and colourless copies, scored), `figures.png` (the
  catalogue's curves and the scores). Sheets made from the Gaia maps share their CC BY-SA 3.0 IGO licence.

`references/milky-way/tools/fetch.py --assets` takes the pictures and the data from here.
