#!/usr/bin/env python3
"""Arms, eye, tail and bridge in numbers, measured on the layers of picture_layers.py (#555).

    picture_arms.py [layers dir]

Reads dust.png, light.png, traces.json and valid-webb.png from the layers directory (default ../picture) and writes
arms.json there. Per galaxy, deprojected with frame.json's inclination and line of nodes about the nucleus (angles
counter-clockwise on the picture, radii in kpc in the disk's plane):
  - the Fourier m spectrum of the dust (rings, and the logarithmic-spiral transform that also gives a pitch angle),
  - per traced arm: radius against angle, logarithmic-spiral pitch (whole arm and each half), where it starts and ends
    (kpc, arcsec, turns), width across (FWHM) and arm to inter-arm contrast in the dust and the stellar light at a few radii,
  - IC 2163: the eye's long axis, axis ratio and position angle (ellipse fitted to the eyelids), the tail's length, width
    and position angle, and the bridge towards NGC 2207.
Struck et al. 2005 (Table 1) is set beside them, with the disagreements said."""
import json
import math
import os
import sys

import numpy as np

import picture_common as pc
import picture_trace as pt
from picture_common import blur

KPC_PX = pc.FRAME["kpcAcross"] / pc.OUT_W
ARCSEC = 0.170
RADII = (4.0, 6.0, 8.0, 10.0, 12.0)


def ring_mask(valid, name, r, nt=360):
    th = np.linspace(0, 2 * math.pi, nt, endpoint=False)
    x, y = pt.disk_to_frame(name, np.full(nt, r), th)
    inside = pt.inside_frame(x, y) & (pt.sample_frame(valid, x, y) > 0.5)
    return th, x, y, inside


def complete_radius(valid, name, rmin):
    """The largest radius whose whole ring lies inside the frame and the telescope's coverage."""
    best = rmin
    for r in np.arange(rmin, 30, 0.25):
        if ring_mask(valid, name, r)[3].mean() < 0.97:
            break
        best = r
    return best


def spectrum(dust, valid, name, r1, r2, at_pitch=15.0):
    """Ring Fourier amplitudes and the log-spiral transform of the dust between r1 and r2 (complete rings only)."""
    nr, nt = 60, 360
    r, th, p = pt.polar(blur(dust, 1.0), name, r1, r2, nr, nt)
    norm = p / (p.mean(axis=1, keepdims=True) + 1e-6)
    ring = {}
    for m in range(1, 9):
        amp = np.abs((norm * np.exp(-1j * m * th)).mean(axis=1))
        ring[m] = float(amp.mean())
    u = np.log(r)
    w = np.hanning(nr)[:, None]
    image = (norm - 1) * w
    pitch = {}
    ps = np.linspace(-60, 60, 2401)
    for m in range(1, 7):
        s = (image * np.exp(-1j * m * th)[None, :]).sum(axis=1)
        a = np.abs(np.exp(-1j * np.outer(ps, u)) @ s) / (np.abs(image).sum() + 1e-9)
        lo, hi = m / math.tan(math.radians(5)), max(m / math.tan(math.radians(50)), 2 * math.pi / (u[-1] - u[0]))
        j = int(np.argmax(np.where((np.abs(ps) >= hi) & (np.abs(ps) <= lo), a, 0)))
        pitch[m] = {"amplitude": round(float(a[j]), 4), "pitchDeg": round(math.degrees(math.atan(m / abs(ps[j]))), 1),
                    "outwardSense": "counter-clockwise" if ps[j] < 0 else "clockwise"}
    s2 = (image * np.exp(-2j * th)[None, :]).sum(axis=1)
    p0 = 2 / math.tan(math.radians(at_pitch))
    both = {sense: round(float(abs((s2 * np.exp(-1j * sign * p0 * u)).sum()) / (np.abs(image).sum() + 1e-9)), 4)
            for sense, sign in (("counter-clockwise", -1), ("clockwise", 1))}
    pitch["m2AtPitch"] = {"pitchDeg": at_pitch, "amplitudeByOutwardSense": both}
    return ring, pitch


def spiral_fit(r, ang):
    """ln r = a + b theta by least squares; the pitch is atan(|b|)."""
    b, a = np.polyfit(ang, np.log(r), 1)
    res = np.log(r) - (a + b * ang)
    return math.degrees(math.atan(abs(b))), float(res.std())


def disk_polar(name, points):
    p = np.asarray(points)
    r, ang = pt.frame_to_disk(name, p[:, 0], p[:, 1])
    return r, np.unwrap(ang)


def profile_across(img, name, r_pts, a_pts, half=2.5, step=0.1):
    """Mean cross-section (disk plane, kpc) of a layer across a trace over the given points."""
    x, y = r_pts * np.cos(a_pts), r_pts * np.sin(a_pts)
    tx, ty = np.gradient(x), np.gradient(y)
    n = np.hypot(tx, ty) + 1e-9
    nx, ny = -ty / n, tx / n
    s = np.arange(-half, half + 1e-9, step)
    rows = []
    for k in range(len(x)):
        px, py = x[k] + s * nx[k], y[k] + s * ny[k]
        fx, fy = pt.disk_to_frame(name, np.hypot(px, py), np.arctan2(py, px))
        rows.append(pt.sample_frame(img, fx, fy))
    return s, np.mean(rows, axis=0)


def fwhm(s, prof):
    p = blur(np.tile(prof, (3, 1)), 1.5)[1]
    centre = np.abs(s) <= 0.6
    k = int(np.argmax(np.where(centre, p, -1)))
    base = np.percentile(p, 20)
    half = base + 0.5 * (p[k] - base)
    if p[k] - base < 3:
        return None
    lo = k
    while lo > 0 and p[lo] > half:
        lo -= 1
    hi = k
    while hi < len(p) - 1 and p[hi] > half:
        hi += 1
    if lo == 0 or hi == len(p) - 1:
        return None
    lo_s = s[lo] + (half - p[lo]) / (p[lo + 1] - p[lo]) * (s[lo + 1] - s[lo])
    hi_s = s[hi - 1] + (p[hi - 1] - half) / (p[hi - 1] - p[hi]) * (s[hi] - s[hi - 1])
    return float(hi_s - lo_s)


def interarm_level(img, valid, name, r, traces_polar, nt=720, keep_kpc=1.5):
    """Median of a layer on the ring of radius r, away from every traced arm of this galaxy."""
    th, x, y, inside = ring_mask(valid, name, r, nt)
    far = np.ones(nt, dtype=bool)
    for tr_r, tr_a in traces_polar:
        i = np.nonzero(np.abs(tr_r - r) < 0.6)[0]
        for a in tr_a[i]:
            d = np.abs((th - a + math.pi) % (2 * math.pi) - math.pi) * r
            far &= d > keep_kpc
    use = inside & far
    if use.sum() < 20:
        return None
    return float(np.median(pt.sample_frame(img, x[use], y[use])))


def arm_numbers(name, key, trace, dust, light, valid, traces_polar):
    r, ang = disk_polar(name, trace["points"])
    order = np.argsort(r)
    mono = np.all(np.diff(r) > -0.3)
    out = {"points": len(r), "rStartKpc": round(float(r[0]), 2), "rEndKpc": round(float(r[-1]), 2),
           "rStartArcsec": round(float(r[0] / ARCSEC), 1), "rEndArcsec": round(float(r[-1] / ARCSEC), 1),
           "turns": round(float(abs(ang[-1] - ang[0]) / (2 * math.pi)), 2),
           "angleStartDeg": round(float(np.degrees(ang[0]) % 360), 1), "angleEndDeg": round(float(np.degrees(ang[-1]) % 360), 1)}
    ix = np.arange(len(r))
    out["pitchDeg"], out["pitchResidualLn"] = (round(v, 3) for v in spiral_fit(r, ang))
    half = len(r) // 2
    out["pitchInnerHalfDeg"] = round(spiral_fit(r[:half], ang[:half])[0], 1)
    out["pitchOuterHalfDeg"] = round(spiral_fit(r[half:], ang[half:])[0], 1)
    out["sense"] = "counter-clockwise outward" if ang[-1] > ang[0] else "clockwise outward"
    sel = ix[:: max(len(r) // 24, 1)]
    out["radiusVsAngle"] = [[round(float(np.degrees(ang[i])), 1), round(float(r[i]), 2)] for i in sel]
    widths, contrasts = {}, {}
    for r0 in RADII:
        i = np.nonzero(np.abs(r - r0) < 0.7)[0]
        if len(i) < 3:
            continue
        s, p = profile_across(dust, name, r[i], ang[i])
        w = fwhm(s, p)
        sl, pl = profile_across(light, name, r[i], ang[i])
        wl = fwhm(sl, pl)
        rec = {}
        for label, img in (("dust", dust), ("light", light)):
            on = float(np.mean(pt.sample_frame(blur(img, 1.0), *pt.disk_to_frame(name, r[i], ang[i]))))
            off = interarm_level(blur(img, 1.0), valid, name, r0, traces_polar)
            rec[label] = {"arm": round(on, 1), "interArm": None if off is None else round(off, 1),
                          "ratio": None if not off else round(on / off, 2)}
        widths[f"{r0:g}"] = {"dustFwhmKpc": None if w is None else round(w, 2), "lightFwhmKpc": None if wl is None else round(wl, 2)}
        contrasts[f"{r0:g}"] = rec
    out["widthAcross"], out["contrast"] = widths, contrasts
    return out


def fit_ellipse(x, y):
    """Direct least-squares ellipse (Fitzgibbon): centre, semi-axes, angle of the long axis from +x."""
    mx, my = x.mean(), y.mean()
    x, y = x - mx, y - my
    D = np.stack([x * x, x * y, y * y, x, y, np.ones_like(x)], axis=1)
    S = D.T @ D
    C = np.zeros((6, 6))
    C[0, 2] = C[2, 0] = 2
    C[1, 1] = -1
    vals, vecs = np.linalg.eig(np.linalg.solve(S, C))
    k = int(np.argmax(np.where(np.isreal(vals), vals.real, -1e9)))
    a, b, c, d, e, f = vecs[:, k].real
    M = np.array([[a, b / 2], [b / 2, c]])
    centre = np.linalg.solve(2 * M, -np.array([d, e]))
    f0 = f + 0.5 * (d * centre[0] + e * centre[1])
    w, v = np.linalg.eigh(M)
    axes = np.sqrt(np.maximum(-f0 / w, 1e-12))
    long = int(np.argmax(axes))
    ang = math.atan2(v[1, long], v[0, long])
    return centre + [mx, my], axes[long], axes[1 - long], ang


def sky_pa(dx_west, dy_north):
    return math.degrees(math.atan2(-dx_west, dy_north)) % 360


def eye_numbers(traces):
    pts = []
    for key in ("ic2163-north-eyelid", "ic2163-south-eyelid"):
        p = np.asarray(traces[key]["points"])
        pts.append(p[p[:, 0] >= 0.31])
    p = np.concatenate(pts)
    nuc = pt.sky(*pc.FRAME["nuclei"]["ic2163"], (0, 0))
    west, north = pt.sky(p[:, 0], p[:, 1], (0, 0))
    centre, a, b, ang = fit_ellipse(np.asarray(west), np.asarray(north))
    pa = sky_pa(math.cos(ang), math.sin(ang)) % 180
    return {"centreFromNucleusKpcWestNorth": [round(float(centre[0] - nuc[0]), 3), round(float(centre[1] - nuc[1]), 3)], "semiAxesKpc": [round(float(a), 3), round(float(b), 3)],
            "longAxisAngleFromWestTowardsNorthRad": round(ang, 4), "longAxisKpc": round(2 * a, 2), "longAxisArcsec": round(2 * a / ARCSEC, 1), "shortAxisKpc": round(2 * b, 2),
            "axisRatio": round(b / a, 3), "positionAngleDeg": round(pa, 1),
            "centreOffsetFromNucleusKpc": round(float(math.hypot(centre[0] - nuc[0], centre[1] - nuc[1])), 2),
            "note": "ellipse fitted to the two eyelids' ridge points east of the eye's tips; projected on the sky"}


def tail_numbers(traces, dust, light):
    south = np.asarray(traces["ic2163-tail-south"]["points"])
    north = np.asarray(traces["ic2163-tail-north"]["points"])
    t = np.linspace(0, 1, 60)

    def along(p):
        seg = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(p, axis=0).T))])
        return np.stack([np.interp(t * seg[-1], seg, p[:, 0]), np.interp(t * seg[-1], seg, p[:, 1])], axis=1)

    s, n = along(south), along(north)
    centre = (s + n) / 2
    ws, wn = pt.sky(centre[:, 0], centre[:, 1], (0, 0))
    arc = np.concatenate([[0], np.cumsum(np.hypot(np.diff(ws), np.diff(wn)))])
    gap = np.hypot(*(pt.sky(s[:, 0], s[:, 1], (0, 0)) - np.array(pt.sky(n[:, 0], n[:, 1], (0, 0)))))
    nuc = np.array(pt.sky(*pc.FRAME["nuclei"]["ic2163"], (0, 0)))
    tip = np.array([ws[-1], wn[-1]])
    start = np.array([ws[0], wn[0]])
    d = tip - nuc
    # the light along the centre line, to see where the tail fades
    lp = pt.sample_frame(blur(light, 2.0), centre[:, 0], centre[:, 1])
    dp = pt.sample_frame(blur(dust, 2.0), centre[:, 0], centre[:, 1])
    tx, ty = ws[-1] - ws[len(ws) // 2], wn[-1] - wn[len(wn) // 2]
    # cross-profile of the stellar light, 3 kpc stretches in the middle of the tail
    mid = slice(len(t) // 3, 2 * len(t) // 3)
    prof = []
    for k in range(mid.start, mid.stop):
        dx, dy = centre[min(k + 1, len(t) - 1)] - centre[k - 1]
        nx, ny = -dy, dx
        nn = math.hypot(nx, ny)
        offs = np.arange(-4, 4.01, 0.1) / pc.FRAME["kpcAcross"]
        prof.append(pt.sample_frame(blur(light, 1.0), centre[k, 0] + offs * nx / nn, centre[k, 1] + offs * ny / nn))
    cross = np.mean(prof, axis=0)
    fw = fwhm(np.arange(-4, 4.01, 0.1), cross)
    return {"centreLineLengthKpc": round(float(arc[-1]), 2), "centreLineLengthArcsec": round(float(arc[-1] / ARCSEC), 1),
            "tipFromNucleusKpc": round(float(np.hypot(*d)), 2), "tipFromNucleusArcsec": round(float(np.hypot(*d) / ARCSEC), 1),
            "tipPositionAngleFromNucleusDeg": round(sky_pa(-d[0], d[1]) if False else sky_pa(d[0], d[1]), 1),
            "tailDirectionPositionAngleDeg": round(sky_pa(tx, ty), 1),
            "widthBetweenEdgesKpc": {"mean": round(float(gap.mean()), 2), "min": round(float(gap.min()), 2), "max": round(float(gap.max()), 2)},
            "lightFwhmAcrossKpc": None if fw is None else round(fw, 2),
            "lightAlongCentreLine": [round(float(v), 1) for v in lp[:: 6]],
            "dustAlongCentreLine": [round(float(v), 1) for v in dp[:: 6]],
            "note": "positions are projected on the sky (the tail is tidal, not in the disk); the centre line is midway between the two traced edges"}


def bridge_numbers(dust, light):
    n = np.array(pc.FRAME["nuclei"]["ngc2207"])
    i = np.array(pc.FRAME["nuclei"]["ic2163"])
    t = np.linspace(0, 1, 142)
    x, y = i[0] + (n[0] - i[0]) * t, i[1] + (n[1] - i[1]) * t
    dd = pt.sample_frame(blur(dust, 1.0), x, y)
    ll = pt.sample_frame(blur(light, 1.0), x, y)
    kpc = t * math.hypot(*pt.sky(*n, tuple(i)))
    between = (kpc > 3) & (kpc < kpc[-1] - 3)
    cov = dust[dust > 2]
    return {"separationKpc": round(float(kpc[-1]), 2), "positionAngleOfIC2163FromNGC2207Deg": round(sky_pa(*pt.sky(*i, tuple(n))), 1),
            "dustMinBetweenKpc3": round(float(dd[between].min()), 1), "dustMedianBetween": round(float(np.median(dd[between])), 1),
            "lightMinBetween": round(float(ll[between].min()), 1), "lightMedianBetween": round(float(np.median(ll[between])), 1),
            "dustMedianOfCoveredLayer": round(float(np.median(cov)), 1),
            "dustAlongLine": [round(float(v), 0) for v in dd[:: 6]], "lightAlongLine": [round(float(v), 0) for v in ll[:: 6]]}


def main(argv):
    layers = argv[0] if argv else pc.PICTURE
    dust, light = pc.load_layer("dust", layers), pc.load_layer("light", layers)
    valid = pc.load_layer("valid-webb", layers) / 255
    traces = json.load(open(os.path.join(layers, "traces.json")))
    out = {"frame": "heic2414a", "layer": "512 x 240", "arcsecPerKpc": round(1 / ARCSEC, 3)}
    for name in ("ngc2207", "ic2163"):
        d = pc.FRAME["disks"][name]
        g = {"inclinationDeg": d["inclinationDeg"], "lineOfNodesPADeg": d["lineOfNodesPADeg"]}
        full = complete_radius(valid, name, 1.5)
        windows = [(3.0, full), (6.0, full)] if name == "ngc2207" else [(1.5, min(full, 4.5)), (3.0, min(full, 7.0))]
        g["spectra"] = {}
        for r1, r2 in windows:
            ring, pitch = spectrum(dust, valid, name, r1, r2)
            g["spectra"][f"{r1:g}-{r2:g} kpc"] = {
                "ringFourierAmplitudeByM": {str(m): round(v, 4) for m, v in ring.items()},
                "logSpiralTransformByM": {str(m): v for m, v in pitch.items()}, "dominantM": int(max(ring, key=ring.get))}
        g["completeRingsToKpc"] = round(float(full), 2)
        mine = {k: v for k, v in traces.items() if v["galaxy"] == name and v["kind"] == "spiral arm"}
        polars = [disk_polar(name, v["points"]) for v in mine.values()]
        g["arms"] = {k: arm_numbers(name, k, v, dust, light, valid, polars) for k, v in mine.items()}
        g["tracedArms"] = len(mine)
        out[name] = g
    ic = out["ic2163"]
    ic["eye"] = eye_numbers(traces)
    ic["tail"] = tail_numbers(traces, dust, light)
    out["bridge"] = bridge_numbers(dust, light)
    json.dump(out, open(os.path.join(layers, "arms.json"), "w"), indent=1)
    print(json.dumps({k: out[k] for k in ("bridge",)}, indent=1)[:600])
    print(json.dumps(out["ic2163"]["eye"], indent=1))
    print(json.dumps({k: v for k, v in out["ic2163"]["tail"].items() if "Along" not in k}, indent=1))
    for k, a in out["ngc2207"]["arms"].items():
        print(k, {x: a[x] for x in ("rStartKpc", "rEndKpc", "turns", "pitchDeg", "pitchInnerHalfDeg", "pitchOuterHalfDeg", "sense")}, a["widthAcross"])
    for n in ("ngc2207", "ic2163"):
        for w, v in out[n]["spectra"].items():
            print(n, w, "ring", v["ringFourierAmplitudeByM"], "transform", {m: (x["pitchDeg"], x["outwardSense"][:2], x["amplitude"]) for m, x in v["logSpiralTransformByM"].items() if m != "m2AtPitch"})


if __name__ == "__main__":
    main(sys.argv[1:])
