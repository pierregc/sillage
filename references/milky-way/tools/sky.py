#!/usr/bin/env python3
"""sky.py: the figures of a whole-sky image, the same for Gaia's map, ESO's panorama and a Sillage frame (#587).

  sky.py measure IMAGE [IMAGE...] [--projection equirect|hammer] [--flip] [--json out.json]
  sky.py score IMAGE [--targets targets.json]          how far an image lies from the references
  sky.py targets                                      measure the scored references into targets.json
  sky.py check [--json checks.json]                   the references and their blurred, dimmed and colourless copies

An image is a whole sky in galactic coordinates, as Gaia's and ESO's are drawn: the centre of the Galaxy in the
middle, longitude growing to the left (--flip if it grows to the right), the north galactic pole at the top.
`equirect` (plate carree, 2:1) or `hammer` (Hammer-Aitoff, the ellipse of ESA's maps). Its 8-bit values are
taken as sRGB, decoded to linear light, and resampled by area onto one grid of 0.1 degree, 3600 x 1800 pixels,
so that every figure is read at the same scale whatever the source's size.

What each figure reads is in FIGURES below and in docs/notes/milky-way-reference.md. In short:

  band      how thin the band is and how much brighter the centre is, from the light with the stars taken out;
  exposure  how bright the band and the poles read on the screen (display values, 0 to 1);
  dark      the dark clouds: dips below a smooth upper envelope of the band's light, their share, depth, sizes;
  cluster   how bright stars group against the glow of the faint ones, by angular scale (excess variance in
            cells of 1, 2 and 4 degrees over a trend smoothed at 8 degrees);
  range     how far the stars' brightness spans as the picture draws it, the share of the light the brightest
            hundred carry, the share of the band's light in point stars;
  colour    the colour of the light by latitude and towards the centre, its variety over the band, the spread
            of the stars' colours.

A score is each figure's distance outside the range of the scored references, in that figure's tolerance,
summed as a power mean (p = 4) that stays near the worst figures: 0 is inside every range.

Run with `uv run --with numpy --with scipy --with pillow`.
"""
import argparse
import json
import math
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PICTURES = os.environ.get("MILKY_WAY_PICTURES", os.path.join(ROOT, "pictures"))

STEP = 0.1                     # degrees per pixel of the common grid
W, H = int(360 / STEP), int(180 / STEP)
SCALES = (1, 2, 4)             # degrees, the cells of the clustering
TREND = 8.0                    # degrees, the Gaussian the clustering's trend is smoothed with
BRIGHT = 5000                  # the brightest detections, about the stars a dark site shows the eye
POWER = 4

FIGURES = {
    "band_width_inner": "full width at half maximum of the band, degrees, |l| < 60 (stars removed, floor subtracted)",
    "band_width_outer": "the same towards the anticentre, |l| > 120",
    "centre_contrast": "log10 of the band's light at |l| < 30 over that at |l - 180| < 30, |b| < 10, floor subtracted",
    "plane_to_pole": "log10 of the light at |b| < 5 over that at |b| > 60",
    "band_level": "display value (sRGB, 0 to 1) of the band's median, |b| < 5",
    "pole_level": "display value of the median sky at |b| > 60",
    "dark_share": "share of the band (|b| < 15, where the band's light is over a quarter of its peak) dimmed under half its envelope",
    "dark_depth": "median optical depth of the dimmed places, ln(envelope / light)",
    "dark_size": "area of the dark cloud holding the median dimmed pixel, square degrees (log10)",
    "dark_largest": "share of the dimmed area in the largest cloud",
    "dark_slope": "slope of the number of clouds larger than A against A, 0.1 to 10 square degrees (log-log)",
    "cluster_blue_1": "log10 excess variance of the bright blue stars in 1 degree cells",
    "cluster_blue_4": "the same in 4 degree cells",
    "cluster_red_1": "log10 excess variance of the bright red stars in 1 degree cells",
    "cluster_glow_1": "log10 excess variance of the red glow (stars removed) in 1 degree cells",
    "cluster_glow_4": "the same in 4 degree cells",
    "blue_over_glow": "log10 of the bright blue stars' excess variance over the glow's, 2 degree cells",
    "star_span": "log10 of the 10th brightest star's flux over the 10 000th's, as the picture draws them",
    "top100_share": "share of the whole sky's light (floor subtracted) carried by the 100 brightest stars",
    "point_share": "share of the band's light (|b| < 15) in point stars",
    "colour_plane": "colour of the light at |b| < 5, 2.5 log10(red / blue) on linear light",
    "colour_gradient": "colour at |b| < 5 minus colour at 15 < |b| < 30",
    "colour_centre": "colour at |l| < 30 minus colour at |l - 180| < 30, |b| < 10",
    "colour_spread": "spread of the brightest 5000 stars' colours, the 84th minus the 16th centile",
    "colour_bright": "median colour of the 100 brightest stars minus that of ranks 1000 to 5000",
    "colour_variety": "spread of the glow's colour over the band's 1 degree cells, the 84th minus the 16th centile",
}


# ---------------------------------------------------------------- reading an image

def srgb_to_linear(v):
    v = np.asarray(v, dtype=np.float32)
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4).astype(np.float32)


def linear_to_srgb(v):
    v = np.clip(np.asarray(v, dtype=np.float64), 0, 1)
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - 0.055)


def lb_grid():
    """Galactic longitude and latitude (degrees) at the centres of the grid's pixels; l = 0 in the middle,
    growing to the left, as the sky is drawn."""
    x = (np.arange(W) + 0.5) * STEP
    y = (np.arange(H) + 0.5) * STEP
    l = (180.0 - x) % 360.0
    b = 90.0 - y
    return l, b


def to_grid(rgb, projection="equirect"):
    """Linear RGB (h, w, 3) of a whole-sky image -> the common grid (H, W, 3), by area for a plate carree,
    by bilinear sampling for a Hammer-Aitoff ellipse (outside the ellipse is no sky)."""
    if projection == "equirect":
        out = np.empty((H, W, 3), np.float32)
        for c in range(3):
            out[..., c] = np.asarray(Image.fromarray(rgb[..., c]).resize((W, H), Image.Resampling.BOX))
        return out
    if projection != "hammer":
        raise ValueError(projection)
    h, w = rgb.shape[:2]
    l, b = lb_grid()
    L, B = np.meshgrid(np.radians(((l + 180) % 360) - 180), np.radians(b))
    z = np.sqrt(1 + np.cos(B) * np.cos(L / 2))
    x = 2 * math.sqrt(2) * np.cos(B) * np.sin(L / 2) / z       # -2.83 .. 2.83, positive to the left
    y = math.sqrt(2) * np.sin(B) / z                           # -1.41 .. 1.41
    col = (0.5 - x / (4 * math.sqrt(2))) * w - 0.5
    row = (0.5 - y / (2 * math.sqrt(2))) * h - 0.5
    out = np.empty((H, W, 3), np.float32)
    for c in range(3):
        out[..., c] = ndimage.map_coordinates(rgb[..., c], [row, col], order=1, mode="nearest")
    return out


def load(path, projection="equirect", flip=False):
    im = Image.open(path)
    if im.mode in ("I;16", "I;16B", "I"):
        a = np.asarray(im, dtype=np.float32) / 65535.0
        rgb = np.repeat(srgb_to_linear(a)[..., None], 3, axis=2)
    else:
        a = np.asarray(im.convert("RGB"), dtype=np.uint8)
        lut = srgb_to_linear(np.arange(256) / 255.0)
        rgb = lut[a]
    if flip:
        rgb = rgb[:, ::-1]
    return to_grid(np.ascontiguousarray(rgb), projection)


# ---------------------------------------------------------------- helpers

def luminance(rgb):
    return (0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]).astype(np.float32)


def weights():
    _, b = lb_grid()
    return np.repeat(np.cos(np.radians(b))[:, None], W, axis=1).astype(np.float32)


def masks():
    l, b = lb_grid()
    L, B = np.meshgrid(((l + 180) % 360) - 180, b)
    return L, B


def wmean(v, m, w):
    return float(np.sum(v[m] * w[m]) / max(np.sum(w[m]), 1e-12))


def colour(r, b):
    return float(2.5 * np.log10(max(r, 1e-12) / max(b, 1e-12)))


def smooth_wrap(a, sigma_deg):
    s = sigma_deg / STEP
    return ndimage.gaussian_filter(a, s, mode=("nearest", "wrap"))


def detect(rgb, Y):
    """Point stars: peaks of the light over its 5-pixel median, above five times the local noise.
    Returns the glow (the median), and per star its galactic position, flux and colour."""
    glow = ndimage.median_filter(Y, size=5, mode="wrap")
    R = Y - glow
    blk = 30
    a = np.abs(R).reshape(H // blk, blk, W // blk, blk)
    noise = 1.4826 * np.median(a.transpose(0, 2, 1, 3).reshape(H // blk, W // blk, -1), axis=2)
    noise = ndimage.zoom(noise, blk, order=1)[:H, :W]
    noise = np.maximum(noise, 1e-5)
    peak = (R == ndimage.maximum_filter(R, size=3, mode=("nearest", "wrap"))) & (R > 5 * noise)
    rows, cols = np.nonzero(peak)
    flux = (ndimage.uniform_filter(R, 3, mode=("nearest", "wrap")) * 9)[rows, cols]
    chans = []
    for c in (0, 2):
        gc = ndimage.median_filter(rgb[..., c], size=5, mode="wrap")
        chans.append((ndimage.uniform_filter(rgb[..., c] - gc, 3, mode=("nearest", "wrap")) * 9)[rows, cols])
    with np.errstate(divide="ignore", invalid="ignore"):
        col = np.where((chans[0] > 0) & (chans[1] > 0), 2.5 * np.log10(chans[0] / chans[1]), np.nan)
    l, b = lb_grid()
    order = np.argsort(-flux)
    stars = {"l": l[cols][order], "b": b[rows][order], "flux": flux[order], "colour": col[order]}
    return glow, stars


# ---------------------------------------------------------------- clustering on an equal-area grid

EA_LAT = 50.0                   # the equal-area grid spans |b| < 50; cells are counted within |b| < 30
EA_ROWS = int(round(2 * math.sin(math.radians(EA_LAT)) / math.radians(STEP)))


def ea_rows_b():
    s = (np.arange(EA_ROWS) + 0.5) / EA_ROWS * 2 * math.sin(math.radians(EA_LAT)) - math.sin(math.radians(EA_LAT))
    return np.degrees(np.arcsin(s[::-1]))


def field_to_ea(F):
    """A field on the plate carree grid -> the cylindrical equal-area grid (x = l, y = sin b), |b| < 50."""
    b = ea_rows_b()
    rows = (90.0 - b) / STEP - 0.5
    cols = np.arange(W)
    R, C = np.meshgrid(rows, cols, indexing="ij")
    return ndimage.map_coordinates(F, [R, C], order=1, mode="nearest")


def points_to_ea(l, b):
    sel = np.abs(b) < EA_LAT
    x = (((180.0 - l[sel]) % 360.0) / STEP).astype(int) % W
    s = np.sin(np.radians(b[sel]))
    smax = math.sin(math.radians(EA_LAT))
    y = np.clip(((smax - s) / (2 * smax) * EA_ROWS).astype(int), 0, EA_ROWS - 1)
    out = np.zeros((EA_ROWS, W), np.float64)
    np.add.at(out, (y, x), 1.0)
    return out


def excess_variance(F, counts):
    """xi-bar per scale: the variance of cell sums about the trend, over the trend's own, Poisson noise taken
    off for counts. Cells within |b| < 30. Returns {scale: log10 xi} (nan when not positive)."""
    T = ndimage.gaussian_filter(F, TREND / STEP, mode=("nearest", "wrap"))
    b = ea_rows_b()
    out = {}
    for s in SCALES:
        n = int(round(s / STEP))
        rows = (EA_ROWS // n) * n
        cols = (W // n) * n
        def cells(A):
            return A[:rows, :cols].reshape(rows // n, n, cols // n, n).sum(axis=(1, 3))
        N, M = cells(F), cells(T)
        bc = b[:rows].reshape(rows // n, n).mean(axis=1)
        keep = (np.abs(bc) < 30)[:, None] & (M > 0)
        keep = np.broadcast_to(keep, N.shape)
        num = np.sum((N - M)[keep] ** 2) - (np.sum(N[keep]) if counts else 0.0)
        den = np.sum(M[keep] ** 2)
        xi = num / den if den > 0 else float("nan")
        out[s] = float(np.log10(xi)) if xi > 0 else float("nan")
    return out


# ---------------------------------------------------------------- the figures

def band_width(prof_b, prof, floor):
    p = prof - floor
    peak = np.nanmax(p)
    if not np.isfinite(peak) or peak <= 0:
        return float("nan")
    above = p >= peak / 2
    i = np.argmax(p)
    lo = i
    while lo > 0 and above[lo - 1]:
        lo -= 1
    hi = i
    while hi < len(p) - 1 and above[hi + 1]:
        hi += 1
    return float(abs(prof_b[lo] - prof_b[hi]) + STEP)


def measure_grid(rgb, extra=False):
    Y = luminance(rgb)
    w = weights()
    L, B = masks()
    aL, aB = np.abs(L), np.abs(B)
    glow, stars = detect(rgb, Y)
    f = {}

    # exposure: display values of the medians
    f["band_level"] = float(linear_to_srgb(np.median(Y[aB < 5])))
    f["pole_level"] = float(linear_to_srgb(np.median(Y[aB > 60])))

    # the band, on the glow
    floor = float(np.median(glow[aB > 60]))
    _, b = lb_grid()
    for name, sel in (("band_width_inner", aL < 60), ("band_width_outer", aL > 120)):
        g = np.where(sel, glow, np.nan)
        prof = np.nanmedian(g, axis=1)
        prof = ndimage.uniform_filter1d(prof, 5)
        f[name] = band_width(b, prof, floor)
    inner = wmean(glow - floor, (aL < 30) & (aB < 10), w)
    outer = wmean(glow - floor, (np.abs(aL - 180) < 30) & (aB < 10), w)
    f["centre_contrast"] = float(np.log10(max(inner, 1e-9) / max(outer, 1e-9)))
    f["plane_to_pole"] = float(np.log10(max(wmean(glow, aB < 5, w), 1e-9) / max(wmean(glow, aB > 60, w), 1e-9)))

    # dark clouds: dips of the glow under a smooth upper envelope. The band's steep fall with latitude is taken
    # out first: each row of latitude is divided by its 80th centile over 30 degrees of longitude, then the
    # envelope of that ratio is smoothed at 2 degrees, every dip under it filled, eight times over.
    G = np.maximum(glow - floor, 0.0)
    rows = slice(int((90 - 20) / STEP), int((90 + 20) / STEP))
    S = np.zeros_like(G)
    S[rows] = ndimage.percentile_filter(G[rows], 80, size=(1, int(30 / STEP)), mode="wrap")
    with np.errstate(divide="ignore", invalid="ignore"):
        Q = np.where(S > 0, G / np.maximum(S, 1e-12), 0.0).astype(np.float32)
    E = smooth_wrap(Q, 2.0)
    for _ in range(8):
        E = smooth_wrap(np.maximum(Q, E), 2.0)
    # the band: within 15 degrees of the plane, where its light (the row's centile) is over a third of the
    # brightest at that longitude, so that it follows the band from the centre to the anticentre
    Ss = smooth_wrap(S, 2.0)
    col_peak = np.max(np.where(aB < 15, Ss, 0.0), axis=0)
    col_peak = ndimage.uniform_filter1d(col_peak, int(5 / STEP), mode="wrap")
    band = (aB < 15) & (Ss > col_peak[None, :] / 4) & (Ss > 0)
    with np.errstate(divide="ignore", invalid="ignore"):
        tau = np.log(np.maximum(E, 1e-9) / np.maximum(Q, 1e-3 * np.maximum(E, 1e-9)))
    dark = band & (tau > math.log(2))
    f["dark_share"] = float(np.sum(w[dark]) / max(np.sum(w[band]), 1e-9))
    f["dark_depth"] = float(np.median(tau[dark])) if dark.any() else 0.0
    lab, n = ndimage.label(dark, structure=np.ones((3, 3)))
    if n:
        areas = ndimage.sum(w * STEP * STEP, lab, index=np.arange(1, n + 1))
        order = np.sort(areas)
        cum = np.cumsum(order)
        f["dark_size"] = float(np.log10(order[np.searchsorted(cum, cum[-1] / 2)]))
        f["dark_largest"] = float(order[-1] / cum[-1])
        grid = np.logspace(-1, 1, 9)
        ngt = np.array([np.sum(areas > a) for a in grid], dtype=float)
        ok = ngt > 0
        f["dark_slope"] = float(np.polyfit(np.log10(grid[ok]), np.log10(ngt[ok]), 1)[0]) if ok.sum() >= 3 else float("nan")
    else:
        f["dark_size"], f["dark_largest"], f["dark_slope"] = float("nan"), 0.0, float("nan")

    # range of brightness
    flux, col = stars["flux"], stars["colour"]
    # light on the sphere: a pixel weighs cos b, and so does a star's flux, summed over its pixels
    sflux = flux * np.cos(np.radians(stars["b"]))
    total = float(np.sum(np.maximum(Y - floor, 0) * w))
    f["top100_share"] = float(np.sum(sflux[:100]) / max(total, 1e-9))
    f["star_span"] = float(np.log10(flux[9] / flux[9999])) if len(flux) >= 10000 and flux[9999] > 0 else float("nan")
    # Stars per tenfold fainter, as drawn, from rank 30 to 3000 (#590); not scored: ESO's photograph gives 700.
    ranked = flux[:3000]
    f["star_decade"] = (float(10 ** -np.polyfit(np.log10(ranked[29:]), np.log10(np.arange(30, 3001)), 1)[0])
                        if len(flux) >= 3000 and ranked[-1] > 0 else float("nan"))
    inb = aB < 15
    star_in_band = np.abs(stars["b"]) < 15
    f["point_share"] = float(np.sum(sflux[star_in_band]) / max(np.sum(Y[inb] * w[inb]), 1e-9))

    # colours
    def col_of(m):
        return colour(wmean(rgb[..., 0], m, w), wmean(rgb[..., 2], m, w))
    f["colour_plane"] = col_of(aB < 5)
    f["colour_gradient"] = f["colour_plane"] - col_of((aB > 15) & (aB < 30))
    f["colour_centre"] = col_of((aL < 30) & (aB < 10)) - col_of((np.abs(aL - 180) < 30) & (aB < 10))
    cells = []
    for ch in (0, 2):
        gch = ndimage.median_filter(rgb[..., ch], size=5, mode="wrap")
        cells.append(gch.reshape(H // 10, 10, W // 10, 10).mean(axis=(1, 3)))
    inband = band.reshape(H // 10, 10, W // 10, 10).mean(axis=(1, 3)) > 0.5
    okc = inband & (cells[0] > 0) & (cells[1] > 0)
    cc = 2.5 * np.log10(cells[0][okc] / cells[1][okc])
    f["colour_variety"] = float(np.percentile(cc, 84) - np.percentile(cc, 16)) if cc.size > 50 else 0.0
    top = col[:BRIGHT]
    top = top[np.isfinite(top)]
    f["colour_spread"] = float(np.percentile(top, 84) - np.percentile(top, 16)) if len(top) > 50 else 0.0
    c100 = col[:100][np.isfinite(col[:100])]
    cmid = col[1000:BRIGHT][np.isfinite(col[1000:BRIGHT])]
    f["colour_bright"] = float(np.median(c100) - np.median(cmid)) if len(c100) > 10 and len(cmid) > 10 else 0.0

    # clustering: bright stars split at their median colour, against the red glow
    nb = min(BRIGHT, len(flux))
    bl, bb, bc = stars["l"][:nb], stars["b"][:nb], col[:nb]
    med = np.nanmedian(bc) if np.isfinite(bc).any() else 0.0
    blue = np.isfinite(bc) & (bc <= med)
    red = np.isfinite(bc) & (bc > med)
    if not np.isfinite(bc).any():          # no colours at all: the bright stars, unsplit
        blue = red = np.ones(nb, bool)
    xb = excess_variance(points_to_ea(bl[blue], bb[blue]), True)
    xr = excess_variance(points_to_ea(bl[red], bb[red]), True)
    gr = ndimage.median_filter(rgb[..., 0], size=5, mode="wrap")
    xg = excess_variance(field_to_ea(gr), False)
    f["cluster_blue_1"], f["cluster_blue_4"] = xb[1], xb[4]
    f["cluster_red_1"] = xr[1]
    f["cluster_glow_1"], f["cluster_glow_4"] = xg[1], xg[4]
    f["blue_over_glow"] = xb[2] - xg[2]
    f["detections"] = int(len(flux))
    if extra:
        f["_curves"] = {"blue": xb, "red": xr, "glow": xg}
        f["_maps"] = {"glow": glow, "tau": tau, "dark": dark, "band": band, "Y": Y}
        f["_stars"] = stars
    return f


def measure(path, projection="equirect", flip=False, extra=False):
    return measure_grid(load(path, projection, flip), extra)


# ---------------------------------------------------------------- copies that must lose

COPIES = {
    "blurred": "a Gaussian blur of 0.3 degree on linear light",
    "dimmed": "linear light divided by 8 (three stops), encoded again in 8 bits",
    "colourless": "the luminance in all three channels",
}


def copy_of(rgb, kind):
    """rgb: linear light on the grid. The copy is encoded to 8 bits and decoded again, as a saved image is."""
    if kind == "blurred":
        out = np.stack([ndimage.gaussian_filter(rgb[..., c], 0.3 / STEP, mode=("nearest", "wrap")) for c in range(3)], 2)
    elif kind == "dimmed":
        out = rgb / 8.0
    elif kind == "colourless":
        out = np.repeat(luminance(rgb)[..., None], 3, axis=2)
    else:
        raise ValueError(kind)
    q = np.round(linear_to_srgb(out) * 255) / 255.0
    return srgb_to_linear(q)


# ---------------------------------------------------------------- scoring

# Figures read from the point stars: a reference whose stars are not drawn as points (Gaia's map is a map of
# flux per pixel, its stars do not stand out of it) gives them no value.
STAR_FIGURES = {"star_span", "top100_share", "point_share", "colour_spread", "colour_bright",
                "cluster_blue_1", "cluster_blue_4", "cluster_red_1", "blue_over_glow"}
# The smallest tolerance of each kind of figure, below which a difference is not one the eye would see.
TOL_FLOOR = {"band_width_inner": 1.0, "band_width_outer": 2.0, "band_level": 0.03, "pole_level": 0.01,
             "dark_share": 0.03, "dark_largest": 0.05, "top100_share": 0.002, "point_share": 0.03}
TOL_FLOOR_DEFAULT = 0.1         # log10 figures, colours (magnitudes), slopes, depths


def targets_file(path=None):
    return json.load(open(path or os.path.join(ROOT, "targets.json")))


def tolerance(name, values):
    """Half the spread between the references, a fifth of their size, or the figure's floor, whichever is
    largest: two pictures of the same sky must not fail each other on what only their making changes."""
    v = np.array(values, float)
    return float(max(0.5 * (v.max() - v.min()), 0.2 * np.mean(np.abs(v)), TOL_FLOOR.get(name, TOL_FLOOR_DEFAULT)))


def build_targets(t):
    """Measure every scored reference and write each figure's values and tolerance into the targets."""
    values = {}
    for ref in t["images"]:
        if not ref.get("scored", False):
            continue
        f = measure(os.path.join(PICTURES, ref["file"]), ref.get("projection", "equirect"), ref.get("flip", False))
        for name in FIGURES:
            if name in STAR_FIGURES and not ref.get("stars", True):
                continue
            x = f.get(name)
            if x is not None and np.isfinite(x):
                values.setdefault(name, {})[ref["id"]] = round(float(x), 4)
        print(f"{ref['id']:22} measured", flush=True)
    t["figures"] = {name: {"what": FIGURES[name], "references": values[name],
                           "tolerance": round(tolerance(name, list(values[name].values())), 4)}
                    for name in FIGURES if name in values}
    return t


def score(f, targets, leave_out=None, only=None, stars=True):
    """Each figure's distance outside the references' range, in its tolerance; the power mean of them.
    leave_out: a reference whose value does not count; only: the one reference whose value alone counts;
    stars False: the figures of point stars left out (an image that draws none, as Gaia's map)."""
    zs = {}
    for name, t in targets["figures"].items():
        if not stars and name in STAR_FIGURES:
            continue
        vals = [v for k, v in t["references"].items()
                if k != leave_out and (only is None or k == only) and v is not None and np.isfinite(v)]
        x = f.get(name)
        if not vals or x is None or not np.isfinite(x):
            continue
        lo, hi, tol = min(vals), max(vals), t["tolerance"]
        zs[name] = (lo - x) / tol if x < lo else (x - hi) / tol if x > hi else 0.0
    v = np.array([abs(z) for z in zs.values()])
    s = float(np.mean(v ** POWER) ** (1 / POWER)) if len(v) else float("nan")
    worst = sorted(zs, key=lambda k: -abs(zs[k]))[:3]
    return s, zs, worst


def clean(f):
    return {k: (None if isinstance(v, float) and not np.isfinite(v) else v) for k, v in f.items() if not k.startswith("_")}


def fmt(zs, worst):
    return "  ".join(f"{k} {zs[k]:+.1f}" for k in worst if abs(zs[k]) > 0)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    m = sub.add_parser("measure", help="the figures of whole-sky images")
    m.add_argument("images", nargs="+")
    m.add_argument("--projection", choices=("equirect", "hammer"), default="equirect")
    m.add_argument("--flip", action="store_true", help="longitude grows to the right")
    m.add_argument("--json", help="write the figures to this file")
    s = sub.add_parser("score", help="an image against the references' targets")
    s.add_argument("image")
    s.add_argument("--projection", choices=("equirect", "hammer"), default="equirect")
    s.add_argument("--flip", action="store_true")
    s.add_argument("--targets")
    s.add_argument("--no-stars", action="store_true", help="leave out the figures of point stars")
    t = sub.add_parser("targets", help="measure the scored references into targets.json")
    t.add_argument("--targets")
    c = sub.add_parser("check", help="the references and their blurred, dimmed and colourless copies, scored")
    c.add_argument("--targets")
    c.add_argument("--json", help="write the scores to this file")
    a = p.parse_args()

    if a.cmd == "measure":
        out = {}
        for path in a.images:
            f = clean(measure(path, a.projection, a.flip))
            out[os.path.basename(path)] = f
            print(os.path.basename(path))
            for k in list(FIGURES) + ["star_decade"]:
                v = f.get(k)
                print(f"   {k:18} {v:.3f}" if v is not None else f"   {k:18} -")
        if a.json:
            json.dump(out, open(a.json, "w"), indent=1)
    elif a.cmd == "score":
        tg = targets_file(a.targets)
        f = measure(a.image, a.projection, a.flip)
        sc, zs, worst = score(f, tg, stars=not a.no_stars)
        print(f"score {sc:.2f} (0 inside the references' range on every figure; 1 about a tolerance outside on the worst)")
        for k in sorted(zs, key=lambda k: -abs(zs[k])):
            print(f"   {k:18} {f[k]:8.3f}   z {zs[k]:+.2f}")
    elif a.cmd == "targets":
        path = a.targets or os.path.join(ROOT, "targets.json")
        tg = build_targets(targets_file(path))
        with open(path, "w") as fh:
            json.dump(tg, fh, indent=1, ensure_ascii=False)
            fh.write("\n")
        for name, row in tg["figures"].items():
            print(f"   {name:18} " + "  ".join(f"{k} {v:.3f}" for k, v in row["references"].items()) + f"   tol {row['tolerance']:.3f}")
    elif a.cmd == "check":
        tg = targets_file(a.targets)
        rows = {}
        for ref in tg["images"]:
            if not ref.get("scored", False):
                continue
            path = os.path.join(PICTURES, ref["file"])
            if not os.path.exists(path):
                sys.exit(f"{path} missing: tools/fetch.py brings it")
            rgb = load(path, ref.get("projection", "equirect"), ref.get("flip", False))
            f = measure_grid(rgb)
            st = ref.get("stars", True)
            sc, zs, worst = score(f, tg, stars=st)
            lo, zl, wl = score(f, tg, leave_out=ref["id"], stars=st)
            rows[ref["id"]] = {"kind": "reference", "score": sc, "score_left_out": lo, "z_left_out": zl,
                               "figures": clean(f)}
            print(f"{ref['id']:24} reference    all {sc:5.2f}   left out {lo:5.2f}   {fmt(zl, wl)}", flush=True)
            for kind in COPIES:
                g = measure_grid(copy_of(rgb, kind))
                sa, za, wa = score(g, tg, stars=st)
                so, zo, wo = score(g, tg, only=ref["id"], stars=st)
                rows[f"{ref['id']}/{kind}"] = {"kind": kind, "base": ref["id"], "score": sa, "z": za,
                                               "score_own": so, "z_own": zo, "figures": clean(g)}
                print(f"{ref['id'] + '/' + kind:24} {kind:11}  all {sa:5.2f}   own {so:5.2f}   {fmt(za, wa)}", flush=True)
        if a.json:
            json.dump({"copies": COPIES, "power": POWER, "rows": rows}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
