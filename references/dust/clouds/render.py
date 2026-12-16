"""The cloud spike's offline renderer (#581): a camera, the volume tied to it, the starlight, and the three ways
to fill the volume with dust. The loops are in kernels.py; what the run gives is in flow.py."""
import json
import math
import os
import time

import numpy as np
from scipy.ndimage import gaussian_filter, maximum_filter, minimum_filter

import flow
import kernels as K

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
BANDS = 12                    # rows of the picture each thread lays its own share of the dust in
ZNEAR = 0.004                 # kpc

# What the three ways share, and each way's laws. Lengths in kpc, times in Myr.
PARAMS = {
    "kappa": 6e-4,            # optical depth in green of one gas particle's dust spread over a kpc^2
    "gather": 1.0,            # a particle's dust goes as its gas density over the density a kpc round, to this power
    "gather_most": 4.0,       # that ratio is held under this, or a third of the dust would sit on the nuclei
    "colour": [0.78, 1.0, 1.30],   # the dust's opacity in red, green, blue against green
    "glow_young": 0.0,        # how much more the dust glows near young stars (per unit of their light there)
    "settle": 0.4,            # the dust's height above the gas layer's mid-plane, against the gas's own
    "clouds": {
        "every": 3,           # one gas particle in three bears a cloud (with the dust of three)
        "alpha": 1.8, "range": 55.0,   # masses on a power law of this index over this range
        "size": 0.030,        # a cloud's half length (sigma) at the least mass: 60 pc long
        "size_power": 0.4,    # sizes grow as mass^0.4: 60 to 300 pc long over the range
        "flat": 0.4,          # a cloud's height against its length
        "children": 4, "ratio": 0.5, "spread": 0.9, "uneven": 0.6, "keep": 0.5, "turn": 0.5,
        "levels": 6,          # the deepest sub-clumps drawn, when the camera is near enough to see them
        "lod": 1.2,           # a clump under this many pixels is drawn whole
    },
    "field": {
        "wavelength": 0.25,   # the first octave's period
        "octaves": 9,
        "contrast": 1.5, "contrast_gas": 0.2,      # exp(contrast * turbulence); harder where the gas is denser
        "gain": 0.52, "gain_gas": 0.04,            # each octave against the one before; finer where denser
        "ridge": 0.3, "warp": 0.6, "lod": 2.0, "samples": 8,
        "opening": 1.0,       # how far a young cluster empties the dust round it
        "bubble": [0.02, 0.5, 25.0],   # a bubble's radius: 20 pc (age / 1 Myr)^0.5, gone at 25 Myr
    },
    "both": {
        "clouds": 0.6, "clouds_gas": 0.15,   # the clouds' share of the dust at the median gas density, and its rise
        "clouds_least": 0.1, "clouds_most": 0.9,   # per e-fold of density: thin gas is haze, dense gas is clouds
        "contrast": 0.6, "gain": -0.08, "wavelength": 1.5,   # the haze: a softer, coarser field
    },
    "stars": {"warm": [1.0, 0.80, 0.62], "bulge": [1.0, 0.74, 0.50], "blue": [0.62, 0.78, 1.0]},
}


def unit(v):
    v = np.asarray(v, np.float64)
    return v / np.linalg.norm(v)


class Camera:
    def __init__(self, eye, aim, up, fov, width, height):
        self.eye = np.asarray(eye, np.float64)
        f = unit(np.asarray(aim, np.float64) - self.eye)
        r = unit(np.cross(f, up))
        self.R = np.stack([r, np.cross(f, r), f])          # world to camera: x right, y down, z forward
        self.width, self.height = width, height
        self.pix = 2.0 * math.tan(0.5 * fov) / height

    def to_camera(self, x):
        return (np.asarray(x, np.float64) - self.eye) @ self.R.T

    def inside(self, c, margin=0.0):
        """Which camera-space points fall in the picture, with a margin in kpc."""
        z = np.maximum(c[:, 2], ZNEAR)
        return (c[:, 2] > -margin) & (np.abs(c[:, 0]) - margin < 0.5 * self.width * self.pix * (z + margin)) \
            & (np.abs(c[:, 1]) - margin < 0.5 * self.height * self.pix * (z + margin))


# ---------------------------------------------------------------- views

def load_views():
    v = json.load(open(os.path.join(HERE, "views.json")))
    keys = json.load(open(os.path.join(REPO, "references", "ngc2207", "baseline", "views.flight.json")))["keys"]
    for view in v["views"]:
        if "key" in view:
            view.update({k: keys[view["key"]][k] for k in ("eye", "aim", "fov", "up")})
    return v


def disk_axes(printed, spin):
    """A disk's axes: the take's spin, and the printed x and y made square to it."""
    z = unit(spin)
    x = np.asarray(printed["x"], np.float64)
    x = unit(x - (x @ z) * z)
    return np.stack([x, np.cross(z, x), z])


def camera(view, moment, views, width, height, turn=0.0):
    """The camera of a view at a moment. A view that follows a galaxy is turned about its spin by `turn`
    radians, the angle the gas it looks at has turned since the first moment."""
    tag = f"{moment['myr']:.0f}"

    def point(p):
        if isinstance(p, dict):
            g = p["galaxy"]
            o = np.asarray(p["offset"], np.float64)
            if p.get("disk"):
                axes = disk_axes(views["axes"][tag][g], moment["spins"][g])
                if turn:
                    c, s = math.cos(turn), math.sin(turn)
                    o = np.array((c * o[0] - s * o[1], s * o[0] + c * o[1], o[2]))
                o = o @ axes
            return moment["centres"][g] + o
        return np.asarray(p, np.float64)
    up = np.asarray(view["up"], np.float64)
    if turn and view.get("follow") is not None:      # the picture turns with the matter, about the spin
        k = unit(moment["spins"][view["follow"]])
        up = up * math.cos(turn) + np.cross(k, up) * math.sin(turn) + k * (k @ up) * (1.0 - math.cos(turn))
    return Camera(point(view["eye"]), point(view["aim"]), up, view["fov"], width, height)


def turned(view, first, second, views):
    """How far the gas a view aims at has turned about its galaxy's spin between two moments (radians)."""
    g = view.get("follow")
    if g is None or not isinstance(view["aim"], dict):
        return 0.0
    axes = [disk_axes(views["axes"][f"{m['myr']:.0f}"][g], m["spins"][g]) for m in (first, second)]
    aim = first["centres"][g] + np.asarray(view["aim"]["offset"], np.float64) @ axes[0]
    near = np.nonzero(np.linalg.norm(first["now"] - aim, axis=1) < 1.5)[0]
    ids = first["carriers"][near]
    where = np.minimum(np.searchsorted(second["carriers"], ids), len(second["carriers"]) - 1)
    ok = second["carriers"][where] == ids
    a = (first["now"][near[ok]] - first["centres"][g]) @ axes[0].T
    b = (second["now"][where[ok]] - second["centres"][g]) @ axes[1].T
    d = np.arctan2(b[:, 1], b[:, 0]) - np.arctan2(a[:, 1], a[:, 0])
    return float(np.arctan2(np.sin(d).mean(), np.cos(d).mean()))


# ---------------------------------------------------------------- the volume tied to the camera

class Volume:
    """One column a pixel, D slices evenly spaced in log depth between two depths of the pixel's own, which
    follow where the gas lies along it (1st to 99th centile, padded)."""

    def __init__(self, cam, gas_cam, depth=160, coarse=4, pad=0.3):
        self.cam, self.D, self.coarse = cam, depth, coarse
        H, W = cam.height, cam.width
        h, w = H // coarse, W // coarse
        self.pix_coarse = cam.pix * coarse
        z = gas_cam[:, 2]
        ok = z > ZNEAR
        i = np.floor(gas_cam[ok, 0] / (z[ok] * self.pix_coarse) + 0.5 * w).astype(np.int64)
        j = np.floor(gas_cam[ok, 1] / (z[ok] * self.pix_coarse) + 0.5 * h).astype(np.int64)
        lz = np.log(z[ok])
        m = (i >= 0) & (i < w) & (j >= 0) & (j < h)
        i, j, lz = i[m], j[m], lz[m]
        if len(lz) < 100:
            raise SystemExit("no gas in this view")
        lo, hi = np.percentile(lz, [0.05, 99.95])
        lo, hi = max(lo - 0.02, math.log(ZNEAR)), hi + 0.02
        bins = 96
        b = np.clip(((lz - lo) / (hi - lo) * bins).astype(np.int64), 0, bins - 1)
        hist = np.bincount((j * w + i) * bins + b, minlength=h * w * bins).reshape(h, w, bins).astype(np.float64)
        hist = gaussian_filter(hist, (1.5, 1.5, 0), mode="nearest") + 1e-9
        cum = np.cumsum(hist, axis=2)
        cum /= cum[:, :, -1:]
        first = (cum < 0.01).sum(axis=2)
        last = (cum < 0.99).sum(axis=2) + 1
        z0 = np.exp(lo + first / bins * (hi - lo))
        z1 = np.exp(lo + last / bins * (hi - lo))
        z0 = np.maximum(z0 - pad, np.maximum(ZNEAR * 1.5, z0 * 0.5))
        z1 = z1 + pad
        l0 = gaussian_filter(minimum_filter(np.log(z0), 7, mode="nearest"), 3.0, mode="nearest")
        l1 = gaussian_filter(maximum_filter(np.log(z1), 7, mode="nearest"), 3.0, mode="nearest")
        self.lz0c = l0.astype(np.float32)
        self.dlc = ((l1 - l0) / depth).astype(np.float32)
        self.lz0 = self._up(l0, H, W).astype(np.float32)
        self.dl = (self._up(l1 - l0, H, W) / depth).astype(np.float32)

    @classmethod
    def slab(cls, cam, z0, z1, depth, coarse=4):
        """The same grid between two depths that are the same for every pixel: from far enough, a box."""
        self = cls.__new__(cls)
        self.cam, self.D, self.coarse = cam, depth, coarse
        H, W = cam.height, cam.width
        self.pix_coarse = cam.pix * coarse
        step = (math.log(z1) - math.log(z0)) / depth
        self.lz0c = np.full((H // coarse, W // coarse), math.log(z0), np.float32)
        self.dlc = np.full((H // coarse, W // coarse), step, np.float32)
        self.lz0 = np.full((H, W), math.log(z0), np.float32)
        self.dl = np.full((H, W), step, np.float32)
        return self

    @staticmethod
    def _up(a, H, W):
        """Bilinear, as the loops read a coarse grid: cell centres at (j + 0.5) * h / H - 0.5."""
        h, w = a.shape
        y = np.clip((np.arange(H) + 0.5) * h / H - 0.5, 0, h - 1.001)
        x = np.clip((np.arange(W) + 0.5) * w / W - 0.5, 0, w - 1.001)
        j, i = y.astype(int), x.astype(int)
        wy, wx = (y - j)[:, None], (x - i)[None, :]
        return (1 - wy) * ((1 - wx) * a[j][:, i] + wx * a[j][:, i + 1]) + wy * ((1 - wx) * a[j + 1][:, i] + wx * a[j + 1][:, i + 1])

    def tau(self):
        return np.zeros((self.cam.height, self.cam.width, self.D), np.float32)


# ---------------------------------------------------------------- the starlight

def star_light(moment, take):
    """Each star's colour times brightness (red, green, blue, and how young: what heats the dust) and the
    width it is drawn at (kpc): a star stands for a patch of stars, as wide as its neighbours are far."""
    ids = moment["stars"]
    t = float(moment["myr"])
    comp = take.component[ids]
    pop = np.clip(take.population[ids], 0, 1)[:, None]
    lum = take.luminosity[ids].astype(np.float64)
    s = PARAMS["stars"]
    warm = np.where((comp == 4)[:, None], np.array(s["bulge"]), np.array(s["warm"]))
    rgb = ((1 - pop) * warm + pop * np.array(s["blue"])) * lum[:, None]
    young = np.zeros(len(ids))
    formed = comp == flow.GAS
    age = np.maximum(t - take.formation[ids[formed]], 0.0)
    boost = 1.0 + 10.0 * np.exp(-age / 8.0) + 2.0 * np.exp(-age / 60.0)
    blue = np.exp(-age / 150.0)[:, None]
    rgb[formed] = ((1 - blue) * np.array(s["warm"]) + blue * np.array(s["blue"])) * (lum[formed] * boost)[:, None]
    young[formed] = lum[formed] * np.exp(-age / 12.0)
    width = np.clip(0.5 * moment["star_spacing"], 0.03, 1.0)
    width[formed] = np.where(age < 30.0, np.clip(0.1 * moment["star_spacing"][formed], 0.006, 0.03), width[formed])
    return np.concatenate([rgb, young[:, None]], axis=1), width


def light_grid(vol, moment, take, levels=6):
    """The starlight in the volume's slices, on a grid `coarse` times coarser than the picture: surface
    brightness per slice, summed from the front (what `composite` reads). A star wider than a cell is laid
    in a grid coarser still, and each grid is read into the next finer one at that one's own depths."""
    cam = vol.cam
    rgb, width = star_light(moment, take)
    c = cam.to_camera(moment["star_pos"])
    keep = cam.inside(c, 1.0) & (c[:, 2] > ZNEAR)
    c, rgb, width = c[keep], rgb[keep], width[keep]
    dist = np.maximum(np.linalg.norm(c, axis=1), width)
    flux = rgb / (dist * dist)[:, None]
    sig = width / (np.maximum(c[:, 2], width) * vol.pix_coarse)          # in cells of the coarse grid
    level = np.clip(np.floor(np.log2(np.maximum(sig, 0.7) / 0.7)).astype(int), 0, levels)
    h, w = vol.lz0c.shape
    total = below = None
    for lv in range(levels, -1, -1):
        f = 2 ** lv
        hh, ww = -(-h // f), -(-w // f)
        pad = np.pad(vol.lz0c, ((0, hh * f - h), (0, ww * f - w)), mode="edge")
        l0 = pad.reshape(hh, f, ww, f).mean(axis=(1, 3)).astype(np.float32)
        pad = np.pad(vol.dlc, ((0, hh * f - h), (0, ww * f - w)), mode="edge")
        dl = pad.reshape(hh, f, ww, f).mean(axis=(1, 3)).astype(np.float32)
        grid = np.zeros((hh, ww, vol.D + 2, 4), np.float32)
        m = level == lv
        if m.any():
            # the grid's centre is the picture's: a padded grid is wider by whole cells on the right and bottom
            p = c[m].astype(np.float32).copy()
            shift_x = 0.5 * (ww * f - w) * vol.pix_coarse
            shift_y = 0.5 * (hh * f - h) * vol.pix_coarse
            p[:, 0] -= shift_x * p[:, 2]
            p[:, 1] -= shift_y * p[:, 2]
            K.splat_light(grid, l0, dl, vol.pix_coarse * f, ZNEAR, p,
                          np.maximum(sig[m] / f, 0.7).astype(np.float32),
                          (flux[m] / (f * f)).astype(np.float32), BANDS)
        if total is not None:
            K.resample_light(np.cumsum(total, axis=2), below[0], below[1], l0, dl, grid)
        total, below = grid, (l0, dl)
    return np.cumsum(total, axis=2)


# ---------------------------------------------------------------- the three ways

def settled(points, mid, normal, sheet, share):
    height = np.einsum("ni,ni->n", points - mid, normal)
    keep = share + (1.0 - share) * (1.0 - sheet)
    return points - ((1.0 - keep) * height)[:, None] * normal


def dust_share(moment, params):
    """How much dust each gas particle bears, and each cloud (by the gas where it is now): the gas density at
    the particle (its 32 neighbours) over the density a kiloparsec round (the 1024 nearest), to the power
    `gather`, over its mean, so that the whole is one unit a particle. Dust gathers where the gas does, on the
    arms and in the mid-plane, more than the warm gas itself. Third, the log of the gas density where each
    cloud is over the median density."""
    key = ("dust_share", params["gather"], params["gather_most"])
    if key not in moment:
        from scipy.spatial import cKDTree
        now = moment["now"]
        local = moment["spacing"].astype(np.float64) ** -3.0 * flow.K_LOCAL
        wide = np.zeros(len(now))
        at = np.zeros(len(now), np.int64)
        for g in np.unique(moment["galaxy"]):
            m = np.nonzero(moment["galaxy"] == g)[0]
            thin = m[::16]
            k = min(64, len(thin))
            wide[m] = k * 16 / cKDTree(now[thin]).query(now[m], k=k, workers=-1)[0][:, -1] ** 3
            at[m] = m[cKDTree(now[m]).query(moment["cloud_centre"][m], workers=-1)[1]]
        w = np.clip(local / wide, 0.05, params["gather_most"]) ** params["gather"]
        w /= w.mean()
        cloud = w[at]
        moment[key] = (w, cloud / cloud.mean(), np.log(local[at] / np.median(local)))
    return moment[key]


def lay_clouds(tau, vol, moment, share=None, params=PARAMS, log=None):
    """Way 1. Each gas particle's cloud of the moment: a mass on the power law, a size that grows with it, a
    life it is part way through (it fades in and out as sin^2), a hierarchy of unequal sub-clumps, all of it
    carried and stretched by the mean flow since the stored frame it was born at."""
    cam, p = vol.cam, params["clouds"]
    centre = settled(moment["cloud_centre"].astype(np.float64), moment["cloud_mid"], moment["cloud_normal"],
                     moment["cloud_sheet"], params["settle"])
    c = cam.to_camera(centre)
    m, weight = flow.cloud_mass(moment["cloud_seed"], p["alpha"], p["range"])
    sigma = p["size"] * m ** p["size_power"]
    chosen = flow.h64(moment["carriers"].astype(np.uint64) + np.uint64(977)) % np.uint64(p["every"]) == 0
    keep = np.nonzero(chosen & cam.inside(c, 16.0 * sigma.max()))[0]
    life = np.sin(math.pi * moment["cloud_age"][keep] / moment["cloud_life"][keep]) ** 2 * 2.0
    _, gathered, density = dust_share(moment, params)
    part = 1.0 if share is None else np.clip(share[0] + share[1] * density[keep], share[2], share[3])
    mass = (part * params["kappa"] * p["every"] * weight[keep] * life * gathered[keep]).astype(np.float64)
    F = moment["cloud_F"][keep].astype(np.float64)
    # the layer's normal now, taken back to the cloud's birth: the axis it was born flat along
    normal = np.einsum("nji,nj->ni", F, moment["cloud_normal"][keep].astype(np.float64))
    Fc = np.einsum("ij,njk->nik", cam.R, F)
    cc, sg, seed = c[keep], sigma[keep], moment["cloud_seed"][keep]
    half_w, half_h = 0.5 * cam.width * cam.pix, 0.5 * cam.height * cam.pix
    count, read, chunk = 0, 0, 150000
    cap = 6_000_000
    pos, cov, amp = np.zeros((cap, 3), np.float32), np.zeros((cap, 6), np.float32), np.zeros(cap, np.float32)
    s = 0
    while s < len(keep):
        e = min(s + chunk, len(keep))
        n = K.expand(cc[s:e], Fc[s:e], normal[s:e], sg[s:e], mass[s:e], seed[s:e], cam.pix, ZNEAR, half_w, half_h,
                     p["lod"], p["levels"], p["children"], p["ratio"], p["spread"], p["uneven"], p["keep"],
                     p["flat"], p["turn"], pos, cov, amp)
        if n < 0:                       # too many clumps for the buffer: fewer clouds at a time
            chunk = max(chunk // 4, 1)
            continue
        read += K.splat(tau, vol.lz0, vol.dl, cam.pix, ZNEAR, pos[:n], cov[:n], amp[:n], BANDS)
        count += n
        s = e
        if chunk < 150000:
            chunk = min(chunk * 2, 150000)
    if log:
        log(f"clouds: {len(keep)} in view, {count} clumps drawn")
    return {"clouds": int(len(keep)), "clumps": int(count), "clump_cells": int(read)}


_TABLES = {}
CGF_STEP = 0.1


def turbulence_tables(p):
    key = (p["octaves"], p["ridge"], p["warp"])
    if key not in _TABLES:
        gains = np.linspace(0.35, 0.75, 9)
        _TABLES[key] = (gains,) + K.turbulence_tables(p["octaves"], gains, p["ridge"], p["warp"], 40000, 41, CGF_STEP)
    return _TABLES[key]


def lay_field(tau, vol, moment, take, clouds=None, soften=None, params=PARAMS, log=None):
    """Way 2. A turbulence with no tile, read where the matter came from (so it rides the mean flow and is
    combed by its shear), renewed by halves every `flow.EPOCH` stored frames; its strength and grain follow
    the gas density, and the young clusters open bubbles in it."""
    cam, p = vol.cam, dict(params["field"])
    if soften:
        p["contrast"] *= soften["contrast"]
        p["contrast_gas"] *= soften["contrast"]
        p["gain"] += soften["gain"]
        p["wavelength"] *= soften["wavelength"]
    gains, mean_t, std_t, cgf = turbulence_tables(p)
    now = settled(moment["now"].astype(np.float64), moment["mid"], moment["normal"], moment["sheet"], params["settle"])
    c = cam.to_camera(now)
    spacing = moment["spacing"].astype(np.float64)
    h = np.clip(0.6 * spacing, 0.03, 0.6)
    rho = (flow.K_LOCAL / (4.19 * spacing ** 3))
    rho_ref = float(np.median(rho))
    frame = int(moment["frame"])
    age = (frame - moment["epochs"]) / flow.EPOCH
    weights = np.sin(math.pi * age) ** 2
    seeds = np.array([7919 * int(e) + 13 for e in moment["epochs"]], np.int64)
    offsets = np.array([[(37.7 * int(e)) % 91.0, (53.3 * int(e)) % 83.0, (71.9 * int(e)) % 97.0]
                        for e in moment["epochs"]])
    hc, wc = vol.lz0c.shape
    dc = vol.D // 2
    dlc2 = (vol.dlc * 2.0).astype(np.float32)
    # the bubbles: gas that formed a star within the last 25 Myr
    t = float(moment["myr"])
    r0, power, gone = p["bubble"]
    ids = moment["stars"]
    born = (take.component[ids] == flow.GAS) & (take.formation[ids] > t - gone)
    bubble_age = t - take.formation[ids[born]]
    bubble_pos = moment["star_pos"][born]
    bubble_gal = take.galaxy[ids[born]]
    stats = {"field_cells": 0, "turbulence_reads": 0, "octaves_read": 0}
    for g in np.unique(moment["galaxy"]):
        mine = np.nonzero((moment["galaxy"] == g) & cam.inside(c, 2.0))[0]
        if len(mine) == 0:
            continue
        fields = np.zeros((hc, wc, dc, 11), np.float32)
        values = np.zeros((len(mine), 11), np.float32)
        values[:, 0] = 1.0
        values[:, 1:4] = moment["back"][0][mine]
        values[:, 4:7] = moment["back"][1][mine]
        values[:, 8] = dust_share(moment, params)[0][mine]
        values[:, 9:11] = moment["squeeze"][:, mine].T
        K.splat_fields(fields, vol.lz0c, dlc2, vol.pix_coarse, ZNEAR, c[mine].astype(np.float32),
                       h[mine].astype(np.float32), np.ones(len(mine), np.float32), values, False, BANDS)
        b = np.nonzero(bubble_gal == g)[0]
        if len(b) and p["opening"] > 0:
            bc = cam.to_camera(bubble_pos[b])
            radius = r0 * np.maximum(bubble_age[b], 1.0) ** power
            strength = np.clip(1.0 - bubble_age[b] / gone, 0, 1)
            values = np.zeros((len(b), 11), np.float32)
            values[:, 7] = 1.0
            K.splat_fields(fields, vol.lz0c, dlc2, vol.pix_coarse, ZNEAR, bc.astype(np.float32),
                           (0.6 * radius).astype(np.float32), strength.astype(np.float32), values, True, BANDS)
        origin = cam.eye - moment["centres"][g]
        n = K.field_tau(tau, vol.lz0, vol.dl, cam.pix, fields, vol.lz0c, dlc2, np.ascontiguousarray(cam.R.T),
                        origin, params["kappa"], weights, offsets, seeds, p["wavelength"], p["contrast"],
                        p["contrast_gas"], p["gain"], p["gain_gas"], rho_ref, p["ridge"], p["warp"], mean_t, std_t,
                        cgf, CGF_STEP, gains, p["octaves"], p["lod"], p["opening"], 1e-3 * rho_ref, p["samples"],
                        np.array(clouds if clouds is not None else (0.0, 0.0, 0.0, 0.0), np.float64))
        for key, value in zip(("field_cells", "turbulence_reads", "octaves_read"), n):
            stats[key] += int(value)
    if log:
        log(f"field: epochs {[int(e) for e in moment['epochs']]} weights {np.round(weights, 2)}, "
            f"{stats['field_cells'] / 1e6:.0f} M cells, {stats['octaves_read'] / 1e6:.0f} M octaves read")
    return stats


def lay(way, tau, vol, moment, take, params=PARAMS, log=None):
    if way == "clouds":
        return lay_clouds(tau, vol, moment, None, params, log)
    if way == "field":
        return lay_field(tau, vol, moment, take, None, None, params, log)
    if way == "both":
        b = params["both"]
        share = (b["clouds"], b["clouds_gas"], b["clouds_least"], b["clouds_most"])
        s = lay_clouds(tau, vol, moment, share, params, log)
        s.update(lay_field(tau, vol, moment, take, share, b, params, log))
        return s
    if way == "none":
        return {}
    raise SystemExit(f"unknown way {way}")


# ---------------------------------------------------------------- the picture

def expose(rgb, white, glow=None, glow_gain=0.0, glow_colour=(1.0, 0.26, 0.22), q=6.0):
    """Linear light to display: an asinh stretch of the luminance about `white`, the colours kept."""
    x = rgb / white
    if glow is not None:
        x = x + glow[..., None] * glow_gain * np.array(glow_colour)
    lum = x @ np.array([0.2126, 0.7152, 0.0722]) + 1e-12
    y = np.arcsinh(q * lum) / math.asinh(q)
    out = x * (y / lum)[..., None]
    over = np.maximum(out.max(axis=2), 1.0)
    out = out / over[..., None]                              # a colour past white keeps its hue
    return (np.clip(out, 0, 1) ** (1 / 2.2) * 255 + 0.5).astype(np.uint8)


def draw(vol, light, way, moment, take, params=PARAMS, log=None):
    """One way's picture of a view: linear rgb, the dust's column and its glow, and what it cost."""
    t0 = time.time()
    tau = vol.tau()
    stats = lay(way, tau, vol, moment, take, params, log)
    stats["lay_s"] = time.time() - t0
    H, W = vol.cam.height, vol.cam.width
    rgb, column, glow = np.zeros((H, W, 3), np.float32), np.zeros((H, W), np.float32), np.zeros((H, W), np.float32)
    kappa = np.array(params["colour"], np.float64)
    K.composite(tau, vol.lz0, vol.dl, light, vol.lz0c, vol.dlc, kappa, 0.15, params["glow_young"], rgb, column, glow)
    stats["total_s"] = time.time() - t0
    return rgb, column, glow, stats
