"""clock_sheet.py <out.jpg> <folder>:<myr>[:label] ... [--cols N]: the picture and the best few takes at their moments (#558).

The first panel is the picture's light (`picture/light.png`); then each take's shining particles seen from Earth at
the moment, in the picture's frame, NGC 2207 on its nucleus (earth_frame.py), with the label under it. The rings are
the picture's two nuclei: IC 2163's own should sit in its ring."""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import earth_frame as EF

WIDTH = 640


def main(argv):
    cols = 3
    if "--cols" in argv:
        i = argv.index("--cols"); cols = int(argv[i + 1]); del argv[i:i + 2]
    out, items = argv[0], argv[1:]
    pic = np.asarray(Image.open(os.path.join(HERE, "..", "picture", "light.png")).convert("L"), float) / 255
    pic = (np.clip(pic / max(np.percentile(pic, 99.7), 1e-6), 0, 1) ** 0.5 * 255).astype(np.uint8)
    first = Image.fromarray(pic).resize((WIDTH, round(WIDTH * pic.shape[0] / pic.shape[1]))).convert("RGB")
    panels = [(first, "heic2414a, light")]
    for it in items:
        folder, myr, _, label = it.partition(":")[0], it.split(":")[1], None, ":".join(it.split(":")[2:])
        file = json.load(open(os.path.join(folder, "view.json")))
        view = dict(file["view"], model=file["model"])
        panels.append((EF.panel(folder, view, float(myr), WIDTH), label or f"{os.path.basename(folder.rstrip('/'))} {float(myr):.0f} Myr"))
    h = max(p.height for p, _ in panels) + 22
    rows = (len(panels) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (WIDTH + 4), rows * h), (30, 30, 30))
    dr = ImageDraw.Draw(sheet)
    for k, (im, label) in enumerate(panels):
        x, y = (k % cols) * (WIDTH + 4), (k // cols) * h
        sheet.paste(im, (x, y))
        dr.text((x + 6, y + im.height + 5), label, fill=(235, 235, 235))
    sheet.save(out, quality=88)


main(sys.argv[1:])
