#!/usr/bin/env python3
"""rings.py [--width 3072] [--grains N]: the six Sombrero rings Pierre refused (#485), drawn again on the
dust bench beside Hubble's frame at the same scale, for the measures of #579.

Writes into references/dust/pictures/sombrero-bench/: p1.png to p6.png (references/sombrero/dust-prototypes,
each prototype's own parameters with `n` grains so that the bench draws no sand), hubble.png (heic2506a reduced
to the bench's width: the same framing, Hubble's own) and light.png (the bench's light with no dust, a control
that must read as no dust). The bench's light is the Sillage frame of branch assets/478-sombrero; dust_bench.py
fetches it. About 15 s a ring at 3072 px and 24 M grains.

  uv run --with numpy --with scipy --with pillow references/dust/tools/rings.py
"""
import argparse
import os
import subprocess
import sys

from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(ROOT))
SOMBRERO = os.path.join(REPO, "references", "sombrero")
PICTURES = os.environ.get("DUST_PICTURES", os.path.join(ROOT, "pictures"))
OUT = os.path.join(PICTURES, "sombrero-bench")
sys.path.insert(0, os.path.join(SOMBRERO, "tools"))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--width", type=int, default=3072)
    p.add_argument("--grains", type=int, default=24_000_000)
    p.add_argument("--only", help="comma list among p1..p6, hubble, light")
    a = p.parse_args()
    only = set(a.only.split(",")) if a.only else None
    os.makedirs(OUT, exist_ok=True)
    bench = os.path.join(SOMBRERO, "tools", "dust_bench.py")
    for i in range(1, 7):
        name = f"p{i}"
        if only and name not in only:
            continue
        out = os.path.join(OUT, f"{name}.png")
        cmd = [sys.executable, bench, os.path.join(SOMBRERO, "dust-prototypes", f"{name}.json"),
               f"n={a.grains}", "--width", str(a.width), "--out", out]
        print(" ".join(cmd[1:]), flush=True)
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL)
    if not only or "hubble" in only:
        src = Image.open(os.path.join(PICTURES, "heic2506a.jpg")).convert("RGB")
        h = round(a.width * 1818 / 3072)
        im = src.resize((a.width, round(src.height * a.width / src.width)), Image.LANCZOS).crop((0, 0, a.width, h))
        im.save(os.path.join(OUT, "hubble.png"))
        print("hubble.png", im.size)
    if not only or "light" in only:
        import hubble_ref
        light = hubble_ref.fetch_asset("bench-light-12myr-26.5.png")
        im = Image.open(light).convert("RGB")
        im.resize((a.width, round(im.height * a.width / im.width)), Image.LANCZOS).save(os.path.join(OUT, "light.png"))
        print("light.png")


if __name__ == "__main__":
    main()
