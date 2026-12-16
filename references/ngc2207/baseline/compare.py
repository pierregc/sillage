#!/usr/bin/env python3
"""Two draws of the baseline views side by side (#582), a view a row, at half their size.

    uv run --with pillow references/ngc2207/baseline/compare.py <before dir> <after dir> <sheet dir> \
        [--left "four slabs"] [--right "volume"]

Each directory is one `draw.sh` wrote: `lanes/` and `visible/`, a PNG a key of views.flight.json.
It writes four sheets, each pairing only views the two draws tell apart:
  earth.jpg          Earth's view under both looks
  edge.jpg           the two disks edge on, under both looks
  close-lanes.jpg    the four close views under the film's look
  close-visible.jpg  the same under the visible look
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).parent
VIEWS = json.loads((HERE / "views.json").read_text())["views"]
TILE = (1920, 1080)


def font(size):
    for name in ("/System/Library/Fonts/Helvetica.ttc", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def still(root, look, at):
    found = sorted((root / look).glob(f"key-{at:02d}-*.png"))
    if not found:
        raise SystemExit(f"no still for key {at} under {root / look}")
    return Image.open(found[0]).convert("RGB").resize(TILE, Image.LANCZOS)


def label(img, text):
    draw = ImageDraw.Draw(img)
    draw.text((24, 18), text, fill=(255, 255, 255), font=font(34), stroke_width=3, stroke_fill=(0, 0, 0))
    return img


def sheet(rows, roots, names, out):
    page = Image.new("RGB", (2 * TILE[0], len(rows) * TILE[1]))
    for row, (look, view) in enumerate(rows):
        what = view["what"] if view["what"] != "between" else f'{view["degrees"]:.0f} degrees'
        for col, (root, name) in enumerate(zip(roots, names)):
            tile = label(still(root, look, view["at"]), f"{what}, {look} look: {name}")
            page.paste(tile, (col * TILE[0], row * TILE[1]))
    page.save(out, quality=88)
    return str(out)


def main():
    args = sys.argv[1:]
    names = ["four slabs", "volume"]
    for flag, index in (("--left", 0), ("--right", 1)):
        if flag in args:
            at = args.index(flag)
            names[index] = args[at + 1]
            del args[at:at + 2]
    before, after, out = (Path(a) for a in args[:3])
    out.mkdir(parents=True, exist_ok=True)
    by = {v["at"]: v for v in VIEWS}
    close = [v for v in VIEWS if v["view"].startswith("close")]
    edges = [v for v in VIEWS if v["what"] in ("edge-on NGC 2207", "edge-on IC 2163")]
    wrote = [
        sheet([("lanes", by[0]), ("visible", by[0])], (before, after), names, out / "earth.jpg"),
        sheet([(look, v) for v in edges for look in ("lanes", "visible")], (before, after), names,
              out / "edge.jpg"),
        sheet([("lanes", v) for v in close], (before, after), names, out / "close-lanes.jpg"),
        sheet([("visible", v) for v in close], (before, after), names, out / "close-visible.jpg"),
    ]
    print(json.dumps({"wrote": wrote}))


if __name__ == "__main__":
    main()
