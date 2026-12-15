"""Tracing the arms on the dust layer, shared by picture_layers.py (arms.png, traces.json) and picture_arms.py.
Each galaxy is deprojected with frame.json's inclination and line of nodes about its nucleus (disk coordinates in kpc,
angle counter-clockwise on the picture). NGC 2207's arms are found as logarithmic-spiral-like paths of the highest local
dust contrast (dynamic programming over radius and angle, the pitch kept between 6 and 40 degrees); IC 2163's eyelids,
tail and bridge are starting polylines read from heic2414a, snapped onto the dust ridge. Frame positions are fractions of
heic2414a's width."""
import math

import numpy as np

import picture_common as pc
from picture_common import blur

KPC = pc.FRAME["kpcAcross"]
TURN = math.radians(pc.FRAME["northRightOfVerticalDeg"])
W = pc.OUT_W


def place(west, north, at):
    c, s = math.cos(TURN), math.sin(TURN)
    return at[0] + (c * west + s * north) / KPC, at[1] + (s * west - c * north) / KPC


def sky(x, y, at):
    c, s = math.cos(TURN), math.sin(TURN)
    dx, dy = (np.asarray(x) - at[0]) * KPC, (np.asarray(y) - at[1]) * KPC
    return c * dx + s * dy, s * dx - c * dy


def disk(name):
    d = pc.FRAME["disks"][name]
    om = math.radians(d["lineOfNodesPADeg"])
    return math.radians(d["inclinationDeg"]), np.array([-math.sin(om), math.cos(om)]), np.array([-math.cos(om), -math.sin(om)])


def disk_to_frame(name, r, ang):
    """Disk-plane polar position (kpc, radians counter-clockwise on the picture) to frame fractions."""
    inc, e1, e2 = disk(name)
    xp, yd = r * np.cos(ang), r * np.sin(ang) * math.cos(inc)
    return place(xp * e1[0] + yd * e2[0], xp * e1[1] + yd * e2[1], pc.FRAME["nuclei"][name])


def frame_to_disk(name, x, y):
    """Frame fractions to disk-plane (r in kpc, angle in radians counter-clockwise on the picture)."""
    inc, e1, e2 = disk(name)
    west, north = sky(x, y, pc.FRAME["nuclei"][name])
    xp = west * e1[0] + north * e1[1]
    yp = (west * e2[0] + north * e2[1]) / math.cos(inc)
    return np.hypot(xp, yp), np.arctan2(yp, xp)


def sample_frame(img, x, y):
    """A 512-wide layer at frame fractions."""
    return pc.sample(img, np.asarray(x) * W - 0.5, np.asarray(y) * W - 0.5)[0]


def polar(img, name, rmin, rmax, nr, nt):
    r = np.exp(np.linspace(math.log(rmin), math.log(rmax), nr))
    th = np.linspace(0, 2 * math.pi, nt, endpoint=False)
    R, T = np.meshgrid(r, th, indexing="ij")
    x, y = disk_to_frame(name, R, T)
    return r, th, sample_frame(img, x, y)


def ridge_polar(dust, name, rmin, rmax, nr=120, nt=720):
    """Dust contrast in disk polar coordinates: log dust minus its mean over 30 degrees, in units of the ring's spread."""
    r, th, p = polar(blur(dust, 1.5), name, rmin, rmax, nr, nt)
    log = np.log10(p + 2)
    pad = np.concatenate([log[:, -30:], log, log[:, :30]], axis=1)
    base = np.stack([np.convolve(row, np.ones(61) / 61, "valid") for row in pad])
    z = log - base
    return r, th, z / (z.std(axis=1, keepdims=True) + 1e-3)


def best_path(z, r, sign, pitch=(6, 40), lam=0.05):
    """The path theta(r) with the most contrast, angle moving by `sign` with radius at a pitch within the limits."""
    nr, nt = z.shape
    dl = np.diff(np.log(r))
    cmin, cmax = 1 / math.tan(math.radians(pitch[1])), 1 / math.tan(math.radians(pitch[0]))
    dth = 2 * math.pi / nt
    score, back = z[0].copy(), []
    for i in range(1, nr):
        lo, hi = int(math.floor(cmin * dl[i - 1] / dth)), int(math.ceil(cmax * dl[i - 1] / dth))
        best, arg = np.full(nt, -1e9), np.zeros(nt, dtype=int)
        for step in range(lo, hi + 1):
            cand = np.roll(score, sign * step) - lam * abs(step - 0.5 * (lo + hi))
            better = cand > best
            best, arg = np.where(better, cand, best), np.where(better, step, arg)
        back.append(arg)
        score = best + z[i]
    j = int(np.argmax(score))
    mean = float(score[j] / nr)
    path = [j]
    for i in range(nr - 1, 0, -1):
        j = (j - sign * back[i - 1][j]) % nt
        path.append(j)
    return np.array(path[::-1]), mean


def spiral_arms(dust, name, rmin, rmax, count=3):
    """The arms of a spiral: [(r, unwrapped angle, mean contrast)] and the winding sense (+1 counter-clockwise outward)."""
    r, th, z = ridge_polar(dust, name, rmin, rmax)
    best = None
    for sign in (1, -1):
        zc, found = z.copy(), []
        for _ in range(count):
            path, mean = best_path(zc, r, sign)
            found.append((r, np.unwrap(th[path]), mean))
            for i, j in enumerate(path):
                for dj in range(-25, 26):
                    zc[i, (j + dj) % z.shape[1]] = -1
        total = sum(f[2] for f in found)
        if best is None or total > best[0]:
            best = (total, sign, found)
    return best[2], best[1]


def resample(points, step):
    p = np.asarray(points, dtype=float)
    seg = np.hypot(*np.diff(p, axis=0).T)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.arange(0, s[-1], step)
    return np.stack([np.interp(t, s, p[:, 0]), np.interp(t, s, p[:, 1])], axis=1)


def snap(dust, seed, corridor_px=6.0, step_px=1.0):
    """Move a seed polyline (frame fractions) onto the dust ridge within a corridor; returns the traced points."""
    ridge = blur(dust, 1.5)
    ridge = np.log10(ridge + 2) - np.log10(blur(dust, 8) + 2)
    pts = resample(np.asarray(seed) * W, step_px)
    tang = np.gradient(pts, axis=0)
    tang /= np.linalg.norm(tang, axis=1, keepdims=True) + 1e-9
    normal = np.stack([-tang[:, 1], tang[:, 0]], axis=1)
    offsets = np.arange(-corridor_px, corridor_px + 0.01, 0.5)
    cost = np.stack([pc.sample(ridge, pts[:, 0] + o * normal[:, 0] - 0.5, pts[:, 1] + o * normal[:, 1] - 0.5)[0] for o in offsets], axis=1)
    score, back = cost[0].copy(), []
    for i in range(1, len(pts)):
        low, high = np.concatenate([[-1e9], score[:-1]]), np.concatenate([score[1:], [-1e9]])
        cand = np.stack([low - 0.15, score, high - 0.15])
        arg = np.argmax(cand, axis=0) - 1
        score = cand.max(axis=0) + cost[i]
        back.append(arg)
    j = int(np.argmax(score))
    path = [j]
    for i in range(len(pts) - 1, 0, -1):
        j = int(np.clip(j + back[i - 1][j], 0, len(offsets) - 1))
        path.append(j)
    chosen = offsets[np.array(path[::-1])]
    chosen = np.convolve(np.pad(chosen, 4, mode="edge"), np.ones(9) / 9, "valid")
    out = pts + chosen[:, None] * normal
    return out / W


# Seed polylines read from heic2414a (frame fractions); each is snapped onto the dust ridge within 6 px (0.57 kpc).
SEEDS = {
    "ic2163-north-eyelid": [[0.285, 0.205], [0.31, 0.17], [0.345, 0.15], [0.385, 0.143], [0.425, 0.145], [0.465, 0.158], [0.495, 0.185], [0.505, 0.21]],
    "ic2163-south-eyelid": [[0.30, 0.265], [0.335, 0.283], [0.375, 0.292], [0.42, 0.282], [0.455, 0.258], [0.485, 0.225], [0.505, 0.205]],
    "ic2163-tail-south": [[0.30, 0.265], [0.25, 0.262], [0.20, 0.245], [0.15, 0.22], [0.115, 0.19], [0.095, 0.16], [0.085, 0.135]],
    "ic2163-tail-north": [[0.285, 0.185], [0.25, 0.185], [0.21, 0.18], [0.17, 0.17], [0.13, 0.155], [0.10, 0.14]],
    "bridge": [[0.505, 0.205], [0.53, 0.205], [0.56, 0.195], [0.59, 0.187], [0.625, 0.195]],
}
KINDS = {"ic2163-north-eyelid": "eyelid", "ic2163-south-eyelid": "eyelid", "ic2163-tail-south": "tail edge",
         "ic2163-tail-north": "tail edge", "bridge": "bridge"}


def inside_frame(x, y):
    return (x > 0.0) & (x < 1.0) & (y > 0.0) & (y < pc.ASPECT)


def trim(dust, x, y, floor=0.12, window=15):
    """Indices of the stretch of a trace whose running local contrast (log dust over its 8 px mean) stays above `floor`."""
    ridge = np.log10(blur(dust, 1.5) + 2) - np.log10(blur(dust, 8) + 2)
    run = np.convolve(sample_frame(ridge, x, y), np.ones(window) / window, "same")
    good = np.nonzero(run > floor)[0]
    return (good[0], good[-1] + 1) if len(good) else (0, 0)


def trace_all(dust, ngc_radii=(2.5, 16.0)):
    """{name: {"galaxy", "kind", "points": [[x, y], ...]}} for NGC 2207's arms and IC 2163's eyelids, tail and bridge."""
    out = {}
    arms, sense = spiral_arms(dust, "ngc2207", *ngc_radii)
    for k, (r, ang, mean) in enumerate(arms, 1):
        x, y = disk_to_frame("ngc2207", r, ang)
        keep = inside_frame(x, y)
        x, y = x[keep], y[keep]
        a, b = trim(dust, x, y)
        keep = np.zeros(len(x), dtype=bool)
        keep[a:b] = True
        out[f"ngc2207-arm{k}"] = {"galaxy": "ngc2207", "kind": "spiral arm", "contrast": round(mean, 3),
                                  "windingSense": "counter-clockwise outward" if sense > 0 else "clockwise outward",
                                  "points": np.stack([x[keep], y[keep]], axis=1).round(5).tolist()}
    for name, seed in SEEDS.items():
        pts = snap(dust, seed)
        galaxy = "ic2163" if name.startswith("ic2163") else "between"
        out[name] = {"galaxy": galaxy, "kind": KINDS[name], "points": pts.round(5).tolist()}
    return out
