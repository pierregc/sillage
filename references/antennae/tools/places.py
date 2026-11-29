#!/usr/bin/env python3
"""places.py <scene folder> <myr>: where to go inside at that moment: both cores (shrinking sphere on each
galaxy's bulge), the densest red region (knots under 10 Myr, on a 1 kpc grid) and the densest blue one (stars formed 10 to
100 Myr ago, on a 0.4 kpc grid), both 1.5 kpc or more from a core, and each disk's plane. World kpc, as a flight's points."""
import json, struct, sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tails import read_frame

def core(p):
    c = np.median(p, 0); r = 5.0
    for _ in range(30):
        d = np.linalg.norm(p - c, axis=1); k = d < r
        if k.sum() < 200: break
        c = p[k].mean(0); r *= 0.85
    return c

def densest(p, avoid, cell=0.4, near=1.5):
    lo = p.min(0); idx = np.floor((p - lo) / cell).astype(np.int64)
    keys, counts = np.unique(idx, axis=0, return_counts=True)
    order = np.argsort(counts)[::-1]
    for o in order:
        c = lo + (keys[o] + 0.5) * cell
        if all(np.linalg.norm(c - a) >= near for a in avoid):
            k = np.linalg.norm(p - c, axis=1) < 0.6
            return p[k].mean(0), int(counts[o]), int(k.sum())
    return None

def main():
    s, myr = sys.argv[1], float(sys.argv[2])
    t, xyz, comp, galaxy = read_frame(s, myr)
    path = f"{s}/take.sillage"; f = open(path, "rb"); f.read(16); h = json.loads(f.read(struct.unpack("<Q", f.read(8))[0])); base = f.tell(); n = h["particleCount"]
    form = np.fromfile(path, np.float32, n, offset=base + 2 * 4 * n) * 4.714
    cores = [core(xyz[(comp == 4) & (galaxy == g)]) for g in (0, 1)]
    out = {"myr": round(float(t), 2), "cores": [[round(float(x), 3) for x in c] for c in cores]}
    red = (comp == 2) & (form <= t) & (form > t - 10)
    blue = (comp == 2) & (form <= t - 10) & (form > t - 100)
    r = densest(xyz[red], cores, cell=1.0); out["red"] = {"at": [round(float(x), 3) for x in r[0]], "cell": r[1], "within_0.6": r[2], "of": int(red.sum())}
    b = densest(xyz[blue], cores + [r[0]]); out["blue"] = {"at": [round(float(x), 3) for x in b[0]], "cell": b[1], "within_0.6": b[2], "of": int(blue.sum())}
    out["separation"] = round(float(np.linalg.norm(cores[0] - cores[1])), 2)
    # each disk's plane now: the least axis of its disk stars within 4 kpc of its core, with its thickness
    # against its width (kpc, root mean square)
    out["planes"] = []
    for g in (0, 1):
        q = xyz[(galaxy == g) & (comp == 0)] - cores[g]
        q = q[np.linalg.norm(q, axis=1) < 4]
        w, v = np.linalg.eigh(np.cov(q.T))
        out["planes"].append({"normal": [round(float(x), 4) for x in v[:, 0]],
                              "thickness": round(float(np.sqrt(w[0])), 2), "width": round(float(np.sqrt(w[2])), 2)})
    print(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
