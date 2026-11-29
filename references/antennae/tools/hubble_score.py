"""hubble_score.py <scene folder> <pictures dir> [--from MYR --to MYR] [--step DEG] [--reach N] [--every N] [--out FILE]:
the take scored against Hubble's heic0615a first and the wide picture second (#541), without rendering.

At each stored frame between the moments, the view is searched round match.json's (elevation, azimuth
and roll by --step degrees, --reach steps each way), the scene placed so the two nuclei's middle lands where
the wide picture has it, at the wide picture's scale (102.5 kpc across). Hubble's frame follows from the
wide view as the sky has it (#522): the same direction, turned 30.6 degrees, 20.93 kpc across, centred
where hubble-frame.json puts it. Both photographs are taken from Earth, so both views share the eye.

Hubble (70 %): its outline (match's soft isophotes, the same levels and blur), the pink (knots under
10 Myr against H-alpha pixels), the blue (stars formed 10 to 100 Myr ago against blue pixels), the dust
(the gas column against the dust lanes' pixels), the two nuclei (offset in kpc) and the heart's size (lit
share of the frame). The wide picture (30 %): match's isophotes on its map. Each part is printed."""
import argparse, json, math, os, struct, sys
import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tails import read_frame, place
from places import core

Image.MAX_IMAGE_PIXELS = None


def _ruler():
    import importlib.util
    spec = importlib.util.spec_from_file_location(
        "ruler", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../scripts/photo-ruler.py"))
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    return mod


RULER = _ruler()
HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.join(HERE, "..")
HUBBLE_KPC = 20.93          # 490 px of the 3000 px wide cutout at 102.5 kpc for 2400 px of it
WIDE_KPC = 102.5
TURN = 30.6                  # Hubble's frame against the wide picture's, clockwise on the picture
HUB_NUCLEI = ((0.6184, 0.2919), (0.4051, 0.5633))   # NGC 4038, NGC 4039, fractions of Hubble's width
WIDE_NUCLEI = ((0.4346, 0.4975), (0.4254, 0.5671))  # the same on the wide panel
WEIGHTS = {"outline": 0.30, "pink": 0.20, "blue": 0.10, "dust": 0.15, "nuclei": 0.15, "size": 0.10}
ISOPHOTES, WIDTH_DEC, SKY_MARGIN, CEILING, SIGMA = 6, 0.25, 0.3, -1.0, 1.5
G = 128  # colour maps across Hubble's frame: 163 pc a bin
ZONE = 3.0  # their smoothing in bins, about half a kiloparsec


def blur(a, s):
    if s <= 0:
        return a
    r = int(math.ceil(4 * s)); x = np.arange(-r, r + 1); k = np.exp(-x * x / (2 * s * s)); k /= k.sum()
    a = np.apply_along_axis(lambda v: np.convolve(v, k, mode="same"), 0, a)
    return np.apply_along_axis(lambda v: np.convolve(v, k, mode="same"), 1, a)


def levels(light, seen, depth):
    ref = np.percentile(light[seen], 99.5)
    return np.log10(np.maximum(light / max(ref, 1e-30), 10 ** -depth))


def isophotes(pic_levels, take_levels, seen, depth):
    sky = -depth + SKY_MARGIN
    top, low = max(CEILING, sky + 0.5), sky + 0.15
    s = 0.0
    for t in np.linspace(low, top, ISOPHOTES):
        a = np.clip((pic_levels[seen] - t) / WIDTH_DEC + 0.5, 0, 1)
        b = np.clip((take_levels[seen] - t) / WIDTH_DEC + 0.5, 0, 1)
        s += np.minimum(a, b).sum() / max(np.maximum(a, b).sum(), 1e-9)
    return s / ISOPHOTES


def load_map(path):
    d = json.load(open(path)); w, h = d["width"], d["height"]
    light = np.array([np.nan if v is None else v for v in d["light"]], float).reshape(h, w)
    seen = ~np.isnan(light)
    light = blur(np.where(seen, light, 0), SIGMA)
    return {"w": w, "h": h, "depth": d["depth"], "seen": seen, "levels": levels(light, seen, d["depth"])}


def lin(s):
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def oklab(rgb):
    m1 = np.array([[0.4122214708, 0.2119034982, 0.0883024619], [0.5363325363, 0.6806995451, 0.2817188376],
                   [0.0514459929, 0.1073969566, 0.6299787005]])
    m2 = np.array([[0.2104542553, 1.9779984951, 0.0259040371], [0.7936177850, -2.4285922050, 0.7827717662],
                   [-0.0040720468, 0.4505937099, -0.8086757660]])
    return np.cbrt(np.maximum(rgb @ m1, 0)) @ m2


def hubble_maps(picture):
    """Pink, blue and dust maps of Hubble's picture on a G-wide grid, each summing to one, and its lit
    share at the outline's middle level."""
    im = Image.open(picture).convert("RGB"); W, H = im.size; rows = round(G * H / W)
    a = np.asarray(im.resize((G * 4, rows * 4), Image.BOX), float) / 255
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    pink = np.clip(np.minimum(r - g - 0.12, b - g + 0.02), 0, None) * (r > 0.35)  # network.py's
    lab = oklab(lin(a)); lum = lin(a) @ np.array([0.2126, 0.7152, 0.0722])
    sky = np.percentile(lab[..., 0], 5)
    lit = lab[..., 0] > sky + 0.10
    blue = lit & (lab[..., 2] < -0.02) & (lab[..., 1] < 0.03)
    fine = np.asarray(im.resize((G * 8, rows * 8), Image.BOX), float) / 255
    flin = lin(fine); flum = flin @ np.array([0.2126, 0.7152, 0.0722]); flab = oklab(flin)
    # dust lanes: darker than 0.6 of the light round them at 12 px and not blue, inside the body
    body = RULER.blur((flab[..., 0] > sky + 0.10).astype(float), 16) > 0.5
    shadow = body & (flum < 0.6 * RULER.blur(flum, 12)) & (flab[..., 2] > 0.0)

    def binned(x, k):
        return x.reshape(rows, k, G, k).mean((1, 3))
    maps = {"pink": binned(pink, 4), "blue": binned(blue * lum, 4), "dust": binned(shadow.astype(float), 8)}
    maps = {k: blur(v, 1.0) / max(blur(v, 1.0).sum(), 1e-12) for k, v in maps.items()}
    maps["lit"] = float(binned(lit.astype(float), 4).mean())
    maps["rows"] = rows
    return maps


def hubble_view(wide):
    """Hubble's frame from the wide view: same direction, turned, its centre where the sky puts it."""
    fr = json.load(open(f"{REF}/hubble-frame.json")); panel = json.load(open(f"{REF}/panel.json"))
    x0, y0, cw = panel["crop"][0], panel["crop"][1], panel["crop"][2]
    c_w = np.array([(fr["centre_px"][0] - x0) / cw, (fr["centre_px"][1] - y0) / cw])
    c_h = np.array([0.5, 0.5 * 3885 / 3915])
    t = math.radians(TURN); R = np.array([[math.cos(t), -math.sin(t)], [math.sin(t), math.cos(t)]])
    s = WIDE_KPC / HUBBLE_KPC
    o = c_h + s * R @ (np.array(wide["origin"]) - c_w)
    return dict(wide, roll=wide["roll"] + TURN, kpcPerWidth=HUBBLE_KPC, origin=[float(o[0]), float(o[1])])


def pearson(a, b, m):
    x, y = a[m], b[m]
    if x.std() < 1e-12 or y.std() < 1e-12:
        return 0.0
    return float(np.corrcoef(x, y)[0, 1])


class Take:
    def __init__(self, folder, every):
        self.folder, self.every = folder, every
        p = f"{folder}/take.sillage"; f = open(p, "rb"); f.read(16)
        h = json.loads(f.read(struct.unpack("<Q", f.read(8))[0])); base = f.tell(); n = h["particleCount"]
        self.luminosity = np.fromfile(p, np.float32, n, offset=base + 4 * n)
        self.formation = np.fromfile(p, np.float32, n, offset=base + 2 * 4 * n) * 4.714

    def frame(self, myr):
        t, xyz, comp, galaxy = read_frame(self.folder, myr)
        k = slice(None, None, self.every)
        cores = [core(xyz[(comp == 4) & (galaxy == g)]) for g in (0, 1)]
        return float(t), xyz[k], comp[k], galaxy[k], self.luminosity[k], self.formation[k], cores


def take_light(u, w, weight, width, height):
    m = (u >= 0) & (u < 1) & (w >= 0) & (w < height / width)
    grid, _, _ = np.histogram2d(w[m] * width, u[m] * width, bins=(height, width), range=((0, height), (0, width)),
                                weights=weight[m])
    return blur(grid, SIGMA)


def score(fr, view_w, wide_map, hub_map, hub):
    t, xyz, comp, galaxy, lum, form, cores = fr
    shine = np.isin(comp, (0, 1, 4, 5)) | ((comp == 2) & (form <= t))
    out = {}
    # the wide picture: match's isophotes on its map
    u, w = place(xyz[shine], view_w)
    wl = take_light(u, w, lum[shine], wide_map["w"], wide_map["h"])
    out["wide"] = isophotes(wide_map["levels"], levels(wl, wide_map["seen"], wide_map["depth"]),
                            wide_map["seen"], wide_map["depth"])
    # Hubble's outline
    vh = hubble_view(view_w)
    u, w = place(xyz[shine], vh)
    hl = take_light(u, w, lum[shine], hub_map["w"], hub_map["h"])
    tl = levels(hl, hub_map["seen"], hub_map["depth"])
    out["outline"] = isophotes(hub_map["levels"], tl, hub_map["seen"], hub_map["depth"])
    # the heart's size: lit share of the frame, against the picture's
    mid = -hub_map["depth"] + SKY_MARGIN + 0.5
    share_t = float((tl[hub_map["seen"]] > mid).mean()); share_p = float((hub_map["levels"][hub_map["seen"]] > mid).mean())
    out["size"] = math.exp(-abs(math.log(max(share_t, 1e-3) / max(share_p, 1e-3))))
    out["share"] = round(share_t, 3)
    # pink, blue, dust on the colour grid
    rows = hub["rows"]

    def grid(sel, weight=None):
        uu, ww = place(xyz[sel], vh)
        m = (uu >= 0) & (uu < 1) & (ww >= 0) & (ww < rows / G)
        g, _, _ = np.histogram2d(ww[m] * G, uu[m] * G, bins=(rows, G), range=((0, rows), (0, G)),
                                 weights=None if weight is None else weight[sel][m])
        return g
    # the same zones, not the same knots: both sides smoothed to about half a kiloparsec, over the frame
    fp = np.ones((rows, G), bool)
    pink = blur(grid((comp == 2) & (form <= t) & (form > t - 10)), ZONE)
    blue = blur(grid((comp == 2) & (form <= t - 10) & (form > t - 100)), ZONE)
    gas = blur(grid((comp == 2) & (form > t)), ZONE)
    out["pink"] = max(pearson(pink, blur(hub["pink"], ZONE - 1), fp), 0.0)
    out["blue"] = max(pearson(blue, blur(hub["blue"], ZONE - 1), fp), 0.0)
    out["dust"] = max(pearson(gas, blur(hub["dust"], ZONE - 1), fp), 0.0)
    # the nuclei, in kpc, and the pink's share within 1 kpc of them
    d = []
    near_t = np.zeros_like(pink, bool); near_p = np.zeros_like(pink, bool)
    yy, xx = np.mgrid[0:rows, 0:G]
    for c, (hx, hy) in zip(cores, HUB_NUCLEI):
        cu, cw = place(np.array([c]), vh)
        d.append(math.hypot(cu[0] - hx, cw[0] - hy) * HUBBLE_KPC)
        near_t |= np.hypot(xx + 0.5 - cu[0] * G, yy + 0.5 - cw[0] * G) < G / HUBBLE_KPC
        near_p |= np.hypot(xx + 0.5 - hx * G, yy + 0.5 - hy * G) < G / HUBBLE_KPC
    out["nuclei_kpc"] = [round(x, 2) for x in d]
    out["nuclei"] = math.exp(-sum(d) / len(d))
    out["pink_near_nuclei"] = round(float(pink[near_t].sum() / max(pink.sum(), 1e-12)), 3)
    out["hubble_pink_near_nuclei"] = round(float(hub["pink"][near_p].sum()), 3)
    out["hubble"] = sum(WEIGHTS[k] * out[k] for k in WEIGHTS)
    out["total"] = 0.7 * out["hubble"] + 0.3 * out["wide"]
    return out


def place_nuclei(fr, view):
    """The view's origin moved so the nuclei's middle lands where the wide picture has it."""
    cores = fr[6]
    v0 = dict(view, origin=[0.0, 0.0])
    cu, cw = place(np.array(cores), v0)
    target = np.mean(WIDE_NUCLEI, 0)
    return dict(view, origin=[float(target[0] - cu.mean()), float(target[1] - cw.mean())])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scene"); ap.add_argument("pictures")
    ap.add_argument("--match", default=f"{REF}/match.json")
    ap.add_argument("--from", dest="lo", type=float); ap.add_argument("--to", dest="hi", type=float)
    ap.add_argument("--at", type=float, nargs="*")
    ap.add_argument("--step", type=float, default=5.0); ap.add_argument("--reach", type=int, default=2); ap.add_argument("--every", type=int, default=4)
    ap.add_argument("--keep-view", action="store_true", help="score match.json's view only, no search")
    ap.add_argument("--out")
    a = ap.parse_args()
    wide_map = load_map(f"{a.pictures}/wide-at.map.json")
    hub_map = load_map(f"{a.pictures}/heic-at.map.json")
    hub = hubble_maps(f"{a.pictures}/heic0615a-large.jpg")
    base = json.load(open(a.match))["view"]
    take = Take(a.scene, a.every)
    import csv
    rows = list(csv.DictReader(open(f"{a.scene}/curves-hires.csv")))
    times = sorted({round(float(r["time_myr"]), 3) for r in rows})
    if a.at:
        moments = a.at
    else:
        lo = a.lo if a.lo is not None else times[0]; hi = a.hi if a.hi is not None else times[-1]
        moments = [m for m in times if lo <= m <= hi]
    seen, results = set(), []
    for m in moments:
        fr = take.frame(m)
        if round(fr[0], 2) in seen:
            continue
        seen.add(round(fr[0], 2))
        best = None
        steps = [0.0] if a.keep_view else [a.step * k for k in range(-a.reach, a.reach + 1)]
        for de in steps:
            for da in steps:
                for dr in steps:
                    v = dict(base, elevation=base["elevation"] + de, azimuth=base["azimuth"] + da, roll=base["roll"] + dr)
                    if not a.keep_view:
                        v = place_nuclei(fr, v)
                    s = score(fr, v, wide_map, hub_map, hub)
                    if best is None or s["total"] > best[0]["total"]:
                        best = (s, v)
        s, v = best
        row = {"myr": round(fr[0], 2), **{k: (round(x, 3) if isinstance(x, float) else x) for k, x in s.items()},
               "view": {k: round(x, 3) if isinstance(x, float) else x for k, x in v.items()}}
        results.append(row)
        print(f"{row['myr']:7.2f}  total {row['total']:.3f}  hubble {row['hubble']:.3f}  wide {row['wide']:.3f} | "
              f"outline {row['outline']:.2f} pink {row['pink']:.2f} blue {row['blue']:.2f} dust {row['dust']:.2f} "
              f"nuclei {row['nuclei']:.2f} {row['nuclei_kpc']} size {row['size']:.2f} | pink near nuclei "
              f"{row['pink_near_nuclei']:.2f} (Hubble {row['hubble_pink_near_nuclei']:.2f})", flush=True)
    if a.out:
        json.dump(results, open(a.out, "w"), indent=1)


if __name__ == "__main__":
    main()
