"""film_clusters.py <take> <myr>: NGC 2207's young open clusters at that moment, and two of them worth a visit.

Read from the take's groups file (docs/notes/star-groups.md); each at the place the engine draws it with openClusters.
Writes <take>/clusters.json: every cluster of five stars or more, and `visit`, the two chosen.
"""
import csv, json, struct, sys, glob, re, os
import numpy as np
S, myr = sys.argv[1], float(sys.argv[2])
def read(p):
    b = open(p, "rb").read(); _, _, n, fr, t, per, old = struct.unpack("<8sIIIfff", b[:32])
    r = np.frombuffer(b[32:32 + 72 * n], np.uint8).reshape(n, 72)
    g = lambda o, k, ty: r[:, o:o + k * np.dtype(ty).itemsize].copy().view(ty).reshape(n, k).astype(np.float64)
    return dict(myr=t * per, old=old, anchor=g(0, 3, np.float32), F=g(24, 9, np.float16).reshape(n, 3, 3), cx=g(42, 3, np.float16),
                ax=g(48, 3, np.float16), age=(t - g(54, 1, np.float32)[:, 0]) * per, id=g(58, 1, np.uint32)[:, 0].astype(int),
                af=g(66, 1, np.uint32)[:, 0].astype(int), founder=r[:, 71], galaxy=r[:, 70])
files = sorted(glob.glob(S + "/groups/*.groups")); heads = [(struct.unpack("<8sIIIfff", open(p, "rb").read(32)), p) for p in files]
_, path = min(heads, key=lambda h: abs(h[0][4] * h[0][5] - myr)); d = read(path)
size = dict(zip(*[x.tolist() for x in np.unique(d["af"], return_counts=True)]))
sm = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
win = 1 - sm(.75 * d["old"], d["old"], d["age"]); cp = .85 * np.exp(-d["age"] / 60) * win; ap = .8 * np.exp(-d["age"] / 25) * win
to = d["cx"] * cp[:, None]; to = to + (d["ax"] - to) * ap[:, None]
at = d["anchor"] + np.einsum("nij,nj->ni", d["F"], to)
i = np.array([k for k in np.nonzero(d["founder"] & 2)[0] if size.get(d["id"][k], 0) >= 5 and d["galaxy"][k] == 0 and d["age"][k] < 45])
rows = list(csv.DictReader(open(S + "/curves-hires.csv"))); t = [float(r["time_myr"]) for r in rows]
c0 = np.array([np.interp(myr, t, [float(r[k + "_0"]) for r in rows]) for k in "xyz"])
c1 = np.array([np.interp(myr, t, [float(r[k + "_1"]) for r in rows]) for k in "xyz"])
P = at[i]; n = np.array([size[d["id"][k]] for k in i]); age = d["age"][i]; R = np.linalg.norm(P - c0, axis=1)
young = (d["galaxy"] == 0) & (d["age"] < 30); Y = at[young]                      # its neighbourhood of young stars
near = np.array([(np.linalg.norm(Y - p, axis=1) < 0.6).sum() for p in P])
ok = (R > 5) & (R < 15) & (np.linalg.norm(P - c1, axis=1) > 7)
worth = np.minimum(n, 40) / 40 + near / max(1, np.percentile(near[ok], 98)) + .5 * np.exp(-age / 15); worth[~ok] = -1
best, pick = -1, None
for a in np.argsort(-worth)[:60]:
    for b in np.argsort(-worth)[:200]:
        s = np.linalg.norm(P[a] - P[b])
        if .5 < s < 1.6 and worth[a] + worth[b] > best: best, pick = worth[a] + worth[b], (a, b)
out = [dict(centre=P[k].round(4).tolist(), stars=int(n[k]), myr=round(float(age[k]), 1), radius=round(float(R[k]), 2), young=int(near[k])) for k in range(len(i))]
visit = [out[k] for k in pick]; json.dump(dict(frame_myr=d["myr"], visit=visit, clusters=out), open(S + "/clusters.json", "w"), indent=1)
print(len(out), "clusters of 5 or more;", int(ok.sum()), "on the disk; visit", json.dumps(visit))
