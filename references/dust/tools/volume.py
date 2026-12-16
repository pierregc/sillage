#!/usr/bin/env python3
"""volume.py map|synthetic [options]: real dust in three dimensions against procedural volumes (#579).

  map [FITS]     Edenhofer et al. (2024), the dust within 1.25 kpc of the Sun (mean_and_std_healpix.fits of
                 https://doi.org/10.5281/zenodo.8187943, about 3 GB; default references/dust/pictures/
                 edenhofer2024/), resampled onto a cube of --pc parsecs (default 4) in Galactic axes, x towards
                 the centre, z to the north pole, within --box (pc: half widths in x, y and z, default
                 800,800,300), and measured.
  synthetic      the same figures on procedural volumes with the map's spectrum: a Gaussian field, its
                 exponential (a lognormal, the usual stand-in for interstellar density) and the same with a
                 single size of cloud (a field of round blobs). They say what the figures read when the real
                 map is not at hand.

Figures, on the density rho of the cube:
  slope      -d ln P / d ln k of the 3D power spectrum, periods 4 voxels to a quarter of the box
  half       the share of the volume that holds half the dust (the densest voxels first); 0.9 likewise
  clouds     connected parts (faces touching) of the voxels denser than the level that encloses half the dust,
             of 27 voxels or more and not cut by the box; for each, the axes a >= b >= c of its inertia ellipsoid:
             thin (c/a, thickness against length), median and mass-weighted;
             filaments (b/a under 0.5), sheets (c/b under 0.5 with b/a over 0.5), blobs (the rest): shares
             of the clouds' mass; largest: the share of that dust in the biggest cloud (how connected it is)

  uv run --with numpy --with scipy --with astropy --with healpy references/dust/tools/volume.py map
  uv run --with numpy --with scipy references/dust/tools/volume.py synthetic --json /tmp/volume-synthetic.json
"""
import argparse
import json
import math
import os

import numpy as np
from scipy.ndimage import gaussian_filter, label

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PICTURES = os.environ.get("DUST_PICTURES", os.path.join(ROOT, "pictures"))
DEFAULT_MAP = os.path.join(PICTURES, "edenhofer2024", "mean_and_std_healpix.fits")


# ---------------------------------------------------------------- the map

def read_map(path):
    """(density (n_radii, n_pix) memory-mapped, radii pc, nside, nest) of the published FITS."""
    from astropy.io import fits
    hdul = fits.open(path, memmap=True)
    dens, radii, nside, nest = None, None, None, None
    for hdu in hdul:
        name = hdu.name.lower()
        if name in ("primary", "mean", "healpix times distance") and hdu.data is not None and dens is None:
            dens, nside = hdu.data, int(hdu.header["NSIDE"])
            nest = str(hdu.header["ORDERING"]).lower().startswith("nest")
        elif hasattr(hdu, "columns") and "radial pixel centers" in hdu.columns.names:
            radii = np.asarray(hdu.data["radial pixel centers"], float)
    if dens is None or radii is None:
        raise SystemExit(f"{path}: no density or no radial pixel centres (HDUs {[h.name for h in hdul]})")
    return dens, radii, nside, nest


def cube_from_map(path, pc=4.0, box=(800, 800, 300)):
    import healpy
    dens, radii, nside, nest = read_map(path)
    dens = np.asarray(dens, np.float32)                              # about 1.6 GB in memory
    if dens.ndim == 3:                                               # samples: their mean
        dens = dens.mean(axis=0)
    axes = [np.arange(-b + pc / 2, b, pc) for b in box]
    out = np.zeros([len(a) for a in axes], np.float32)
    X, Y = np.meshgrid(axes[0], axes[1], indexing="ij")
    for k, z in enumerate(axes[2]):                                  # a slab at a time
        r = np.sqrt(X * X + Y * Y + z * z)
        lon = np.degrees(np.arctan2(Y, X)) % 360
        lat = np.degrees(np.arcsin(np.clip(z / np.maximum(r, 1e-9), -1, 1)))
        pix = healpy.ang2pix(nside, lon, lat, nest=nest, lonlat=True)
        ir = np.clip(np.searchsorted(radii, r), 0, len(radii) - 1)
        v = dens[ir, pix]
        out[:, :, k] = np.where((r >= radii[0]) & (r <= radii[-1]), v, np.nan)
    return out


# ---------------------------------------------------------------- figures

def spectrum_slope(rho):
    a = np.nan_to_num(rho - np.nanmean(rho))
    for ax, n in enumerate(a.shape):
        shape = [1, 1, 1]
        shape[ax] = n
        a = a * np.hanning(n).reshape(shape)
    P = np.abs(np.fft.fftn(a)) ** 2
    ks = np.meshgrid(*[np.fft.fftfreq(n) for n in a.shape], indexing="ij")
    k = np.sqrt(sum(x * x for x in ks))
    edges = np.geomspace(4 / min(a.shape), 1 / 4, 12)
    lk, lp = [], []
    for lo, hi in zip(edges[:-1], edges[1:]):
        sel = (k >= lo) & (k < hi)
        if sel.sum() > 10:
            lk.append(math.log(math.sqrt(lo * hi)))
            lp.append(math.log(P[sel].mean()))
    return float(-np.polyfit(lk, lp, 1)[0])


def mass_share(rho, share):
    v = np.sort(rho[np.isfinite(rho)].ravel())[::-1]
    c = np.cumsum(v)
    return float((np.searchsorted(c, share * c[-1]) + 1) / len(v))


def clouds(rho, min_vox=27):
    good = np.isfinite(rho)
    v = np.sort(rho[good].ravel())[::-1]
    c = np.cumsum(v)
    level = v[np.searchsorted(c, 0.5 * c[-1])]
    lab, n = label(good & (rho >= level))
    idx = np.nonzero(lab)
    ls = lab[idx]
    w = rho[idx].astype(np.float64)
    mass = np.bincount(ls, w, n + 1)[1:]
    count = np.bincount(ls, None, n + 1)[1:]
    pos = [i.astype(np.float64) for i in idx]
    mean = [np.bincount(ls, w * p, n + 1)[1:] / np.maximum(mass, 1e-30) for p in pos]
    cov = np.zeros((n, 3, 3))
    for i in range(3):
        for j in range(i, 3):
            m = np.bincount(ls, w * (pos[i] - mean[i][ls - 1]) * (pos[j] - mean[j][ls - 1]), n + 1)[1:]
            cov[:, i, j] = cov[:, j, i] = m / np.maximum(mass, 1e-30)
    edge = np.zeros(lab.shape, bool)                                 # a cloud cut by the box (or the map's
    edge[[0, -1], :, :] = edge[:, [0, -1], :] = edge[:, :, [0, -1]] = True   # reach) has no true shape
    edge |= ~good & (gaussian_filter((~good).astype(float), 1) > 0)
    cut = np.zeros(n + 1, bool)
    cut[np.unique(lab[edge & (lab > 0)])] = True
    keep = (count >= min_vox) & ~cut[1:]
    ev = np.sqrt(np.maximum(np.linalg.eigvalsh(cov[keep] + np.eye(3) / 12), 1e-12))[:, ::-1]   # a >= b >= c
    a, b, cc = ev[:, 0], ev[:, 1], ev[:, 2]
    mk = mass[keep]
    fil = b / a < 0.5
    sheet = (cc / b < 0.5) & ~fil
    tot = mk.sum()
    return {"level": float(level), "count": int(keep.sum()),
            "thin": float(np.median(cc / a)), "thin_mass": float(np.average(cc / a, weights=mk)),
            "middle": float(np.median(b / a)),
            "filaments": float(mk[fil].sum() / tot), "sheets": float(mk[sheet].sum() / tot),
            "blobs": float(mk[~fil & ~sheet].sum() / tot), "largest": float(mass.max() / mass.sum())}


def figures(rho):
    f = {"slope": spectrum_slope(rho), "half": mass_share(rho, 0.5), "ninety": mass_share(rho, 0.9)}
    f.update(clouds(rho))
    return f


# ---------------------------------------------------------------- procedural volumes

def gaussian_field(shape, slope, rng):
    ks = np.meshgrid(*[np.fft.fftfreq(n) for n in shape], indexing="ij")
    k = np.sqrt(sum(x * x for x in ks))
    amp = np.where(k > 0, np.maximum(k, 1 / max(shape)) ** (-slope / 2), 0)
    f = np.real(np.fft.ifftn(amp * np.fft.fftn(rng.standard_normal(shape))))
    return (f - f.mean()) / f.std()


def blobs(shape, rng, size=4.0, n=1500):
    out = np.zeros(shape)
    pts = [rng.integers(0, s, n) for s in shape]
    np.add.at(out, tuple(pts), rng.lognormal(0, 0.5, n))
    return gaussian_filter(out, size, mode="wrap") + 1e-4


def synthetic(shape=(160, 160, 64), slope=3.0, seed=0):
    rng = np.random.default_rng(seed)
    g = gaussian_field(shape, slope, rng)
    return {"gaussian": g - g.min(), "lognormal": np.exp(1.5 * g), "blobs": blobs(shape, rng)}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["map", "synthetic"])
    p.add_argument("fits", nargs="?", default=DEFAULT_MAP)
    p.add_argument("--pc", type=float, default=4.0)
    p.add_argument("--box", default="800,800,300")
    p.add_argument("--slope", type=float, default=3.0, help="synthetic: the spectrum's slope")
    p.add_argument("--json")
    p.add_argument("--save", help="map: write the cube (NPY) there")
    a = p.parse_args()
    out = {}
    if a.what == "map":
        if not os.path.exists(a.fits):
            raise SystemExit(f"{a.fits} is absent: fetch it from https://doi.org/10.5281/zenodo.8187943 "
                             "(Zenodo refused the cloud machine of #579)")
        rho = cube_from_map(a.fits, a.pc, tuple(float(x) for x in a.box.split(",")))
        if a.save:
            np.save(a.save, rho)
        out["edenhofer2024"] = figures(rho)
    else:
        for name, rho in synthetic(slope=a.slope).items():
            out[name] = figures(rho)
    for name, f in out.items():
        print(f"{name:14} " + "  ".join(f"{k} {v:.3g}" for k, v in f.items()))
    if a.json:
        json.dump(out, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
