"""bench_sheet.py <work dir> <out.jpg> <scene>:<myr> ...  [--strip out.jpg --strip-scenes N]   (#559)

The finalists' sheet. The first row is the picture. Then a row a finalist (scene folder <work>/scenes/<scene> with its
take): the take at its moment from Earth, a crop of IC 2163 (take, then picture), a crop of NGC 2207's arms (take, then
picture), and under them its name, moment, total and the five scores (from <work>/sweep.csv, the finalist's row at that
size). --strip writes the best N finalists' approach (60 Myr before the passage), first passage and present."""
import csv, json, os, sys
import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import earth_frame as EF
import frame

W = 640
IC_BOX, ARMS_BOX = 0.30, 0.62   # crop widths, in picture widths


def picture():
    pic = np.asarray(Image.open(os.path.join(HERE, "..", "picture", "light.png")).convert("L"), float) / 255
    pic = (np.clip(pic / max(np.percentile(pic, 99.7), 1e-6), 0, 1) ** 0.5 * 255).astype(np.uint8)
    return Image.fromarray(pic).resize((W, round(W * pic.shape[0] / pic.shape[1]))).convert("RGB")


def crop(im, nucleus, width, out_w=300, aspect=1.0):
    cx, cy = frame.NUCLEI[nucleus][0] * im.width, frame.NUCLEI[nucleus][1] * im.width
    w = width * im.width; h = w * aspect
    box = tuple(int(v) for v in (cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2))
    return im.crop(box).resize((out_w, round(out_w * aspect)))


def take_panel(folder, myr):
    file = json.load(open(os.path.join(folder, "view.json")))
    return EF.panel(folder, dict(file["view"], model=file["model"]), myr, W)


def main(argv):
    strip = None; n_strip = 3
    if "--strip" in argv:
        i = argv.index("--strip"); strip = argv[i + 1]; del argv[i:i + 2]
    if "--strip-scenes" in argv:
        i = argv.index("--strip-scenes"); n_strip = int(argv[i + 1]); del argv[i:i + 2]
    work, out, items = argv[0], argv[1], argv[2:]
    rows = {r["scene"]: r for r in csv.DictReader(open(os.path.join(work, "sweep.csv")))}
    pic = picture()
    h = pic.height
    ch = 300
    sheet = Image.new("RGB", (W + 4 * 304 + 4, (h + 26) * (len(items) + 1)), (30, 30, 30))
    dr = ImageDraw.Draw(sheet)
    sheet.paste(pic, (0, 0))
    sheet.paste(crop(pic, "ic2163", IC_BOX), (W + 4 + 304, 0)); sheet.paste(crop(pic, "ngc2207", ARMS_BOX, 300, 0.62), (W + 4 + 912, 0))
    dr.text((6, h + 5), "heic2414a, light, and its crops: IC 2163, NGC 2207's arms", fill=(235, 235, 235))
    for k, it in enumerate(items, 1):
        name, myr = it.split(":")
        folder = os.path.join(work, "scenes", name)
        im = take_panel(folder, float(myr))
        y = k * (h + 26)
        sheet.paste(im, (0, y))
        sheet.paste(crop(im, "ic2163", IC_BOX), (W + 4, y)); sheet.paste(crop(pic, "ic2163", IC_BOX), (W + 4 + 304, y))
        sheet.paste(crop(im, "ngc2207", ARMS_BOX, 300, 0.62), (W + 4 + 608, y)); sheet.paste(crop(pic, "ngc2207", ARMS_BOX, 300, 0.62), (W + 4 + 912, y))
        r = rows.get(name) or {}
        dr.text((6, y + h + 5), f"{k}. {name}  {float(myr):.0f} Myr  total {r.get('total', '?')}  outline {r.get('outline', '?')}  "
                f"arms {r.get('arms', '?')}  IC 2163 {r.get('ic2163', '?')}  zones {r.get('zones', '?')}  luminosity {r.get('luminosity', '?')}", fill=(235, 235, 235))
    sheet.save(out, quality=88)
    if strip:
        best = items[:n_strip]
        s = Image.new("RGB", (3 * (W + 4), n_strip * (h + 26)), (30, 30, 30)); d = ImageDraw.Draw(s)
        for k, it in enumerate(best):
            name, myr = it.split(":")
            folder = os.path.join(work, "scenes", name)
            passage = float(rows[name]["passage"])
            for j, (label, t) in enumerate((("approach", max(1, passage - 60)), ("first passage", passage), ("present", float(myr)))):
                s.paste(take_panel(folder, t), (j * (W + 4), k * (h + 26)))
                d.text((j * (W + 4) + 6, k * (h + 26) + h + 5), f"{name}: {label}, {t:.0f} Myr", fill=(235, 235, 235))
        s.save(strip, quality=88)


main(sys.argv[1:])
