#!/usr/bin/env python3
"""measures.py [--only ID,ID] [--json OUT] [--maps DIR]: figures that tell real dust from a procedural one (#579).

Every target of targets.json is a rectangle cut from a picture (turned so that a lane lies along it), reduced by
its `bin`, and read as a map of dust F, the logarithm of a column:

  absorb  the dust dims the light: tau = ln(I0 / I) on linear luminance (display values decoded with gamma 2.2),
          I0 an upper envelope of the light (smoothed `envelope` px, every dip under it filled), as texture.py
          reads the Sombrero's lane, but with no model of the lane's shape, so it runs on any galaxy;
  emit    the dust glows: red minus `minus_blue` times blue on linear light (Webb's composites and Sillage's Webb
          looks paint the dust red and the stars white or blue), or the luminance alone (`minus_blue` 0, MIRI).

F = ln(c + eps), eps a twentieth of the 95th centile of the column c, so that clear sky is a floor and not noise.
Compact bright points (stars, clusters) are removed first on every target, real or drawn.

The figures, each one number, are read on F the same way everywhere. Pixel scales are those of the reduced map,
so a figure compares texture, not physical size (the pictures run from 2 to 12 pc a pixel). Texture, after
texture.py (#487): `slope` of the power spectrum, `phase` (excess kurtosis of three bands, 0 for any field with
Gaussian phases), `skewness`, `intermittency` (how patchy a band's energy is), `coupling` (a band's magnitude
against the next coarser band's), `cascade` (how the kurtosis grows towards fine scales), `filaments` (share of
the strongest dark ridges that are line-like), `length` (log10 of their 90th centile length, px), `web` (share of
ridge area in parts longer than 48 px), `sizes` (spread of the dense clumps' areas), `euler` (Minkowski:
connected parts minus holes of the speckle over its median, per 100 px^2), `anisotropy` (two-fold anisotropy of
the power at 6 to 32 px). What "procedural" means to the eye:

  repetition  the highest autocorrelation of the speckle (F less its 16 px blur, less what its rows share) away
              from the central peak: a tile, a period, a copy;
  symmetry    the highest correlation of the speckle with its mirror left-right, top-bottom, or turned half a turn
              about the rectangle's centre;
  sameness    how much less the local statistics of the dustier windows move from window to window (contrast at
              2 and 8 px, their ratio, kurtosis, orientation) than on surrogates with the same spectrum and
              histogram (IAAFT), stationary by construction: the log of the surrogates' spread over the map's, 0
              as uniform as stationary noise, below 0 more varied;
  drift       how much more two windows differ far apart than side by side (0 for a stationary texture);
  bump        the largest departure of the spectrum from a smooth curve over 4 to 64 px, in dex: a preferred size
              (a cell, an octave);
  lattice     four-fold anisotropy of the power at 6 to 32 px less the two-fold: square cells of a lattice noise.

  uv run --with numpy --with scipy --with pillow references/dust/tools/measures.py --json references/dust/measures.json
"""
import argparse
import json
import math
import os
import sys
import time

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, label, map_coordinates, median_filter, maximum_filter

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(ROOT))
sys.path.insert(0, os.path.join(REPO, "references", "sombrero", "tools"))
import texture  # noqa: E402  (the Sombrero's texture figures: Hessian, components, Euler, moments)

PICTURES = os.environ.get("DUST_PICTURES", os.path.join(ROOT, "pictures"))
GAMMA = 2.2
LUMA = np.array([0.2126, 0.7152, 0.0722])
HP = 16             # px: the speckle is F less its blur at this scale
WINDOW = 96         # px: side of the windows the sameness is read in


# ---------------------------------------------------------------- targets and pictures

def load():
    t = json.load(open(os.path.join(ROOT, "targets.json")))
    return {p["id"]: p for p in t["pictures"]}, t["targets"]


_IMAGES = {}


def picture(pic, sub=None):
    """Linear RGB float32 of a picture (cached); `sub` names a file inside a folder picture."""
    path = os.path.join(PICTURES, pic["file"], sub) if sub else os.path.join(PICTURES, pic["file"])
    if path not in _IMAGES:
        if not os.path.exists(path):
            return None
        _IMAGES.clear()
        a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32) / 255
        _IMAGES[path] = a ** GAMMA
    return _IMAGES[path]


def cut(lin, box, binning):
    """The rectangle `box` of a linear picture: centre (shares of width and height), size (shares of the
    width), angle (degrees, image axes, y down: positive turns the long side clockwise). Sampled at the
    picture's own pixel and reduced by `binning` (area mean). Returns (H, W, 3)."""
    H, W = lin.shape[:2]
    cx, cy = box["centre"][0] * W, box["centre"][1] * H
    L, T = box["size"][0] * W, box["size"][1] * W
    nb = int(binning)
    nl, nt = int(L // nb) * nb, int(T // nb) * nb
    a = math.radians(box.get("angle", 0.0))
    u = np.arange(nl) - (nl - 1) / 2
    v = np.arange(nt) - (nt - 1) / 2
    U, V = np.meshgrid(u, v)
    x = cx + U * math.cos(a) - V * math.sin(a)
    y = cy + U * math.sin(a) + V * math.cos(a)
    out = np.stack([map_coordinates(lin[..., c], [y, x], order=1, mode="nearest") for c in range(3)], -1)
    return out.reshape(nt // nb, nb, nl // nb, nb, 3).mean(axis=(1, 3))


def corners(shape_hw, box):
    """The rectangle's corners in pixels of a picture of shape (H, W), for drawing."""
    H, W = shape_hw
    cx, cy = box["centre"][0] * W, box["centre"][1] * H
    L, T = box["size"][0] * W / 2, box["size"][1] * W / 2
    a = math.radians(box.get("angle", 0.0))
    ca, sa = math.cos(a), math.sin(a)
    return [(cx + u * ca - v * sa, cy + u * sa + v * ca) for u, v in ((-L, -T), (L, -T), (L, T), (-L, T))]


def clean_points(rgb, size=7, excess=0.35, max_area=12):
    """Compact bright points (stars, small clusters) replaced by the median around them."""
    lg = np.log(np.maximum(rgb @ LUMA, 1e-6))
    med = median_filter(lg, size=size)
    exc = lg - med
    peak = (lg == maximum_filter(lg, 3)) & (exc > excess)
    hot = np.zeros(lg.shape, bool)
    for y, x in zip(*np.nonzero(peak)):
        y0, x0 = max(y - 4, 0), max(x - 4, 0)
        sub = exc[y0:y + 5, x0:x + 5] > 0.5 * exc[y, x]
        lab, _ = label(sub)
        blob = lab == lab[y - y0, x - x0]
        if blob.sum() <= max_area:
            hot[y0:y + 5, x0:x + 5] |= blob
    hot = maximum_filter(hot, 3)
    out = rgb.copy()
    for c in range(3):
        out[..., c] = np.where(hot, median_filter(rgb[..., c], size=size), rgb[..., c])
    return out, int(hot.sum())


def envelope(lg, sigma, iters=40):
    """Upper envelope of a log light: smoothed, every dip under it filled, repeatedly."""
    e = gaussian_filter(lg, sigma, mode="nearest")
    for _ in range(iters):
        e = gaussian_filter(np.maximum(lg, e), sigma, mode="nearest")
    return e


def column(rgb, t):
    """The dust column c (>= 0) of a cleaned linear crop, by the target's mode."""
    if t["mode"] == "absorb":
        lg = np.log(np.maximum(rgb @ LUMA, 1e-6))
        return np.maximum(envelope(lg, t.get("envelope", 24)) - lg, 0)
    k = t.get("minus_blue", 1.0)
    base = rgb[..., 0] if k > 0 else rgb @ LUMA
    return np.maximum(base - k * rgb[..., 2], 0)


def dust_map(c):
    eps = max(np.percentile(c, 95) / 20, 1e-6)
    return np.log(c + eps).astype(np.float64)


def extract(t, pics):
    """(F, crop) of a target, or None when its picture is absent (a slot)."""
    pic = pics[t["picture"]]
    lin = picture(pic, t.get("file"))
    if lin is None:
        return None
    rgb = cut(lin, t["box"], t.get("bin", 2))
    rgb, _ = clean_points(rgb)
    return dust_map(column(rgb, t)), rgb


# ---------------------------------------------------------------- figures

def _bands(F):
    g = [gaussian_filter(F, s) for s in (1, 2, 4, 8, 16)]
    return [g[i] - g[i + 1] for i in range(4)]                     # 1-2, 2-4, 4-8, 8-16 px


def speckle(F):
    a = gaussian_filter(F, 1)
    return a - gaussian_filter(a, HP)


def speckle_flat(F):
    """The speckle less what its rows share over a quarter of the length (a lane's profile across), as
    texture.py's _speckle: what a mirror or a repeat would have to copy."""
    sp = speckle(F)
    return sp - gaussian_filter(sp, [0, max(F.shape[1] / 8, HP)], mode="nearest")


def radial_spectrum(F):
    """Mean power in log-spaced bins of period 3 to half the short side, after a 2D Hann taper."""
    H, W = F.shape
    a = (F - F.mean()) * np.outer(np.hanning(H), np.hanning(W))
    P = np.abs(np.fft.fft2(a)) ** 2
    ky, kx = np.meshgrid(np.fft.fftfreq(H), np.fft.fftfreq(W), indexing="ij")
    k = np.hypot(ky, kx)
    kmin, kmax = 2 / min(H, W), 1 / 3
    edges = np.geomspace(kmin, kmax, 14)
    ks, ps = [], []
    for lo, hi in zip(edges[:-1], edges[1:]):
        sel = (k >= lo) & (k < hi)
        if sel.sum() > 3:
            ks.append(math.sqrt(lo * hi))
            ps.append(P[sel].mean())
    return np.array(ks), np.array(ps), (P, kx, ky)


def slope_and_bump(F):
    ks, ps, _ = radial_spectrum(F)
    sel = (ks >= 1 / 64) & (ks <= 1 / 4)
    x, y = np.log10(ks[sel]), np.log10(ps[sel])
    if len(x) < 4:
        return float("nan"), float("nan")
    beta = -np.polyfit(x, y, 1)[0]
    quad = np.polyval(np.polyfit(x, y, 2), x)
    return float(beta), float(np.max(np.abs(y - quad)))


def lattice(F):
    """|sum P exp(4 i theta)| / sum P over periods 6 to 32 px: 0 for an isotropic field, 1 for a square grid."""
    a = speckle(F) * np.outer(np.hanning(F.shape[0]), np.hanning(F.shape[1]))
    P = np.abs(np.fft.fft2(a)) ** 2
    ky, kx = np.meshgrid(np.fft.fftfreq(F.shape[0]), np.fft.fftfreq(F.shape[1]), indexing="ij")
    k = np.hypot(ky, kx)
    sel = (k >= 1 / 32) & (k <= 1 / 6)
    th = np.arctan2(ky[sel], kx[sel])
    m4 = abs((P[sel] * np.exp(4j * th)).sum()) / (P[sel].sum() + 1e-12)
    m2 = abs((P[sel] * np.exp(2j * th)).sum()) / (P[sel].sum() + 1e-12)
    # a single preferred direction (a lane) gives m4 about m2 or less; square cells give m4 with no m2
    return float(m4 - m2), float(m2)


def _mom(x):
    x = x.ravel()
    z = (x - x.mean()) / (x.std() + 1e-12)
    return float((z ** 3).mean()), float((z ** 4).mean() - 3)


def texture_figures(F):
    b = _bands(F)
    f = {}
    f["phase"] = float(np.mean([_mom(x)[1] for x in b[:3]]))
    f["skewness"] = float(np.mean([_mom(x)[0] for x in b[1:3]]))
    it = []
    for s, x in zip((1, 2, 4), b[:3]):
        E = gaussian_filter(x * x, 4 * s)
        it.append(math.log10(E.std() / (E.mean() + 1e-12) + 1e-9))
    f["intermittency"] = float(np.mean(it))
    f["coupling"] = float(np.mean([np.corrcoef(np.abs(b[i]).ravel(), np.abs(b[i + 1]).ravel())[0, 1]
                                   for i in range(3)]))
    # dark ridges (dense dust is high F): scale-normalised ridge strength at 1, 2, 4 px, as texture._filaments
    best, line = None, None
    for s in (1, 2, 4):
        k1, k2, _ = texture._eig(*texture._hessian(gaussian_filter(F, s)))
        r = s ** 1.5 * np.maximum(-k2, 0)
        lk = np.abs(k1) < np.abs(k2) / 3
        if best is None:
            best, line = r, lk
        else:
            up = r > best
            best, line = np.where(up, r, best), np.where(up, lk, line)
    strong = best > np.quantile(best, 0.8)
    ridge = strong & line
    f["filaments"] = float(ridge.sum() / max(strong.sum(), 1))
    comp = texture._components(ridge)
    if comp is not None:
        cnt, l1, _, _ = comp
        length = np.sqrt(12 * l1)
        f["length"] = float(np.log10(np.percentile(length[cnt >= 3], 90)))
        f["web"] = float(cnt[length > 48].sum() / cnt.sum())
    else:
        f["length"], f["web"] = float("nan"), float("nan")
    sp = speckle(F)
    f["euler"] = float(texture._euler(sp > np.median(sp)) / sp.size * 100)
    # dense clumps (the speckle's top 15 %): the spread of their sizes, log10 of the 90th centile area over
    # the median; one preferred size (a cell, a dab) gives a narrow range
    comp = texture._components(sp > np.quantile(sp, 0.85))
    if comp is not None and (comp[0] >= 4).sum() > 10:
        area = comp[0][comp[0] >= 4]
        f["sizes"] = float(np.log10(np.percentile(area, 90) / np.median(area)))
    else:
        f["sizes"] = float("nan")
    # how the kurtosis grows towards fine scales (a cascade): slope of ln(3 + kurtosis) against ln(scale)
    ks = [3 + _mom(x)[1] for x in b]
    f["cascade"] = float(-np.polyfit(np.log([1, 2, 4, 8]), np.log(np.maximum(ks, 0.1)), 1)[0])
    f["slope"], f["bump"] = slope_and_bump(F)
    f["lattice"], f["anisotropy"] = lattice(F)
    return f


# ---------------------------------------------------------------- what procedural means

def iaaft(F, seed=0, iters=30):
    """A surrogate with F's power spectrum and F's histogram, phases otherwise random: stationary, no repeat,
    no symmetry, nothing of F's arrangement."""
    rng = np.random.default_rng(seed)
    amp = np.abs(np.fft.fft2(F))
    srt = np.sort(F.ravel())
    s = rng.permutation(F.ravel()).reshape(F.shape)
    for _ in range(iters):
        ph = np.angle(np.fft.fft2(s))
        s = np.real(np.fft.ifft2(amp * np.exp(1j * ph)))
        r = np.empty(s.size, int)
        r[np.argsort(s.ravel())] = np.arange(s.size)
        s = srt[r].reshape(F.shape)
    return s


def acf(x):
    """Normalised autocorrelation of x (zero padded, so not periodic), centred, divided by the overlap."""
    H, W = x.shape
    x = x - x.mean()
    f = np.fft.rfft2(x, s=(2 * H, 2 * W))
    ac = np.fft.irfft2(np.abs(f) ** 2, s=(2 * H, 2 * W))
    ones = np.fft.rfft2(np.ones_like(x), s=(2 * H, 2 * W))
    n = np.fft.irfft2(np.abs(ones) ** 2, s=(2 * H, 2 * W))
    ac = np.fft.fftshift(ac / np.maximum(n, 1))
    n = np.fft.fftshift(n)
    return ac / ac[H, W], n


def repetition_raw(F):
    """Highest autocorrelation of the speckle beyond its central peak (lags past where the ACF first falls
    under 0.1, at least 8 px), over lags with at least a quarter of the map overlapping."""
    sp = speckle_flat(F)
    ac, n = acf(sp)
    H, W = sp.shape
    yy, xx = np.mgrid[-H:H, -W:W]
    r = np.hypot(yy, xx)
    valid = n >= 0.25 * H * W
    ri = r[valid].astype(int)
    prof = np.bincount(ri, ac[valid]) / np.maximum(np.bincount(ri), 1)
    below = np.nonzero(prof < 0.2)[0]
    r0 = min(max(8, 3 * (below[0] if len(below) else 8)), min(H, W) / 3)
    ok = (r > r0) & valid
    return float(ac[ok].max()) if ok.any() else float("nan")


def symmetry(F):
    sp = speckle_flat(F)
    sp = sp - sp.mean()
    out = []
    for m in (sp[:, ::-1], sp[::-1, :], sp[::-1, ::-1]):
        out.append(float((sp * m).sum() / (np.sqrt((sp * sp).sum() * (m * m).sum()) + 1e-12)))
    return max(out)


def local_stats(F, w=WINDOW):
    """Per window: log contrast at 2 and 8 px, their ratio, the kurtosis at 2 px, the orientation (as a doubled
    angle, cos and sin, weighted by coherence)."""
    b = _bands(F)
    H, W = F.shape
    w = min(w, H, W)
    ny, nx = H // w, W // w
    y0, x0 = (H - ny * w) // 2, (W - nx * w) // 2
    gy, gx = np.gradient(gaussian_filter(F, 2))
    rows, where = [], []
    for i in range(ny):
        for j in range(nx):
            sl = (slice(y0 + i * w, y0 + (i + 1) * w), slice(x0 + j * w, x0 + (j + 1) * w))
            c2, c8 = b[1][sl].std(), b[3][sl].std()
            jxx, jyy, jxy = (gx[sl] ** 2).mean(), (gy[sl] ** 2).mean(), (gx[sl] * gy[sl]).mean()
            coh = math.hypot(jxx - jyy, 2 * jxy) / (jxx + jyy + 1e-12)
            ang = math.atan2(2 * jxy, jxx - jyy)
            rows.append([math.log(c2 + 1e-9), math.log(c8 + 1e-9), math.log((c2 + 1e-9) / (c8 + 1e-9)),
                         _mom(b[1][sl])[1], coh * math.cos(ang), coh * math.sin(ang)])
            where.append((i, j, F[sl].mean()))
    return np.array(rows), np.array(where)


def dusty(rows, where):
    """The windows holding the most dust (the upper 60 % of the windows' mean F): texture is compared where
    there is dust, not between dust and clear sky."""
    if len(rows) < 5:
        return rows, where
    keep = where[:, 2] >= np.percentile(where[:, 2], 40)
    return rows[keep], where[keep]


def drift(rows, where, scale):
    """How much more two windows differ when far apart than when side by side: ln of the mean distance of
    their (standardised) statistics at 3 windows or more over that at 1. 0 for a stationary texture."""
    if len(rows) < 6:
        return float("nan")
    z = rows / (scale + 1e-9)
    near, far = [], []
    for a in range(len(z)):
        for c in range(a + 1, len(z)):
            sep = max(abs(where[a, 0] - where[c, 0]), abs(where[a, 1] - where[c, 1]))
            d = np.linalg.norm(z[a] - z[c])
            (near if sep == 1 else far if sep >= 3 else []).append(d)
    if len(near) < 3 or len(far) < 3:
        return float("nan")
    return float(math.log(np.mean(far) / np.mean(near)))


def spread(rows):
    """Spread of the window statistics: the sd of each of the first four, and of the orientation vector."""
    if len(rows) < 3:
        return None
    sd = list(rows[:, :4].std(axis=0))
    sd.append(float(np.sqrt(rows[:, 4].var() + rows[:, 5].var())))
    return np.array(sd)


def procedural_figures(F, n_surr=3):
    surr = [iaaft(F, seed=s) for s in range(n_surr)]
    # (a surrogate keeps the spectrum, so a tiled map's surrogate repeats too: the repetition is read raw)
    f = {"repetition": repetition_raw(F), "symmetry": symmetry(F)}
    rows, where = dusty(*local_stats(F))
    sp = spread(rows)
    if sp is None:
        f["sameness"], f["drift"] = float("nan"), float("nan")
    else:
        ss = np.mean([spread(dusty(*local_stats(s))[0]) for s in surr], axis=0)
        f["sameness"] = float(np.mean(np.log((ss + 1e-9) / (sp + 1e-9))))
        f["drift"] = drift(rows, where, np.r_[ss[:4], ss[4], ss[4]])
        f["_windows"] = int(len(rows))
    return f


FIGURES = ["repetition", "symmetry", "sameness", "drift", "bump", "lattice", "sizes", "cascade", "phase",
           "intermittency", "coupling", "skewness", "filaments", "length", "web", "euler", "slope", "anisotropy"]


def figures(F):
    f = texture_figures(F)
    f.update(procedural_figures(F))
    return f


# ---------------------------------------------------------------- command line

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--only", help="comma list of target ids (or prefixes)")
    p.add_argument("--json", default=os.path.join(ROOT, "measures.json"))
    p.add_argument("--maps", help="directory: write each target's crop (JPG) and dust map (NPY) there")
    a = p.parse_args()
    pics, targets = load()
    only = a.only.split(",") if a.only else None
    old = json.load(open(a.json)) if os.path.exists(a.json) else {}
    results = old.get("targets", {}) if only else {}
    for t in targets:
        if only and not any(t["id"].startswith(o) for o in only):
            continue
        t0 = time.time()
        got = extract(t, pics)
        if got is None:
            print(f"{t['id']:28} absent ({pics[t['picture']].get('slot', 'missing')})")
            results.pop(t["id"], None)
            continue
        F, rgb = got
        f = figures(F)
        f["_shape"] = list(F.shape)
        results[t["id"]] = f
        if a.maps:
            os.makedirs(a.maps, exist_ok=True)
            np.save(os.path.join(a.maps, f"{t['id']}.npy"), F.astype(np.float32))
            Image.fromarray((np.clip(rgb, 0, 1) ** (1 / GAMMA) * 255).astype(np.uint8)).save(
                os.path.join(a.maps, f"{t['id']}.jpg"), quality=92)
        print(f"{t['id']:28} {t['side']:10} " + " ".join(f"{k[:5]} {f[k]:+.2f}" for k in FIGURES)
              + f"  ({time.time() - t0:.1f} s)", flush=True)
    json.dump({"version": 1, "figures": FIGURES, "targets": results}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
