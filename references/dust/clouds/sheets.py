#!/usr/bin/env python3
"""sheets.py fetch|flight|blind ...: the sheets of the cloud spike (#581).

  fetch <dir>
      what the sheets put beside the three ways, into <dir>: the baseline's stills (today's engine at the same
      views, branch assets/580-dust-baseline) and the pictures of real dust (assets/579-dust-references, and the
      Milky Way's panorama of assets/587-milky-way).
  flight <work dir> <out.flight.json>
      the spike's own views (the two near ones) as a flight, to draw today's engine there:
      sillage-render export <take folder> --look <look> --flight <out.flight.json> --preset 4k --flight-keys <dir>
  blind <draw dir> <fetched dir> <out dir> [--seed N] [--engine DIR]
      a sheet a view: a real picture, today's engine and the starlight alone above the three ways, which are
      named A, B and C in an order drawn from the seed; the key is written apart (key.json). And the same three
      at the two moments, their glow from above, and crops at one pixel for one.

  uv run --with numpy --with pillow references/dust/clouds/sheets.py blind ...
"""
import argparse
import json
import os
import random
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
WAYS = ["clouds", "field", "both"]
TILE = (1280, 720)
BAND = 44

# The real picture beside each view: file, the crop's centre (shares of the width and height), its width (share
# of the picture's width), the angle that lays its lane level, and what it is. Credits are the publishers'.
PICTURES = {
    "above": ("heic2414a.jpg", (0.5, 0.5), 0.83, 0.0, "NGC 2207 and IC 2163, Webb and Hubble", "NASA, ESA, CSA, STScI"),
    "above-near": ("heic2414a.jpg", (0.62, 0.27), 0.143, 0.0, "NGC 2207, an arm 7 kpc across, Webb and Hubble",
                   "NASA, ESA, CSA, STScI"),
    "grazing": ("heic2506a.jpg", (0.5, 0.5), 1.0, 0.0, "the Sombrero, 6 degrees from edge on, Hubble",
                "ESA/Hubble & NASA, K. Noll"),
    "edge": ("potw1228a.jpg", (0.5, 0.5), 0.8, 26.3, "NGC 4565 edge on, Hubble", "ESA/Hubble & NASA"),
    "edge-near": ("potw1220a.jpg", (0.4, 0.44), 0.62, -49.7, "NGC 891 edge on, Hubble",
                  "ESA/Hubble & NASA. Acknowledgement: Nick Rose"),
    "inside": ("eso0932a.jpg", (0.5, 0.5), 0.2333, 0.0, "the Milky Way towards its centre, from inside",
               "ESO/S. Brunier"),
    "inside-ic2163": ("eso0932a.jpg", (0.71, 0.5), 0.2333, 0.0, "the Milky Way towards Cygnus, from inside",
                      "ESO/S. Brunier"),
    "inside-arm": ("eso0932a.jpg", (0.42, 0.5), 0.2333, 0.0, "the Milky Way towards Aquila, from inside",
                   "ESO/S. Brunier"),
}
BRANCHES = {"heic2414a.jpg": "assets/579-dust-references", "heic2506a.jpg": "assets/579-dust-references",
            "potw1228a.jpg": "assets/579-dust-references", "potw1220a.jpg": "assets/579-dust-references",
            "eso0932a.jpg": "assets/587-milky-way"}


def font(size):
    for name in ("/System/Library/Fonts/Helvetica.ttc", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def views():
    return json.load(open(os.path.join(HERE, "views.json")))


def git_blob(branch, path, dest):
    if os.path.exists(dest):
        return
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    subprocess.run(["git", "-C", REPO, "fetch", "origin", f"refs/heads/{branch}:refs/remotes/origin/{branch}"],
                   capture_output=True, check=False)
    blob = subprocess.run(["git", "-C", REPO, "show", f"origin/{branch}:{path}"], capture_output=True)
    if blob.returncode:
        raise SystemExit(f"{branch}:{path} not found ({blob.stderr.decode().strip()})")
    open(dest, "wb").write(blob.stdout)
    print(dest)


def cmd_fetch(a):
    for name, branch in BRANCHES.items():
        git_blob(branch, f"pictures/{name}", os.path.join(a.dir, "pictures", name))
    for v in views()["views"]:
        if "key" in v:
            for look in ("visible", "lanes"):
                name = f"key-{v['key']:02d}-{v['key']:03d}.00s.jpg"
                git_blob("assets/580-dust-baseline", f"{look}/{name}", os.path.join(a.dir, "baseline", look, f"{v['view']}.jpg"))


def cmd_flight(a):
    import numpy as np
    sys.path.insert(0, HERE)
    import render as R
    vs = R.load_views()
    m = dict(np.load(os.path.join(a.work, f"moment-{vs['moments'][0]:.0f}.npz")))
    keys, names = [], []
    for v in vs["views"]:
        if "key" in v:
            continue
        cam = R.camera(v, m, vs, 1920, 1080)
        aim = cam.eye + cam.R[2] * 10.0
        keys.append({"at": len(keys), "myr": vs["moments"][0], "eye": [round(float(x), 4) for x in cam.eye],
                     "aim": [round(float(x), 4) for x in aim], "fov": v["fov"],
                     "up": [round(float(-x), 4) for x in cam.R[1]]})
        names.append(v["view"])
    baseline = json.load(open(os.path.join(REPO, "references", "ngc2207", "baseline", "views.flight.json")))
    json.dump({"version": 1, "inside": baseline["inside"], "keys": keys}, open(a.out, "w"), indent=1)
    print(json.dumps({"wrote": a.out, "keys": names}))


def fit(img, size=TILE):
    """Cut to the tile's shape about the centre, then resized."""
    w, h = img.size
    want = size[0] / size[1]
    if w / h > want:
        nw = round(h * want)
        img = img.crop(((w - nw) // 2, 0, (w - nw) // 2 + nw, h))
    else:
        nh = round(w / want)
        img = img.crop((0, (h - nh) // 2, w, (h - nh) // 2 + nh))
    return img.resize(size, Image.LANCZOS)


def real_picture(fetched, view):
    name, centre, width, angle, what, credit = PICTURES[view]
    path = os.path.join(fetched, "pictures", name)
    if not os.path.exists(path):
        return None, None
    img = Image.open(path).convert("RGB")
    cx, cy = centre[0] * img.width, centre[1] * img.height
    w = width * img.width
    h = w * TILE[1] / TILE[0]
    if angle:
        img = img.rotate(angle, resample=Image.BICUBIC, center=(cx, cy))
    box = [round(cx - w / 2), round(cy - h / 2), round(cx + w / 2), round(cy + h / 2)]
    crop = img.crop(box)
    return crop.resize(TILE, Image.LANCZOS), f"Real: {what}. Credit: {credit}"


def labelled(img, text, size=TILE):
    tile = Image.new("RGB", (size[0], size[1] + BAND), (16, 16, 16))
    if img is not None:
        tile.paste(img if img.size == size else fit(img, size), (0, BAND))
    ImageDraw.Draw(tile).text((12, 8), text, fill=(236, 236, 236), font=font(24))
    return tile


def grid(tiles, cols):
    w, h = tiles[0].size
    rows = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (w * cols, h * rows), (16, 16, 16))
    for i, t in enumerate(tiles):
        sheet.paste(t, ((i % cols) * w, (i // cols) * h))
    return sheet


def still(draw, view, moment, name):
    path = os.path.join(draw, view, f"{moment:.0f}", f"{name}.png")
    return Image.open(path).convert("RGB") if os.path.exists(path) else None


def cmd_blind(a):
    vs = views()
    first, later = vs["moments"]
    order = WAYS[:]
    random.Random(a.seed).shuffle(order)
    letters = dict(zip("ABC", order))
    os.makedirs(a.out, exist_ok=True)
    json.dump({"seed": a.seed, "letters": letters}, open(os.path.join(a.out, "key.json"), "w"), indent=1)
    wrote = []
    for v in vs["views"]:
        name = v["view"]
        if still(a.draw, name, first, "none") is None:
            continue
        pic, credit = real_picture(a.fetched, name)
        engine = None
        for folder in (os.path.join(a.fetched, "baseline", "visible"), os.path.join(a.engine or "", "visible")):
            p = os.path.join(folder, f"{name}.jpg")
            if os.path.exists(p):
                engine = Image.open(p).convert("RGB")
            p = os.path.join(folder, f"{name}.png")
            if os.path.exists(p):
                engine = Image.open(p).convert("RGB")
        tiles = [labelled(pic, credit or "No real picture for this view"),
                 labelled(engine, "Sillage today, a look with no glow" if engine else "Sillage today: no still at this view"),
                 labelled(still(a.draw, name, first, "none"), "The starlight alone, as the spike draws it")]
        tiles += [labelled(still(a.draw, name, first, w), f"{k}") for k, w in letters.items()]
        out = os.path.join(a.out, f"blind-{name}.jpg")
        grid(tiles, 3).save(out, quality=90)
        wrote.append(out)
        if v.get("later", True) and still(a.draw, name, later, order[0]) is not None:
            tiles = [labelled(still(a.draw, name, first, w), f"{k}   at {first:.0f} Myr") for k, w in letters.items()]
            tiles += [labelled(still(a.draw, name, later, w), f"{k}   {later - first:.0f} Myr later") for k, w in letters.items()]
            out = os.path.join(a.out, f"later-{name}.jpg")
            grid(tiles, 3).save(out, quality=90)
            wrote.append(out)
    # the glow, where the film's look has one
    small = (960, 540)
    tiles = []
    for name in ("above", "above-near", "grazing", "inside-arm"):
        if still(a.draw, name, first, order[0] + "-glow") is None:
            continue
        engine = None
        for folder in (os.path.join(a.fetched, "baseline", "lanes"), os.path.join(a.engine or "", "lanes")):
            for ext in ("jpg", "png"):
                p = os.path.join(folder, f"{name}.{ext}")
                if os.path.exists(p):
                    engine = Image.open(p).convert("RGB")
        tiles.append(labelled(engine, f"{name}: Sillage today, the film's look", small))
        tiles += [labelled(still(a.draw, name, first, w + "-glow"), f"{k}, the dust's own glow in red", small)
                  for k, w in letters.items()]
    if tiles:
        out = os.path.join(a.out, "glow.jpg")
        grid(tiles, 4).save(out, quality=90)
        wrote.append(out)
    # one pixel for one
    tiles = []
    for name, box in (("above-near", (480, 270)), ("edge-near", (480, 380)), ("grazing", (200, 300)),
                      ("inside-arm", (480, 100))):
        for k, w in letters.items():
            img = still(a.draw, name, first, w)
            if img is not None:
                tiles.append(labelled(img.crop((box[0], box[1], box[0] + small[0], box[1] + small[1])),
                                      f"{k}   {name}, one pixel for one", small))
    if tiles:
        out = os.path.join(a.out, "closeups.jpg")
        grid(tiles, 3).save(out, quality=92)
        wrote.append(out)
    print(json.dumps({"wrote": wrote, "key": os.path.join(a.out, "key.json")}))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="what", required=True)
    s = sub.add_parser("fetch")
    s.add_argument("dir")
    s.set_defaults(run=cmd_fetch)
    s = sub.add_parser("flight")
    s.add_argument("work")
    s.add_argument("out")
    s.set_defaults(run=cmd_flight)
    s = sub.add_parser("blind")
    s.add_argument("draw")
    s.add_argument("fetched")
    s.add_argument("out")
    s.add_argument("--seed", type=int, default=581)
    s.add_argument("--engine", help="stills of today's engine at the spike's own views: <dir>/visible, <dir>/lanes")
    s.set_defaults(run=cmd_blind)
    a = p.parse_args()
    a.run(a)


if __name__ == "__main__":
    main()
