"""judge.py <scene folder> [--view FILE] [--span DEG] [--picture DIR] [--from MYR --to MYR | --after-passage LO:HI]
[--stride K] [--every N] [--jobs J] [--weights FILE] [--out FILE] [--csv FILE] [--along FILE] [--no-gates]:
the judge of the take for NGC 2207 and IC 2163 (#557), with no rendering.

At each stored frame of the window (one in K with --stride), the take is seen from the view of --view (a match
JSON with a "view", or a bare view JSON; default references/ngc2207/earth-view.json), searched within --span
degrees of its direction and of its roll (carried on from the best view up to three more times while that view
sits at the limit, #558; hold it with --span 0 for the scenes written in the sky's frame), the scale held, the scene placed so that NGC 2207's nucleus (galaxy 0's
core) lands on its mark. The view kept at a frame is the one with the best outline, less 0.1 a kiloparsec of IC
2163's offset from its mark. At that view the frame gets four gates and five scores:

  gates   1 spin: NGC 2207 clockwise and IC 2163 counter-clockwise on the picture (the disk axes the take keeps)
          2 behind: IC 2163 farther from Earth than NGC 2207
          3 orbit: IC 2163 west of NGC 2207 at the first passage, east now, gone round counter-clockwise on the
            picture; the orbit plane's tilt from face on is reported. The first passage is the moment IC 2163's
            centre goes through NGC 2207's disk plane (#558), not the first minimum of the separation, which a
            grazing orbit does not have there
          4 nuclei: IC 2163 within 2 kpc of its mark (NGC 2207 is pinned on its own)
  scores  outline, NGC 2207's arms, IC 2163 (eye, tail, bridge), zones (gas, blue, HII), luminosity ratio

Each score compares the same measurement on the picture's layers (--picture DIR: light.png, dust.png, blue.png,
hii.png, arms.png, valid-hubble.png, valid-webb.png, 512 x 240, and frame.json, else the committed one) and on the
take's maps drawn into the same grid. Weights and the luminosity target are in references/ngc2207/judge-weights.json.
The best moment is the best total among the frames that pass every gate (all frames with --no-gates). One block is
printed; --out writes the best row as JSON, --csv appends it as a line, --along writes every frame's figures.
--every N keeps one old star in N (the gas and the young stars are all kept), as hubble_score.py does."""
import argparse, csv, importlib.util, json, math, os, sys, time
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.normpath(os.path.join(HERE, ".."))
REPO = os.path.normpath(os.path.join(REF, "..", ".."))


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    return mod


HS = _load("antennae_hubble_score", os.path.join(REPO, "references/antennae/tools/hubble_score.py"))
TAILS = sys.modules["tails"]          # read_frame and place, as hubble_score.py imports them
SPIN = _load("ngc2207_spin", os.path.join(HERE, "spin.py"))
PM = _load("photo_match", os.path.join(REPO, "scripts/photo-match.py"))
MYR = 4.714                            # Physics.megayearsPerTimeUnit, as tails.py reads it
OUT_W = 256                            # match's map width, where the outline and IC 2163 are read
ARM_IN, ARM_OUT, NR, NT = 2.0, 20.0, 40, 96
ZONE_KPC = 0.5
IC_MASK_KPC = 5.0                      # the disc round IC 2163 left out of NGC 2207's arms
EYE_DEC, TAIL_DEC = 0.6, 1.6
P_MIN = 2.0                            # |p| of the transform: 2 / tan(pitch) at 45 degrees
RIDGE_KPC = 1.0                        # the ridge distance that scores 1/e
blur = HS.blur


# ---------------------------------------------------------------- views

def view_basis(v):
    """The rolled screen axes of a match view: X right, Y down (kpc on the screen per kpc), and u towards the viewer."""
    sx, sy = (np.array(r, float) for r in _rows(v["elevation"], v["azimuth"]))
    r = math.radians(v["roll"])
    X = math.cos(r) * sx - math.sin(r) * sy
    Y = math.sin(r) * sx + math.cos(r) * sy
    return X, Y, np.cross(Y, X)


def _rows(e, a):
    e, a = math.radians(e), math.radians(a)
    return ((math.cos(a), math.sin(a), 0.0), (math.sin(a) * math.sin(e), -math.cos(a) * math.sin(e), -math.cos(e)))


def view_from_basis(X, Y, kpc, origin):
    u = np.cross(Y, X)
    e = math.degrees(math.asin(max(-1.0, min(1.0, u[2]))))
    a = math.degrees(math.atan2(u[0], -u[1])) if abs(u[2]) < 1 - 1e-12 else 0.0
    sx, sy = (np.array(r) for r in _rows(e, a))
    roll = math.degrees(math.atan2(-X @ sy, X @ sx))
    return {"elevation": e, "azimuth": a, "roll": roll, "kpcPerWidth": kpc, "origin": [float(origin[0]), float(origin[1])]}


def rotation(axis, angle):
    axis = np.asarray(axis, float) / np.linalg.norm(axis); c, s = math.cos(angle), math.sin(angle)
    K = np.array([[0, -axis[2], axis[1]], [axis[2], 0, -axis[0]], [-axis[1], axis[0], 0]])
    return np.eye(3) + s * K + (1 - c) * K @ K


def trial_views(base, span):
    """The views searched round a base view: its direction tilted by up to span degrees in eight directions, in
    thirds of the span, and its roll turned by up to span degrees in thirds; the same placement otherwise."""
    X, Y, u = view_basis(base)
    tilts = [(0.0, 0.0)] + [(span * k / 3, phi) for k in (1, 2, 3) for phi in np.arange(8) * math.pi / 4] if span > 0 else [(0.0, 0.0)]
    rolls = [span * k / 3 for k in range(-3, 4)] if span > 0 else [0.0]
    out = []
    for t, phi in tilts:
        R = rotation(math.cos(phi) * X - math.sin(phi) * Y, math.radians(t)) if t else np.eye(3)
        Xt, Yt = R @ X, R @ Y; ut = np.cross(Yt, Xt)
        for r in rolls:
            Q = rotation(ut, -math.radians(r)) if r else np.eye(3)
            out.append(((t, r), view_from_basis(Q @ Xt, Q @ Yt, base["kpcPerWidth"], base["origin"])))
    return out


def read_view(path):
    d = json.load(open(path))
    return dict(d["view"] if "view" in d else d)


# ---------------------------------------------------------------- the picture

def angle_of_pa(pa, north):
    """A position angle as an angle on the picture, counter-clockwise from the right, y up (radians)."""
    return math.radians(90 - north + pa)


def pa_of_angle(alpha, north):
    return (math.degrees(alpha) - 90 + north) % 360


def png(path, shape=None):
    if not os.path.exists(path):
        return None
    a = np.asarray(Image.open(path).convert("L"), float) / 255
    if shape is not None and a.shape != shape:
        sys.exit(f"judge.py: {path} is {a.shape[1]} x {a.shape[0]}, not {shape[1]} x {shape[0]}")
    return a


class Picture:
    """The picture's layers and frame, and what the judge measures on them once."""

    def __init__(self, folder):
        self.folder = folder
        fj = os.path.join(folder, "frame.json")
        self.frame = json.load(open(fj if os.path.exists(fj) else os.path.join(REF, "picture", "frame.json")))
        light = png(os.path.join(folder, "light.png"))
        if light is None:
            sys.exit(f"judge.py: no light.png in {folder}")
        self.H, self.W = light.shape
        self.kpc = self.frame["kpcAcross"]; self.ppk = self.W / self.kpc
        self.north = self.frame.get("northRightOfVerticalDeg", 0.0)
        layers = {k: png(os.path.join(folder, f"{k}.png"), light.shape) for k in ("dust", "blue", "hii", "arms")}
        vh = png(os.path.join(folder, "valid-hubble.png"), light.shape)
        vw = png(os.path.join(folder, "valid-webb.png"), light.shape)
        self.valid_h = vh > 0.5 if vh is not None else np.ones(light.shape, bool)
        self.valid_w = vw > 0.5 if vw is not None else np.ones(light.shape, bool)
        self.maps = {"light": light, "gas": layers["dust"], "blue": layers["blue"], "hii": layers["hii"]}
        missing = [k for k, v in self.maps.items() if v is None]
        if missing:
            sys.exit(f"judge.py: {folder} lacks {', '.join(m if m != 'gas' else 'dust' for m in missing)}.png")
        self.contrast = {k: contrast_map(self.maps[k], self) for k in ("light", "gas")}
        self.arms = layers["arms"] > 0.5 if layers["arms"] is not None else ridges(self.maps)
        self.trace_points = None
        tp = os.path.join(folder, "traces.json")
        if os.path.exists(tp):
            tr = json.load(open(tp))
            pts = [p for k, v in tr.items() if v.get("galaxy") == "ngc2207" and k.startswith("ngc2207-arm") for p in v["points"]]
            if pts:
                self.trace_points = np.array(pts, float) * self.W
        # the arms' winding as traced (arms.json): the layers' own measure reads 59 and -20 degrees on the picture
        # from the 2 to 13 kpc it sees of the disk, the traces 13 to 19 (mean 16), counter-clockwise outwards
        self.pitch_ref = None
        ap = os.path.join(folder, "arms.json")
        if os.path.exists(ap):
            arms = json.load(open(ap)).get("ngc2207", {}).get("arms", {})
            ps = [(1 if "counter-clockwise" in a.get("sense", "") else -1) * a["pitchDeg"] for a in arms.values() if "pitchDeg" in a]
            if ps:
                self.pitch_ref = float(np.mean(ps))
        nu = self.frame["nuclei"]
        self.nuclei = [np.array(nu["ngc2207"], float) * self.W, np.array(nu["ic2163"], float) * self.W]
        d = self.frame["disks"]["ngc2207"]
        self.geo = {"c0": self.nuclei[0], "c1": self.nuclei[1], "incl": math.radians(d["inclinationDeg"]),
                    "lon": angle_of_pa(d["lineOfNodesPADeg"], self.north)}
        # the outline's map: light binned to match's width, the sky's depth as photo-match.py finds it
        k = self.W // OUT_W
        self.out_h = self.H // k
        lo = bin_down(light, k); seen = bin_down(self.valid_h.astype(float), k) > 0.999
        sky, noise = PM.sky_level(lo[seen])
        lo = np.maximum(lo - sky, 0)
        ref = np.percentile(lo[seen], 99.5)
        self.depth = float(np.clip(math.log10(max(ref, 1e-9) / (2 * max(noise, 0.5 / 255))), 1.0, 4.0))
        self.seen = seen
        self.levels = HS.levels(blur(np.where(seen, lo, 0), HS.SIGMA), seen, self.depth)
        self.ic = ic2163_measure(self.levels, seen, self.nuclei[0] / k, self.nuclei[1] / k, self.ppk / k, self.depth, self.north)


def bin_down(a, k):
    h, w = a.shape[0] // k, a.shape[1] // k
    return a[:h * k, :w * k].reshape(h, k, w, k).mean((1, 3))


# ---------------------------------------------------------------- the take

class Take:
    """A take's stored frames, read with tails.py's reader. One old star in `every` is kept; all the gas and the
    stars it formed. `half` (0 or 1) keeps only even or odd particles, for the synthetic test."""

    def __init__(self, folder, every=4, half=None):
        import struct
        self.folder = folder
        p = f"{folder}/take.sillage"
        with open(p, "rb") as f:
            f.read(16); n_head = struct.unpack("<Q", f.read(8))[0]; head = json.loads(f.read(n_head))
        base = 24 + n_head; n = head["particleCount"]; self.n = n; frames = head["frameCount"]
        self.lum = np.fromfile(p, np.float32, n, offset=base + 4 * n)
        self.form = np.fromfile(p, np.float32, n, offset=base + 8 * n) * MYR
        self.comp = np.fromfile(p, np.uint32, n, offset=base + 20 * n)
        self.galaxy = np.fromfile(p, np.uint32, n, offset=base + 24 * n)
        fr = np.fromfile(p, np.float32, frames * 8, offset=base + 28 * n).reshape(frames, 8)
        self.times = fr[:, 0].astype(float) * MYR
        idx = np.arange(n)
        mine = np.ones(n, bool) if half is None else (idx % 2 == half)
        old = np.isin(self.comp, (0, 1, 4, 5)) & mine
        stars = np.nonzero(old)[0][::every]
        gas = np.nonzero((self.comp == 2) & mine)[0]
        self.stars, self.gas = stars, gas
        self.bulge = [np.nonzero((self.comp == 4) & (self.galaxy == g) & mine)[0] for g in (0, 1)]
        self.track = read_track(folder)
        self.peri = None
        if self.track:
            try:
                _, axes0 = SPIN.axes(folder, float(self.track["t"][0]))
                axis0 = np.array(axes0[0], float)
            except Exception:
                axis0 = None
            self.peri = first_passage(self.track, axis0)

    def frame(self, i):
        t, xyz, _, _ = TAILS.read_frame(self.folder, self.times[i])
        cores = [HS.core(xyz[b]) for b in self.bulge]
        _, axes = SPIN.axes(self.folder, t)
        return {"i": i, "t": float(t), "stars": xyz[self.stars], "gas": xyz[self.gas], "cores": cores,
                "axes": [np.array(a, float) for a in axes], "xyz": xyz}


def read_track(folder):
    path = os.path.join(folder, "curves-hires.csv")
    if not os.path.exists(path):
        return None
    rows = list(csv.DictReader(open(path)))
    t = np.array([float(r["time_myr"]) for r in rows])
    d = np.array([[float(r[f"{a}_1"]) - float(r[f"{a}_0"]) for a in "xyz"] for r in rows])
    return {"t": t, "d": d, "sep": np.array([float(r["separation_kpc"]) for r in rows])}


def first_passage(track, axis=None):
    """The first passage, as the papers date it (#558): the moment IC 2163's centre goes through NGC 2207's disk
    plane (the sign of its offset along NGC 2207's axis changes) while it is within 40 kpc. On a grazing orbit the
    separation has no minimum there (Struck's pair closes from 23 to 11 kpc through the passage), and a first
    local minimum of the raw separation is a noise minimum or a later encounter. Without the axis, or when the
    plane is never crossed, the first local minimum of the separation smoothed over 5 stored frames."""
    t, d, s = track["t"], track["d"], track["sep"]
    if axis is not None:
        z = d @ (axis / np.linalg.norm(axis))
        z = np.convolve(z, np.ones(5) / 5, "same")
        for i in range(3, len(z) - 3):
            if z[i - 1] * z[i] < 0 and s[i] < 40:
                return float(t[i - 1] + (t[i] - t[i - 1]) * z[i - 1] / (z[i - 1] - z[i]))
    k = np.convolve(s, np.ones(5) / 5, "same")
    i = next((i for i in range(3, len(k) - 3) if k[i] <= k[i - 1] and k[i] <= k[i + 1]), None)
    return float(t[i]) if i is not None else None


def project(xyz, view, W):
    u, w = TAILS.place(xyz, view)
    return u * W, w * W


def grid(x, y, W, H, weight=None, k=1):
    """Particles binned into a W/k x H/k grid (cloud in cell would cost more for nothing at these sizes)."""
    w2, h2 = W // k, H // k
    ix, iy = np.floor(x / k).astype(np.int64), np.floor(y / k).astype(np.int64)
    m = (ix >= 0) & (ix < w2) & (iy >= 0) & (iy < h2)
    return np.bincount(iy[m] * w2 + ix[m], None if weight is None else weight[m], w2 * h2).reshape(h2, w2).astype(float)


def pinned(view, core, mark, W):
    v0 = dict(view, origin=[0.0, 0.0])
    cu, cw = TAILS.place(np.array([core]), v0)
    return dict(view, origin=[float(mark[0] / W - cu[0]), float(mark[1] / W - cw[0])])


def disk_geometry(axis, view):
    """A disk's inclination from face on and its line of nodes as an angle on the picture (ccw from the right),
    with the azimuth in its plane counted counter-clockwise as the viewer sees it."""
    X, Y, u = view_basis(view)
    n = axis / np.linalg.norm(axis)
    if n @ u < 0:
        n = -n
    incl = math.acos(min(1.0, n @ u))
    l = np.cross(u, n)
    if np.linalg.norm(l) < 1e-9:
        l = X.copy()
    l /= np.linalg.norm(l)
    return incl, math.atan2(-(l @ Y), l @ X)


def take_maps(fr, view, pic, take):
    """The take's maps in the picture's grid: stellar light, gas column, stars formed 10 to 100 Myr ago, knots under
    10 Myr; its two nuclei and NGC 2207's disk as seen from the view."""
    W, H, t = pic.W, pic.H, fr["t"]
    sx, sy = project(fr["stars"], view, W)
    gx, gy = project(fr["gas"], view, W)
    form = take.form[take.gas]
    formed = form <= t
    light = grid(sx, sy, W, H, take.lum[take.stars].astype(float))
    light += grid(gx[formed], gy[formed], W, H, take.lum[take.gas][formed].astype(float))
    young = formed & (form > t - 10)
    blue = formed & (form <= t - 10) & (form > t - 100)
    maps = {"light": light, "gas": grid(gx[~formed], gy[~formed], W, H),
            "blue": grid(gx[blue], gy[blue], W, H), "hii": grid(gx[young], gy[young], W, H)}
    c = [np.array(project(np.array([cc]), view, W)).ravel() for cc in fr["cores"]]
    incl, lon = disk_geometry(fr["axes"][0], view)
    return maps, {"c0": c[0], "c1": c[1], "incl": incl, "lon": lon}


# ---------------------------------------------------------------- measures, the same on both sides

def outline(light_tk, pic):
    """match's soft isophotes, the same levels and blur as hubble_score.py, at match's width."""
    k = pic.W // OUT_W
    lo = bin_down(light_tk, k)
    tl = HS.levels(blur(lo, HS.SIGMA), pic.seen, pic.depth)
    return HS.isophotes(pic.levels, tl, pic.seen, pic.depth), tl


def ridges(maps, ppk=None):
    """Ridge lines of the light and the gas together (each over its 99.5th percentile, in decades): the pixels where
    the Hessian's least eigenvalue is among the strongest 15 % over the lit body and the pixel tops its two
    neighbours across the ridge."""
    W = maps["light"].shape[1]
    ppk = ppk or W / 49.0
    s = max(1.0, 0.3 * ppk)
    acc = 0
    for k in ("light", "gas"):
        a = blur(maps[k].astype(float), s)
        ref = max(np.percentile(a, 99.5), 1e-12)
        acc = acc + np.log10(np.maximum(a / ref, 1e-2))
    L = acc / 2
    gy, gx = np.gradient(L)
    hyy, hyx = np.gradient(gy); hxy, hxx = np.gradient(gx)
    hxy = (hxy + hyx) / 2
    root = np.sqrt(((hxx - hyy) / 2) ** 2 + hxy ** 2)
    lmin = (hxx + hyy) / 2 - root
    strength = np.maximum(-lmin, 0)
    # the direction across the ridge: the eigenvector of lmin
    vx, vy = hxy, lmin - hxx
    bad = np.hypot(vx, vy) < 1e-12
    vx = np.where(bad, 1.0, vx); vy = np.where(bad, 0.0, vy)
    nrm = np.hypot(vx, vy); vx, vy = vx / nrm, vy / nrm
    lit = L > -1.5
    if not lit.any():
        return np.zeros_like(L, bool)
    bar = np.percentile(strength[lit], 85)
    yy, xx = np.mgrid[0:L.shape[0], 0:L.shape[1]]
    ok = lit & (strength >= bar) & (strength > 0)
    for sgn in (1, -1):
        nx = np.clip(np.rint(xx + sgn * vx).astype(int), 0, L.shape[1] - 1)
        ny = np.clip(np.rint(yy + sgn * vy).astype(int), 0, L.shape[0] - 1)
        ok &= strength >= strength[ny, nx]
    return ok


def nearest(a, b):
    """For each point of a, the distance to the nearest point of b."""
    if len(a) == 0 or len(b) == 0:
        return np.array([np.inf])
    out = np.empty(len(a))
    for s in range(0, len(a), 2048):
        d = ((a[s:s + 2048, None, :] - b[None, :, :]) ** 2).sum(-1)
        out[s:s + 2048] = np.sqrt(d.min(1))
    return out


def ridge_distance(r_take, r_pic, pic):
    """Mean distance in kpc between the take's ridges and the picture's, both ways, round NGC 2207 (within 20 kpc
    of its nucleus, farther than 5 kpc from IC 2163's mark)."""
    yy, xx = np.mgrid[0:pic.H, 0:pic.W]
    c0, c1 = pic.nuclei
    zone = (np.hypot(xx - c0[0], yy - c0[1]) < ARM_OUT * pic.ppk) & (np.hypot(xx - c1[0], yy - c1[1]) > IC_MASK_KPC * pic.ppk)
    a = np.argwhere(r_take & zone & pic.valid_w).astype(float)
    b = np.argwhere(r_pic & zone & pic.valid_w).astype(float)
    if len(a) == 0 or len(b) == 0:
        return float("inf")
    return float((nearest(a, b).mean() + nearest(b, a).mean()) / 2 / pic.ppk)


def trace_score(tm, pic):
    """How well the take's arms lie on the picture's traced arms (#558). The contrast maps (0.3 kpc over 2.5 kpc, as
    the arms score reads them) of the stars and of the gas are sampled, in log, at the points of NGC 2207's three
    traced arms (`traces.json`, within 20 kpc of the nucleus and away from IC 2163), and at the same points turned
    about the nucleus in the disk's plane by 90, 180 and 270 degrees, which keeps each arm's radii. The gain is the
    first mean less the second's; the score is the take's gain over the picture's own (1 when the take's arms are as
    well on the traces as the picture's, 0 when no better than turned ones), the stars' and the gas's averaged.
    It replaces the two-way mean distance between ridge lines, which gave the picture 0.34 against itself: the
    traces leave out spurs and the tail that ridge lines find. A one-way distance to ridges did no better, the
    ridges being everywhere within a kpc (0.81 against 0.77 for turned traces)."""
    pts = pic.trace_points
    if pts is None:
        return 0.0, 0.0, 0.0
    c0, c1 = pic.nuclei
    g = pic.geo; ci = math.cos(g["incl"]); a = g["lon"]
    rel = pts - c0
    right, up = rel[:, 0] / pic.ppk, -rel[:, 1] / pic.ppk
    p1 = right * math.cos(a) + up * math.sin(a); p2 = (-right * math.sin(a) + up * math.cos(a)) / ci
    R, T = np.hypot(p1, p2), np.arctan2(p2, p1)

    def sky(shift):
        q1, q2 = R * np.cos(T + shift), R * np.sin(T + shift) * ci
        x = c0[0] + (q1 * math.cos(a) - q2 * math.sin(a)) * pic.ppk
        y = c0[1] - (q1 * math.sin(a) + q2 * math.cos(a)) * pic.ppk
        return np.stack([x, y], 1)

    def sample(img, p):
        ix = np.clip(np.rint(p[:, 0] - 0.5).astype(int), 0, pic.W - 1)
        iy = np.clip(np.rint(p[:, 1] - 0.5).astype(int), 0, pic.H - 1)
        return np.log(np.maximum(img[iy, ix], 1e-3))

    def usable(p, valid):
        ok = (p[:, 0] >= 1) & (p[:, 0] < pic.W - 1) & (p[:, 1] >= 1) & (p[:, 1] < pic.H - 1)
        ok &= np.hypot(p[:, 0] - c1[0], p[:, 1] - c1[1]) > IC_MASK_KPC * pic.ppk
        ok &= np.hypot(p[:, 0] - c0[0], p[:, 1] - c0[1]) < ARM_OUT * pic.ppk
        ix = np.clip(np.rint(p[:, 0] - 0.5).astype(int), 0, pic.W - 1); iy = np.clip(np.rint(p[:, 1] - 0.5).astype(int), 0, pic.H - 1)
        return ok & valid[iy, ix]

    shifts = [math.pi / 2, math.pi, 3 * math.pi / 2]
    out = []
    for key, valid in (("light", pic.valid_h), ("gas", pic.valid_w)):
        tmap = contrast_map(tm[key], pic); pmap = pic.contrast[key]
        gains = []
        for img in (tmap, pmap):
            on = [usable(pts, valid)] + [usable(sky(s), valid) for s in shifts]
            if on[0].sum() < 20:
                gains.append(0.0); continue
            first = sample(img, pts)[on[0]].mean()
            rest = [sample(img, sky(s))[o].mean() for s, o in zip(shifts, on[1:]) if o.sum() >= 20]
            gains.append(first - float(np.mean(rest)) if rest else 0.0)
        out.append((gains[0], gains[1]))
    take_gain = float(np.mean([t for t, _ in out])); pic_gain = float(np.mean([p for _, p in out]))
    score = float(np.mean([np.clip(t / p, 0.0, 1.0) if p > 1e-6 else 0.0 for t, p in out]))
    return take_gain, pic_gain, score


def polar(img, valid, geo, pic):
    """NGC 2207's disk deprojected: the map sampled on log-spaced radii (ARM_IN to ARM_OUT kpc) and NT azimuths in
    the disk's plane, counted counter-clockwise from the line of nodes as the viewer sees it; and where the sample is
    seen (inside the frame, in the layer's valid mask, away from IC 2163)."""
    r = np.exp(np.linspace(math.log(ARM_IN), math.log(ARM_OUT), NR))
    th = np.arange(NT) * 2 * math.pi / NT
    R, T = np.meshgrid(r, th, indexing="ij")
    a, ci = geo["lon"], math.cos(geo["incl"])
    p1, p2 = R * np.cos(T), R * np.sin(T) * ci
    right = p1 * math.cos(a) - p2 * math.sin(a)
    up = p1 * math.sin(a) + p2 * math.cos(a)
    x = geo["c0"][0] + right * pic.ppk - 0.5
    y = geo["c0"][1] - up * pic.ppk - 0.5
    ok = (x >= 0) & (x < pic.W - 1) & (y >= 0) & (y < pic.H - 1)
    xc, yc = np.clip(x, 0, pic.W - 1.001), np.clip(y, 0, pic.H - 1.001)
    x0, y0 = xc.astype(int), yc.astype(int); fx, fy = xc - x0, yc - y0
    v = (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy)
         + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)
    ok &= valid[np.rint(yc).astype(int), np.rint(xc).astype(int)]
    ok &= np.hypot(x + 0.5 - geo["c1"][0], y + 0.5 - geo["c1"][1]) > IC_MASK_KPC * pic.ppk
    return r, th, v, ok


def contrast_map(img, pic):
    """The arms against the disk: the map at 0.3 kpc over the map at 2.5 kpc, which takes out the smooth disk and
    any oval in it."""
    a = blur(img.astype(float), 0.3 * pic.ppk)
    b = blur(img.astype(float), 2.5 * pic.ppk)
    return a / np.maximum(b, 1e-3 * max(b.max(), 1e-12))


def spiral(r, th, v, absolute, keep, geo, north):
    """The two-armed spiral of a deprojected contrast map v (and the plain map, for the extent): m = 2's share of
    the m = 1 to 4 power, each at its best winding in a log-polar Fourier transform of each annulus's relative
    contrast; the signed pitch (+ when an arm winds counter-clockwise outwards as the viewer sees it); the phase (the
    arms' position angle on the sky at the middle radius, modulo 180); the width across (FWHM of the arm in the
    unwound profile, kpc at the middle radius); the arm to inter-arm contrast; the radial extent (the radius holding
    90 % of the plain map's m = 2 amplitude). Annuli less than 70 % seen are left out."""
    rows = keep.mean(1) >= 0.7
    if rows.sum() < 6:
        return None
    rr, kk = r[rows], keep[rows]
    vv, aa = v[rows], absolute[rows]
    mean = np.array([vv[j][kk[j]].mean() for j in range(len(rr))])
    rel = np.where(kk, vv / np.maximum(mean[:, None], 1e-12) - 1, 0.0)
    amean = np.array([aa[j][kk[j]].mean() for j in range(len(rr))])
    aa = np.where(kk, aa, amean[:, None])
    F = np.fft.fft(rel, axis=1) / NT              # F[:, m] = mean over theta of rel exp(-i m theta)
    lnr = np.log(rr)
    ps = np.arange(-40, 40.001, 0.1)
    E = np.exp(-1j * np.outer(ps, lnr)) / len(rr)
    power, best = {}, {}
    allowed = np.abs(ps) >= P_MIN        # pitches 45 degrees and under: a ring or an oval (p near 0) is not an arm
    for m in (1, 2, 3, 4):
        A = E @ F[:, m]
        pw = np.where(allowed, np.abs(A) ** 2, 0.0)
        j = int(np.argmax(pw))
        power[m], best[m] = float(pw[j]), (ps[j], A[j])
    share = power[2] / max(sum(power.values()), 1e-30)
    p, A = best[2]
    # the winding is the centroid of the peak's main lobe (down to half its power), not its top: the top of a broad
    # peak moves by tens of degrees between frames that differ by noise (#558)
    A2 = E @ F[:, 2]
    pw2 = np.where(allowed, np.abs(A2) ** 2, 0.0)
    j2 = int(np.argmax(pw2)); lo = j2; hi = j2
    while lo > 0 and pw2[lo - 1] >= 0.5 * pw2[j2] and allowed[lo - 1]:
        lo -= 1
    while hi < len(ps) - 1 and pw2[hi + 1] >= 0.5 * pw2[j2] and allowed[hi + 1]:
        hi += 1
    if hi > lo:
        p = float(np.sum(ps[lo:hi + 1] * pw2[lo:hi + 1]) / np.sum(pw2[lo:hi + 1]))
        A = A2[j2]
    pitch = (math.degrees(math.atan2(-2.0, p)) + 90) % 180 - 90
    phi = -np.angle(A)
    rmid = math.exp((lnr[0] + lnr[-1]) / 2)
    th_arm = (phi - p * math.log(rmid)) / 2
    ci = math.cos(geo["incl"])
    sky = math.atan2(math.sin(th_arm) * ci, math.cos(th_arm)) + geo["lon"]
    phase = pa_of_angle(sky, north) % 180
    psi = (2 * th[None, :] + p * lnr[:, None] - phi + math.pi) % (2 * math.pi) - math.pi
    bins = np.clip(((psi + math.pi) / (2 * math.pi) * 32).astype(int), 0, 31)
    seen = kk.ravel()
    prof = (np.bincount(bins.ravel()[seen], (rel + 1).ravel()[seen], 32)
            / np.maximum(np.bincount(bins.ravel()[seen], None, 32), 1))
    lo, hi = prof.min(), prof.max(); half = (lo + hi) / 2
    j0 = int(np.argmax(prof)); n_above = 1
    for step in (1, -1):
        j = j0
        while n_above < 32:
            j = (j + step) % 32
            if prof[j] < half:
                break
            n_above += 1
    dth = n_above * (2 * math.pi / 32) / 2
    width = rmid * dth * abs(math.sin(math.radians(pitch)))
    amp = np.abs(np.fft.fft(aa, axis=1)[:, 2]) * rr ** 2
    cum = np.cumsum(amp) / max(amp.sum(), 1e-12)
    extent = float(rr[min(int(np.searchsorted(cum, 0.9)), len(rr) - 1)])
    return {"share": share, "pitch": pitch, "phase": phase, "width": width, "contrast": hi / max(lo, 1e-12),
            "extent": extent}


def close(x, y, scale):
    return math.exp(-abs(x - y) / scale)


def ratio(x, y, scale):
    if not (x > 0 and y > 0):
        return 0.0
    return math.exp(-abs(math.log(x / y)) / math.log(scale))


def angle_gap(a, b, period):
    d = abs(a - b) % period
    return min(d, period - d)


def arm_scores(t, p):
    if t is None or p is None:
        return {k: 0.0 for k in ("share", "pitch", "phase", "width", "extent")}
    return {"share": close(t["share"], p["share"], 0.2), "pitch": close(t["pitch"], p["pitch"], 10.0),
            "phase": math.exp(-angle_gap(t["phase"], p["phase"], 180) / 30), "width": ratio(t["width"], p["width"], 2.0),
            "extent": ratio(t["extent"], p["extent"], 1.5)}


def connected(mask, seed):
    """The part of mask joined to the seed pixel (4-neighbours), by repeated growth."""
    y, x = int(seed[1]), int(seed[0])
    if not (0 <= y < mask.shape[0] and 0 <= x < mask.shape[1]):
        return np.zeros_like(mask)
    if not mask[y, x]:
        ys, xs = np.nonzero(mask)
        if not len(ys):
            return np.zeros_like(mask)
        j = int(np.argmin((ys - y) ** 2 + (xs - x) ** 2))
        if (ys[j] - y) ** 2 + (xs[j] - x) ** 2 > 9:
            return np.zeros_like(mask)
        y, x = ys[j], xs[j]
    out = np.zeros_like(mask); out[y, x] = True
    while True:
        g = out.copy()
        g[1:] |= out[:-1]; g[:-1] |= out[1:]; g[:, 1:] |= out[:, :-1]; g[:, :-1] |= out[:, 1:]
        g &= mask
        if g.sum() == out.sum():
            return out
        out = g


def ic2163_measure(levels, seen, c0, c1, ppk, depth, north):
    """IC 2163 on a log light map at match's width: the eye (the region 0.6 decades under its core, within 5 kpc and
    nearer IC 2163 than NGC 2207): length (4 sigma along its major axis, kpc), axis ratio, position angle; the tail
    (lit 1.6 decades under the map's top, joined to IC 2163, beyond 4 kpc on the side away from NGC 2207): length to
    the mean of its farthest 5 %, position angle, width (2.355 sigma across its axis); the bridge: the median level
    over the middle 40 % of the line between the nuclei, in decades under the top."""
    h, w = levels.shape
    yy, xx = np.mgrid[0:h, 0:w] + 0.5
    d1 = np.hypot(xx - c1[0], yy - c1[1]) / ppk; d0 = np.hypot(xx - c0[0], yy - c0[1]) / ppk
    out = {}
    near = seen & (d1 < 1.5)
    core = float(np.percentile(levels[near], 95)) if near.any() else -depth
    eye = connected(seen & (levels > core - EYE_DEC) & (d1 < 5) & (d1 < d0), c1)
    if eye.sum() >= 5:
        ex, ey = xx[eye] - c1[0], yy[eye] - c1[1]
        C = np.cov(np.stack([ex, -ey]))
        lam, vec = np.linalg.eigh(C)
        out["eye_length"] = float(4 * math.sqrt(max(lam[1], 0)) / ppk)
        out["eye_ratio"] = float(math.sqrt(max(lam[0], 0) / max(lam[1], 1e-12)))
        out["eye_pa"] = pa_of_angle(math.atan2(vec[1, 1], vec[0, 1]), north) % 180
    else:
        out.update(eye_length=0.0, eye_ratio=0.0, eye_pa=float("nan"))
    floor = max(-TAIL_DEC, -depth + HS.SKY_MARGIN)
    joined = connected(seen & (levels > floor), c1)
    away = (xx - c1[0]) * (c1[0] - c0[0]) + (yy - c1[1]) * (c1[1] - c0[1]) > 0
    tail = joined & away & (d1 > 4)
    if tail.sum() >= 5:
        r = d1[tail]; i = np.argsort(r)[-max(3, tail.sum() // 20):]
        tx, ty = (xx[tail][i] - c1[0]).mean(), (yy[tail][i] - c1[1]).mean()
        L = math.hypot(tx, ty)
        ax, ay = tx / L, ty / L
        across = (xx[tail] - c1[0]) * (-ay) + (yy[tail] - c1[1]) * ax
        out["tail_length"] = float(L / ppk)
        out["tail_pa"] = pa_of_angle(math.atan2(-ty, tx), north)
        out["tail_width"] = float(2.355 * across.std() / ppk)
    else:
        out.update(tail_length=0.0, tail_pa=float("nan"), tail_width=0.0)
    f = np.linspace(0.3, 0.7, 21)
    bx = np.clip((c0[0] + f * (c1[0] - c0[0])).astype(int), 0, w - 1)
    by = np.clip((c0[1] + f * (c1[1] - c0[1])).astype(int), 0, h - 1)
    vals = levels[by, bx][seen[by, bx]]
    out["bridge"] = float(np.median(vals)) if len(vals) else -depth
    out["bridge_seen"] = bool(out["bridge"] > floor)
    return out


def ic_scores(t, p):
    def ang(a, b, period, scale):
        if not (np.isfinite(a) and np.isfinite(b)):
            return 0.0
        return math.exp(-angle_gap(a, b, period) / scale)
    return {"eye_length": ratio(t["eye_length"], p["eye_length"], 1.5),
            "eye_ratio": close(t["eye_ratio"], p["eye_ratio"], 0.2),
            "eye_pa": ang(t["eye_pa"], p["eye_pa"], 180, 20),
            "tail_length": ratio(t["tail_length"], p["tail_length"], 1.5),
            "tail_width": ratio(t["tail_width"], p["tail_width"], 2.0),
            "tail_pa": ang(t["tail_pa"], p["tail_pa"], 360, 30),
            "bridge": close(t["bridge"], p["bridge"], 0.3)}


def zone_scores(tm, pic):
    s = ZONE_KPC * pic.ppk
    out = {}
    for k, valid in (("gas", pic.valid_w), ("blue", pic.valid_h), ("hii", pic.valid_h)):
        out[k] = max(HS.pearson(blur(tm[k].astype(float), s), blur(pic.maps[k], s), valid), 0.0)
    return out


def compare(tm, geo, pic, ridges_take=None):
    """Every map-based measure of the take's maps (tm, geo) against the picture's, as a dict of parts."""
    parts = {}
    parts["outline"], tl = outline(tm["light"], pic)
    k = pic.W // OUT_W
    tic = ic2163_measure(tl, pic.seen, geo["c0"] / k, geo["c1"] / k, pic.ppk / k, pic.depth, pic.north)
    parts["ic2163_take"], parts["ic2163_picture"] = tic, pic.ic
    parts["ic2163_scores"] = ic_scores(tic, pic.ic)
    parts["ic2163"] = float(np.mean(list(parts["ic2163_scores"].values())))
    arms = {}
    for name, key, valid in (("stars", "light", pic.valid_h), ("gas", "gas", pic.valid_w)):
        s = 0.3 * pic.ppk
        r, th, vt, kt = polar(contrast_map(tm[key], pic), np.ones_like(valid), geo, pic)
        _, _, at, _ = polar(blur(tm[key].astype(float), s), np.ones_like(valid), geo, pic)
        _, _, vp, kp = polar(pic.contrast[key], valid, pic.geo, pic)
        _, _, ap, _ = polar(blur(pic.maps[key], s), valid, pic.geo, pic)
        keep = kt & kp
        mt, mp = spiral(r, th, vt, at, keep, geo, pic.north), spiral(r, th, vp, ap, keep, pic.geo, pic.north)
        if mp is not None and pic.pitch_ref is not None:
            mp["pitch"] = pic.pitch_ref
        sc = arm_scores(mt, mp)
        arms[name] = {"take": mt, "picture": mp, "scores": sc, "score": float(np.mean(list(sc.values())))}
    arms["ridge_kpc"], arms["ridge_chance_kpc"], arms["ridge"] = trace_score(tm, pic)
    parts["arms_detail"] = arms
    # without traces (a synthetic picture) the arms are the stars' and the gas's alone
    parts["arms"] = float((arms["stars"]["score"] + arms["gas"]["score"] + (arms["ridge"] if pic.trace_points is not None else 0.0))
                          / (3 if pic.trace_points is not None else 2))
    parts["zones_detail"] = zone_scores(tm, pic)
    parts["zones"] = float(np.mean(list(parts["zones_detail"].values())))
    return parts



# ---------------------------------------------------------------- gates

def gates(fr, view, pic, take, maps_geo):
    X, Y, u = view_basis(view)
    out = {}
    s = [float(a @ u / np.linalg.norm(a)) for a in fr["axes"]]
    out["spin"] = {"pass": s[0] < 0 < s[1], "ngc2207": round(s[0], 3), "ic2163": round(s[1], 3)}
    d = fr["cores"][1] - fr["cores"][0]
    z = float(d @ u)
    out["behind"] = {"pass": z < 0, "kpc": round(-z, 2)}
    out["orbit"] = orbit_gate(take, fr["t"], X, Y, u, pic.north)
    off = float(np.hypot(*(maps_geo["c1"] - pic.nuclei[1])) / pic.ppk)
    off0 = float(np.hypot(*(maps_geo["c0"] - pic.nuclei[0])) / pic.ppk)
    out["nuclei"] = {"pass": off <= 2.0 and off0 <= 2.0, "ic2163_kpc": round(off, 2), "ngc2207_kpc": round(off0, 2)}
    return out


def sky_pa(d, X, Y, north):
    return pa_of_angle(math.atan2(-(d @ Y), d @ X), north)


def orbit_gate(take, t, X, Y, u, north):
    tr = take.track
    if tr is None or take.peri is None or t <= take.peri:
        return {"pass": False, "why": "before the first passage" if take.peri is not None else "no track"}
    k = (tr["t"] >= take.peri) & (tr["t"] <= t)
    if k.sum() < 2:
        return {"pass": False, "why": "less than two stored positions since the first passage"}
    d = tr["d"][k]
    px, py = d @ X, -(d @ Y)
    ang = np.unwrap(np.arctan2(py, px))
    turned = float(math.degrees(ang[-1] - ang[0]))
    pa0, pa1 = sky_pa(d[0], X, Y, north), sky_pa(d[-1], X, Y, north)
    j = int(np.argmin(abs(tr["t"] - t))); j0, j1 = max(j - 3, 0), min(j + 3, len(tr["t"]) - 1)
    L = np.cross(tr["d"][j], tr["d"][j1] - tr["d"][j0])
    tilt = math.degrees(math.acos(min(1.0, abs(L @ u) / max(np.linalg.norm(L), 1e-12))))
    west0 = 180 < pa0 < 360
    east1 = 0 < pa1 < 180
    return {"pass": bool(turned > 0 and west0 and east1), "turned_deg": round(turned, 1), "pa_at_passage": round(pa0, 1),
            "pa_now": round(pa1, 1), "tilt_deg": round(tilt, 1), "sense": "ccw" if (L @ u) > 0 else "cw"}


def motion(take, fr, view, W):
    """The particles' own turn on the picture between this stored frame and the next: + counter-clockwise."""
    i = fr["i"]
    if i + 1 >= len(take.times):
        return None
    t2, xyz2, _, _ = TAILS.read_frame(take.folder, take.times[i + 1])
    cores2 = [HS.core(xyz2[b]) for b in take.bulge]
    X, Y, u = view_basis(view)
    out = []
    for g in (0, 1):
        sel = take.stars[take.galaxy[take.stars] == g]
        a = fr["xyz"][sel] - fr["cores"][g]; b = xyz2[sel] - cores2[g]
        ax, ay = a @ X, -(a @ Y); bx, by = b @ X, -(b @ Y)
        R = np.hypot(ax, ay); k = (R > 1.5) & (R < 5)
        turn = np.arctan2(ax[k] * by[k] - ay[k] * bx[k], ax[k] * bx[k] + ay[k] * by[k])
        out.append({"median_turn_deg": round(float(math.degrees(np.median(turn))), 2),
                    "ccw_share": round(float((turn > 0).mean()), 3)})
    return out


# ---------------------------------------------------------------- the judge

def load_weights(path):
    w = json.load(open(path))
    return w


def search(fr, base, span, pic, take, weights):
    """The view kept at a frame: the best outline, less a penalty for IC 2163's offset, over trial_views."""
    best = None
    k = pic.W // OUT_W
    pen = weights.get("searchOffsetPenaltyPerKpc", 0.1)
    for off, v in trial_views(base, span):
        v = pinned(v, fr["cores"][0], pic.nuclei[0], pic.W)
        sx, sy = project(fr["stars"][::2], v, pic.W)
        lt = grid(sx, sy, pic.W, pic.H, take.lum[take.stars][::2].astype(float), k)
        tl = HS.levels(blur(lt, HS.SIGMA), pic.seen, pic.depth)
        o = HS.isophotes(pic.levels, tl, pic.seen, pic.depth)
        c1 = np.array(project(np.array([fr["cores"][1]]), v, pic.W)).ravel()
        dist = float(np.hypot(*(c1 - pic.nuclei[1])) / pic.ppk)
        j = o - pen * dist
        if best is None or j > best[0]:
            best = (j, v, off)
    return best[1], best[2]


def search_wide(fr, base, span, pic, take, weights, rounds=3):
    """`search`, carried on from the best view while that view sits at the span's limit (#558): up to `rounds` more
    searches, each centred on the last best, so the view is found when the match is more than the span away and
    the offset reported (from `base`) says how far it went."""
    view, off = search(fr, base, span, pic, take, weights)
    if span <= 0:
        return view, off
    for _ in range(rounds):
        if off[0] < span * 0.99 and abs(off[1]) < span * 0.99:
            break
        view, off = search(fr, view, span, pic, take, weights)
    X0, Y0, u0 = view_basis(base); X, Y, u = view_basis(view)
    tilt = math.degrees(math.acos(max(-1.0, min(1.0, float(u @ u0)))))
    roll = math.degrees(math.atan2(float(np.cross(X0, X) @ u0), float(X0 @ X)))
    return view, (tilt, roll)


def judge_frame(take, i, base, span, pic, weights, fr=None):
    fr = fr or take.frame(i)
    view, off = search_wide(fr, base, span, pic, take, weights)
    tm, geo = take_maps(fr, view, pic, take)
    parts = compare(tm, geo, pic)
    lum = take.lum.astype(float)
    sel = np.concatenate([take.stars, take.gas[take.form[take.gas] <= fr["t"]]])
    l0 = lum[sel][take.galaxy[sel] == 0].sum(); l1 = lum[sel][take.galaxy[sel] == 1].sum()
    target = weights.get("luminosityTarget", 0.6)
    parts["luminosity_ratio"] = float(l1 / max(l0, 1e-12))
    parts["luminosity"] = ratio(parts["luminosity_ratio"], target, 2.0)
    g = gates(fr, view, pic, take, geo)
    scores = {k: parts[k] for k in ("outline", "arms", "ic2163", "zones", "luminosity")}
    W = weights["scores"]
    total = sum(W[k] * scores[k] for k in W) / sum(W.values())
    after = fr["t"] - take.peri if take.peri is not None else None
    return {"myr": round(fr["t"], 2), "after_passage": None if after is None else round(after, 1),
            "frame": int(i), "view": rounded(view),
            "view_offset": {"tilt_deg": round(off[0], 2), "roll_deg": round(off[1], 2)},
            "gates": g, "passes": all(x["pass"] for x in g.values()),
            "scores": {k: round(v, 4) for k, v in scores.items()}, "total": round(total, 4),
            "parts": rounded(parts), "_fr": fr}


def rounded(x):
    if isinstance(x, dict):
        return {k: rounded(v) for k, v in x.items()}
    if isinstance(x, (list, tuple)):
        return [rounded(v) for v in x]
    if isinstance(x, (float, np.floating)):
        return round(float(x), 4) if np.isfinite(x) else None
    if isinstance(x, np.bool_):
        return bool(x)
    return x


def window(take, a):
    t = take.times
    lo, hi = t[0], t[-1]
    if a.after_passage:
        if take.peri is None:
            sys.exit("judge.py: no first passage in curves-hires.csv for --after-passage")
        x, y = (float(v) for v in a.after_passage.split(":"))
        lo, hi = take.peri + x, take.peri + y
    if a.lo is not None:
        lo = a.lo
    if a.hi is not None:
        hi = a.hi
    idx = [i for i in range(len(t)) if lo - 1e-6 <= t[i] <= hi + 1e-6]
    return idx[::a.stride]


def block(scene, row):
    g = row["gates"]; s = row["scores"]; p = row["parts"]; a = p["arms_detail"]
    ok = lambda x: "pass" if x["pass"] else "FAIL"
    o = g["orbit"]
    lines = [
        f"{scene}: {row['myr']:.1f} Myr, {row['after_passage']} Myr after the first passage, frame {row['frame']}",
        f"  view  elevation {row['view']['elevation']:.2f}  azimuth {row['view']['azimuth']:.2f}  roll {row['view']['roll']:.2f}"
        f"  (tilted {row['view_offset']['tilt_deg']:.1f}, rolled {row['view_offset']['roll_deg']:.1f} from the held view)",
        f"  gate 1 spin    {ok(g['spin'])}   NGC 2207 {g['spin']['ngc2207']:+.2f}, IC 2163 {g['spin']['ic2163']:+.2f}"
        + (f"   (motion: {row['motion'][0]['median_turn_deg']:+.2f} and {row['motion'][1]['median_turn_deg']:+.2f} deg a frame)" if row.get("motion") else ""),
        f"  gate 2 behind  {ok(g['behind'])}   IC 2163 behind by {g['behind']['kpc']:+.1f} kpc",
        f"  gate 3 orbit   {ok(o)}   " + (f"turned {o['turned_deg']:+.0f} deg on the picture, PA {o['pa_at_passage']:.0f} at the passage, "
                                       f"{o['pa_now']:.0f} now, orbit {o['tilt_deg']:.0f} deg from face on ({o['sense']})" if "turned_deg" in o else o.get("why", "")),
        f"  gate 4 nuclei  {ok(g['nuclei'])}   IC 2163 {g['nuclei']['ic2163_kpc']:.2f} kpc from its mark",
        f"  outline {s['outline']:.3f}  arms {s['arms']:.3f}  IC 2163 {s['ic2163']:.3f}  zones {s['zones']:.3f}  "
        f"luminosity {s['luminosity']:.3f} (ratio {p['luminosity_ratio']:.2f})   total {row['total']:.3f}",
    ]
    for name in ("stars", "gas"):
        t, q = a[name]["take"], a[name]["picture"]
        if t and q:
            lines.append(f"  arms on the {name:5s}: m2 share {t['share']:.2f}/{q['share']:.2f}  pitch {t['pitch']:+.0f}/{q['pitch']:+.0f}  "
                         f"phase {t['phase']:.0f}/{q['phase']:.0f}  width {t['width']:.2f}/{q['width']:.2f} kpc  "
                         f"extent {t['extent']:.1f}/{q['extent']:.1f} kpc  -> {a[name]['score']:.2f}")
    lines.append(f"  traced arms: the take's contrast gain on them {a['ridge_kpc']:.2f} (the picture's {a['ridge_chance_kpc']:.2f}, in ln) -> {a['ridge']:.2f}")
    it, ip = p["ic2163_take"], p["ic2163_picture"]
    f = lambda x: "nan" if x is None else f"{x:.1f}"
    lines.append(f"  IC 2163 eye {f(it['eye_length'])}/{f(ip['eye_length'])} kpc, ratio {it['eye_ratio']:.2f}/{ip['eye_ratio']:.2f}, "
                 f"PA {f(it['eye_pa'])}/{f(ip['eye_pa'])}; tail {f(it['tail_length'])}/{f(ip['tail_length'])} kpc at PA "
                 f"{f(it['tail_pa'])}/{f(ip['tail_pa'])}, {f(it['tail_width'])}/{f(ip['tail_width'])} wide; bridge "
                 f"{it['bridge']:.2f}/{ip['bridge']:.2f} dec")
    z = p["zones_detail"]
    lines.append(f"  zones gas {z['gas']:.2f}  blue {z['blue']:.2f}  HII {z['hii']:.2f}   (take/picture)")
    return "\n".join(lines)


FLAT = ["scene", "myr", "after_passage", "passes", "spin", "behind", "orbit", "nuclei", "spin_ngc2207", "spin_ic2163",
        "behind_kpc", "orbit_turned_deg", "orbit_tilt_deg", "ic2163_offset_kpc", "outline", "arms", "ic2163", "zones",
        "luminosity", "luminosity_ratio", "total", "elevation", "azimuth", "roll", "arms_share", "arms_pitch", "arms_turns",
        "arms_trace"]


def flat(scene, row):
    g = row["gates"]
    return {"scene": scene, "myr": row["myr"], "after_passage": row["after_passage"], "passes": int(row["passes"]),
            "spin": int(g["spin"]["pass"]), "behind": int(g["behind"]["pass"]), "orbit": int(g["orbit"]["pass"]),
            "nuclei": int(g["nuclei"]["pass"]), "spin_ngc2207": g["spin"]["ngc2207"], "spin_ic2163": g["spin"]["ic2163"],
            "behind_kpc": g["behind"]["kpc"], "orbit_turned_deg": g["orbit"].get("turned_deg"),
            "orbit_tilt_deg": g["orbit"].get("tilt_deg"), "ic2163_offset_kpc": g["nuclei"]["ic2163_kpc"],
            **row["scores"], "luminosity_ratio": row["parts"]["luminosity_ratio"], "total": row["total"],
            **{k: row["view"][k] for k in ("elevation", "azimuth", "roll")}, **arms_columns(row)}


def arms_columns(row):
    """NGC 2207's two-armed pattern in the take at this frame (the stars' contrast map): the m = 2 share of the power,
    the winding in degrees, the turns one arm makes between 3 and 12 kpc (ln(12/3) / (2 pi tan pitch)), the score on
    the traced arms."""
    t = row["parts"]["arms_detail"]["stars"]["take"]
    if not t:
        return {"arms_share": None, "arms_pitch": None, "arms_turns": None, "arms_trace": row["parts"]["arms_detail"]["ridge"]}
    turns = math.log(4) / (2 * math.pi * math.tan(math.radians(max(abs(t["pitch"]), 1.0))))
    return {"arms_share": round(t["share"], 3), "arms_pitch": round(t["pitch"], 1), "arms_turns": round(turns, 2),
            "arms_trace": round(row["parts"]["arms_detail"]["ridge"], 3)}


_JOB = {}


def _one(i):
    j = _JOB
    r = judge_frame(j["take"], i, j["view"], j["span"], j["pic"], j["weights"])
    r.pop("_fr", None)
    return r


def run(scene, view, span, pic, weights, idx, every=4, use_gates=True, take=None, quiet=False, jobs=1):
    """Judge every frame of idx (in `jobs` processes); return the best row (with its particles' motion) and every
    row."""
    take = take or Take(scene, every)
    _JOB.update(take=take, view=view, span=span, pic=pic, weights=weights)
    if jobs > 1 and len(idx) > 1:
        import multiprocessing as mp
        with mp.get_context("fork").Pool(jobs) as pool:
            rows = pool.map(_one, idx, chunksize=1)
    else:
        rows = [_one(i) for i in idx]
    if not quiet:
        for r in rows:
            print(f"  {r['myr']:7.1f} Myr  total {r['total']:.3f}  gates "
                  f"{''.join('+' if x['pass'] else '-' for x in r['gates'].values())}", file=sys.stderr)
    pool_ = [r for r in rows if r["passes"]] if use_gates else rows
    best = max(pool_, key=lambda r: r["total"]) if pool_ else None
    if best is not None:
        fr = take.frame(best["frame"])
        best["motion"] = motion(take, fr, best["view"], pic.W)
    return best, rows


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("scene")
    ap.add_argument("--view", default=os.path.join(REF, "earth-view.json"))
    ap.add_argument("--span", type=float, default=10.0)
    ap.add_argument("--picture", default=os.path.join(REF, "picture"))
    ap.add_argument("--weights", default=os.path.join(REF, "judge-weights.json"))
    ap.add_argument("--from", dest="lo", type=float); ap.add_argument("--to", dest="hi", type=float)
    ap.add_argument("--after-passage")
    ap.add_argument("--stride", type=int, default=1)
    ap.add_argument("--every", type=int, default=4)
    ap.add_argument("--out"); ap.add_argument("--csv"); ap.add_argument("--along")
    ap.add_argument("--no-gates", action="store_true")
    ap.add_argument("--jobs", type=int, default=min(4, os.cpu_count() or 1))
    a = ap.parse_args()
    t0 = time.time()
    pic = Picture(a.picture)
    weights = load_weights(a.weights)
    base = read_view(a.view)
    take = Take(a.scene, a.every)
    idx = window(take, a)
    if not idx:
        sys.exit("judge.py: no stored frame in the window")
    best, rows = run(a.scene, base, a.span, pic, weights, idx, a.every, not a.no_gates, take, jobs=a.jobs)
    name = os.path.basename(os.path.normpath(a.scene))
    if a.along:
        with open(a.along, "w", newline="") as f:
            wr = csv.DictWriter(f, FLAT); wr.writeheader()
            for r in rows:
                wr.writerow(flat(name, r))
    secs = time.time() - t0
    if best is None:
        top = max(rows, key=lambda r: r["total"])
        top["motion"] = motion(take, take.frame(top["frame"]), top["view"], pic.W)
        print(f"{name}: no frame passes every gate; the best total, gates aside:")
        print(block(name, top))
        out = dict(top, dropped=True)
    else:
        print(block(name, best))
        out = dict(best, dropped=False)
    out.update(scene=name, seconds=round(secs, 1), frames=len(rows), gated=not a.no_gates,
               picture=os.path.abspath(a.picture), span=a.span)
    print(f"  {len(rows)} frames in {secs:.0f} s")
    if a.out:
        json.dump(out, open(a.out, "w"), indent=1)
    if a.csv:
        new = not os.path.exists(a.csv)
        with open(a.csv, "a", newline="") as f:
            wr = csv.DictWriter(f, FLAT + ["dropped"])
            if new:
                wr.writeheader()
            wr.writerow(dict(flat(name, out), dropped=int(out["dropped"])))
    sys.exit(0 if best is not None or a.no_gates else 3)


if __name__ == "__main__":
    main()
