#!/usr/bin/env python3
"""dust-clouds.py <scene folder> --myr 395:410 | --frames 63,64 | --all [--work DIR]

What a take's gas says about its dust clouds (#583, docs/notes/dust-clouds.md), written beside the take for
`look.dustClouds` to draw: one file a stored frame, <scene folder>/clouds/frame-NNNN.clouds.

A take's gas is warm: a gas particle moves at 20 to 30 km/s against its neighbours, so nothing fine can ride
one particle (docs/notes/dust-clouds-spike.md). What the run gives is its mean flow. At each stored frame one
gas particle in eight is an anchor: the mean velocity of its 256 nearest gas particles of the same galaxy, the
gradient of that velocity, and the local mid-plane of the gas layer. One gas particle in three bears a cloud,
one after another, each for a life of 25 to 50 Myr drawn once per particle. A cloud is born where its particle
is at the stored frame nearest its birth and is from then on that point carried by the mean flow, with the
deformation the flow gives a small blob riding with it.

A record, one a cloud alive at the frame (72 bytes, little endian), sorted by particle:

    centre      3 float32   kpc, drawn 0.6 of the way to the gas layer's mid-plane where the gas is a sheet
                            (the dust settles: a take's gas layer is several times thicker than a dust lane)
    velocity    3 float32   the mean flow there, kpc a time unit of the take
    deformation 9 float16   the flow's map since birth, row by row, its stretches held within 4
    normal      3 float16   the gas layer's normal there
    gather      float16     the dust it bears against the mean: the gas density at it over a kiloparsec round
    density     float16     the logarithm of the gas density at it over the median
    birth, life 2 float32   time units of the take
    particle    uint32      the gas particle that bears it
    cycle       uint16      which of that particle's clouds it is
    lit         float16     the young stars round it: each gas particle of its galaxy that formed its star in the
                            last 25 Myr, less with its age (5 Myr) and with its distance (80 pc)
    rise        float16     kpc along the normal that settling took from it: its gas's own height, less its own
    galaxy      uint8
    lace        uint8       1 to 255: a lace drawn where its particle stood at the stored frame --lace-from and
                            carried by the matter since, which the shear winds into filaments; 0 for none

after a header of 32 bytes: "SILLAGEC", version 1 (uint32), the count (uint32), the stored frame (uint32), its
time (float32, time units of the take), megayears to a time unit (float32), and how many gas particles there
are to one that bears a cloud (uint32).

The flow fields are kept in --work (default <scene folder>/clouds/work, about 17 MB a stored frame) so that
another frame is prepared without building them again: a frame takes those of the nine stored frames before
it and of the one after. About 20 s a field and 40 s a frame on a laptop.

    uv run --with numpy --with scipy scripts/dust-clouds.py <scene folder> --myr 395:410
"""
import argparse
import json
import os
import struct
import sys
import time

import numpy as np
from scipy.spatial import cKDTree

MYR = 4.71                   # megayears in one time unit of the solver (Physics.megayearsPerTimeUnit)
GAS = 2                      # the component drawn as dust
VERSION = 1
RECORD = np.dtype([("centre", "<f4", 3), ("velocity", "<f4", 3), ("deformation", "<f2", 9), ("normal", "<f2", 3),
                   ("gather", "<f2"), ("density", "<f2"), ("birth", "<f4"), ("life", "<f4"),
                   ("particle", "<u4"), ("cycle", "<u2"), ("lit", "<f2"), ("rise", "<f2"), ("galaxy", "u1"),
                   ("lace", "u1")])
assert RECORD.itemsize == 72

EVERY = 3                    # one gas particle in three bears a cloud
ANCHOR_EVERY = 8             # one gas particle in eight is an anchor of the flow
K_VELOCITY = 256             # neighbours the mean velocity and its gradient are read on
K_PLANE = 1024               # anchors the layer's mid-plane is read on (about a kiloparsec round)
K_LOCAL = 32                 # neighbours a particle's gas density is read on
SUBSTEPS = 3                 # midpoint steps per stored frame
PERIOD = (25.0, 50.0)        # Myr: a cloud's life, drawn per particle
STRETCH = 4.0                # the most the flow may stretch or squeeze a cloud along one axis
SETTLE = 0.4                 # the dust's height above the gas layer's mid-plane, against the gas's own
GATHER_MOST = 4.0            # the most dust a cloud bears against the mean, or the nuclei would hold a third
YOUNG = (25.0, 5.0, 0.08)     # the stars that light a cloud: formed in the last 25 Myr, fading in 5, within 80 pc


class Take:
    """A take's stored frames (RecordingFile.swift, version 7)."""

    def __init__(self, folder):
        self.path = os.path.join(folder, "take.sillage")
        with open(self.path, "rb") as f:
            magic, version, n_head = f.read(8), *struct.unpack("<QQ", f.read(16))
            if magic != b"SILLAGE\n" or version != 7:
                raise SystemExit(f"{self.path}: not a version 7 take")
            head = json.loads(f.read(n_head))
        base = 24 + n_head
        n, g, frames = head["particleCount"], head["galaxyCount"], head["frameCount"]
        self.n, self.galaxies, self.frames = n, g, frames

        def field(k, kind):
            return np.fromfile(self.path, kind, n, offset=base + 4 * k * n)
        self.formation = field(2, np.float32).astype(np.float64)        # when a gas particle forms its star
        self.component = field(5, np.uint32)
        self.galaxy = field(6, np.uint32)
        off = base + 28 * n
        fr = np.fromfile(self.path, np.float32, frames * 8, offset=off).reshape(frames, 8)
        self.times = fr[:, 0].astype(np.float64)                        # time units of the take
        self._origin, self._extent = fr[:, 1:4].astype(np.float64), fr[:, 4].astype(np.float64)
        off += frames * 32 + frames * (g - 1) * 12 + frames * g * 16
        self._positions = np.memmap(self.path, np.uint64, "r", offset=off, shape=(frames, n))

    def positions(self, frame, which):
        w = np.asarray(self._positions[frame][which])
        scale = self._extent[frame] / float((1 << 21) - 1)
        out = np.empty((len(w), 3), np.float64)
        for axis, shift in enumerate((0, 21, 42)):
            out[:, axis] = ((w >> np.uint64(shift)) & np.uint64(0x1FFFFF)).astype(np.float64) * scale \
                + self._origin[frame, axis]
        return out


def h64(x):
    """A 64-bit mix (splitmix64's finaliser) of an array of integers."""
    x = np.asarray(x, np.uint64).copy()
    x ^= x >> np.uint64(30)
    x *= np.uint64(0xBF58476D1CE4E5B9)
    x ^= x >> np.uint64(27)
    x *= np.uint64(0x94D049BB133111EB)
    x ^= x >> np.uint64(31)
    return x


def u01(ids, salt):
    return (h64(np.asarray(ids, np.uint64) * np.uint64(0x9E3779B97F4A7C15) + np.uint64(salt)) >> np.uint64(11)) \
        * (1.0 / (1 << 53))


def schedule(ids, t):
    """Each particle's cloud at time t (time units): which of its clouds, when it was born, how long it
    lives. A particle bears one cloud after another, each for a life drawn once per particle, the first at
    a phase of its own."""
    life = (PERIOD[0] + (PERIOD[1] - PERIOD[0]) * u01(ids, 1)) / MYR
    phase = life * u01(ids, 2)
    cycle = np.floor((t + phase) / life)
    return cycle.astype(np.int64), cycle * life - phase, life


class Field:
    """The anchors of one stored frame: place, mean velocity (kpc a time unit), its gradient, the mid-plane."""

    def __init__(self, data):
        self.galaxy = data["galaxy"]
        self.x, self.v, self.L = (data[k].astype(np.float64) for k in ("x", "v", "L"))
        self.mid, self.normal, self.sheet = data["mid"].astype(np.float64), data["normal"].astype(np.float64), data["sheet"]
        self.time = float(data["time"])
        self.of = {int(g): np.nonzero(self.galaxy == g)[0] for g in np.unique(self.galaxy)}
        self.tree = {g: cKDTree(self.x[i]) for g, i in self.of.items()}

    def nearest(self, points, galaxy):
        out = np.zeros(len(points), np.int64)
        for g, i in self.of.items():
            m = galaxy == g
            if m.any():
                out[m] = i[self.tree[g].query(points[m], workers=-1)[1]]
        return out

    def velocity(self, points, galaxy):
        a = self.nearest(points, galaxy)
        return self.v[a] + np.einsum("nij,nj->ni", self.L[a], points - self.x[a]), self.L[a]


def flow_field(take, frame, gas, work, log):
    path = os.path.join(work, f"flow-{frame:04d}.npz")
    if os.path.exists(path):
        return Field(np.load(path))
    t0 = time.time()
    galaxy = take.galaxy[gas].astype(np.int8)
    x = take.positions(frame, gas)
    before, after = max(frame - 1, 0), min(frame + 1, take.frames - 1)
    vel = (take.positions(after, gas) - take.positions(before, gas)) / (take.times[after] - take.times[before])
    anchors = np.arange(0, len(gas), ANCHOR_EVERY)
    n = len(anchors)
    v, L = np.zeros((n, 3)), np.zeros((n, 3, 3))
    mid, normal, sheet = np.zeros((n, 3)), np.zeros((n, 3)), np.zeros(n)
    for g in np.unique(galaxy):
        mine = np.nonzero(galaxy == g)[0]
        q = np.nonzero(galaxy[anchors] == g)[0]
        tree, coarse = cKDTree(x[mine]), cKDTree(x[anchors[q]])
        for s in range(0, len(q), 20000):
            rows = q[s:s + 20000]
            # the layer: the anchors around, about a kiloparsec, wider than the layer is thick
            _, i = coarse.query(x[anchors[rows]], k=min(K_PLANE, len(q)), workers=-1)
            p = x[anchors[q[i]]]
            c = p.mean(1)
            p -= c[:, None]
            w, e = np.linalg.eigh(np.einsum("nki,nkj->nij", p, p) / p.shape[1])
            mid[rows], normal[rows] = c, e[:, :, 0]
            sheet[rows] = np.clip((0.9 - np.sqrt(w[:, 0] / w[:, 1])) / 0.4, 0.0, 1.0)      # 1 a sheet, 0 a heap
            # the mean velocity and its gradient: the gas particles around
            _, i = tree.query(x[anchors[rows]], k=min(K_VELOCITY, len(mine)), workers=-1)
            i = mine[i]
            p = x[i]
            centre = p.mean(1)
            p -= centre[:, None]
            u = vel[i]
            um = u.mean(1)
            u -= um[:, None]
            pp = np.einsum("nki,nkj->nij", p, p)
            ridge = (np.trace(pp, axis1=1, axis2=2) * 1e-3)[:, None, None] * np.eye(3)
            grad = np.einsum("nki,nkj->nij", u, p) @ np.linalg.inv(pp + ridge)
            L[rows] = grad
            v[rows] = um + np.einsum("nij,nj->ni", grad, x[anchors[rows]] - centre)
    np.savez(path, frame=frame, time=take.times[frame], galaxy=galaxy[anchors], x=x[anchors].astype(np.float32),
             v=v.astype(np.float32), L=L.astype(np.float32), mid=mid.astype(np.float32),
             normal=normal.astype(np.float32), sheet=sheet.astype(np.float32))
    log(f"  flow at frame {frame}: {n} anchors, {time.time() - t0:.0f} s")
    return Field(np.load(path))


def advect(points, galaxy, fields, start, end):
    """Points carried through the mean flow from stored frame `start` to a later one, and the gradient of
    that map at each: how a small blob riding with the point has been turned and stretched."""
    x = np.array(points, np.float64)
    F = np.tile(np.eye(3), (len(x), 1, 1))
    for g in range(start, end):
        a, b = fields[g], fields[g + 1]
        dt = (b.time - a.time) / SUBSTEPS
        for s in range(SUBSTEPS):
            w0, wm = s / SUBSTEPS, (s + 0.5) / SUBSTEPS
            va, _ = a.velocity(x, galaxy)
            vb, _ = b.velocity(x, galaxy)
            half = x + 0.5 * dt * ((1 - w0) * va + w0 * vb)
            va, La = a.velocity(half, galaxy)
            vb, Lb = b.velocity(half, galaxy)
            x = x + dt * ((1 - wm) * va + wm * vb)
            A = dt * ((1 - wm) * La + wm * Lb)
            F = (np.eye(3) + A + 0.5 * (A @ A)) @ F
    return x, F


def tame(F, limit=STRETCH):
    """F with its stretches held within [1 / limit, limit], and no mirror."""
    u, s, vt = np.linalg.svd(F)
    flip = np.linalg.det(u @ vt) < 0
    u[flip, :, 2] *= -1
    return (u * np.clip(s, 1.0 / limit, limit)[:, None, :]) @ vt


LACE = ((2.4, 1.0), (1.0, 0.7), (0.4, 0.5))   # kpc and weight of each scale of the lace
LACE_BACK = 8                                 # stored frames before the first asked for, by default


def lace(x):
    """A lace over the places `x` (kpc), 0 to 1: at each scale the thin sheets where a smooth random field
    crosses zero, which a disk cuts along a net of curves."""
    rng = np.random.default_rng(583)
    total = np.zeros(len(x))
    for wavelength, weight in LACE:
        n = np.zeros(len(x))
        for _ in range(12):
            d = rng.normal(size=3)
            k = 2.0 * np.pi / wavelength * rng.uniform(0.7, 1.4) / np.linalg.norm(d)
            n += np.cos(x @ d * k + rng.uniform(0.0, 2.0 * np.pi))
        total += weight * np.exp(-0.5 * (n / np.sqrt(6.0) / 0.45) ** 2)
    return total / sum(w for _, w in LACE)


def prepare(take, frame, gas, bearers, work, out, log, lace_from=None):
    t0 = time.time()
    t = take.times[frame]
    step = float(np.median(np.diff(take.times)))
    lag = int(np.ceil(PERIOD[1] / MYR / step)) + 1
    first = max(frame - lag, 0)
    fields = {g: flow_field(take, g, gas, work, log) for g in range(first, frame + 1)}
    here = fields[frame]

    carriers = gas[take.formation[gas] > t]                 # gas that has not formed its star: it bears dust
    galaxy = take.galaxy[carriers].astype(np.int8)
    now = take.positions(frame, carriers)
    # the gas density at each carrier, and a kiloparsec round
    local = np.zeros(len(carriers))
    wide = np.zeros(len(carriers))
    for g in np.unique(galaxy):
        m = np.nonzero(galaxy == g)[0]
        k = min(K_LOCAL, len(m) - 1)
        local[m] = k / np.maximum(cKDTree(now[m]).query(now[m], k=k + 1, workers=-1)[0][:, k], 1e-6) ** 3
        thin = m[::16]
        k = min(64, len(thin))
        wide[m] = k * 16 / np.maximum(cKDTree(now[thin]).query(now[m], k=k, workers=-1)[0][:, -1], 1e-6) ** 3
    share = np.clip(local / wide, 0.05, GATHER_MOST)
    share /= share.mean()
    density = np.log(local / np.median(local))

    mine = carriers[np.isin(carriers, bearers, assume_unique=True)]
    which = take.galaxy[mine].astype(np.int8)
    cycle, birth, life = schedule(mine, t)
    born = np.clip(np.rint((birth - take.times[0]) / step).astype(int), first, frame)
    # the stored frame nearest a birth, whatever the frame being written
    for shift in (-1, 1):
        other = np.clip(born + shift, first, frame)
        closer = np.abs(take.times[other] - birth) < np.abs(take.times[born] - birth)
        born[closer] = other[closer]
    centre = take.positions(frame, mine)
    F = np.tile(np.eye(3), (len(mine), 1, 1))
    for b in range(first, frame):
        m = np.nonzero(born == b)[0]
        if len(m) == 0:
            continue
        centre[m], f = advect(take.positions(b, mine[m]), which[m], fields, b, frame)
        F[m] = tame(f)
    velocity, _ = here.velocity(centre, which)
    a = here.nearest(centre, which)
    # dust settles towards the layer's mid-plane where the gas is a sheet
    height = np.einsum("ni,ni->n", centre - here.mid[a], here.normal[a])
    keep = SETTLE + (1.0 - SETTLE) * (1.0 - here.sheet[a])
    settled = centre - ((1.0 - keep) * height)[:, None] * here.normal[a]
    # the gas where the cloud is now: the carrier nearest it
    at = np.zeros(len(mine), np.int64)
    for g in np.unique(galaxy):
        m, c = np.nonzero(galaxy == g)[0], np.nonzero(which == g)[0]
        if len(c):
            at[c] = m[cKDTree(now[m]).query(centre[c], workers=-1)[1]]
    gather = share[at]
    gather /= gather.mean()
    # the young stars round each cloud: the gas of its galaxy that has just formed its star
    lit = np.zeros(len(mine))
    age = (t - take.formation[gas]) * MYR
    young = gas[(age >= 0.0) & (age < YOUNG[0])]
    if len(young):
        fresh = np.exp(-(t - take.formation[young]) * MYR / YOUNG[1])
        stars, star_galaxy = take.positions(frame, young), take.galaxy[young].astype(np.int8)
        for g in np.unique(star_galaxy):
            s, c = np.nonzero(star_galaxy == g)[0], np.nonzero(which == g)[0]
            if len(c) == 0:
                continue
            k = min(24, len(s))
            d, i = cKDTree(stars[s]).query(settled[c], k=k, distance_upper_bound=3.0 * YOUNG[2], workers=-1)
            d, i = d.reshape(len(c), k), np.minimum(i.reshape(len(c), k), len(s) - 1)
            lit[c] = (np.where(np.isfinite(d), fresh[s][i], 0.0) * np.exp(-0.5 * (np.minimum(d, 9.0) / YOUNG[2]) ** 2)).sum(1)

    records = np.zeros(len(mine), RECORD)
    records["centre"], records["velocity"] = settled, velocity
    records["deformation"] = F.reshape(-1, 9)
    records["normal"] = here.normal[a]
    records["gather"], records["density"] = gather, density[at]
    records["birth"], records["life"] = birth, life
    records["particle"], records["cycle"], records["galaxy"] = mine, cycle & 0xFFFF, which
    if lace_from is not None:
        records["lace"] = 1 + np.round(254.0 * lace(take.positions(lace_from, mine))).astype(np.uint8)
    records["lit"], records["rise"] = np.minimum(lit, 1000.0), np.clip((1.0 - keep) * height, -30.0, 30.0)
    with open(out + ".part", "wb") as f:
        f.write(b"SILLAGEC" + struct.pack("<IIIffI", VERSION, len(records), frame, t, MYR, EVERY))
        f.write(records.tobytes())
    os.replace(out + ".part", out)
    s = np.linalg.svd(F, compute_uv=False)
    log(f"frame {frame} at {t * MYR:.2f} Myr: {len(records)} clouds, stretched {np.median(s[:, 0]):.2f} and squeezed"
        f" {np.median(s[:, 2]):.2f} (median), {(lit > 0.05).mean():.1%} lit by young stars, {time.time() - t0:.0f} s")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("scene")
    p.add_argument("--myr", help="first:last, megayears of the take")
    p.add_argument("--frames", help="stored frames, a,b,...")
    p.add_argument("--all", action="store_true")
    p.add_argument("--work")
    p.add_argument("--lace-from", type=int, help="the stored frame the lace is drawn at; the same for every frame "
                   f"of one film. Default: {LACE_BACK} before the first frame asked for")
    a = p.parse_args()
    scene = os.path.expanduser(a.scene)
    take = Take(scene)
    out = os.path.join(scene, "clouds")
    work = os.path.expanduser(a.work) if a.work else os.path.join(out, "work")
    os.makedirs(work, exist_ok=True)
    myr = take.times * MYR
    if a.all:
        frames = list(range(take.frames))
    elif a.frames:
        frames = [int(x) for x in a.frames.split(",")]
    elif a.myr:
        lo, hi = (float(x) for x in a.myr.split(":"))
        if not (myr[0] <= lo <= hi <= myr[-1]):
            raise SystemExit(f"--myr {a.myr}: the take runs from {myr[0]:.2f} to {myr[-1]:.2f} Myr")
        # the stored frames either side of every moment asked for
        frames = list(range(int(np.searchsorted(myr, lo, "right")) - 1, int(np.searchsorted(myr, hi, "left")) + 1))
    else:
        raise SystemExit("one of --myr, --frames, --all")
    frames = [f for f in frames if 0 <= f < take.frames]
    log = lambda s: print(s, flush=True)   # noqa: E731
    gas = np.nonzero(take.component == GAS)[0]
    bearers = gas[h64(gas.astype(np.uint64) + np.uint64(977)) % np.uint64(EVERY) == 0]
    log(f"{take.path}: {take.frames} stored frames, {len(gas)} gas particles, {len(bearers)} bear a cloud")
    lace_from = a.lace_from if a.lace_from is not None else max(min(frames) - LACE_BACK, 0)
    for frame in frames:
        prepare(take, frame, gas, bearers, work, os.path.join(out, f"frame-{frame:04d}.clouds"), log, lace_from)
    print(json.dumps({"clouds": out, "frames": frames}))


if __name__ == "__main__":
    sys.exit(main())
