#!/usr/bin/env python3
"""The sheet of #555: heic2414a with the arm traces, the nuclei, the zones' outlines and the HII knots drawn over it, and
a small panel of each layer.

    picture_sheet.py <pictures dir> <out.jpg> [layers dir]

About 3000 px wide. Traces: NGC 2207's arms (green, yellow, cyan), IC 2163's eyelids (orange), tail edges (light green,
white) and the bridge (red); outlines: cores, blue clusters, IC 2163's eye, NGC 2207's arm across IC 2163; white circles:
star forming knots."""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

import picture_common as pc

WIDTH = 3000
COLOURS = {"ngc2207-arm1": (0, 255, 0), "ngc2207-arm2": (255, 255, 0), "ngc2207-arm3": (0, 255, 255), "ic2163-north-eyelid": (255, 128, 0),
           "ic2163-south-eyelid": (255, 128, 0), "ic2163-tail-south": (128, 255, 128), "ic2163-tail-north": (255, 255, 255), "bridge": (255, 0, 0)}
OUTLINED = (1, 2, 3, 4, 5)


def outline(label_image, size):
    big = np.asarray(label_image.resize(size, Image.NEAREST))
    edge = np.zeros(big.shape, dtype=bool)
    edge[:-1] |= big[:-1] != big[1:]
    edge[:, :-1] |= big[:, :-1] != big[:, 1:]
    return big, edge


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    pictures, out = argv[0], argv[1]
    layers = argv[2] if len(argv) > 2 else pc.PICTURE
    image = Image.open(os.path.join(pictures, "heic2414a.jpg"))
    image.draft("RGB", (WIDTH, WIDTH))
    picture = image.convert("RGB").resize((WIDTH, round(WIDTH * pc.ASPECT)), Image.LANCZOS)
    pixels = np.asarray(picture).copy()
    zones = Image.open(os.path.join(layers, "zones.png"))
    big, edge = outline(zones, picture.size)
    palette = np.array(zones.getpalette()[:27], dtype=np.uint8).reshape(-1, 3)
    h = min(pixels.shape[0], big.shape[0])
    for idx in OUTLINED:
        m = edge[:h] & (big[:h] == idx)
        pixels[:h][m] = palette[idx]
    picture = Image.fromarray(pixels)
    draw = ImageDraw.Draw(picture)
    traces = json.load(open(os.path.join(layers, "traces.json")))
    for name, t in traces.items():
        draw.line([(x * WIDTH, y * WIDTH) for x, y in t["points"]], fill=COLOURS[name], width=4)
    for k in pc.FRAME["nuclei"].values():
        x, y = k[0] * WIDTH, k[1] * WIDTH
        draw.line((x - 18, y, x + 18, y), fill=(255, 255, 255), width=3)
        draw.line((x, y - 18, x, y + 18), fill=(255, 255, 255), width=3)
    for r in json.load(open(os.path.join(layers, "hii.json")))["regions"]:
        x, y = r["x"] * WIDTH, r["y"] * WIDTH
        draw.ellipse((x - 7, y - 7, x + 7, y + 7), outline=(255, 255, 255), width=2)
    names = ["light", "dust", "blue", "hii", "arms", "valid-hubble", "valid-webb"]
    cols = 4
    pw = WIDTH // cols
    ph = round(pw * pc.OUT_H / pc.OUT_W)
    rows = (len(names) + 1 + cols - 1) // cols
    sheet = Image.new("RGB", (WIDTH, picture.height + rows * (ph + 4)), (0, 0, 0))
    sheet.paste(picture, (0, 0))
    d = ImageDraw.Draw(sheet)
    for k, n in enumerate(names + ["zones"]):
        tile = Image.open(os.path.join(layers, n + ".png")).convert("RGB").resize((pw - 4, ph), Image.NEAREST if n == "zones" else Image.BICUBIC)
        x, y = (k % cols) * pw, picture.height + (k // cols) * (ph + 4)
        sheet.paste(tile, (x, y))
        d.text((x + 6, y + 4), n, fill=(255, 255, 0))
    sheet.save(out, quality=90)
    print(out, sheet.size)


if __name__ == "__main__":
    main(sys.argv[1:])
