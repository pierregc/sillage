#!/usr/bin/env python3
"""catalogue.py [--out catalogue.json] [--render DIR]: the figures of Gaia's sky read from the catalogue itself (#587).

The pictures (sky.py) give the figures as a picture draws them, through its tone curve and its eye; the counts
fetched by gaia.py give them in linear light and in numbers of stars, the physical truth a picture is a drawing
of. Same names where the figure is the same, with the catalogue's units (magnitudes BP-RP for colours, G flux
for light). Reads data/gaia-map7, gaia-cube3, gaia-bright and bsc.

--render writes gaia-linear.png, the map of level-7 pixels in linear light (RP, G, BP as red, green, blue),
equirectangular at 0.1 degree, encoded in sRGB with the band's 99.9th centile at white: Gaia's sky with no
stretch, what the catalogue looks like drawn as a camera would.

  uv run --with numpy --with scipy --with pillow --with healpy references/milky-way/tools/catalogue.py
"""
import argparse
import gzip
import importlib.util
import json
import math
import os

import healpy as hp
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DATA = os.environ.get("MILKY_WAY_DATA", os.path.join(ROOT, "data"))
ZP_G = 25.6874          # Gaia DR3 G zero point (Riello et al. 2021): G = -2.5 log10(flux) + ZP_G

_spec = importlib.util.spec_from_file_location("sky", os.path.join(HERE, "sky.py"))
sky = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sky)


def read_csv(name):
    with gzip.open(os.path.join(DATA, name), "rt") as f:
        header = f.readline().strip().split(",")
        rows = [line.strip().split(",") for line in f if line.strip()]
    out = {}
    for i, h in enumerate(header):
        col = [r[i] for r in rows]
        try:
            out[h] = np.array([float(x) if x != "" else np.nan for x in col])
        except ValueError:
            out[h] = np.array(col)
    return out


def grid_pixels(nside):
    """For every pixel of sky.py's plate carree grid, the nested HEALPix pixel (equatorial, as Gaia's) holding it."""
    l, b = sky.lb_grid()
    L, B = np.meshgrid(l, b)
    rot = hp.Rotator(coord=["G", "C"])
    theta, phi = rot(np.radians(90 - B.ravel()), np.radians(L.ravel()))
    return hp.ang2pix(nside, theta, phi, nest=True).reshape(L.shape)


def to_map(values, hpx, nside):
    m = np.zeros(hp.nside2npix(nside))
    np.add.at(m, hpx.astype(int), values)
    return m


def gal_lb_of_pixels(nside):
    theta, phi = hp.pix2ang(nside, np.arange(hp.nside2npix(nside)), nest=True)
    rot = hp.Rotator(coord=["C", "G"])
    th, ph = rot(theta, phi)
    return np.degrees(ph) % 360, 90 - np.degrees(th)


def fwhm(b, prof, floor):
    return sky.band_width(b, prof, floor)


ZP_BP, ZP_RP = 25.3385, 24.7479     # Gaia DR3 BP and RP zero points (Riello et al. 2021)
WHITE_BP_RP = 0.82                  # the Sun's BP-RP: drawn white


def channels(fg, bp_rp):
    """Linear R, G, B for light of G flux fg and colour BP-RP: G as green, red and blue tipped about it by the
    colour, a star of the Sun's colour white."""
    t = 10 ** (0.2 * (np.asarray(bp_rp) - WHITE_BP_RP))
    return fg * t, fg, fg / t


def render_linear(maps, br, nside, area):
    """The whole sky as the catalogue gives it, in linear light: the stars fainter than G 9 as a glow (each
    level-7 pixel's summed fluxes, the bright stars' taken off, interpolated between pixels), the 177 000
    brighter ones as points of their own flux and colour. White at the band's 99.5th centile of the glow."""
    with np.errstate(divide="ignore", invalid="ignore"):
        col = -2.5 * np.log10(maps["fbp"] / maps["frp"]) + (ZP_BP - ZP_RP)
    col = np.where(np.isfinite(col), col, WHITE_BP_RP)
    R, G, B = channels(maps["fg"], col)
    rot = hp.Rotator(coord=["G", "C"])
    th, ph = rot(np.radians(90 - br["b"]), np.radians(br["l"]))
    bpix = hp.ang2pix(nside, th, ph, nest=True)
    bfg = 10 ** (-0.4 * (br["g"] - ZP_G))
    bcol = np.where(np.isfinite(br["bp_rp"]), br["bp_rp"], WHITE_BP_RP)
    sR, sG, sB = channels(bfg, bcol)
    glow = []
    for m, s in ((R, sR), (G, sG), (B, sB)):
        d = m.copy()
        np.subtract.at(d, bpix, s)
        glow.append(np.maximum(d, 0) / area)
    l, b = sky.lb_grid()
    L, Bg = np.meshgrid(l, b)
    th, ph = rot(np.radians(90 - Bg.ravel()), np.radians(L.ravel()))
    px_area = sky.STEP ** 2 * np.cos(np.radians(Bg))
    img = np.stack([hp.get_interp_val(hp.reorder(gm, n2r=True), th, ph).reshape(L.shape) * px_area
                    for gm in glow], axis=2)
    x = (((180.0 - br["l"]) % 360.0) / sky.STEP).astype(int) % sky.W
    y = np.clip(((90.0 - br["b"]) / sky.STEP).astype(int), 0, sky.H - 1)
    for i, s in enumerate((sR, sG, sB)):
        np.add.at(img[..., i], (y, x), s)
    white = np.percentile(img[np.abs(Bg) < 5][:, 1], 99.5)
    return (sky.linear_to_srgb(img / white) * 255 + 0.5).astype(np.uint8)


def figures(render=None):
    f, curves = {}, {}
    m = read_csv("gaia-map7.csv.gz")
    nside = 128
    hpx = m["hpx"].astype(int)
    area = hp.nside2pixarea(nside, degrees=True)
    maps = {k: to_map(np.nan_to_num(m[k]), hpx, nside) for k in ("n", "fg", "fbp", "frp", "n_faint_red", "n_faint_blue")}
    f["sources"] = int(maps["n"].sum())
    gl, gb = gal_lb_of_pixels(nside)
    glw = ((gl + 180) % 360) - 180
    ab, al = np.abs(gb), np.abs(glw)

    # the band, in light (G flux) and in counts, per square degree
    for what, key in (("light", "fg"), ("counts", "n")):
        dens = maps[key] / area
        floor = float(np.median(dens[ab > 60]))
        bins = np.arange(-90, 90.01, 1.0)
        bc = 0.5 * (bins[1:] + bins[:-1])
        for name, sel in (("inner", al < 60), ("outer", al > 120)):
            prof = np.array([np.median(dens[sel & (gb >= lo) & (gb < hi)]) if np.any(sel & (gb >= lo) & (gb < hi)) else np.nan
                             for lo, hi in zip(bins[:-1], bins[1:])])
            f[f"band_width_{name}_{what}"] = fwhm(bc[::-1], prof[::-1], floor)
        inner = np.mean(dens[(al < 30) & (ab < 10)]) - floor
        outer = np.mean(dens[(np.abs(al - 180) < 30) & (ab < 10)]) - floor
        f[f"centre_contrast_{what}"] = float(np.log10(inner / outer))
        f[f"plane_to_pole_{what}"] = float(np.log10(np.mean(dens[ab < 5]) / np.mean(dens[ab > 60])))
        curves[f"latitude_profile_{what}"] = {"b": bc.tolist(),
                                              "all": [float(np.median(dens[(gb >= lo) & (gb < hi)])) for lo, hi in zip(bins[:-1], bins[1:])]}

    # the light's colour, BP - RP of the summed fluxes (a magnitude: larger is redder)
    def bprp(sel):
        return float(-2.5 * np.log10(maps["fbp"][sel].sum() / maps["frp"][sel].sum()) + ZP_BP - ZP_RP)
    f["colour_plane"] = bprp(ab < 5)
    f["colour_gradient"] = f["colour_plane"] - bprp((ab > 15) & (ab < 30))
    f["colour_centre"] = bprp((al < 30) & (ab < 10)) - bprp((np.abs(al - 180) < 30) & (ab < 10))
    f["colour_poles"] = bprp(ab > 60)

    # clustering: the brightest 5000 stars split at their median colour, and the faint red and blue (18 <= G < 19)
    br = read_csv("gaia-bright.csv.gz")
    order = np.argsort(br["g"])
    top = order[:sky.BRIGHT]
    med = np.nanmedian(br["bp_rp"][top])
    blue = top[br["bp_rp"][top] <= med]
    red = top[br["bp_rp"][top] > med]
    f["bright_g_limit"] = float(br["g"][top[-1]])
    f["bright_split_bp_rp"] = float(med)
    xb = sky.excess_variance(sky.points_to_ea(br["l"][blue], br["b"][blue]), True)
    xr = sky.excess_variance(sky.points_to_ea(br["l"][red], br["b"][red]), True)
    pix = grid_pixels(nside)
    ea_rows = (90.0 - sky.ea_rows_b()) / sky.STEP - 0.5
    ea_pix = pix[np.clip(np.round(ea_rows).astype(int), 0, sky.H - 1)]
    # each 0.1 degree cell of the equal-area grid takes its pixel's count times its share of the pixel's area
    cell_area = math.radians(sky.STEP) * (2 * math.sin(math.radians(sky.EA_LAT)) / sky.EA_ROWS) * (180 / math.pi) ** 2
    share = cell_area / area
    xfr = sky.excess_variance(maps["n_faint_red"][ea_pix] * share, True)
    xfb = sky.excess_variance(maps["n_faint_blue"][ea_pix] * share, True)
    xl = sky.excess_variance(maps["frp"][ea_pix] * share, False)
    curves["clustering"] = {"scales_deg": list(sky.SCALES), "bright_blue": xb, "bright_red": xr,
                            "faint_red": xfr, "faint_blue": xfb, "red_light": xl}
    f["cluster_blue_1"], f["cluster_blue_4"] = xb[1], xb[4]
    f["cluster_red_1"] = xr[1]
    f["cluster_faint_red_1"], f["cluster_faint_red_4"] = xfr[1], xfr[4]
    f["cluster_faint_blue_1"] = xfb[1]
    f["cluster_glow_1"], f["cluster_glow_4"] = xl[1], xl[4]
    f["blue_over_faint_red"] = xb[2] - xfr[2]
    f["blue_over_glow"] = xb[2] - xl[2]

    # range of brightness: counts and light per magnitude of G, from the cube
    # the cube is a random 1 % of the sources: its counts are scaled by the sample's share; brighter than G 9 the
    # counts and the light come from every star (gaia-bright) instead
    c = read_csv("gaia-cube3.csv.gz")
    sample = json.load(open(os.path.join(DATA, "gaia-cube3.json")))["sample"]
    frac = sample / f["sources"]
    f["cube_sample_share"] = frac
    g = c["g"]
    ok = np.isfinite(g)
    mags = np.arange(1, int(np.nanmax(g[ok])) + 1)
    bg = np.floor(br["g"])
    bflux = 10 ** (-0.4 * (br["g"] - ZP_G))
    n_g = np.array([(bg == k).sum() if k < 9 else c["n"][ok & (g == k)].sum() / frac for k in mags], float)
    fg_g = np.array([bflux[bg == k].sum() if k < 9 else np.nansum(c["fg"][ok & (g == k)]) / frac for k in mags])
    curves["per_magnitude"] = {"g": mags.tolist(), "stars": n_g.tolist(), "g_flux": fg_g.tolist()}
    cum = np.cumsum(n_g)
    def n_brighter(mag):
        return float(np.interp(mag, mags + 1, cum))
    f["per_decade_4_9"] = (n_brighter(9) / n_brighter(4)) ** (1 / 2)         # stars per tenfold fainter, G 4 to 9
    f["per_decade_9_14"] = (n_brighter(14) / n_brighter(9)) ** (1 / 2)
    f["per_decade_14_19"] = (n_brighter(19) / n_brighter(14)) ** (1 / 2)
    tot_g = float(np.nansum(maps["fg"]))
    f["cube_light_check"] = float(np.nansum(fg_g) / tot_g)                  # the cube's light over the map's: near 1
    for lo, hi in ((1, 6), (6, 9), (9, 12), (12, 15), (15, 18), (18, 25)):
        sel = (mags >= lo) & (mags < hi)
        f[f"light_share_g{lo}_{hi if hi < 25 else 'faint'}"] = float(fg_g[sel].sum() / tot_g)
    # the brightest hundred, from the Bright Star Catalogue (V), against all the light: the BSC's stars brighter
    # than G 4 in place of Gaia's (Gaia saturates or misses them), Gaia's from G 4 down; V taken for G there
    bsc = read_csv("bsc.csv.gz")
    v = bsc["v"][np.isfinite(bsc["v"])]
    v = np.sort(v)
    flux_v = 10 ** (-0.4 * v)
    gaia_faint = (tot_g - bflux[br["g"] < 4].sum()) * 10 ** (-0.4 * ZP_G)
    total = flux_v[v < 4].sum() + gaia_faint
    f["top100_share"] = float(flux_v[:100].sum() / total)
    f["top100_v_limit"] = float(v[99])
    f["naked_eye_share"] = float(flux_v[v < 6].sum() / total)

    # colours by brightness and by latitude, from the cube's quarter magnitudes of BP-RP
    cc = c["c"] / 4.0 + 0.125
    def median_colour(sel):
        """Median BP-RP of the cube's cells, interpolated inside the quarter magnitude it falls in."""
        lo_edge = c["c"][sel] / 4.0
        w = c["n"][sel]
        o = np.argsort(lo_edge)
        x, w = lo_edge[o], w[o]
        cw = np.cumsum(w)
        if not cw.size or cw[-1] <= 0:
            return float("nan")
        i = int(np.searchsorted(cw, cw[-1] / 2))
        before = cw[i - 1] if i else 0.0
        return float(x[i] + 0.25 * (cw[-1] / 2 - before) / w[i])
    okc = ok & np.isfinite(cc)
    bc = br["bp_rp"]
    def bright_row(k):
        sel = (bg == k) & np.isfinite(bc)
        n = max(sel.sum(), 1)
        return float(np.median(bc[sel])) if sel.any() else float("nan"), float((bc[sel] >= 1.75).sum() / n), float((bc[sel] < 1.0).sum() / n)
    rows = [bright_row(k) if k < 9 else
            (median_colour(okc & (g == k)),
             float(c["n"][okc & (g == k) & (cc >= 1.75)].sum() / max(c["n"][okc & (g == k)].sum(), 1)),
             float(c["n"][okc & (g == k) & (cc < 1.0)].sum() / max(c["n"][okc & (g == k)].sum(), 1))) for k in mags]
    curves["colour_by_g"] = {"g": mags.tolist(), "median_bp_rp": [r[0] for r in rows],
                             "red_share": [r[1] for r in rows], "blue_share": [r[2] for r in rows]}
    cl, cb = gal_lb_of_pixels(8)
    cab = np.abs(cb)[c["hpx"].astype(int)]
    lat_bins = ((0, 5), (5, 15), (15, 30), (30, 90))
    curves["colour_by_latitude"] = {
        f"{lo}-{hi}": {"median_bp_rp": median_colour(okc & (cab >= lo) & (cab < hi)),
                       "red_share": float(c["n"][okc & (cab >= lo) & (cab < hi) & (cc >= 1.75)].sum() / c["n"][okc & (cab >= lo) & (cab < hi)].sum()),
                       "blue_share": float(c["n"][okc & (cab >= lo) & (cab < hi) & (cc < 1.0)].sum() / c["n"][okc & (cab >= lo) & (cab < hi)].sum())}
        for lo, hi in lat_bins}
    f["colour_bright"] = float(np.nanmedian(br["bp_rp"][br["g"] < 6])) - median_colour(okc & (g >= 9) & (g < 12))
    f["median_bp_rp_plane"] = curves["colour_by_latitude"]["0-5"]["median_bp_rp"]
    f["median_bp_rp_high"] = curves["colour_by_latitude"]["30-90"]["median_bp_rp"]

    if render:
        os.makedirs(render, exist_ok=True)
        Image.fromarray(render_linear(maps, br, nside, area)).save(os.path.join(render, "gaia-linear.png"))
    return f, curves


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", default=os.path.join(ROOT, "catalogue.json"))
    p.add_argument("--render", help="write gaia-linear.png into this directory")
    a = p.parse_args()
    f, curves = figures(a.render)
    clean = {k: (round(v, 4) if isinstance(v, float) else v) for k, v in f.items()}
    json.dump({"what": "Gaia DR3's sky from the catalogue's counts (tools/gaia.py, tools/catalogue.py)",
               "figures": clean, "curves": curves}, open(a.out, "w"), indent=1)
    for k, v in clean.items():
        print(f"   {k:24} {v}")


if __name__ == "__main__":
    main()
