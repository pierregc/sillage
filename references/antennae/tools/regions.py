#!/usr/bin/env python3
"""regions.py wide|heart <image>... [--json]: colour and light by region, the same way on a picture and a still.

wide: field stars taken out (median 7 px at 960 wide), then the bodies (the brightest 1.5 % of the
frame, light blurred at 4 px), the tails (from 0.03 above the sky to the bodies' edge, outside the
bodies grown by 12 px) and the sky: L (OKLab) and the colour (a, b) of each, at the median.
heart: the lit pixels (0.10 above the sky) split by colour: pink (a > 0.035, a > b), blue
(b < -0.02, a < 0.03), cream (b > 0.015, a <= 0.035), neutral the rest; dust is the ruler's shadow
(darker than 0.65 of the light at 24 px). Share, L and linear colour of each.
"""
import json
import sys

import numpy as np
from PIL import Image, ImageFilter

Image.MAX_IMAGE_PIXELS = None


def lin(s):
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def oklab(rgb):
    m1 = np.array([[0.4122214708, 0.2119034982, 0.0883024619],
                   [0.5363325363, 0.6806995451, 0.2817188376],
                   [0.0514459929, 0.1073969566, 0.6299787005]])
    m2 = np.array([[0.2104542553, 1.9779984951, 0.0259040371],
                   [0.7936177850, -2.4285922050, 0.7827717662],
                   [-0.0040720468, 0.4505937099, -0.8086757660]])
    return np.cbrt(np.maximum(rgb @ m1, 0)) @ m2


def load(path, width=960, median=0):
    im = Image.open(path).convert("RGB")
    w, h = im.size
    im = im.resize((width, round(h * width / w)), Image.LANCZOS)
    if median:
        im = im.filter(ImageFilter.MedianFilter(median))
    return np.asarray(im, dtype=np.float64) / 255.0


def _ruler():
    import importlib.util
    import os
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../scripts/photo-ruler.py")
    spec = importlib.util.spec_from_file_location("ruler", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


_R = _ruler()


def blur(a, r):
    return _R.blur(a, r)


def grow(mask, r):
    return blur(mask.astype(np.float64), r) > 0.02


def stats(lab, rgb, m):
    if m.sum() == 0:
        return {"share": 0}
    return {
        "share": round(float(m.mean()), 4),
        "L": round(float(np.median(lab[..., 0][m])), 3),
        "a": round(float(np.median(lab[..., 1][m])), 4),
        "b": round(float(np.median(lab[..., 2][m])), 4),
        "rgb": [round(float(x), 3) for x in (np.mean(rgb[m], axis=0) / max(np.mean(rgb[m], axis=0).max(), 1e-9))],
    }


def wide(path):
    s = load(path, median=7)
    rgb = lin(s)
    lab = oklab(rgb)
    L = lab[..., 0]
    Ls = blur(L, 4)
    sky = float(np.percentile(Ls, 5))
    top = float(np.percentile(Ls, 98.5))
    body = Ls >= top
    tails = (Ls > sky + 0.03) & (Ls < top) & ~grow(body, 12)
    skym = Ls < sky + 0.01
    out = {"sky": stats(lab, rgb, skym), "tails": stats(lab, rgb, tails), "bodies": stats(lab, rgb, body)}
    out["tails"]["above_sky"] = round(out["tails"].get("L", sky) - sky, 3)
    out["bodies"]["L99"] = round(float(np.percentile(L[body], 99)), 3)
    # the faint tails: the share of the frame 0.03 to 0.10 above the sky, where the tails are
    out["faint_share"] = round(float(((Ls > sky + 0.03) & (Ls < sky + 0.10)).mean()), 4)
    return out


def heart(path):
    s = load(path)
    rgb = lin(s)
    lab = oklab(rgb)
    L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    sky = float(np.percentile(blur(L, 4), 5))
    lit = L > sky + 0.10
    pink = lit & (a > 0.035) & (a > b)
    blue = lit & (b < -0.02) & (a < 0.03) & ~pink
    cream = lit & (b > 0.015) & (a <= 0.035) & ~pink
    neutral = lit & ~pink & ~blue & ~cream
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722])
    around = blur(lum, 24)
    body = blur(lit.astype(np.float64), 16) > 0.5
    dust = body & (blur(lum, 2) < 0.65 * around)
    n = max(lit.sum(), 1)
    out = {"lit": round(float(lit.mean()), 3), "sky": round(sky, 3)}
    for k, m in (("pink", pink), ("blue", blue), ("cream", cream), ("neutral", neutral)):
        st = stats(lab, rgb, m)
        st["of_lit"] = round(float(m.sum() / n), 3)
        out[k] = st
    out["dust_of_body"] = round(float(dust.sum() / max(body.sum(), 1)), 3)
    out["L50"] = round(float(np.median(L[lit])), 3)
    out["L99"] = round(float(np.percentile(L[lit], 99)), 3)
    return out


def main():
    args = [x for x in sys.argv[1:] if not x.startswith("--")]
    mode, paths = args[0], args[1:]
    res = {}
    for p in paths:
        res[p] = wide(p) if mode == "wide" else heart(p)
    if "--json" in sys.argv:
        print(json.dumps(res, indent=1))
        return
    for p, r in res.items():
        name = p.split("/")[-1]
        if mode == "wide":
            print(f"{name:28s} sky L {r['sky']['L']:.3f} | tails L {r['tails'].get('L', 0):.3f} (+{r['tails']['above_sky']:.3f}) "
                  f"ab ({r['tails'].get('a', 0):+.3f},{r['tails'].get('b', 0):+.3f}) share {r['tails']['share']:.3f} | "
                  f"bodies L {r['bodies']['L']:.3f} L99 {r['bodies']['L99']:.3f} ab ({r['bodies']['a']:+.3f},{r['bodies']['b']:+.3f}) "
                  f"| faint {r['faint_share']:.3f}")
        else:
            print(f"{name:28s} lit {r['lit']:.2f} L50 {r['L50']:.3f} L99 {r['L99']:.3f} dust {r['dust_of_body']:.3f} | "
                  + " ".join(f"{k} {r[k]['of_lit']:.2f} L{r[k].get('L', 0):.2f} {r[k].get('rgb', '')}" for k in ("pink", "blue", "cream", "neutral")))


if __name__ == "__main__":
    main()
