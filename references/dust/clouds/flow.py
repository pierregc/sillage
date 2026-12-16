"""What the run says about the gas, for the cloud spike (#581): the mean flow, and the dust carried on it.

The take's gas is a warm, collisionless fluid. A gas particle moves at 20 to 30 km/s per axis against the mean
of its sixteen neighbours, about 160 pc from one stored frame to the next (6.3 Myr), more than its neighbours'
spacing: nothing fine can ride one particle, and a set of neighbours followed over 20 Myr is mixed (its
least-squares map collapses along z like cos(nu t), the vertical oscillation, which is no flow at all). What
the run does give is the mean velocity at each stored frame, and its gradient, on a scale of about 300 pc:

  field(frame)   one gas particle in eight is an anchor; the mean velocity of its 256 nearest gas particles of
                 the same galaxy (central difference of the stored frames before and after) and the gradient of
                 that velocity (least squares); and, from the 1024 anchors nearest, the local mid-plane of the
                 gas layer and its normal.
  advect         a point carried through those fields from one stored frame to another, forwards or backwards
                 (midpoint steps, three a stored frame, the nearest anchor's velocity and gradient), with the
                 deformation the flow gives a small blob riding with it.

`prepare` writes, for one stored frame: each cloud (born on a gas particle at an earlier stored frame, carried
and stretched by the flow since), where the matter now at each gas particle was at two earlier frames (what a
field reads), and the stars that light the scene.
"""
import os
import time

import numpy as np
from scipy.spatial import cKDTree

from take import GAS

ANCHOR_EVERY = 8             # one gas particle in eight is an anchor of the flow
K_VELOCITY = 256             # neighbours the mean velocity and its gradient are read on
K_PLANE = 1024               # anchors the layer's mid-plane is read on (about a kiloparsec round)
K_LOCAL = 32                 # neighbours a particle's spacing is read on
SUBSTEPS = 3                 # midpoint steps per stored frame
MAX_LAG = 8                  # stored frames a cloud may have lived
PERIOD = (25.0, 50.0)        # Myr: a cloud's life, drawn per particle
ALPHA, MASS_RANGE = 1.8, 300.0   # the clouds' mass law (sombrero-dust-track-c.md)
EPOCH = 8                    # stored frames between two renewals of a field's copy
STRETCH = 4.0                # the most the flow may stretch or squeeze a cloud along one axis


# ---------------------------------------------------------------- hashes: a cloud's draw depends on nothing else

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
    """Each particle's cloud at time t: (cycle number, age Myr, life Myr). A particle bears one cloud after
    another, each for a life drawn once per particle, the first at a phase of its own."""
    life = PERIOD[0] + (PERIOD[1] - PERIOD[0]) * u01(ids, 1)
    phase = life * u01(ids, 2)
    cycle = np.floor((t + phase) / life)
    return cycle.astype(np.int64), t + phase - cycle * life, life


def cloud_mass(seed, alpha=ALPHA, mass_range=MASS_RANGE):
    """Masses on a power law of index alpha over mass_range: (mass in units of the least, mass over the mean)."""
    u = u01(seed, 3)
    a = 1.0 - alpha
    m = (1.0 - u * (1.0 - mass_range ** a)) ** (1.0 / a)
    mean = (a / (2.0 - alpha)) * (mass_range ** (2.0 - alpha) - 1.0) / (mass_range ** a - 1.0)
    return m, m / mean


# ---------------------------------------------------------------- the mean flow at a stored frame

class Field:
    """The anchors of one stored frame: place, mean velocity (kpc/Myr), its gradient, the mid-plane."""

    def __init__(self, data):
        self.galaxy = data["galaxy"]
        self.x, self.v, self.L = data["x"].astype(np.float64), data["v"].astype(np.float64), data["L"].astype(np.float64)
        self.mid, self.normal, self.sheet = data["mid"].astype(np.float64), data["normal"].astype(np.float64), data["sheet"]
        self.myr = float(data["myr"])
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

    def settle(self, points, galaxy, share):
        """Points drawn towards the gas layer's mid-plane: their height above it times `share`, where the
        gas around is a sheet (less where a collision has made it a heap)."""
        a = self.nearest(points, galaxy)
        height = np.einsum("ni,ni->n", points - self.mid[a], self.normal[a])
        keep = share + (1.0 - share) * (1.0 - self.sheet[a])
        return points - ((1.0 - keep) * height)[:, None] * self.normal[a]


def flow_field(take, frame, work, log=print):
    path = os.path.join(work, f"flow-{frame:03d}.npz")
    if os.path.exists(path):
        return Field(np.load(path))
    t0 = time.time()
    gas = np.nonzero(take.component == GAS)[0]
    galaxy = take.galaxy[gas].astype(np.int8)
    x = take.positions(frame, gas).astype(np.float64)
    dt = take.times[frame + 1] - take.times[frame - 1]
    vel = (take.positions(frame + 1, gas).astype(np.float64) - take.positions(frame - 1, gas)) / dt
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
            _, i = tree.query(x[anchors[rows]], k=K_VELOCITY, workers=-1)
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
    np.savez(path, frame=frame, myr=take.times[frame], galaxy=galaxy[anchors], x=x[anchors].astype(np.float32),
             v=v.astype(np.float32), L=L.astype(np.float32), mid=mid.astype(np.float32),
             normal=normal.astype(np.float32), sheet=sheet.astype(np.float32))
    log(f"  flow at frame {frame}: {n} anchors, {time.time() - t0:.0f} s")
    return Field(np.load(path))


def advect(points, galaxy, fields, start, end, deform=True):
    """Points (N, 3) carried through the mean flow from stored frame `start` to `end` (either order). Returns
    where they end and, with `deform`, the gradient of that map at each (N, 3, 3): how a small blob riding
    with the point has been turned and stretched."""
    x = np.array(points, np.float64)
    F = np.tile(np.eye(3), (len(x), 1, 1)) if deform else None
    direction = 1 if end > start else -1
    for g in range(start, end, direction):
        a, b = fields[g], fields[g + direction]
        dt = (b.myr - a.myr) / SUBSTEPS
        for s in range(SUBSTEPS):
            w0, wm = s / SUBSTEPS, (s + 0.5) / SUBSTEPS
            va, _ = a.velocity(x, galaxy)
            vb, _ = b.velocity(x, galaxy)
            half = x + 0.5 * dt * ((1 - w0) * va + w0 * vb)
            va, La = a.velocity(half, galaxy)
            vb, Lb = b.velocity(half, galaxy)
            x = x + dt * ((1 - wm) * va + wm * vb)
            if deform:
                A = dt * ((1 - wm) * La + wm * Lb)
                F = (np.eye(3) + A + 0.5 * (A @ A)) @ F
    return x, F


def tame(F, limit=STRETCH):
    """F with its stretches held within [1 / limit, limit], and no mirror."""
    u, s, vt = np.linalg.svd(F)
    flip = np.linalg.det(u @ vt) < 0
    u[flip, :, 2] *= -1
    return (u * np.clip(s, 1.0 / limit, limit)[:, None, :]) @ vt


# ---------------------------------------------------------------- one moment

def prepare(take, frame, work, out, log=print):
    t0 = time.time()
    t = take.times[frame]
    fields = {g: flow_field(take, g, work, log) for g in range(frame - MAX_LAG, frame + 1)}
    gas = np.nonzero(take.component == GAS)[0]
    carriers = gas[take.formation[gas] > t]                 # gas that has not formed its star: it bears dust
    galaxy = take.galaxy[carriers].astype(np.int8)
    now = take.positions(frame, carriers).astype(np.float64)
    n = len(carriers)
    log(f"frame {frame} at {t:.2f} Myr: {n} gas particles bear dust")
    spacing = np.zeros(n, np.float32)
    for g in np.unique(galaxy):
        m = galaxy == g
        spacing[m] = cKDTree(now[m]).query(now[m], k=K_LOCAL + 1, workers=-1)[0][:, K_LOCAL]

    # a field's coordinates: where the matter now at each gas particle was at two epochs, from the anchors
    # carried backwards (first order about the nearest anchor)
    here = fields[frame]
    epochs = [((frame - (EPOCH // 2) * c) // EPOCH) * EPOCH + (EPOCH // 2) * c for c in (0, 1)]
    nearest = here.nearest(now, galaxy)
    back = np.zeros((2, n, 3), np.float32)
    squeeze = np.ones((2, n), np.float32)        # how much finer a pattern laid at the epoch has become since
    for c, e in enumerate(epochs):
        if e == frame:
            continue
        was, G = advect(here.x, here.galaxy, fields, frame, e)
        q = was[nearest] + np.einsum("nij,nj->ni", G[nearest], now - here.x[nearest])
        back[c] = (now - q) - (take.centres[frame] - take.centres[e])[galaxy]      # less the galaxy's own motion
        squeeze[c] = np.clip(np.linalg.svd(G, compute_uv=False)[:, 0], 1.0, 16.0)[nearest]
        log(f"  the matter's place at frame {e}: moved {np.median(np.linalg.norm(back[c], axis=1)):.2f} kpc"
            f" in its galaxy's frame (median)  ({time.time() - t0:.0f} s)")

    # the clouds: born on a particle at a stored frame, carried and stretched by the mean flow since
    cycle, age, life = schedule(carriers, t)
    seed = h64(carriers.astype(np.uint64) * np.uint64(0x100000001B3) + cycle.astype(np.uint64))
    step = float(np.median(np.diff(take.times)))
    lag = np.clip(np.rint(age / step).astype(int), 0, MAX_LAG)
    centre = now.copy()
    F = np.tile(np.eye(3), (n, 1, 1))
    for a in range(1, MAX_LAG + 1):
        mine = np.nonzero(lag == a)[0]
        if len(mine) == 0:
            continue
        born = take.positions(frame - a, carriers[mine]).astype(np.float64)
        centre[mine], f = advect(born, galaxy[mine], fields, frame - a, frame)
        F[mine] = tame(f)
        s = np.linalg.svd(F[mine], compute_uv=False)
        log(f"  clouds born {a} frames ago: {len(mine)}, stretched {np.median(s[:, 0]):.2f} and squeezed"
            f" {np.median(s[:, 2]):.2f} (median), {np.median(np.linalg.norm(centre[mine] - now[mine], axis=1)) * 1000:.0f} pc"
            f" from their particle now  ({time.time() - t0:.0f} s)")
    mass, weight = cloud_mass(seed)
    a = here.nearest(centre, galaxy)
    normal, mid, sheet = here.normal[a], here.mid[a], here.sheet[a]

    # the light: every star, and the gas that has formed one
    stars = np.nonzero((take.component != GAS) | (take.formation <= t))[0]
    sp = take.positions(frame, stars)
    d, _ = cKDTree(sp).query(sp, k=25, workers=-1)
    log(f"  {len(stars)} stars, their spacing: {time.time() - t0:.0f} s")

    na = here.nearest(now, galaxy)
    np.savez(out, frame=frame, myr=t, carriers=carriers, galaxy=galaxy, now=now.astype(np.float32),
             spacing=spacing, epochs=np.array(epochs), back=back, squeeze=squeeze,
             mid=here.mid[na].astype(np.float32), normal=here.normal[na].astype(np.float32),
             sheet=here.sheet[na].astype(np.float32),
             cloud_centre=centre.astype(np.float32), cloud_F=F.astype(np.float32),
             cloud_normal=normal.astype(np.float32), cloud_mid=mid.astype(np.float32),
             cloud_sheet=sheet.astype(np.float32), cloud_age=age.astype(np.float32),
             cloud_life=life.astype(np.float32), cloud_seed=seed, cloud_mass=mass.astype(np.float32),
             cloud_weight=weight.astype(np.float32),
             stars=stars, star_pos=sp, star_spacing=d[:, 24].astype(np.float32),
             centres=take.centres[frame], spins=take.spins[frame])
    log(f"  wrote {out}: {time.time() - t0:.0f} s")
