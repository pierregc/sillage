#!/usr/bin/env python3
"""frame_judge.py <still>... [--picture heic2414a.jpg] [--out rows.json] [--csv rows.csv] [--weights FILE] [--quiet]
frame_judge.py --targets heic2414a.jpg     writes picture/frame-targets.json, the picture's own figures
frame_judge.py --check heic2414a.jpg [first-film-frame.png]   the judge held against cases where the answer is known

A judge of the frame (#561). A still drawn at the frozen moment from Earth's view, at the picture's framing
(any size, 6353:2983), is measured the way the picture is, and each figure is set against the picture's. Where
judge.py reads the take and says whether the shapes are the picture's, this one reads pixels and says whether the
look is: colours, brightness, the arms' width, the fine detail, the blue knots and the red veins.

Both sides are read at 1920 px wide (25.5 pc a pixel), linear light and OKLab. Six parts, each 0 to 1:

  zones    the mean colour of each mask of picture/zones.png (cores, eye, the arm across IC 2163, the arms' red, the
           blue clusters, the inter-arm, the body's faint light, the sky): OKLab distance to the picture's
  palette  where the frame's pixels sit in OKLab, wherever they are on the frame: the overlap of the two histograms
           (so much dark, so much red at this brightness, so much blue), which does not ask the arms to be in place
  light    the photo ruler's lit, L50, L99 and saturated, and each galaxy's radial profile of L
  arms     NGC 2207's rings at 5, 7, 9 and 11 kpc in its plane: the arm to inter-arm contrast along each ring and
           the share of the ring the arms take, hence their width across
  detail   the power of the detail from 50 pc to 2 kpc inside the bodies, in luminance and in the two colour axes,
           over the local light: a look that is too smooth, too grainy or of one colour loses
  knots    the blue knots (how many, how large, what share of the lit frame) and the red veins (their thickness
           and share)

numpy and Pillow only. The picture's side is kept in picture/frame-targets.json so a still is judged without the
picture's file; --picture measures it again."""
import argparse
import csv
import json
import math
import os
import sys

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import picture_common as pc  # noqa: E402

RULER = pc.load_script("photo-ruler")
blur, oklab = RULER.blur, RULER.oklab
TARGETS = os.path.join(pc.PICTURE, "frame-targets.json")
W = 1920
H = round(W * pc.ASPECT)
PPK = W / pc.FRAME["kpcAcross"]  # pixels a kiloparsec
PC = 1000 / PPK  # parsecs a pixel
# Foreground stars inside the galaxies' light (picture_layers.py's list): left out of both sides.
STARS = [(0.7078, 0.2683, 0.4), (0.4509, 0.1990, 0.4), (0.9427, 0.1870, 0.6), (0.6304, 0.3980, 0.5), (0.9540, 0.4213, 0.8),
         (0.8218, 0.2972, 0.35), (0.7771, 0.2941, 0.35), (0.9074, 0.3186, 0.35), (0.8382, 0.3980, 0.35),
         (0.8634, 0.3860, 0.35), (0.9810, 0.1184, 1.4), (0.1606, 0.0605, 0.6), (0.8054, 0.0340, 0.6), (0.9225, 0.1360, 0.35)]
ZONES = ["body light", "core NGC 2207", "core IC 2163", "blue clusters", "arm of NGC 2207 across IC 2163",
         "eye of IC 2163", "arms red", "dark inter-arm", "sky"]
WEIGHTS = {"zones": 0.15, "palette": 0.10, "light": 0.10, "arms": 0.20, "detail": 0.35, "knots": 0.10}
RINGS = (5.0, 7.0, 9.0, 11.0)
DETAIL_SIGMAS = (1, 2, 4, 8, 16, 32)  # px at 1920: 25 pc to 0.8 kpc of sigma, 60 pc to 1.9 kpc across
LIT = 0.10  # OKLab L above the sky, the ruler's


# ---------------------------------------------------------------- reading

def read(path):
    """A picture or a still as sRGB floats at W x H; a frame of another shape is cut to the picture's about its centre."""
    im = Image.open(path).convert("RGB")
    w, h = im.size
    want = w * pc.ASPECT
    if abs(h - want) > 2:
        if h > want:
            top = int((h - want) / 2); im = im.crop((0, top, w, top + int(round(want))))
        else:
            wide = h / pc.ASPECT; left = int((w - wide) / 2); im = im.crop((left, 0, left + int(round(wide)), h))
    if im.size != (W, H):
        im = im.resize((W, H), Image.LANCZOS)
    return np.asarray(im, dtype=np.float64) / 255.0


def grids():
    y, x = np.mgrid[0:H, 0:W]
    return x.astype(np.float64), y.astype(np.float64)


def fixed_masks():
    """The zones of picture/zones.png at W x H, and the pixels kept (off the foreground stars)."""
    z = Image.open(os.path.join(pc.PICTURE, "zones.png"))
    z = np.asarray(z.resize((W, H), Image.NEAREST))
    if z.ndim == 3:
        z = z[..., 0]
    levels = np.unique(z)
    if len(levels) == len(ZONES) and levels.max() > len(ZONES):  # grey levels spread over 0..255
        z = np.searchsorted(levels, z)
    x, y = grids()
    keep = np.ones((H, W), bool)
    for fx, fy, r in STARS:
        keep &= (x - fx * W) ** 2 + (y - fy * W) ** 2 > (r * PPK) ** 2
    return z, keep


def sky_direction(pa_deg):
    """The unit step on the frame (x right, y down) towards a position angle, north 11.9 degrees right of up, east left."""
    t = math.radians(pc.FRAME["northRightOfVerticalDeg"]); s, c = math.sin(t), math.cos(t)
    north, east = np.array([s, -c]), np.array([-c, -s])
    a = math.radians(pa_deg)
    return math.cos(a) * north + math.sin(a) * east


# ---------------------------------------------------------------- the measures, the same on both sides

def measure(rgb):
    lin = RULER.srgb_to_linear(rgb)
    lab = oklab(lin)
    L, A, B = lab[..., 0], lab[..., 1], lab[..., 2]
    Y = lin @ np.array([0.2126, 0.7152, 0.0722])
    zones, keep = fixed_masks()
    sky_L = float(np.percentile(blur(L, 8)[::4, ::4], 5))
    lit = (L > sky_L + LIT) & keep
    out = {"sky": round(sky_L, 4)}

    # zones: mean colour in linear light, as OKLab
    zs = {}
    for i, name in enumerate(ZONES):
        m = (zones == i) & keep
        mean = lin[m].mean(axis=0)
        zs[name] = {"rgb": [round(float(v), 4) for v in mean], "lab": [round(float(v), 4) for v in oklab(mean[None, :])[0]]}
    out["zones"] = zs

    # palette: histogram of the frame's pixels in OKLab, smoothed, the stars' discs left out
    hist, _ = np.histogramdd(np.stack([L[keep], A[keep], B[keep]], axis=1),
                             bins=(12, 16, 16), range=((0, 1), (-0.12, 0.28), (-0.2, 0.2)))
    for axis in range(3):
        k = np.array([0.25, 0.5, 0.25])
        hist = np.apply_along_axis(lambda v: np.convolve(v, k, mode="same"), axis, hist)
    out["palette"] = (hist / hist.sum()).round(6).tolist()
    n_lit = max(int(lit.sum()), 1)
    chroma = np.hypot(A, B)
    hue = np.degrees(np.arctan2(B, A))
    red = lit & (chroma > 0.06) & (hue > -15) & (hue < 50)
    yellow = lit & (chroma > 0.05) & (hue >= 50) & (hue < 110)
    blue = lit & (B < -0.015) & (A < 0.06)
    pink = lit & (chroma > 0.03) & (hue <= -15) & (hue > -75) & ~blue
    out["classes"] = {"lit": round(float(lit.mean()), 4), "red": round(float(red.sum() / n_lit), 4),
                      "yellow": round(float(yellow.sum() / n_lit), 4), "blue": round(float(blue.sum() / n_lit), 4),
                      "pink": round(float(pink.sum() / n_lit), 4),
                      "pale": round(float((lit & ~red & ~yellow & ~blue & ~pink).sum() / n_lit), 4)}

    # light: the ruler at 960 px, and each galaxy's radial profile of L on the sky
    small = np.asarray(Image.fromarray((rgb * 255).astype(np.uint8)).resize((960, round(960 * pc.ASPECT)), Image.LANCZOS),
                       dtype=np.float64) / 255.0
    ruler, _ = RULER.measure(small)
    out["ruler"] = {k: ruler.get(k) for k in ("lit", "L50", "L99", "saturated", "grain")}
    x, y = grids()
    prof = {}
    centres = {k: (v[0] * W, v[1] * W) for k, v in pc.FRAME["nuclei"].items()}
    for name, (cx, cy) in centres.items():
        other = [c for n, c in centres.items() if n != name][0]
        r = np.hypot(x - cx, y - cy) / PPK
        mine = keep & (np.hypot(x - other[0], y - other[1]) > np.hypot(x - cx, y - cy))
        edges = np.arange(0, 12.5, 0.5)
        idx = np.digitize(r[mine], edges) - 1
        vals = L[mine]
        prof[name] = [round(float(np.median(vals[idx == k])), 4) if (idx == k).any() else None for k in range(len(edges) - 1)]
    out["profiles"] = prof

    # arms: NGC 2207's rings in its plane
    disk = pc.FRAME["disks"]["ngc2207"]
    major, minor = sky_direction(disk["lineOfNodesPADeg"]), sky_direction(disk["lineOfNodesPADeg"] + 90)
    cosi = math.cos(math.radians(disk["inclinationDeg"]))
    cx, cy = centres["ngc2207"]; ix, iy = centres["ic2163"]
    Ys = blur(Y, 0.1 * PPK)
    rings = {}
    for r_kpc in RINGS:
        phi = np.linspace(0, 2 * math.pi, 720, endpoint=False)
        px = cx + r_kpc * PPK * (np.cos(phi) * major[0] + np.sin(phi) * cosi * minor[0])
        py = cy + r_kpc * PPK * (np.cos(phi) * major[1] + np.sin(phi) * cosi * minor[1])
        inside = (px >= 0) & (px < W - 1) & (py >= 0) & (py < H - 1) & (np.hypot(px - ix, py - iy) > 5 * PPK)
        if inside.mean() < 0.6:
            continue
        v, _ = pc.sample(Ys, px[inside], py[inside])
        lo, hi = np.percentile(v, 15), np.percentile(v, 90)
        duty = float(np.mean(v > (lo + hi) / 2))
        rings[str(r_kpc)] = {"contrast": round(float(math.log(max(hi, 1e-5) / max(lo, 1e-5))), 3), "duty": round(duty, 3),
                             "widthKpc": round(duty * 2 * math.pi * r_kpc * math.sin(math.radians(16)) / 2, 2)}
    out["rings"] = rings

    # detail: band-passed light and colour over the local light, inside the picture's bodies
    body = (zones != ZONES.index("sky")) & keep
    local = np.maximum(blur(Y, 80), 2e-3)
    det = {}
    for name, field, norm in (("Y", Y, local), ("a", A, None), ("b", B, None)):
        prev = blur(field, DETAIL_SIGMAS[0] / 2)
        powers = []
        for s in DETAIL_SIGMAS:
            nxt = blur(field, float(s))
            d = prev - nxt
            if norm is not None:
                d = d / norm
            powers.append(round(float(np.sqrt(np.mean(d[body] ** 2))), 5))
            prev = nxt
        det[name] = powers
    out["detail"] = det

    # knots and veins
    blueness = np.where(blue, -B * L, 0.0)
    bs = blur(blueness, 1.2)
    core = bs[1:-1, 1:-1]
    peak = np.ones_like(core, bool)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dx or dy:
                peak &= core >= bs[1 + dy:H - 1 + dy, 1 + dx:W - 1 + dx]
    peak &= core > 0.004
    n_knots = int(peak.sum())
    out["knots"] = {"count": n_knots, "share": out["classes"]["blue"],
                    "sizePc": round(float(2 * math.sqrt(blue.sum() / max(n_knots, 1) / math.pi) * PC), 1) if n_knots else 0.0}
    vein = red & (L > sky_L + 0.2)
    edge = vein & ~(np.roll(vein, 1, 0) & np.roll(vein, -1, 0) & np.roll(vein, 1, 1) & np.roll(vein, -1, 1))
    out["veins"] = {"share": round(float(vein.sum() / n_lit), 4),
                    "thicknessPc": round(float(2 * vein.sum() / max(edge.sum(), 1) * PC), 1)}
    return out


# ---------------------------------------------------------------- the scores

def close(a, b, tol):
    return math.exp(-abs(a - b) / tol)


def ratio(a, b, tol):
    if a <= 0 or b <= 0:
        return 1.0 if a == b else 0.0
    return math.exp(-abs(math.log(a / b)) / tol)


def compare(t, p):
    """The still's figures (t) against the picture's (p): the six parts, their pieces, and what to read first."""
    parts, pieces = {}, {}
    z = {n: math.exp(-float(np.linalg.norm(np.array(t["zones"][n]["lab"]) - np.array(p["zones"][n]["lab"]))) / 0.10)
         for n in ZONES}
    pieces["zones"] = {k: round(v, 3) for k, v in z.items()}
    parts["zones"] = float(np.mean(list(z.values())))

    ht, hp = np.array(t["palette"]), np.array(p["palette"])
    parts["palette"] = float(np.minimum(ht, hp).sum())
    pieces["palette"] = {k: [t["classes"][k], p["classes"][k]] for k in p["classes"]}

    rt, rp = t["ruler"], p["ruler"]
    ruler = {"lit": close(rt["lit"], rp["lit"], 0.15)}
    for k, tol in (("L50", 0.10), ("L99", 0.08), ("saturated", 0.20)):
        ruler[k] = close(rt[k], rp[k], tol) if rt.get(k) is not None else 0.0
    prof = {}
    for name in p["profiles"]:
        gaps = [abs(a - b) for a, b in zip(t["profiles"][name], p["profiles"][name]) if a is not None and b is not None]
        prof[name] = math.exp(-float(np.mean(gaps)) / 0.08)
    pieces["light"] = {**{k: round(v, 3) for k, v in ruler.items()}, **{"profile " + k: round(v, 3) for k, v in prof.items()}}
    parts["light"] = 0.5 * float(np.mean(list(ruler.values()))) + 0.5 * float(np.mean(list(prof.values())))

    rings = {}
    for r, pr in p["rings"].items():
        tr = t["rings"].get(r)
        rings[r] = 0.0 if tr is None else 0.5 * close(tr["contrast"], pr["contrast"], 0.6) + 0.5 * ratio(tr["duty"], pr["duty"], 0.4)
    pieces["arms"] = {r: round(v, 3) for r, v in rings.items()}
    parts["arms"] = float(np.mean(list(rings.values()))) if rings else 0.0

    det = {}
    for name in ("Y", "a", "b"):
        det[name] = float(np.mean([ratio(a, b, 0.6) for a, b in zip(t["detail"][name], p["detail"][name])]))
    pieces["detail"] = {k: round(v, 3) for k, v in det.items()}
    parts["detail"] = 0.5 * det["Y"] + 0.25 * det["a"] + 0.25 * det["b"]

    kt, kp, vt, vp = t["knots"], p["knots"], t["veins"], p["veins"]
    kn = {"count": ratio(kt["count"], kp["count"], 0.8), "size": ratio(kt["sizePc"], kp["sizePc"], 0.5),
          "blue share": ratio(kt["share"], kp["share"], 0.8), "vein thickness": ratio(vt["thicknessPc"], vp["thicknessPc"], 0.5),
          "vein share": ratio(vt["share"], vp["share"], 0.6)}
    pieces["knots"] = {k: round(v, 3) for k, v in kn.items()}
    parts["knots"] = float(np.mean(list(kn.values())))
    return parts, pieces


def total(parts, weights):
    return sum(weights[k] * parts[k] for k in weights) / sum(weights.values())


def load_targets(picture=None):
    if picture:
        return measure(read(picture))
    return json.load(open(TARGETS))


def judge(path, targets, weights=WEIGHTS):
    t = measure(read(path))
    parts, pieces = compare(t, targets)
    return {"still": path, "total": round(total(parts, weights), 4), "parts": {k: round(v, 4) for k, v in parts.items()},
            "pieces": pieces, "figures": {k: v for k, v in t.items() if k != "palette"}}


def line(row):
    p = row["parts"]
    return (f"{row['total']:.3f}  zones {p['zones']:.2f}  palette {p['palette']:.2f}  light {p['light']:.2f}  "
            f"arms {p['arms']:.2f}  detail {p['detail']:.2f}  knots {p['knots']:.2f}  {os.path.basename(row['still'])}")


def report(row, targets):
    f, lines = row["figures"], [line(row)]
    lines.append("  zones (OKLab L a b, still / picture)")
    for n in ZONES:
        a, b = f["zones"][n]["lab"], targets["zones"][n]["lab"]
        lines.append(f"    {n:32s} {a[0]:.2f} {a[1]:+.3f} {a[2]:+.3f} / {b[0]:.2f} {b[1]:+.3f} {b[2]:+.3f}   {row['pieces']['zones'][n]:.2f}")
    c, cp = f["classes"], targets["classes"]
    lines.append("  lit pixels   " + "  ".join(f"{k} {c[k]:.3f}/{cp[k]:.3f}" for k in cp))
    r, rp = f["ruler"], targets["ruler"]
    lines.append("  ruler        " + "  ".join(f"{k} {r[k]}/{rp[k]}" for k in rp))
    lines.append("  rings        " + "  ".join(
        f"{k} kpc: contrast {v['contrast']:.2f}/{targets['rings'][k]['contrast']:.2f} width {v['widthKpc']:.1f}/{targets['rings'][k]['widthKpc']:.1f}"
        for k, v in f["rings"].items() if k in targets["rings"]))
    for n in ("Y", "a", "b"):
        lines.append(f"  detail {n}     " + "  ".join(f"{a / b:.2f}" for a, b in zip(f["detail"][n], targets["detail"][n]))
                     + "   (still over picture, 60 pc to 1.9 kpc)")
    k, kp, v, vp = f["knots"], targets["knots"], f["veins"], targets["veins"]
    lines.append(f"  blue knots   {k['count']}/{kp['count']}, {k['sizePc']:.0f}/{kp['sizePc']:.0f} pc   "
                 f"red veins {v['thicknessPc']:.0f}/{vp['thicknessPc']:.0f} pc thick, share {v['share']:.3f}/{vp['share']:.3f}")
    return "\n".join(lines)


# ---------------------------------------------------------------- the check

def check(picture, film=None):
    """The picture against itself and against itself spoiled, each way a look can be wrong; the first film's frame."""
    rgb = read(picture)
    targets = measure(rgb)
    rng = np.random.default_rng(1)

    def scored(img):
        parts, _ = compare(measure(np.clip(img, 0, 1)), targets)
        return total(parts, WEIGHTS), parts

    small = Image.fromarray((rgb * 255).astype(np.uint8)).resize((1280, round(1280 * pc.ASPECT)), Image.LANCZOS)
    back = np.asarray(small.resize((W, H), Image.LANCZOS), dtype=np.float64) / 255
    grey = rgb.mean(axis=2, keepdims=True)
    lin = RULER.srgb_to_linear(rgb)
    to_srgb = lambda v: np.where(v <= 0.0031308, v * 12.92, 1.055 * np.clip(v, 0, None) ** (1 / 2.4) - 0.055)
    soft = np.stack([blur(rgb[..., k], 8.0) for k in range(3)], axis=2)
    cases = [
        ("the picture itself", rgb, lambda s: s > 0.999),
        ("resized to 1280 px and back, noise of 1 %", back + rng.normal(0, 0.01, rgb.shape), lambda s: s > 0.85),
        ("half the saturation", 0.5 * rgb + 0.5 * grey, lambda s: s < 0.85),
        ("no colour", np.repeat(grey, 3, axis=2), lambda s: s < 0.7),
        ("one stop brighter", to_srgb(lin * 2), lambda s: s < 0.9),
        ("one stop darker", to_srgb(lin / 2), lambda s: s < 0.9),
        ("blurred at 200 pc", soft, lambda s: s < 0.8),
        ("red and blue swapped", rgb[..., ::-1], lambda s: s < 0.6),
        ("mirrored left to right", rgb[:, ::-1], lambda s: s < 0.95),
    ]
    ok = True
    print(f"{'case':44s} total  zones palette light  arms detail knots")
    for name, img, want in cases:
        s, p = scored(img)
        good = want(s); ok &= bool(good)
        print(f"{name:44s} {s:.3f}  {p['zones']:.2f}   {p['palette']:.2f}   {p['light']:.2f}  {p['arms']:.2f}  {p['detail']:.2f}  {p['knots']:.2f}"
              + ("" if good else "   <- unexpected"))
    if film:
        s, p = scored(read(film))
        print(f"{'the first film frame, the bar to beat':44s} {s:.3f}  {p['zones']:.2f}   {p['palette']:.2f}   {p['light']:.2f}  {p['arms']:.2f}  {p['detail']:.2f}  {p['knots']:.2f}")
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("stills", nargs="*")
    ap.add_argument("--picture"); ap.add_argument("--targets"); ap.add_argument("--check", nargs="+")
    ap.add_argument("--out"); ap.add_argument("--csv"); ap.add_argument("--weights"); ap.add_argument("--quiet", action="store_true")
    a = ap.parse_args()
    if a.check:
        sys.exit(0 if check(*a.check[:2]) else 1)
    if a.targets:
        t = measure(read(a.targets))
        with open(TARGETS, "w") as f:
            json.dump(t, f, separators=(",", ":")); f.write("\n")
        print("wrote", TARGETS)
        return
    weights = json.load(open(a.weights)) if a.weights else WEIGHTS
    targets = load_targets(a.picture)
    rows = []
    for s in a.stills:
        row = judge(s, targets, weights)
        rows.append(row)
        print(line(row) if a.quiet else report(row, targets))
    if a.out:
        json.dump(rows, open(a.out, "w"), indent=1)
    if a.csv:
        with open(a.csv, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["still", "total"] + list(WEIGHTS))
            for r in rows:
                w.writerow([r["still"], r["total"]] + [r["parts"][k] for k in WEIGHTS])


if __name__ == "__main__":
    main()
