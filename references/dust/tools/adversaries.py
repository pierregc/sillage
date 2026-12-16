#!/usr/bin/env python3
"""adversaries.py --maps DIR [--json adversaries.json]: real dust given one procedural fault at a time (#579).

Each reference's dust map F (measures.py --maps DIR) is made into eight maps that are the reference in every way
but one. A figure "reads" a fault when the maps carrying it stand out on that figure while the references do not
(separate.py). The faults are what Pierre refused in the Sombrero's rings and what the epic forbids (#577):

  tile        a third of the map repeated: a tile, a period
  mirror      the left half mirrored onto the right
  gaussian    the same spectrum and histogram with random phases: no arrangement at all
  stationary  the reference's own large shapes (its 16 px blur) kept, the texture under them replaced by one
              stationary texture with the same spectrum: an envelope times a single noise
  lattice     under the same shapes, a value noise on a square lattice, octaves of 2 (the Sombrero's first bench)
  cells       under the same shapes, cells of one size (a Worley noise): one preferred size
  combed      the texture blurred along the long side, four times more than across: sheared, brushed
  flat        a map seen from above squashed tenfold across, as a pattern on a plane seen at 6 degrees from edge
              on (a dust web read on the mid-plane): scored with the edge-on references. It is also made from
              the web's own maps (side `procedural`), the nearest thing to the web at a grazing angle until
              #580 draws it; those do not take part in choosing the figures

  uv run --with numpy --with scipy --with pillow references/dust/tools/adversaries.py --maps /tmp/dust-maps
"""
import argparse
import json
import os
import sys
import time

import numpy as np
from scipy.ndimage import gaussian_filter, zoom

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import measures  # noqa: E402

FAULTS = ["tile", "mirror", "gaussian", "stationary", "lattice", "cells", "combed", "flat"]


def split(F):
    env = gaussian_filter(F, measures.HP)
    return env, F - env


def rescale(noise, like):
    n = (noise - noise.mean()) / (noise.std() + 1e-12)
    return n * like.std() + like.mean()


def value_noise(shape, rng, cell=24, octaves=4):
    out = np.zeros(shape)
    amp = 1.0
    for o in range(octaves):
        c = max(cell / 2 ** o, 2)
        ny, nx = int(shape[0] / c) + 3, int(shape[1] / c) + 3
        grid = rng.standard_normal((ny, nx))
        out += amp * zoom(grid, c, order=1)[:shape[0], :shape[1]]
        amp *= 0.55
    return out


def worley(shape, rng, cell=14):
    n = max(int(shape[0] * shape[1] / cell ** 2), 4)
    pts = rng.uniform([0, 0], shape, (n, 2))
    yy, xx = np.mgrid[0:shape[0], 0:shape[1]]
    d = np.full(shape, np.inf)
    for p in pts:
        d = np.minimum(d, np.hypot(yy - p[0], xx - p[1]))
    return -d                                          # dense at the cell centres: round dabs of one size


def make(F, fault, seed=0):
    rng = np.random.default_rng(seed)
    H, W = F.shape
    env, tex = split(F)
    if fault == "tile":
        ph, pw = (H, W // 3) if H < 3 * measures.WINDOW else (H // 3, W // 3)
        reps = (int(np.ceil(H / ph)), int(np.ceil(W / pw)))
        return np.tile(F[:ph, :pw], reps)[:H, :W]
    if fault == "mirror":
        G = F.copy()
        G[:, W - W // 2:] = F[:, :W // 2][:, ::-1]
        return G
    if fault == "gaussian":
        return measures.iaaft(F, seed=100 + seed)
    if fault == "stationary":
        return env + measures.iaaft(tex, seed=200 + seed)
    if fault == "lattice":
        return env + rescale(value_noise(F.shape, rng), tex)
    if fault == "cells":
        return env + rescale(worley(F.shape, rng), tex)
    if fault == "combed":
        return env + rescale(gaussian_filter(tex, [0.5, 4.0]), tex)
    if fault == "flat":
        sq = zoom(F, (0.1, 1.0), order=1)                 # tenfold across: a plane at 6 degrees
        reps = int(np.ceil(160 / max(sq.shape[0], 1)))   # stacked from further rows of the map so the strip
        rows = [zoom(F[(k * H) // reps:((k + 1) * H) // reps], (0.1 * reps, 1.0), order=1) for k in range(reps)]
        strip = np.concatenate(rows, 0) if reps > 1 else sq     # is tall enough to be read like a lane
        return strip[:160]
    raise ValueError(fault)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--maps", required=True)
    p.add_argument("--json", default=os.path.join(ROOT, "adversaries.json"))
    p.add_argument("--faults", default=",".join(FAULTS))
    p.add_argument("--save", help="directory: write each adversary's map (NPY) there")
    a = p.parse_args()
    _, targets = measures.load()
    faults = a.faults.split(",")
    out = {}
    for t in targets:
        if t["view"] not in ("above", "edge") or t["side"] == "control":
            continue
        if t["side"] == "procedural" and (t["view"] != "above" or "flat" not in faults):
            continue
        path = os.path.join(a.maps, f"{t['id']}.npy")
        if not os.path.exists(path):
            continue
        F = np.load(path).astype(np.float64)
        for fault in faults:
            if fault == "flat" and t["view"] != "above":
                continue
            if t["side"] == "procedural" and fault != "flat":
                continue                       # the web seen from above, laid flat at 6 degrees: no frame of
                                               # it at a grazing angle exists yet (#580 draws them)
            t0 = time.time()
            G = make(F, fault)
            f = measures.figures(G)
            aid = f"{t['id']}~{fault}"
            out[aid] = {"base": t["id"], "side": t["side"], "picture": t["picture"], "file": t.get("file", ""),
                        "fault": fault,
                        "view": "edge" if fault == "flat" else t["view"], "figures": f}
            if a.save:
                os.makedirs(a.save, exist_ok=True)
                np.save(os.path.join(a.save, f"{aid}.npy"), G.astype(np.float32))
            print(f"{aid:40} " + " ".join(f"{k[:5]} {f[k]:+.2f}" for k in measures.FIGURES)
                  + f"  ({time.time() - t0:.1f} s)", flush=True)
    json.dump({"version": 1, "faults": faults, "adversaries": out}, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
