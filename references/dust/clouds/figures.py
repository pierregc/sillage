#!/usr/bin/env python3
"""figures.py targets|scores ...: the figures of #579 read on the three ways of the cloud spike (#581).

  targets <draw dir> [--engine DIR] [--pictures DIR]
      puts the frames the figures read in the pictures folder (clouds-581/: each way's near view from above
      with its glow, read as the references from above are, and its lane edge on under a look with no glow,
      at both moments; and today's engine at the same two views) and writes their targets in
      ../targets.json (side `procedural`), replacing those of an earlier call. Then:
        measures.py --only clouds-,today- ; separate.py --out ../separation.json
  scores [--json FILE]
      each way's summary and figures, from ../separation.json.

  uv run --with numpy --with pillow references/dust/clouds/figures.py targets ...
"""
import argparse
import json
import os
import shutil

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WAYS = ["clouds", "field", "both"]
PICTURE = "clouds-581"
ABOVE = [("a", (0.26, 0.27)), ("b", (0.74, 0.27)), ("c", (0.5, 0.73))]     # three crops of the near view from above
ABOVE_SIZE = [0.45, 0.253]
EDGE = [("a", 0.27), ("b", 0.73)]                                          # two stretches of the lane
EDGE_SIZE = [0.42, 0.12]


def dump(t):
    """targets.json as it is kept: one picture or target a line."""
    out = ["{", f' "version": {t["version"]},', ' "pictures": [',
           ",\n".join("  " + json.dumps(p, ensure_ascii=False) for p in t["pictures"]), " ],", ' "targets": [',
           ",\n".join("  " + json.dumps(p, ensure_ascii=False) for p in t["targets"]), " ]", "}"]
    return "\n".join(out) + "\n"


def lane(column, x):
    """Where the lane is along a stretch centred at x (share of the width): (y as a share of the height, the
    angle in degrees that lays it level), from the dust's column."""
    H, W = column.shape
    half, tall = int(EDGE_SIZE[0] * W / 2), EDGE_SIZE[1] * W
    cx = int(x * W)
    c = np.minimum(column, np.percentile(column, 95))          # the dust's weight, its densest knots held
    xs = np.arange(max(cx - half, 0), min(cx + half, W))
    yy, xx = np.meshgrid(np.arange(H), xs, indexing="ij")
    w = c[:, xs]
    cy = float((w * yy).sum() / w.sum())
    for _ in range(3):                                           # the layer round its own centre, not the frame
        m = w * (np.abs(yy - cy) < tall)
        cy = float((m * yy).sum() / m.sum())
    dx, dy = xx - cx, yy - cy
    sxx, syy, sxy = (m * dx * dx).sum(), (m * dy * dy).sum(), (m * dx * dy).sum()
    return cy / H, float(np.degrees(0.5 * np.arctan2(2 * sxy, sxx - syy)))


def cmd_targets(a):
    pictures = a.pictures or os.environ.get("DUST_PICTURES", os.path.join(ROOT, "pictures"))
    folder = os.path.join(pictures, PICTURE)
    os.makedirs(folder, exist_ok=True)
    views = json.load(open(os.path.join(HERE, "views.json")))
    targets = []
    boxes = {}
    for myr in views["moments"]:
        tag = f"{myr:.0f}"
        column = np.load(os.path.join(a.draw, "edge-near", tag, "clouds-column.npy")).astype(np.float64)
        boxes[tag] = [(name, x) + lane(column, x) for name, x in EDGE]
        for way in WAYS:
            shutil.copyfile(os.path.join(a.draw, "above-near", tag, f"{way}-glow.png"),
                            os.path.join(folder, f"{way}-above-{tag}.png"))
            shutil.copyfile(os.path.join(a.draw, "edge-near", tag, f"{way}.png"),
                            os.path.join(folder, f"{way}-edge-{tag}.png"))
            for name, centre in ABOVE:
                targets.append({"id": f"clouds-{way}-above-{tag}-{name}", "picture": PICTURE, "side": "procedural",
                                "view": "above", "mode": "emit", "file": f"{way}-above-{tag}.png",
                                "box": {"centre": list(centre), "size": ABOVE_SIZE, "angle": 0.0}, "bin": 2})
            for name, x, y, angle in boxes[tag]:
                targets.append({"id": f"clouds-{way}-edge-{tag}-{name}", "picture": PICTURE, "side": "procedural",
                                "view": "edge", "mode": "absorb", "file": f"{way}-edge-{tag}.png",
                                "box": {"centre": [x, round(y, 4)], "size": EDGE_SIZE, "angle": round(angle, 2)}, "bin": 2})
    first = f"{views['moments'][0]:.0f}"
    if a.engine:
        from PIL import Image
        for look, view, out in (("lanes", "above-near", "today-above.png"), ("visible", "edge-near", "today-edge.png")):
            Image.open(os.path.join(a.engine, look, f"{view}.png")).convert("RGB").save(os.path.join(folder, out))
        for name, centre in ABOVE:
            targets.append({"id": f"today-above-{name}", "picture": PICTURE, "side": "procedural", "view": "above",
                            "mode": "emit", "file": "today-above.png",
                            "box": {"centre": list(centre), "size": ABOVE_SIZE, "angle": 0.0}, "bin": 4})
        for name, x, y, angle in boxes[first]:
            targets.append({"id": f"today-edge-{name}", "picture": PICTURE, "side": "procedural", "view": "edge",
                            "mode": "absorb", "file": "today-edge.png",
                            "box": {"centre": [x, round(y, 4)], "size": EDGE_SIZE, "angle": round(angle, 2)}, "bin": 4})
    path = os.path.join(ROOT, "targets.json")
    t = json.load(open(path))
    t["pictures"] = [p for p in t["pictures"] if p["id"] != PICTURE] + [{
        "id": PICTURE, "object": "NGC 2207 in the cloud spike's offline renderer, the 8 M take at 401 and 420 Myr: "
        "three ways to make dust in volume, and today's engine at the same views", "view": "above and edge",
        "instrument": "references/dust/clouds/clouds.py (1920 px); Sillage (Metal), 4K", "file": PICTURE + "/",
        "branch": "assets/581-dust-clouds", "path": "pictures/" + PICTURE + "/", "made_by": "clouds/figures.py targets",
        "credit": "Sillage", "licence": "the repository's"}]
    t["targets"] = [x for x in t["targets"] if x["picture"] != PICTURE] + targets
    open(path, "w").write(dump(t))
    print(json.dumps({"targets": len(targets), "pictures": folder, "lane": boxes}))


def cmd_scores(a):
    sep = json.load(open(a.separation))
    out = {}
    for family in ("above", "edge"):
        kept = [f for f, row in sep["selection"][family].items() if row["kept"]]
        refs = [v["summary"] for v in sep["scores"].values() if v["family"] == family and v["side"] == "reference"]
        print(f"== {family}: references {min(refs):.2f} to {max(refs):.2f} (median {np.median(refs):.2f}); kept figures: {', '.join(kept)}")
        out[family] = {"references": [min(refs), float(np.median(refs)), max(refs)], "kept": kept, "ways": {}}
        groups = [(w, f"clouds-{w}-{family}-") for w in WAYS] + [("today", f"today-{family}-")]
        for way, prefix in groups:
            rows = {k: v for k, v in sep["scores"].items() if k.startswith(prefix)}
            if not rows:
                continue
            s = [v["summary"] for v in rows.values()]
            z = {f: float(np.median([v["z"][f] for v in rows.values() if f in v["z"]])) for f in sep["selection"][family]}
            over = sum(x > max(refs) for x in s)
            by_moment = {}
            for k, v in rows.items():
                by_moment.setdefault(k[len(prefix):].split("-")[0], []).append(v["summary"])
            out[family]["ways"][way] = {"summary_median": float(np.median(s)), "summary_min": min(s), "summary_max": max(s),
                                        "over_every_reference": over, "crops": len(s), "z_median": z,
                                        "by_moment": {m: float(np.median(x)) for m, x in by_moment.items()}}
            worst = sorted(kept, key=lambda f: -abs(z[f]))[:3]
            print(f"   {way:7} {np.median(s):5.2f} (median of {len(s)}; {min(s):.2f} to {max(s):.2f}; {over} over every reference)  "
                  + "  ".join(f"{f} {z[f]:+.1f}" for f in worst) + "   | "
                  + "  ".join(f"{f} {z[f]:+.1f}" for f in ("slope", "skewness", "filaments", "length", "anisotropy", "intermittency") if f in z))
    if a.json:
        json.dump(out, open(a.json, "w"), indent=1)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="what", required=True)
    s = sub.add_parser("targets")
    s.add_argument("draw")
    s.add_argument("--engine", help="today's engine at the near views: <dir>/lanes/above-near.png, <dir>/visible/edge-near.png")
    s.add_argument("--pictures")
    s.set_defaults(run=cmd_targets)
    s = sub.add_parser("scores")
    s.add_argument("--separation", default=os.path.join(ROOT, "separation.json"))
    s.add_argument("--json")
    s.set_defaults(run=cmd_scores)
    a = p.parse_args()
    a.run(a)


if __name__ == "__main__":
    main()
