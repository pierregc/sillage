"""earth_frame.py <scene folder> <out.png> <myr> [myr ...]: a take's shining particles seen from
Earth (the scene's view.json) at those moments, one panel each in the picture's frame, NGC 2207's
centre on its nucleus, the picture's two nuclei as rings. For a first look at a small take with no
renderer; the judge and `match` are the measures."""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.append(os.path.join(HERE, "../../antennae/tools"))
import frame, tails


def panel(folder, view, myr, width=640):
    height = round(width * frame.ASPECT)
    t, xyz, comp, galaxy = tails.read_frame(folder, myr)
    shine = np.isin(comp, (0, 1, 4, 5))  # old stars, young stars, bulge, outskirts: not the gas or the halo
    centre = np.median(xyz[shine & (galaxy == 0)], axis=0)
    at = tails.place(centre[None, :], view)
    px = np.zeros((height, width, 3))
    for k, colour in ((0, (1.0, 0.75, 0.45)), (1, (0.45, 0.75, 1.0))):
        x, y = tails.place(xyz[shine & (galaxy == k)], view)
        ix = ((x - at[0][0] + frame.NUCLEI["ngc2207"][0]) * width).astype(int)
        iy = ((y - at[1][0] + frame.NUCLEI["ngc2207"][1]) * width).astype(int)
        ok = (ix >= 0) & (ix < width - 1) & (iy >= 0) & (iy < height - 1)
        for dx in (0, 1):
            for dy in (0, 1):
                np.add.at(px, (iy[ok] + dy, ix[ok] + dx), np.array(colour) * 0.2)
    im = Image.fromarray((np.clip(px, 0, 1) * 255).astype(np.uint8)); dr = ImageDraw.Draw(im)
    for name, colour in (("ngc2207", (255, 190, 110)), ("ic2163", (110, 190, 255))):
        x, y = frame.NUCLEI[name]
        dr.ellipse([x * width - 6, y * width - 6, x * width + 6, y * width + 6], outline=colour)
    dr.text((6, 4), f"{view.get('model', '')}  {t:.0f} Myr  from Earth, {frame.KPC:.0f} kpc across", fill=(230, 230, 230))
    return im


if __name__ == "__main__":
    folder, path, moments = sys.argv[1], sys.argv[2], [float(a) for a in sys.argv[3:]]
    file = json.load(open(os.path.join(folder, "view.json")))
    view = dict(file["view"], model=file["model"])
    panels = [panel(folder, view, myr) for myr in moments]
    sheet = Image.new("RGB", (panels[0].width, sum(p.height for p in panels) + 4 * (len(panels) - 1)), (40, 40, 40))
    for k, im in enumerate(panels):
        sheet.paste(im, (0, k * (im.height + 4)))
    sheet.save(path)
