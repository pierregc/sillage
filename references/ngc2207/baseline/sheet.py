#!/usr/bin/env python3
"""Contact sheets of the baseline views (#580): each view under both looks, labelled.

    uv run --with pillow references/ngc2207/baseline/sheet.py <out dir of draw.sh> <sheet dir>

Writes turn.jpg (the twelve turn views, lanes look), close.jpg (the four close views, the lanes
look above the visible one) and pairs.jpg (every view, lanes left, visible right).
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).parent
VIEWS = json.loads((HERE / "views.json").read_text())["views"]


def font(size):
    for name in ("/System/Library/Fonts/Helvetica.ttc", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def still(root, look, at):
    found = sorted((root / look).glob(f"key-{at:02d}-*.png"))
    return Image.open(found[0]).convert("RGB") if found else None


def label(img, text, size):
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, img.width, size + 12), fill=(0, 0, 0))
    d.text((8, 4), text, fill=(235, 235, 235), font=font(size))
    return img


def grid(tiles, cols, width):
    w = width // cols
    tiles = [t.resize((w, round(t.height * w / t.width)), Image.LANCZOS) for t in tiles]
    h = tiles[0].height
    rows = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (w * cols, h * rows))
    for i, t in enumerate(tiles):
        sheet.paste(t, ((i % cols) * w, (i // cols) * h))
    return sheet


def caption(v):
    what = v["what"] if v["what"] != "between" else ""
    deg = f'{v["degrees"]:.0f} deg' if "degrees" in v else ""
    return "  ".join(x for x in (v["view"], deg, what) if x)


def main():
    root, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    turn = [v for v in VIEWS if v["view"].startswith("turn")]
    close = [v for v in VIEWS if v["view"].startswith("close")]
    tiles = [label(still(root, "lanes", v["at"]).resize((960, 540), Image.LANCZOS), caption(v), 26)
             for v in turn]
    grid(tiles, 4, 3840).save(out / "turn.jpg", quality=88)
    tiles = [label(still(root, look, v["at"]).resize((960, 540), Image.LANCZOS), f'{caption(v)}  ({look})', 26)
             for look in ("lanes", "visible") for v in close]
    grid(tiles, 4, 3840).save(out / "close.jpg", quality=88)
    tiles = []
    for v in VIEWS:
        for look in ("lanes", "visible"):
            tiles.append(label(still(root, look, v["at"]).resize((960, 540), Image.LANCZOS),
                               f'{caption(v)}  ({look})', 26))
    grid(tiles, 4, 3840).save(out / "pairs.jpg", quality=85)
    print(json.dumps({"wrote": [str(out / n) for n in ("turn.jpg", "close.jpg", "pairs.jpg")]}))


if __name__ == "__main__":
    main()
