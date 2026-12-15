"""eye_along.py <scene folder> [--from MYR --to MYR] [--out FILE] [--every-frame]: IC 2163 at each stored frame (#572).

The judge's own measures (judge.py: eye, tail, gates, scores, from the scene's view.json held), and three it has not:
  tail_gas, tail_young   the share of the frame's gas column, and of its stars under 100 Myr, that falls on the
                         picture's tail (IC 2163's light over the judge's tail floor, beyond 4 kpc, on the side away
                         from NGC 2207), over the same share of dust.png and blue.png: 1 is the picture's
  young_centre           the share of IC 2163's stars under 50 Myr within a kiloparsec of its centre
Frames with IC 2163 over 2 kpc from its mark are left out unless --every-frame. The summary line is the frame that
passes the four gates with the best IC 2163 score, then the one with the best total."""
import argparse, csv, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import judge as J


def tail_mask(pic):
    """The picture's tail on the full grid, as ic2163_measure finds it."""
    k = pic.W // J.OUT_W
    c0, c1 = pic.nuclei[0] / k, pic.nuclei[1] / k
    h, w = pic.levels.shape
    yy, xx = np.mgrid[0:h, 0:w] + 0.5
    floor = max(-J.TAIL_DEC, -pic.depth + J.HS.SKY_MARGIN)
    lit = J.connected(pic.seen & (pic.levels > floor), c1)
    away = (xx - c1[0]) * (c1[0] - c0[0]) + (yy - c1[1]) * (c1[1] - c0[1]) > 0
    m = lit & away & (np.hypot(xx - c1[0], yy - c1[1]) / (pic.ppk / k) > 4)
    full = np.zeros((pic.H, pic.W), bool)
    big = np.kron(m, np.ones((k, k), bool))
    full[:big.shape[0], :big.shape[1]] = big[:pic.H, :pic.W]
    return full


_S = {}


def one(i):
    take, view, pic, weights, mask = (_S[k] for k in ("take", "view", "pic", "weights", "mask"))
    fr = take.frame(i)
    r = J.judge_frame(take, i, view, 0, pic, weights, fr)
    tm, _ = J.take_maps(fr, r["view"], pic, take)
    share = lambda m, v: float(m[mask & v].sum() / max(m[v].sum(), 1e-12))
    young = tm["blue"] + tm["hii"]
    form = take.form[take.gas]; mine = take.galaxy[take.gas] == 1
    new = mine & (form <= fr["t"]) & (form > fr["t"] - 50)
    d = np.linalg.norm(fr["gas"][new] - fr["cores"][1], axis=1)
    t = r["parts"]["ic2163_take"]; n = lambda x: None if x is None else round(x, 2)
    return {"myr": r["myr"], "after": r["after_passage"], "gates": "".join("+" if g["pass"] else "-" for g in r["gates"].values()),
            "off": r["gates"]["nuclei"]["ic2163_kpc"], "eye": n(t["eye_length"]), "ratio": n(t["eye_ratio"]), "eye_pa": n(t["eye_pa"]),
            "tail": n(t["tail_length"]), "tail_pa": n(t["tail_pa"]), "bridge": n(t["bridge"]),
            "tail_gas": round(share(tm["gas"], pic.valid_w) / share(pic.maps["gas"], pic.valid_w), 2),
            "tail_young": round(share(young, pic.valid_h) / share(pic.maps["blue"], pic.valid_h), 2),
            "young_centre": round(float((d < 1).mean()), 2) if len(d) else None,
            **{k: r["scores"][k] for k in ("outline", "arms", "ic2163", "zones", "luminosity")}, "total": r["total"]}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("scene"); ap.add_argument("--from", dest="lo", type=float, default=0); ap.add_argument("--to", dest="hi", type=float, default=1e9)
    ap.add_argument("--out"); ap.add_argument("--every-frame", action="store_true"); ap.add_argument("--jobs", type=int, default=8)
    a = ap.parse_args()
    pic = J.Picture(os.path.join(J.REF, "picture"))
    take = J.Take(a.scene)
    view = J.read_view(os.path.join(a.scene, "view.json"))
    _S.update(take=take, view=view, pic=pic, weights=J.load_weights(os.path.join(J.REF, "judge-weights.json")), mask=tail_mask(pic))
    idx = [i for i, t in enumerate(take.times) if a.lo <= t <= a.hi and (take.peri is None or t > take.peri)]
    if not a.every_frame:
        near = []
        for i in idx:
            fr = take.frame(i); v = J.pinned(view, fr["cores"][0], pic.nuclei[0], pic.W)
            c = np.array(J.project(np.array([fr["cores"][1]]), v, pic.W)).ravel()
            if np.hypot(*(c - pic.nuclei[1])) / pic.ppk <= 2.0:
                near.append(i)
        idx = near
    if not idx:
        print(f"{os.path.basename(a.scene)}: IC 2163 never within 2 kpc of its mark"); return
    import multiprocessing as mp
    with mp.get_context("fork").Pool(min(a.jobs, len(idx))) as pool:
        rows = pool.map(one, idx, chunksize=1)
    out = a.out or os.path.join(a.scene, "eye.csv")
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, rows[0].keys()); w.writeheader(); w.writerows(rows)
    good = [r for r in rows if r["gates"] == "++++"]
    name = os.path.basename(os.path.normpath(a.scene))
    print(f"{name}: {len(rows)} frames near the mark, {len(good)} pass; first passage {take.peri:.0f} Myr")
    for label, key in (("IC 2163", "ic2163"), ("total", "total")):
        for pool_, tag in ((good, ""),) if good else ((rows, " (gates aside)"),):
            print(f"  best {label}{tag}: " + " ".join(f"{k}={v}" for k, v in max(pool_, key=lambda r: r[key]).items()))


if __name__ == "__main__":
    main()
