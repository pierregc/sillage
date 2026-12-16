#!/usr/bin/env python3
"""sheets.py boxes|crops|figures OUT [--maps DIR]: the sheets of #579.

  boxes OUT_DIR           every picture reduced, its targets drawn on it (one JPG a picture)
  crops OUT.jpg --maps D  every target: the crop as cut, and its dust map F (measures.py --maps D)
  faults OUT.jpg --maps D --adv-maps A   a few references' maps and the same with each fault
  figures OUT.png         separation.json, one row a figure, one column a family: every map's z (references,
                          Sillage, adversaries, controls), the summary on top, the kept figures shaded

  uv run --with numpy --with scipy --with pillow --with matplotlib references/dust/tools/sheets.py boxes /tmp/boxes
"""
import argparse
import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import measures  # noqa: E402

Image.MAX_IMAGE_PIXELS = None
SIDE_COLOUR = {"reference": (80, 200, 120), "procedural": (235, 90, 70), "control": (150, 150, 150)}


def font(size):
    return measures.texture.font(size)


def boxes(out_dir, width=1600):
    pics, targets = measures.load()
    os.makedirs(out_dir, exist_ok=True)
    by = {}
    for t in targets:
        by.setdefault((t["picture"], t.get("file")), []).append(t)
    shown = []
    for (pid, sub), ts in by.items():
        pic = pics[pid]
        path = os.path.join(measures.PICTURES, pic["file"], sub) if sub else os.path.join(measures.PICTURES, pic["file"])
        if not os.path.exists(path):
            print(f"{pid} {sub or ''}: absent")
            continue
        im = Image.open(path).convert("RGB")
        W, H = im.size
        s = width / max(W, H)
        im = im.resize((round(W * s), round(H * s)), Image.LANCZOS)
        d = ImageDraw.Draw(im)
        f = font(18)
        for t in ts:
            pts = [(x * s, y * s) for x, y in measures.corners((H, W), t["box"])]
            col = SIDE_COLOUR[t["side"]]
            d.line(pts + [pts[0]], fill=col, width=2)
            d.text((pts[0][0] + 4, pts[0][1] + 2), t["id"], font=f, fill=col)
        name = f"{pid}-{os.path.splitext(sub)[0]}" if sub else pid
        im.save(os.path.join(out_dir, f"{name}.jpg"), quality=85)
        print(name, im.size)
        shown.append((name, pic, im))
    montage(shown, os.path.join(out_dir, "references.jpg"))


def montage(shown, out, cell=760, per_row=3):
    """The pictures side by side, each with its targets and its credit."""
    shown = [s for s in shown if not s[0].startswith("sombrero-bench-p")]
    tiles = []
    for name, pic, im in shown:
        t = im.copy()
        t.thumbnail((cell, cell))
        tiles.append((name, pic, t))
    rows = [tiles[i:i + per_row] for i in range(0, len(tiles), per_row)]
    heights = [max(t.height for _, _, t in r) + 64 for r in rows]
    sheet = Image.new("RGB", (per_row * (cell + 12) + 12, sum(heights) + 12), (14, 14, 14))
    d = ImageDraw.Draw(sheet)
    f, fs = font(19), font(14)
    y = 12
    for r, th in zip(rows, heights):
        for j, (name, pic, t) in enumerate(r):
            x = 12 + j * (cell + 12)
            sheet.paste(t, (x, y))
            title = name if pic["id"] in ("web-571", "sombrero-bench") or name.startswith("sombrero-bench") \
                else f"{pic['object']}  ({name})"
            d.text((x, y + t.height + 4), title[:60], font=f, fill=(235, 235, 235))
            d.text((x, y + t.height + 28), f"{pic.get('instrument', '')}. {pic['credit']}"[:100], font=fs,
                   fill=(170, 170, 170))
        y += th
    sheet.save(out, quality=88)
    print(out, sheet.size)


def map_image(F, lo=None, hi=None):
    """A dust map as grey: the 2nd to 99.5th centile, dense dust dark (as it dims the light)."""
    lo = np.percentile(F, 2) if lo is None else lo
    hi = np.percentile(F, 99.5) if hi is None else hi
    t = np.clip((F - lo) / (hi - lo + 1e-9), 0, 1)
    return Image.fromarray(((1 - t) ** 0.9 * 255).astype(np.uint8)).convert("RGB")


def crops(out, maps, only=None, cell=360, per_row=4, measured=None):
    """Every target with its maps: the crop as cut, then the dust map, labelled with its side."""
    pics, targets = measures.load()
    ts = [t for t in targets if os.path.exists(os.path.join(maps, f"{t['id']}.npy"))
          and (not only or any(t["id"].startswith(o) for o in only))]
    rows = math.ceil(len(ts) / per_row)
    tile_h = None
    tiles = []
    for t in ts:
        im = Image.open(os.path.join(maps, f"{t['id']}.jpg"))
        F = np.load(os.path.join(maps, f"{t['id']}.npy"))
        s = cell / im.width
        h = max(round(im.height * s), 1)
        a, b = im.resize((cell, h), Image.LANCZOS), map_image(F).resize((cell, h), Image.LANCZOS)
        tiles.append((t, a, b))
    groups = [tiles[i:i + per_row] for i in range(0, len(tiles), per_row)]
    heights = [max(a.height + b.height for _, a, b in g) + 34 for g in groups]
    sheet = Image.new("RGB", (per_row * (cell + 10) + 10, sum(heights) + 10), (14, 14, 14))
    d = ImageDraw.Draw(sheet)
    f = font(17)
    y = 10
    for g, th in zip(groups, heights):
        for j, (t, a, b) in enumerate(g):
            x = 10 + j * (cell + 10)
            d.text((x, y), t["id"], font=f, fill=SIDE_COLOUR[t["side"]])
            sheet.paste(a, (x, y + 24))
            sheet.paste(b, (x, y + 24 + a.height))
        y += th
    sheet.save(out, quality=88)
    print(out, sheet.size)


def faults_sheet(out, maps, adv_maps, bases, cell=300):
    """A reference's dust map, then the same with each fault (adversaries.py --save)."""
    rows = []
    for b in bases:
        names = [("reference", os.path.join(maps, f"{b}.npy"))]
        names += [(f, os.path.join(adv_maps, f"{b}~{f}.npy")) for f in
                  ("tile", "mirror", "gaussian", "stationary", "lattice", "cells", "combed", "flat")]
        names = [(n, p) for n, p in names if os.path.exists(p)]
        F0 = np.load(names[0][1])
        lo, hi = np.percentile(F0, 2), np.percentile(F0, 99.5)
        ims = []
        for n, p in names:
            im = map_image(np.load(p), lo, hi)
            s = cell / max(im.size)
            ims.append((n, im.resize((max(round(im.width * s), 1), max(round(im.height * s), 1)), Image.LANCZOS)))
        rows.append((b, ims))
    W = max(sum(i.width + 8 for _, i in ims) for _, ims in rows) + 16
    H = sum(max(i.height for _, i in ims) + 56 for _, ims in rows) + 8
    sheet = Image.new("RGB", (W, H), (14, 14, 14))
    d = ImageDraw.Draw(sheet)
    f = font(17)
    y = 8
    for b, ims in rows:
        d.text((8, y), b, font=f, fill=(235, 235, 235))
        x = 8
        for n, im in ims:
            d.text((x, y + 24), n, font=f, fill=(170, 170, 170))
            sheet.paste(im, (x, y + 46))
            x += im.width + 8
        y += max(i.height for _, i in ims) + 56
    sheet.save(out, quality=88)
    print(out, sheet.size)


INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"
SERIES = {"reference": "#257de0", "procedural": "#f47230", "adversary": "#9a9a9a", "control": "#00b894",
          "procedural, laid flat": "#6a4ce2"}
LABEL = {"reference": "references (real dust)", "procedural": "Sillage: the web today and before #571, the six rings",
         "adversary": "references given one fault", "control": "the bench's light, no dust",
         "procedural, laid flat": "the web laid flat at 6 degrees"}


def figures_sheet(out, separation, families=("above", "edge"), clip=12.0):
    """One column a family, one row a figure: every map's z on it, the summary at the top."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    r = json.load(open(separation))
    sel, scores = r["selection"], r["scores"]
    figs = list(next(iter(sel.values())).keys())
    rows = ["summary"] + figs
    fig, axes = plt.subplots(1, len(families), figsize=(8 * len(families), 0.42 * len(rows) + 1.6), sharey=True)
    rng = np.random.default_rng(0)
    seen = set()
    for ax, fam in zip(np.atleast_1d(axes), families):
        for i, f in enumerate(rows):
            y = len(rows) - 1 - i
            if f != "summary" and sel[fam][f]["kept"]:
                ax.axhspan(y - 0.5, y + 0.5, color="#f3f6fb", zorder=0)
            for side in ("adversary", "control", "procedural, laid flat", "reference", "procedural"):
                vals = [v["summary"] if f == "summary" else v["z"].get(f) for v in scores.values()
                        if v["family"] == fam and v["side"] == side]
                vals = np.array([x for x in vals if x is not None and np.isfinite(x)])
                if not len(vals):
                    continue
                vals = np.clip(vals, -clip, clip)
                off = {"adversary": -0.22, "control": -0.08, "procedural, laid flat": -0.08, "reference": 0.06,
                       "procedural": 0.2}[side]
                jit = rng.uniform(-0.05, 0.05, len(vals))
                ax.scatter(vals, y + off + jit, s=18 if side == "adversary" else 30, color=SERIES[side],
                           edgecolors="white", linewidths=0.6, zorder=3,
                           label=LABEL[side] if i == 0 and side not in seen else None)
                if i == 0:
                    seen.add(side)
        ax.axvline(0, color=INK2, lw=0.8, zorder=1)
        for x in (-3, 3):
            ax.axvline(x, color=GRID, lw=1, zorder=1)
        ax.set_xlim(-clip - 0.5, clip + 0.5)
        ax.set_yticks(range(len(rows)))
        ax.set_yticklabels([(f + ("  (kept)" if f != "summary" and sel[fam][f]["kept"] else "")) for f in rows[::-1]],
                           color=INK, fontsize=10)
        ax.set_title({"above": "Seen from above (emission)", "edge": "Edge on (absorption)"}[fam], color=INK,
                     fontsize=12, loc="left")
        ax.set_xlabel("z: distance to the references' median, in their spread (summary: power mean of |z| over the kept figures)",
                      color=INK2, fontsize=8.5)
        ax.tick_params(colors=INK2)
        for s in ax.spines.values():
            s.set_color(GRID)
    h, lab = [], []
    for ax in np.atleast_1d(axes):
        hh, ll = ax.get_legend_handles_labels()
        h, lab = h + hh, lab + ll
    fig.legend(h, lab, loc="upper center", ncol=5, frameon=False, fontsize=10, labelcolor=INK)
    fig.tight_layout(rect=(0, 0, 1, 0.97))
    fig.savefig(out, dpi=130, facecolor="white")
    print(out)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["boxes", "crops", "figures", "faults"])
    p.add_argument("out")
    p.add_argument("--maps")
    p.add_argument("--only", help="comma list of target id prefixes")
    p.add_argument("--per-row", type=int, default=4)
    p.add_argument("--separation", default=os.path.join(ROOT, "separation.json"))
    p.add_argument("--adv-maps", help="faults: adversaries.py --save DIR")
    p.add_argument("--bases", default="ngc628-nw,ngc2207-panel-outer-arm,sombrero-hubble-left",
                   help="faults: the references shown")
    a = p.parse_args()
    only = a.only.split(",") if a.only else None
    if a.what == "boxes":
        boxes(a.out)
    elif a.what == "crops":
        crops(a.out, a.maps, only, per_row=a.per_row)
    elif a.what == "figures":
        figures_sheet(a.out, a.separation)
    elif a.what == "faults":
        faults_sheet(a.out, a.maps, a.adv_maps, a.bases.split(","))


if __name__ == "__main__":
    main()
