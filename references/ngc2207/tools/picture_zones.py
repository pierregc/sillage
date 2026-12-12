#!/usr/bin/env python3
"""Colour zones of heic2414a at about half a kiloparsec, the galaxies' radial light profiles and the photo ruler (#555).

    picture_zones.py <pictures dir> [layers dir]

Needs the layers of picture_layers.py and arms.json of picture_arms.py in the layers directory (default ../picture).
Writes there zones.png (512 x 240, one index per zone, palette, 0 = body light not in a zone) and zones.json: for each
zone its index, definition, share of the frame and of the lit body, mean colour in LINEAR light as r, g, b normalised to
the brightest channel, and the mean luminance; the radial profiles of NGC 2207 and IC 2163 (disk plane, kpc); and the
photo ruler's figures (scripts/photo-ruler.py) on the full picture. Zones are exclusive; in order of precedence:
cores, blue clusters (blue at least 0.8 of red in linear light where Hubble's blue excess is lit), NGC 2207's arm seen across IC 2163, IC 2163's eye, the arms' red, the dark inter-arm, the sky."""
import json
import math
import os
import sys

import numpy as np
from PIL import Image

import picture_common as pc
import picture_trace as pt
from picture_common import blur, load_script, read_rgb, to_linear

NAMES = ["body light", "core NGC 2207", "core IC 2163", "blue clusters", "arm of NGC 2207 across IC 2163", "eye of IC 2163",
         "arms red", "dark inter-arm", "sky"]
PALETTE = [(40, 40, 40), (255, 235, 190), (255, 210, 60), (80, 140, 255), (200, 60, 200), (255, 150, 0), (230, 40, 40),
           (20, 60, 90), (0, 0, 0)]
KPC_PX = pc.FRAME["kpcAcross"] / pc.OUT_W
GRID = np.mgrid[0:pc.OUT_H, 0:pc.OUT_W]
FX, FY = (GRID[1] + 0.5) / pc.OUT_W, (GRID[0] + 0.5) / pc.OUT_W


def kpc_from(name):
    w, n = pt.sky(FX, FY, tuple(pc.FRAME["nuclei"][name]))
    return w, n, np.hypot(w, n)


def core(y, name, radius, share):
    _, _, r = kpc_from(name)
    peak = blur(y, 1.5)[int(pc.FRAME["nuclei"][name][1] * pc.OUT_W), int(pc.FRAME["nuclei"][name][0] * pc.OUT_W)]
    return (r < radius) & (blur(y, 1.5) > share * peak)


def eye_mask(arms):
    e = arms["ic2163"]["eye"]
    w, n, _ = kpc_from("ic2163")
    cw, cn = e["centreFromNucleusKpcWestNorth"]
    a, b = e["semiAxesKpc"]
    t = e["longAxisAngleFromWestTowardsNorthRad"]
    u = (w - cw) * math.cos(t) + (n - cn) * math.sin(t)
    v = -(w - cw) * math.sin(t) + (n - cn) * math.cos(t)
    return (u / a) ** 2 + (v / b) ** 2 < 1


def front_arm(traces, arm="ngc2207-arm1", half=0.8, within=8.0, beyond=1.5):
    """The band of NGC 2207's arm where it passes over IC 2163."""
    p = np.asarray(traces[arm]["points"])
    w, n, r = kpc_from("ic2163")
    d = np.hypot(*(pt.sky(p[:, 0], p[:, 1], tuple(pc.FRAME["nuclei"]["ic2163"]))))
    near = (d < within) & (d > beyond)
    mask = np.zeros(FX.shape, dtype=bool)
    for x, y in p[near]:
        mask |= np.hypot(FX - x, FY - y) * pc.FRAME["kpcAcross"] < half
    return mask


def radial_profile(img, name, other, rmax=14.0, step=0.5):
    """Mean and median of a layer in rings of the disk plane, on the side of the nucleus nearer than the other galaxy's."""
    r, ang = pt.frame_to_disk(name, FX, FY)
    w, n, own = kpc_from(name)
    _, _, far = kpc_from(other)
    use = own < far
    edges = np.arange(0, rmax + 1e-9, step)
    mean, median = [], []
    for a, b in zip(edges[:-1], edges[1:]):
        m = use & (r >= a) & (r < b)
        mean.append(round(float(img[m].mean()), 2) if m.sum() > 8 else None)
        median.append(round(float(np.median(img[m])), 2) if m.sum() > 8 else None)
    return edges[:-1] + step / 2, mean, median


def scale_length(r, v, lo, hi):
    pts = [(a, b) for a, b in zip(r, v) if b and lo <= a <= hi and b > 0]
    if len(pts) < 4:
        return None
    x, y = np.array(pts).T
    slope = np.polyfit(x, np.log(y), 1)[0]
    return round(float(-1 / slope), 2) if slope < 0 else None


def luminosity_ratio(maps, label, radius=11.0):
    """Light of IC 2163 over NGC 2207 inside `radius` kpc (sky) of each nucleus, each pixel given to the nearer nucleus."""
    _, _, r_n = kpc_from("ngc2207")
    _, _, r_i = kpc_from("ic2163")
    out = {}
    for name, m in maps.items():
        sky = np.median(m[label == 8])
        v = np.maximum(m - sky, 0)
        n = v[(r_n < r_i) & (r_n < radius)].sum()
        i = v[(r_i <= r_n) & (r_i < radius)].sum()
        out[name] = round(float(i / n), 3)
    out["note"] = f"sky removed (median of the sky zone), within {radius:g} kpc of each nucleus; NGC 2207's disk is cut by the frame beyond about 12 kpc"
    return out


def colour(lin, mask):
    m = lin[mask].mean(axis=0)
    return [round(float(v / m.max()), 3) for v in m], round(float(m @ np.array([0.2126, 0.7152, 0.0722])), 5)


def main(argv):
    if not argv:
        sys.exit(__doc__)
    pictures = argv[0]
    layers = argv[1] if len(argv) > 1 else pc.PICTURE
    arms = json.load(open(os.path.join(layers, "arms.json")))
    traces = json.load(open(os.path.join(layers, "traces.json")))
    light, dust, blue = (pc.load_layer(n, layers) for n in ("light", "dust", "blue"))
    a_path = os.path.join(pictures, "heic2414a.jpg")
    lin = to_linear(read_rgb(a_path, pc.FRAME_WORK))
    lin = lin[: pc.OUT_H * 4]
    y_full = lin @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    y = pc.bin_to(y_full)
    red_c, blue_c = pc.bin_to(lin[..., 0]), pc.bin_to(lin[..., 2])

    d3, l3 = blur(dust, 3), blur(light, 3)
    body = pc.pm.grow((d3 > 5) | (l3 > 5), 4)
    ngc_core = core(y, "ngc2207", 3.0, 0.45)
    ic_core = core(y, "ic2163", 2.5, 0.5)
    blue_z = (blur(blue_c, 1.0) > 0.8 * blur(red_c, 1.0)) & (blur(blue, 1.0) > 10) & (y > 0.02) & ~ngc_core & ~ic_core
    front = front_arm(traces) & ~ngc_core & ~ic_core & ~blue_z
    eye = eye_mask(arms) & ~ngc_core & ~ic_core & ~blue_z & ~front
    taken = ngc_core | ic_core | blue_z | front | eye
    red = (blur(dust, 1.0) > 45) & ~taken
    taken |= red
    dark = body & (blur(dust, 1.5) < 25) & (blur(light, 1.5) < 30) & ~taken
    label = np.zeros(y.shape, dtype=np.uint8)
    for idx, m in ((1, ngc_core), (2, ic_core), (3, blue_z), (4, front), (5, eye), (6, red), (7, dark)):
        label[m & (label == 0)] = idx
    label[(~body) & (label == 0)] = 8
    out = Image.fromarray(label, "P")
    out.putpalette([c for rgb in PALETTE for c in rgb])
    out.save(os.path.join(layers, "zones.png"))

    zones = []
    big = np.kron(label, np.ones((4, 4), dtype=np.uint8))
    lit = (label != 8).sum()
    for idx, name in enumerate(NAMES):
        m = label == idx
        if not m.any():
            continue
        c, lum = colour(lin.reshape(-1, 3), (big == idx).ravel())
        zones.append({"index": idx, "name": name, "shareOfFrame": round(float(m.mean()), 4),
                      "shareOfLitBody": None if idx == 8 else round(float(m.sum() / lit), 4),
                      "meanColourLinearRGB": c, "meanLuminanceLinear": lum, "pixels": int(m.sum())})
    profiles = {}
    for name, other in (("ngc2207", "ic2163"), ("ic2163", "ngc2207")):
        r, lm, lmed = radial_profile(light, name, other)
        _, dm, dmed = radial_profile(dust, name, other)
        _, ym, _ = radial_profile(y / np.percentile(y[body], 99.5), name, other)
        profiles[name] = {"rKpc": [round(float(v), 2) for v in r], "hubbleLightMean": lm, "hubbleLightMedian": lmed,
                          "webbDustMean": dm, "webbDustMedian": dmed, "luminanceMeanNormalised": [None if v is None else round(v, 4) for v in ym],
                          "unit": "layer grey levels (99.5th centile of the layer = 255); radius in the disk's plane",
                          "hubbleScaleLengthKpc": scale_length(r, lmed, *(1.5, 5.5) if name == "ngc2207" else (3.0, 7.5)),
                          "scaleLengthFitRangeKpc": [1.5, 5.5] if name == "ngc2207" else [3.0, 7.5]}
    ratio = luminosity_ratio({"Hubble light layer": light, "red (F814W) linear": red_c, "blue (F439W) linear": blue_c, "luminance linear": y}, label)
    ruler = load_script("photo-ruler")
    figures = {}
    for width in (960, 1920):
        numbers, _ = ruler.measure(ruler.load(a_path, width))
        figures[str(width)] = numbers
    lit_pix = ruler.srgb_to_linear(ruler.load(a_path, 960))
    L = ruler.oklab(lit_pix)[..., 0]
    skyL = np.percentile(ruler.blur(L, 4), ruler.SKY_CENTILE)
    litm = L > skyL + ruler.LIT
    mean_c = lit_pix[litm].mean(axis=0)
    bluer = float((lit_pix[litm][:, 2] > lit_pix[litm][:, 0]).mean())
    json.dump({"frame": "heic2414a", "layerSize": [pc.OUT_W, pc.OUT_H], "zones": zones, "profiles": profiles,
               "photoRuler": figures, "luminosityRatioIC2163OverNGC2207": ratio, "litPixels": {"meanColourLinearRGB": [round(float(v / mean_c.max()), 3) for v in mean_c],
                                                    "shareBlueDominant": round(bluer, 4)}},
              open(os.path.join(layers, "zones.json"), "w"), indent=1)
    for z in zones:
        print(z["index"], z["name"], z["shareOfFrame"], z["shareOfLitBody"], z["meanColourLinearRGB"], z["meanLuminanceLinear"])
    print(figures)
    for n, p in profiles.items():
        print(n, "scale length", p["hubbleScaleLengthKpc"])


if __name__ == "__main__":
    main(sys.argv[1:])
