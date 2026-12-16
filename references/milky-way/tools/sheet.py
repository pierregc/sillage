#!/usr/bin/env python3
"""sheet.py KIND OUT: the sheets of #587, to look at beside the figures.

  sheet.py references OUT.jpg     the pictures one above the other, with their credits (and the catalogue drawn
                                   in linear light, if catalogue.py --render wrote it into pictures/)
  sheet.py dark OUT.jpg           each picture's band with its dark clouds outlined, as sky.py finds them
  sheet.py copies OUT.jpg         the centre of each scored picture and its blurred, dimmed and colourless copies,
                                   with their scores (reads checks.json)
  sheet.py figures OUT.png        the catalogue's curves and the pictures' figures side by side

  uv run --with numpy --with scipy --with pillow --with matplotlib references/milky-way/tools/sheet.py references /tmp/references.jpg
"""
import argparse
import importlib.util
import json
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
_spec = importlib.util.spec_from_file_location("sky", os.path.join(HERE, "sky.py"))
sky = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sky)
Image.MAX_IMAGE_PIXELS = None


def font(size):
    for path in ("/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Helvetica.ttc",
                 "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def to_image(rgb):
    return Image.fromarray((sky.linear_to_srgb(rgb) * 255 + 0.5).astype(np.uint8))


def labelled(im, text, sub=None, width=2400):
    im = im.resize((width, int(im.height * width / im.width)), Image.Resampling.LANCZOS)
    pad = 70 if sub else 44
    out = Image.new("RGB", (im.width, im.height + pad), (12, 12, 14))
    out.paste(im, (0, pad))
    d = ImageDraw.Draw(out)
    d.text((12, 8), text, fill=(235, 235, 235), font=font(26))
    if sub:
        d.text((12, 40), sub, fill=(160, 160, 160), font=font(20))
    return out


def stack(images, path):
    w = max(i.width for i in images)
    out = Image.new("RGB", (w, sum(i.height for i in images)), (12, 12, 14))
    y = 0
    for i in images:
        out.paste(i, (0, y))
        y += i.height
    out.save(path, quality=90)
    print(path, out.size)


def targets():
    return json.load(open(os.path.join(ROOT, "targets.json")))


def references(path):
    ims = []
    for img in targets()["images"]:
        if img["id"] in ("eso0932a-jpg", "gaia-colour-16k"):
            continue
        p = os.path.join(sky.PICTURES, img["file"])
        if os.path.exists(p):
            ims.append(labelled(Image.open(p).convert("RGB"), f"{img['id']}: {img['what']}",
                                f"Credit: {img['credit']}, {img['licence']}"))
    stack(ims, path)


def dark(path):
    ims = []
    rows = slice(int((90 - 25) / sky.STEP), int((90 + 25) / sky.STEP))
    for img in targets()["images"]:
        if not img.get("scored"):
            continue
        f = sky.measure(os.path.join(sky.PICTURES, img["file"]), img.get("projection", "equirect"), extra=True)
        mp = f["_maps"]
        Y = mp["Y"][rows]
        base = sky.linear_to_srgb(Y / np.percentile(Y, 99.7))
        rgb = np.repeat(base[..., None], 3, axis=2)
        d = mp["dark"][rows]
        edge = d & ~(np.roll(d, 1, 0) & np.roll(d, -1, 0) & np.roll(d, 1, 1) & np.roll(d, -1, 1))
        rgb[d] = rgb[d] * 0.55 + np.array([0.0, 0.25, 0.45]) * 0.45
        rgb[edge] = [1.0, 0.75, 0.1]
        band = mp["band"][rows]
        bedge = band & ~(np.roll(band, 1, 0) & np.roll(band, -1, 0))
        rgb[bedge] = [0.9, 0.2, 0.2]
        im = Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8))
        ims.append(labelled(im, f"{img['id']}: dark clouds (blue, outlined) within the band (red edge), |b| < 25",
                            f"dark share {f['dark_share']:.2f}, depth {f['dark_depth']:.2f}, median cloud 10^{f['dark_size']:.1f} sq deg, "
                            f"largest {f['dark_largest']:.2f} of the dark area. Credit: {img['credit']}"))
    stack(ims, path)


def copies(path):
    t = targets()
    checks = json.load(open(os.path.join(ROOT, "checks.json")))["rows"]
    tiles = []
    for img in t["images"]:
        if not img.get("scored"):
            continue
        rgb = sky.load(os.path.join(sky.PICTURES, img["file"]), img.get("projection", "equirect"))
        crop = (slice(int((90 - 20) / sky.STEP), int((90 + 20) / sky.STEP)), slice(int(140 / sky.STEP), int(220 / sky.STEP)))
        row = []
        for kind in ("reference",) + tuple(sky.COPIES):
            key = img["id"] if kind == "reference" else f"{img['id']}/{kind}"
            c = rgb if kind == "reference" else sky.copy_of(rgb, kind)
            r = checks[key]
            sc = f"score {r['score']:.2f}" + (f", against its own picture {r['score_own']:.2f}" if "score_own" in r else "")
            row.append(labelled(to_image(c[crop]), f"{img['id']} {kind}", sc, width=1200))
        w = sum(x.width for x in row)
        out = Image.new("RGB", (w, max(x.height for x in row)), (12, 12, 14))
        x0 = 0
        for x in row:
            out.paste(x, (x0, 0))
            x0 += x.width
        tiles.append(out)
    stack(tiles, path)


def figures(path):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    cat = json.load(open(os.path.join(ROOT, "catalogue.json")))
    cv = cat["curves"]
    fig, ax = plt.subplots(2, 3, figsize=(18, 10.5))
    a = ax[0, 0]
    for what, style in (("light", "-"), ("counts", "--")):
        p = cv[f"latitude_profile_{what}"]
        y = np.array(p["all"], float)
        a.semilogy(p["b"], y / np.nanmax(y), style, label=f"catalogue, {what}")
    a.set_xlabel("galactic latitude b (degrees)")
    a.set_ylabel("median over longitude, over the peak")
    a.set_title("The band: light and counts against latitude")
    a.legend()
    a = ax[0, 1]
    cl = cv["clustering"]
    s = cl["scales_deg"]
    for k, c in (("bright_blue", "tab:blue"), ("bright_red", "tab:red"), ("faint_red", "darkred"),
                 ("faint_blue", "lightblue"), ("red_light", "grey")):
        a.plot(s, [cl[k][str(x)] if str(x) in cl[k] else cl[k][x] for x in s], "o-", color=c, label=k.replace("_", " "))
    a.set_xscale("log")
    a.set_xticks(s)
    a.set_xticklabels([str(x) for x in s])
    a.set_xlabel("cell (degrees)")
    a.set_ylabel("log10 excess variance over an 8 degree trend")
    a.set_title("How stars group, catalogue (|b| < 30)")
    a.legend(fontsize=8)
    a = ax[0, 2]
    pm = cv["per_magnitude"]
    g = np.array(pm["g"])
    a.semilogy(g + 0.5, pm["stars"], "o-", label="stars per magnitude")
    a.semilogy(g + 0.5, np.array(pm["g_flux"]) / max(pm["g_flux"]) * max(pm["stars"]), "s-", label="G light per magnitude (scaled)")
    a.set_xlabel("G")
    a.set_title("Range of brightness, whole sky")
    a.legend()
    a = ax[1, 0]
    cg = cv["colour_by_g"]
    a.plot(np.array(cg["g"]) + 0.5, cg["median_bp_rp"], "o-", color="k", label="median BP-RP")
    a2 = a.twinx()
    a2.plot(np.array(cg["g"]) + 0.5, cg["red_share"], "--", color="tab:red", label="share BP-RP >= 1.75")
    a2.plot(np.array(cg["g"]) + 0.5, cg["blue_share"], "--", color="tab:blue", label="share BP-RP < 1.0")
    a.set_xlabel("G")
    a.set_ylabel("median BP-RP")
    a2.set_ylabel("share")
    a.set_title("Colours by brightness")
    a2.legend(fontsize=8, loc="upper left")
    a = ax[1, 1]
    lat = cv["colour_by_latitude"]
    names = list(lat)
    x = np.arange(len(names))
    a.bar(x - 0.2, [lat[n]["red_share"] for n in names], 0.4, color="tab:red", label="red (BP-RP >= 1.75)")
    a.bar(x + 0.2, [lat[n]["blue_share"] for n in names], 0.4, color="tab:blue", label="blue (BP-RP < 1.0)")
    a.set_xticks(x)
    a.set_xticklabels([f"|b| {n}" for n in names])
    a.set_title("Colour mix by latitude, every source")
    a.legend()
    a = ax[1, 2]
    checks = json.load(open(os.path.join(ROOT, "checks.json")))["rows"]
    names = list(checks)
    colours = {"reference": "k", "blurred": "tab:purple", "dimmed": "tab:grey", "colourless": "tab:olive"}
    a.barh(np.arange(len(names)), [checks[n]["score"] for n in names], color=[colours[checks[n]["kind"]] for n in names])
    a.set_yticks(np.arange(len(names)))
    a.set_yticklabels(names, fontsize=8)
    a.invert_yaxis()
    a.set_xlabel("score against both pictures (0: inside every range)")
    a.set_title("The references and their spoilt copies, sky.py check")
    fig.suptitle("Gaia DR3's sky in numbers (#587). Data: ESA/Gaia/DPAC; Yale BSC; ESO/S. Brunier", fontsize=13)
    fig.tight_layout()
    fig.savefig(path, dpi=110)
    print(path)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("kind", choices=("references", "dark", "copies", "figures"))
    p.add_argument("out")
    a = p.parse_args()
    {"references": references, "dark": dark, "copies": copies, "figures": figures}[a.kind](a.out)


if __name__ == "__main__":
    main()
