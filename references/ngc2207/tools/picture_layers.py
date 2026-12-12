#!/usr/bin/env python3
"""The reference pictures of NGC 2207 and IC 2163 laid on heic2414a's frame, as small layers (#555).

    picture_layers.py <pictures dir> [out dir]

<pictures dir> holds heic2414a.jpg, heic2414b.jpg and heic2414c.jpg (not in git). The Hubble half and the Webb half of
heic2414c and heic2414b are registered on heic2414a by a similarity (scale, rotation, shift): the two nuclei give the
first guess, then the correlation of the band-passed pictures against heic2414a's own channels (blue for Hubble,
red for Webb) is climbed. Layers, all 512 x 240 px in heic2414a's frame, 8-bit, linear light, sky removed, the 99.5th
centile of the covered pixels at 255, compact foreground stars and background galaxies masked as photo-match.py does:

    light.png   Hubble's stellar light         dust.png    Webb MIRI's emission (dust and gas)
    blue.png    Hubble's blue excess (clusters) hii.png     star forming knots (fallback of the catalogue, see below)
    arms.png    ridge lines traced from the dust layer by traces()   valid-hubble.png, valid-webb.png  coverage
    registration.json, hii.json, traces.json

Poitras et al. 2026's catalogue of HII regions has no coordinates outside the journal's online table, so hii.png is
the pink and white knots: where MIRI's compact emission coincides with Hubble's blue excess, as a geometric mean.
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

import picture_common as pc
import picture_trace as pt
from picture_common import Similarity, blur, bin_to, luma, pm, read_rgb, save_layer, to_linear, warp

REG_W = 1588
REG_SHRINK = 0.6
MASK_W = 1170
HALF = 2538
# Nuclei in the source pictures' pixels (NGC 2207, IC 2163): the picture heic2414c's halves and heic2414b share a grid.
NUCLEI_SRC = {"hubble": ((1456, 1190), (884, 676)), "webb-c": ((1455, 1191), (884, 676)), "webb-b": ((1455, 1191), (884, 676))}
# Foreground stars inside the galaxies' light, read from heic2414a (frame x, y, radius in kpc).
STARS = [(0.7078, 0.2683, 0.4), (0.4509, 0.1990, 0.4), (0.9427, 0.1870, 0.6), (0.6304, 0.3980, 0.5), (0.9540, 0.4213, 0.8),
         (0.8218, 0.2972, 0.35), (0.7771, 0.2941, 0.35), (0.9074, 0.3186, 0.35), (0.8382, 0.3980, 0.35),
         (0.8634, 0.3860, 0.35), (0.9810, 0.1184, 1.4), (0.1606, 0.0605, 0.6), (0.8054, 0.0340, 0.6), (0.9225, 0.1360, 0.35)]
KNOT_SMALL, KNOT_LARGE = 2.5, 8.0


def bandpass(x):
    return blur(x, 1.5) - blur(x, 6)


def small_source(path, box):
    image = Image.open(path)
    if box:
        image = image.crop(box)
    image = image.convert("RGB")
    f = REG_SHRINK
    small = np.asarray(image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS), dtype=np.float32) / 255
    return small, image.width, image.height


def register(a_rgb, path, box, channel_src, channel_a, nuclei, mark_n, mark_i):
    """Similarity of a source picture on the frame, and its correlation."""
    f = REG_SHRINK
    small, full_w, full_h = small_source(path, box)
    src = bandpass(small[..., channel_src])
    target = bandpass(a_rgb[..., channel_a])
    grid = pc.frame_grid(REG_W)
    nuc_s, ic_s = np.array(nuclei[0]) * f, np.array(nuclei[1]) * f
    na, ia = np.array(mark_n) * REG_W, np.array(mark_i) * REG_W
    va, vs = ia - na, ic_s - nuc_s
    p = [np.linalg.norm(va) / np.linalg.norm(vs), math.atan2(va[1], va[0]) - math.atan2(vs[1], vs[0]), 0.0, 0.0]

    def score(q):
        return ncc_reduced(q, src, target, nuc_s, na, grid)

    best = score(p)
    steps = [0.01, 0.01, 3.0, 3.0]
    while steps[2] >= 0.05:
        improved = False
        for i in range(4):
            for sign in (1, -1):
                q = list(p)
                q[i] += sign * steps[i]
                v = score(q)
                if v > best + 1e-6:
                    p, best, improved = q, v, True
        if not improved:
            steps = [s / 2 for s in steps]
    sim = Similarity(p[0] * f / REG_W, p[1], np.array(nuclei[0], dtype=float), (na + np.array(p[2:])) / REG_W)
    return sim, best, full_w, full_h


def ncc_reduced(q, src, target, nuc_s, na, grid):
    """Correlation for the parameters (scale, rotation, shift) of the reduced source, in frame pixels at REG_W."""
    s, th, tx, ty = q
    c, sn = math.cos(th), math.sin(th)
    u, v = grid
    dx, dy = u - (na[0] + tx), v - (na[1] + ty)
    x = (c * dx + sn * dy) / s + nuc_s[0]
    y = (-sn * dx + c * dy) / s + nuc_s[1]
    w, inside = pc.sample(src, x, y)
    m = inside & (np.abs(w) > 0)
    if m.sum() < 1000:
        return -1.0
    a, b = w[m] - w[m].mean(), target[m] - target[m].mean()
    return float((a * b).sum() / math.sqrt((a * a).sum() * (b * b).sum()))


def residuals(sim, src_path, box, channel_src, channel_a, a_rgb, marks):
    """Local shifts between the registered source and the frame: in 8 x 4 tiles and at the two nuclei, in kpc."""
    f = REG_SHRINK
    small, _, _ = small_source(src_path, box)
    w, inside = warp(bandpass(small[..., channel_src]), sim, f, REG_W)
    t = bandpass(a_rgb[..., channel_a])
    h = w.shape[0]
    kpc = pc.FRAME["kpcAcross"] / REG_W

    def shift_at(cx, cy, half):
        x0, x1, y0, y1 = int(cx - half), int(cx + half), int(cy - half), int(cy + half)
        x0, y0 = max(x0, 12), max(y0, 12)
        x1, y1 = min(x1, REG_W - 12), min(y1, h - 12)
        if x1 - x0 < 40 or y1 - y0 < 40 or not inside[y0:y1, x0:x1].all() or (np.abs(w[y0:y1, x0:x1]) > 0).mean() < 0.95:
            return None
        ref = t[y0:y1, x0:x1]
        if ref.std() < 0.004:
            return None
        grid = np.full((17, 17), -1.0)
        for dy in range(-8, 9):
            for dx in range(-8, 9):
                a = w[y0 + dy: y1 + dy, x0 + dx: x1 + dx]
                grid[dy + 8, dx + 8] = np.corrcoef(a.ravel(), ref.ravel())[0, 1]
        j, i = np.unravel_index(np.argmax(grid), grid.shape)
        if 0 < i < 16 and 0 < j < 16:
            di = 0.5 * (grid[j, i - 1] - grid[j, i + 1]) / (grid[j, i - 1] - 2 * grid[j, i] + grid[j, i + 1])
            dj = 0.5 * (grid[j - 1, i] - grid[j + 1, i]) / (grid[j - 1, i] - 2 * grid[j, i] + grid[j + 1, i])
        else:
            di = dj = 0.0
        return (i - 8 + di) * kpc, (j - 8 + dj) * kpc

    tiles = []
    for ty in range(4):
        for tx in range(8):
            r = shift_at((tx + 0.5) * REG_W / 8, (ty + 0.5) * h / 4, REG_W / 16)
            if r:
                tiles.append(r)
    nuclei = {}
    for name, (mx, my) in marks.items():
        r = shift_at(mx * REG_W, my * REG_W, 60)
        nuclei[name] = None if r is None else round(math.hypot(*r), 4)
    mags = [math.hypot(*r) for r in tiles]
    mean = np.mean(tiles, axis=0) if tiles else (0, 0)
    return {"tiles": len(tiles), "tileRmsKpc": round(float(np.sqrt(np.mean(np.square(mags)))), 4) if mags else None,
            "tileMaxKpc": round(float(max(mags)), 4) if mags else None,
            "tileMeanShiftKpc": [round(float(mean[0]), 4), round(float(mean[1]), 4)], "nucleiShiftKpc": nuclei}


def prepare(path, box, sim, name):
    """A source at the mask scale: linear rgb, the compact-source mask, the coverage."""
    image = Image.open(path)
    if box:
        image = image.crop(box)
    image = image.convert("RGB")
    shrink = MASK_W / image.width
    small = np.asarray(image.resize((MASK_W, round(image.height * shrink)), Image.LANCZOS), dtype=np.float32) / 255
    covered = small.max(axis=2) > 0
    covered = blur(covered.astype(np.float32), 2) > 0.5
    covered = blur(covered.astype(np.float32), 3) > 0.999
    rgb = to_linear(small)
    y = luma(rgb)
    sky, _ = pm.sky_level(y[covered][:: max(covered.sum() // 200000, 1)])
    y = np.where(covered, y, sky)
    mask, _ = pm.compact_mask(y)
    return {"rgb": rgb, "y": y, "mask": mask & covered, "covered": covered, "shrink": shrink, "sim": sim, "sky": sky}


def to_frame(src, array, keep=None):
    """A source-scale array on the 2048-wide frame, averaged over the unmasked pixels; (value, keep share, covered)."""
    grid = pc.frame_grid(pc.FRAME_WORK)
    k = (~src["mask"]).astype(np.float32) if keep is None else keep
    covered = src["covered"].astype(np.float32)
    num, inside = warp(array * k * covered, src["sim"], src["shrink"], pc.FRAME_WORK, grid)
    den, _ = warp(k * covered, src["sim"], src["shrink"], pc.FRAME_WORK, grid)
    cov, _ = warp(covered, src["sim"], src["shrink"], pc.FRAME_WORK, grid)
    return num * inside, den * inside, (cov > 0.5) & inside


def star_keep():
    u, v = pc.frame_grid(pc.FRAME_WORK)
    keep = np.ones(u.shape, dtype=bool)
    for x, y, r in STARS:
        rpx = r / pc.FRAME["kpcAcross"] * pc.FRAME_WORK
        keep &= (u - x * pc.FRAME_WORK) ** 2 + (v - y * pc.FRAME_WORK) ** 2 > rpx ** 2
    return keep


def bins(num, den, cov, stars, width=pc.OUT_W, height=pc.OUT_H):
    """Mask-aware block means; bins with under 40 % of unmasked light are filled from their neighbours."""
    good = (den > 0.5) & stars & cov
    value = np.where(good, num / np.maximum(den, 1e-9), 0).astype(np.float32)
    share = bin_to(good.astype(np.float32), width, height)
    out = bin_to(value, width, height) / np.maximum(share, 1e-6)
    covered = bin_to(cov.astype(np.float32), width, height) > 0.5
    hole = (share < 0.4) & covered
    known = ~hole
    out = np.where(known, out, 0)
    for _ in range(40):
        if not hole.any():
            break
        w = known.astype(np.float32)
        pad = np.pad(out * w, 1)
        pw = np.pad(w, 1)
        nsum = sum(pad[1 + dy: 1 + dy + out.shape[0], 1 + dx: 1 + dx + out.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1))
        nw = sum(pw[1 + dy: 1 + dy + out.shape[0], 1 + dx: 1 + dx + out.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1))
        fill = hole & (nw > 0)
        out = np.where(fill, nsum / np.maximum(nw, 1e-9), out)
        known = known | fill
        hole = hole & ~fill
    return out * covered, covered


def finish(light, covered):
    """Sky removed, clipped at 0, the covered pixels' 99.5th centile at 255."""
    sky, _ = pm.sky_level(light[covered])
    light = np.where(covered, np.maximum(light - sky, 0), 0)
    top = np.percentile(light[covered], 99.5)
    return light / top * 255, float(sky), float(top)


def knots(web, blue, covered):
    """Compact emission seen by both telescopes: geometric mean of Webb's and Hubble's knots, normalised."""
    def knot(x, s1, s2):
        return np.maximum(blur(x, s1) - blur(x, s2), 0)

    kw = knot(web, KNOT_SMALL, KNOT_LARGE)
    kb = blur(blue, KNOT_SMALL)
    kw /= np.percentile(kw[covered], 99.5) + 1e-9
    kb /= np.percentile(kb[covered], 99.5) + 1e-9
    return np.sqrt(np.clip(kw, 0, 1) * np.clip(kb, 0, 1))


def peaks(h, covered, floor=0.2, spacing=3):
    peaks_ = []
    m = np.pad(h, 1)
    local = np.ones_like(h, dtype=bool)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dy or dx:
                local &= h >= m[1 + dy: 1 + dy + h.shape[0], 1 + dx: 1 + dx + h.shape[1]]
    ys, xs = np.nonzero(local & (h > floor) & covered)
    order = np.argsort(-h[ys, xs])
    taken = []
    for i in order:
        y, x = ys[i], xs[i]
        if all((x - a) ** 2 + (y - b) ** 2 > spacing ** 2 for a, b in taken):
            taken.append((x, y))
            peaks_.append((x, y, float(h[y, x])))
    return peaks_


def main(argv):
    if not argv:
        sys.exit(__doc__)
    pictures = argv[0]
    out = argv[1] if len(argv) > 1 else pc.PICTURE
    os.makedirs(out, exist_ok=True)
    a_rgb = read_rgb(os.path.join(pictures, "heic2414a.jpg"), REG_W)[: int(REG_W * pc.ASPECT)]
    marks = {k: v for k, v in pc.FRAME["nuclei"].items()}
    mn, mi = marks["ngc2207"], marks["ic2163"]
    c_path, b_path = os.path.join(pictures, "heic2414c.jpg"), os.path.join(pictures, "heic2414b.jpg")
    c_h = Image.open(c_path).height
    sources = {
        "hubble": (c_path, (0, 0, HALF, c_h), 2, 2),
        "webb-c": (c_path, (HALF, 0, 2 * HALF, c_h), 0, 0),
        "webb-b": (b_path, None, 0, 0),
    }
    sims, report = {}, {}
    for name, (path, box, cs, ca) in sources.items():
        sim, score, w, h = register(a_rgb, path, box, cs, ca, NUCLEI_SRC[name], mn, mi)
        res = residuals(sim, path, box, cs, ca, a_rgb, marks)
        sims[name] = sim
        kpc_px = sim.k * pc.FRAME["kpcAcross"]
        report[name] = {"source": os.path.basename(path), "box": box, "size": [w, h], "correlation": round(score, 4),
                        "transform": sim.as_dict(), "pcPerSourcePixel": round(kpc_px * 1000, 3),
                        "arcsecPerSourcePixel": round(kpc_px / 0.170, 4), "residual": res}
        print(name, "correlation", round(score, 3), "residual", res["tileRmsKpc"], "kpc", res["nucleiShiftKpc"])

    hub = prepare(c_path, sources["hubble"][1], sims["hubble"], "hubble")
    web = prepare(b_path, None, sims["webb-b"], "webb")
    stars = star_keep()
    layers, info = {}, {}

    num, den, cov_h = to_frame(hub, hub["y"])
    light, cov_light = bins(num, den, cov_h, stars)
    layers["light"], sky, top = finish(light, cov_light)
    info["light"] = {"skyLinear": sky, "p995Linear": top}

    num_w, den_w, cov_w = to_frame(web, web["y"])
    dust, cov_dust = bins(num_w, den_w, cov_w, stars)
    layers["dust"], sky, top = finish(dust, cov_dust)
    info["dust"] = {"skyLinear": sky, "p995Linear": top}

    ratio = blur(hub["rgb"][..., 2] * ~hub["mask"], 20) / np.maximum(blur(hub["rgb"][..., 0] * ~hub["mask"], 20), 1e-6)
    excess = np.maximum(hub["rgb"][..., 2] - ratio * hub["rgb"][..., 0], 0)
    num, den, _ = to_frame(hub, excess)
    blue, _ = bins(num, den, cov_h, stars)
    blue_full = np.where((den > 0.5) & stars, num / np.maximum(den, 1e-9), 0)
    layers["blue"], sky, top = finish(blue, cov_light)
    info["blue"] = {"skyLinear": sky, "p995Linear": top}

    web_img = np.where(den_w > 0.5, num_w / np.maximum(den_w, 1e-9), 0)
    both = cov_h & cov_w
    n2 = lambda x: bin_to(x, 1024, 480)
    covered2 = n2(both.astype(np.float32)) > 0.5
    h = knots(n2(web_img), n2(blue_full), covered2)
    h512 = h.reshape(240, 2, 512, 2).mean(axis=(1, 3))
    layers["hii"] = np.where(h512 > 0.1, h512, 0) * 255
    pk = peaks(h, covered2)

    traces = pt.trace_all(layers["dust"])
    arms = Image.new("L", (pc.OUT_W, pc.OUT_H), 0)
    draw = ImageDraw.Draw(arms)
    for t in traces.values():
        draw.line([(x * pc.OUT_W - 0.5, y * pc.OUT_W - 0.5) for x, y in t["points"]], fill=255, width=1)
    line = blur(np.asarray(arms, dtype=np.float32), 1.0)
    layers["arms"] = line / line.max() * 255
    json.dump(traces, open(os.path.join(out, "traces.json"), "w"), separators=(",", ":"))

    for name, array in layers.items():
        save_layer(array, os.path.join(out, name + ".png"))
    for name, cov in (("hubble", cov_h), ("webb", cov_w)):
        save_layer(255 * (bin_to(cov.astype(np.float32)) > 0.5), os.path.join(out, f"valid-{name}.png"))
    kpc = pc.FRAME["kpcAcross"]
    hii = [{"x": round((x + 0.5) / 1024, 5), "y": round((y + 0.5) / 1024, 5), "strength": round(s, 3)} for x, y, s in pk]
    json.dump({"source": "fallback: MIRI compact emission coinciding with Hubble blue excess (catalogue of Poitras et al. 2026 not available with coordinates)",
               "count": len(hii), "regions": hii}, open(os.path.join(out, "hii.json"), "w"), indent=1)
    json.dump({"frame": "heic2414a", "layerSize": [pc.OUT_W, pc.OUT_H], "kpcPerLayerPixel": kpc / pc.OUT_W,
               "registration": report, "layers": info,
               "starsMasked": STARS, "maskBodyShare": pm.BODY_SHARE}, open(os.path.join(out, "registration.json"), "w"), indent=1)
    print("hii knots", len(hii))


if __name__ == "__main__":
    main(sys.argv[1:])
