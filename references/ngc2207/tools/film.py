"""The flight of the NGC 2207 film: a little over two minutes, and never the camera and time together.

  time runs, camera still   the past, from Earth's side: the passage, up to the picture's instant
  camera moves, time still  in to the picture's frame; held for the picture; down to the side and a long turn round the
                            pair, then into NGC 2207 past two young clusters, and out again
  time runs, camera still   what comes next, to the merger
  camera moves, time still  a slow turn outwards until the tails are in

Every camera move is a few knots of angle, distance and target joined by straight lines and smoothed over `--soft`
seconds, so that nothing starts, stops or turns at once. The eye is target + distance x direction, the direction in
degrees off Earth's line of sight and round it; the up stays the one a turntable has.
usage: film.py <take folder> <earth.flight.json> [--out flight.json]     (<take>/clusters.json from film_clusters.py)
"""
import argparse, csv, json, math, os
import numpy as np
ap = argparse.ArgumentParser(); ap.add_argument("take"); ap.add_argument("earth"); ap.add_argument("--out")
ap.add_argument("--open", type=float, default=60.0); ap.add_argument("--end", type=float, default=880.0)
ap.add_argument("--past", type=float, default=25); ap.add_argument("--close", type=float, default=6)
ap.add_argument("--hold", type=float, default=7); ap.add_argument("--next", type=float, default=24)
ap.add_argument("--around", type=float, default=24); ap.add_argument("--down", type=float, default=14)
ap.add_argument("--glide", type=float, default=8); ap.add_argument("--up", type=float, default=15)
ap.add_argument("--away", type=float, default=14); ap.add_argument("--soft", type=float, default=1.6)
ap.add_argument("--near", type=float, default=0.45, help="kpc from the clusters")
ap.add_argument("--before", type=float, default=74.0); ap.add_argument("--after", type=float, default=88.0)
ap.add_argument("--wide", type=float, default=330.0)
a = ap.parse_args(); S = a.take
unit = lambda v: np.asarray(v, float) / np.linalg.norm(v)
E = json.load(open(a.earth))["keys"][0]; M = float(E["myr"]); AIM = np.array(E["aim"], float)
u = unit(np.subtract(E["eye"], E["aim"])); U = unit(E["up"]); U = unit(U - (U @ u) * u); R = np.cross(U, u)
width = 2 * np.linalg.norm(np.subtract(E["eye"], E["aim"])) * math.tan(E["fov"] / 2) * 6353 / 2983
PAIR = np.array([1.2, 4.6, 0.5]); A, B_ = [np.array(c["centre"], float) for c in json.load(open(S + "/clusters.json"))["visit"]]
F0, F1 = 0.3, 0.62                                  # narrow for the picture, wide for the depth of the turns
dist = lambda across, fov: across * 9 / 16 / 2 / math.tan(fov / 2)
r = lambda v, n=4: [round(float(x), n) for x in v]
keys = []; STEP = 0.5
def pose(theta, phi, d, target, fov, exposure):
    th, ph = math.radians(theta), math.radians(phi); side = math.cos(ph) * R + math.sin(ph) * U
    v = math.cos(th) * u + math.sin(th) * side; up = -math.cos(th) * side + math.sin(th) * u
    return dict(eye=r(target + d * v), aim=r(target), up=r(up, 5), fov=round(float(fov), 5), exposure=round(float(exposure), 3))
def move(t0, length, knots, myr):
    """knots: (share of the move, theta, phi, distance, target, fov, exposure)."""
    f = 240; pad = 2.2 * a.soft; t = np.arange(0, length + .5 / f, 1 / f)
    k = np.array([[pad + s * (length - 2 * pad), th, ph, math.log(d), *tg, math.log(math.tan(fv / 2)), ex] for s, th, ph, d, tg, fv, ex in knots])
    ext = int(3 * a.soft * f); tt = np.arange(-ext, len(t) + ext) / f
    g = np.exp(-.5 * (np.arange(-ext, ext + 1) / f / (a.soft * .72)) ** 2); g /= g.sum()
    c = np.stack([np.convolve(np.interp(tt, k[:, 0], k[:, j]), g, "valid") for j in range(1, k.shape[1])], 1)
    for i in range(0, len(t), int(STEP * f)):
        th, ph, ld, x, y, z, lf, ex = c[i]
        if i == 0 and keys: continue
        keys.append(dict(at=round(t0 + t[i], 3), **pose(th, ph, math.exp(ld), np.array([x, y, z]), 2 * math.atan(math.exp(lf)), ex)))
    keys[-1]["myr"] = M if myr is None else myr
def still(at, myr): keys.append(dict({k: v for k, v in keys[-1].items() if k not in ("at", "myr")}, at=round(at, 3), myr=myr))
keys.append(dict(at=0, myr=a.open, **pose(0, -90, dist(a.before, F0), PAIR, F0, 0)))
H = a.past; still(H, M)
P = H + a.close; move(H, a.close, [(0, 0, -90, dist(a.before, F0), PAIR, F0, 0), (1, 0, -90, dist(width, F0), AIM, F0, 0)], None)
T = P + a.hold; still(T, M)
C = a.around + a.down + a.glide + a.up; x1, x2, x3 = np.cumsum([a.around, a.down, a.glide]) / C
# round it goes by the west: between about 0 and 130 degrees, on the north side, IC 2163's disk is on edge and its lanes,
# drawn on the disk's mid-plane, close to a line. Among the clusters the turn slows, stops and comes back the way it went.
last = (58, -142, dist(a.after, F1), PAIR, F1, 0)
move(T, C, [(0, 0, -90, dist(width, F0), AIM, F0, 0), (.15, 45, -92, dist(57, .45), AIM, .45, 0), (.26, 63, -118, dist(60, F1), PAIR, F1, 0),
            (x1, 62, -196, dist(60, F1), PAIR * .5 + A * .5, F1, 0), (x1 + .6 * (x2 - x1), 57, -214, 3.5, A, F1, -.3), (x2, 55, -220, a.near, A, F1, -.6),
            (x3, 55, -205, a.near, B_, F1, -.6), (x3 + .42 * (1 - x3), 56, -185, 4, B_, F1, -.3), (1, *last)], None)
G = T + C; B = G + a.next; still(B, a.end)
move(B, a.away, [(0, *last), (1, 48, -62, dist(a.wide, F1), PAIR, F1, 1.5)], a.end)
Z = B + a.away; still(Z + 2, a.end); Z += 2
s = T + 2.2 * a.soft; q = C - 4.4 * a.soft
shots = dict(freeze=H, picture=P, hold=a.hold, turn=[T, s + x1 * q], clusters=[s + x2 * q, s + x3 * q], again=G, wide=B, end=Z, open_myr=a.open, freeze_myr=M, end_myr=a.end)
inside = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "starShare": 1.6, "subframes": 4, "starField": True, "starGroups": True,
          "openClusters": 1, "openClusterSize": 12, "groupTight": 0.3, "starHalo": 0.25, "starPeak": 1.2, "neighbours": 16, "lonePoints": 0.1, "starGlow": 0.1, "dustInside": 0.15, "exposure": 0}
out = a.out or f"{S}/flights/film.flight.json"; os.makedirs(os.path.dirname(out), exist_ok=True)
json.dump({"version": 1, "ease": "through", "inside": inside, "keys": keys}, open(out, "w"), indent=1)
json.dump(shots, open(out.replace(".flight.json", ".shots.json"), "w"), indent=1); print(json.dumps(shots))
# how gentle it is: the line of sight's turn, the eye's speed against its distance to the target, never both with time
W = lambda k: (np.array(k["eye"]), np.array(k["aim"])); turn = near = 0; both = 0; m = keys[0]["myr"]
for p, q_ in zip(keys, keys[1:]):
    (e0, a0), (e1, a1) = W(p), W(q_); dt = q_["at"] - p["at"]; n = q_.get("myr", m); mv = np.linalg.norm(e1 - e0) > 1e-6
    both += mv and abs(n - m) > 1e-6; m = n
    ang = math.degrees(math.acos(min(1, unit(a0 - e0) @ unit(a1 - e1)))) / dt; sp = np.linalg.norm(e1 - e0) / dt / np.linalg.norm(a0 - e0)
    if ang > turn: turn, at_t = ang, p["at"]
    if sp > near: near, at_n = sp, p["at"]
print(f"{len(keys)} keys; both at once {both}; fastest turn {turn:.1f} deg/s at {at_t}; fastest travel {near:.2f} of the distance a second at {at_n}")
