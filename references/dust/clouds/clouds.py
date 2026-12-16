#!/usr/bin/env python3
"""clouds.py prepare|draw|cube|hold|results ...: three ways to make dust in volume, off the engine (#581).

  prepare <take folder> --work DIR [--myr 400.75,419.76]
      what the run says about the gas at each moment (flow.py), once: about a minute a moment.
  draw <take folder> --work DIR --out DIR [--views a,b] [--ways none,clouds,field,both] [--moments 0,1]
       [--width 1920] [--depth 160] [--set clouds.flat=0.4,...]
      each way's picture of each view at each moment: <out>/<view>/<moment>/<way>.png under a look with no
      glow, <way>-glow.png with the dust's own glow in red, <way>-column.npy (the dust's optical depth) and
      stats.json (what was drawn and how long it took).

  cube <take folder> --work DIR --out DIR [--places 6,0;0,8] [--json FILE]
      each way's dust in boxes of NGC 2207's disk, 1.6 x 1.6 x 0.6 kpc at 4 pc, with the figures
      references/dust/tools/volume.py reads on the map of the Sun's surroundings.
  hold --work DIR [--draw DIR] [--view above-near] [--json FILE]
      what is left of each way's dust at the second moment on the matter that bore it at the first.

  results --draw DIR [--cube FILE] [--hold FILE] [--scores FILE]
      the figures the note quotes, gathered in results.json.

  uv run --with numpy --with scipy --with pillow --with numba references/dust/clouds/clouds.py ...
"""
import argparse
import copy
import json
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)


def moment_file(work, myr):
    return os.path.join(work, f"moment-{myr:.0f}.npz")


def cmd_prepare(a):
    import flow
    from take import Take
    take = Take(os.path.expanduser(a.take))
    os.makedirs(a.work, exist_ok=True)
    for myr in (float(x) for x in a.myr.split(",")):
        frame = take.frame_at(myr)
        flow.prepare(take, frame, a.work, moment_file(a.work, take.times[frame]))


def with_overrides(params, text):
    """PARAMS with `a.b=value,c=value` set."""
    params = copy.deepcopy(params)
    for item in filter(None, (text or "").split(",")):
        key, value = item.split("=")
        node = params
        *path, leaf = key.split(".")
        for k in path:
            node = node[k]
        if leaf not in node:
            raise SystemExit(f"--set {key}: no such parameter")
        node[leaf] = type(node[leaf])(json.loads(value)) if not isinstance(node[leaf], list) else json.loads(value)
    return params


def cmd_draw(a):
    from PIL import Image
    import render as R
    from take import Take
    log = lambda s: print(s, flush=True)   # noqa: E731
    take = Take(os.path.expanduser(a.take))
    views = R.load_views()
    params = with_overrides(R.PARAMS, a.set)
    moments = [dict(np.load(moment_file(a.work, myr))) for myr in views["moments"]]
    height = a.width * 9 // 16
    wanted = a.views.split(",") if a.views else [v["view"] for v in views["views"]]
    for view in views["views"]:
        if view["view"] not in wanted:
            continue
        for mi in (int(x) for x in a.moments.split(",")):
            m = moments[mi]
            turn = R.turned(view, moments[0], m, views) if mi else 0.0
            cam = R.camera(view, m, views, a.width, height, turn)
            folder = os.path.join(a.out, view["view"], f"{m['myr']:.0f}")
            os.makedirs(folder, exist_ok=True)
            t0 = time.time()
            vol = R.Volume(cam, cam.to_camera(m["now"]), a.depth)
            light = R.light_grid(vol, m, take)
            log(f"{view['view']} at {float(m['myr']):.1f} Myr (turned {np.degrees(turn):.1f} deg): volume and light {time.time() - t0:.0f} s")
            stats_path = os.path.join(folder, "stats.json")
            stats = json.load(open(stats_path)) if os.path.exists(stats_path) else {}
            ways = a.ways.split(",")
            white = stats.get("white")
            if white is None and "none" not in ways:
                ways = ["none"] + ways
            for way in ways:
                rgb, column, glow, s = R.draw(vol, light, way, m, take, params, log)
                if way == "none":
                    lum = rgb @ np.array([0.2126, 0.7152, 0.0722])
                    white = max(float(np.percentile(lum, 99.5)), 10.0 * float(np.median(lum))) * a.white
                    stats["white"] = white
                Image.fromarray(R.expose(rgb, white)).save(os.path.join(folder, f"{way}.png"))
                if way != "none":
                    Image.fromarray(R.expose(rgb, white, glow, a.glow)).save(os.path.join(folder, f"{way}-glow.png"))
                    np.save(os.path.join(folder, f"{way}-column.npy"), column.astype(np.float16))
                s.update({"column_mean": float(column.mean()), "column_median": float(np.median(column)),
                          "column_99": float(np.percentile(column, 99))})
                stats[way] = s
                log(f"  {way}: {s['total_s']:.0f} s, column mean {s['column_mean']:.3f} 99th {s['column_99']:.2f}")
                json.dump(stats, open(stats_path, "w"), indent=1)


def cmd_cube(a):
    """Each way's dust in a box of the disk, measured as volume.py measures the map of the Sun's surroundings."""
    import render as R
    from take import Take
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "tools"))
    import volume
    from PIL import Image
    take = Take(os.path.expanduser(a.take))
    views = R.load_views()
    params = with_overrides(R.PARAMS, a.set)
    m = dict(np.load(moment_file(a.work, views["moments"][a.moment])))
    axes = R.disk_axes(views["axes"][f"{m['myr']:.0f}"][0], m["spins"][0])
    half, deep, cell, far = 0.8, 0.3, a.pc / 1000.0, 400.0
    n, depth = int(round(2 * half / cell)), int(round(2 * deep / cell))
    out = json.load(open(a.json)) if a.json and os.path.exists(a.json) else {}
    os.makedirs(a.out, exist_ok=True)
    for place in a.places.split(";"):
        x, y = (float(v) for v in place.split(","))
        p = m["centres"][0] + np.array((x, y, 0.0)) @ axes
        gas = R.settled(m["now"].astype(np.float64), m["mid"], m["normal"], m["sheet"], params["settle"]) - p
        near = (np.abs(gas @ axes[0]) < half) & (np.abs(gas @ axes[1]) < half) & (np.abs(gas @ axes[2]) < 1.5)
        p = p + np.median(gas[near] @ axes[2]) * axes[2]              # the box sits on the dust layer
        cam = R.Camera(p - far * axes[2], p, axes[1], 2 * np.arctan(half / far), n, n)
        vol = R.Volume.slab(cam, far - deep, far + deep, depth)
        for way in a.ways.split(","):
            tau = vol.tau()
            R.lay(way, tau, vol, m, take, params)
            rho = tau.astype(np.float64)
            f = volume.figures(rho)
            f["gas_particles"] = int(near.sum())
            out[f"{way} at {place}"] = f
            print(f"{way:7} at {place:8} " + "  ".join(f"{k} {v:.3g}" for k, v in f.items()), flush=True)
            for name, axis in (("above", 2), ("side", 0)):
                col = rho.sum(axis=axis)
                img = np.clip(col / np.percentile(col, 99.7), 0, 1) ** 0.5
                img = img if axis == 2 else img.T[::-1]
                Image.fromarray((img * 255).astype(np.uint8)).save(
                    os.path.join(a.out, f"cube-{way}-{place.replace(',', '_')}-{name}.png"))
    if a.json:
        json.dump(out, open(a.json, "w"), indent=1)


def band(F, fine, coarse):
    from scipy.ndimage import gaussian_filter
    return gaussian_filter(F, fine) - gaussian_filter(F, coarse)


def cmd_hold(a):
    """What is left of each way's dust at the second moment, on the matter that bore it at the first.

    The clouds that live through both moments are the tracers: each is the same parcel of the mean flow at
    both. On them: how far a cloud of the second moment, carried back, lands from itself at the first; how far
    apart the field reads the origin of that same matter at the two moments (the epoch both share); and, on the
    near view from above, which rides with the gas, how much of each way's column the two pictures share at
    the tracers' own places, band by band, against what another way's picture shares with it (the gas alone)."""
    import math
    import flow
    import render as R
    from scipy.ndimage import map_coordinates
    from scipy.spatial import cKDTree
    from take import Take
    views = R.load_views()
    view = next(v for v in views["views"] if v["view"] == a.view)
    g = view["follow"]
    m0, m1 = [dict(np.load(moment_file(a.work, myr))) for myr in views["moments"]]
    f0, f1 = int(m0["frame"]), int(m1["frame"])
    shared = sorted(set(int(e) for e in m0["epochs"]) & set(int(e) for e in m1["epochs"]))
    first = min([f0] + shared)
    fields = {k: flow.Field(np.load(os.path.join(a.work, f"flow-{k:03d}.npz"))) for k in range(first, f1 + 1)}
    out = {"myr": [float(m0["myr"]), float(m1["myr"])]}

    at = np.minimum(np.searchsorted(m1["carriers"], m0["carriers"]), len(m1["carriers"]) - 1)
    both = (m1["carriers"][at] == m0["carriers"]) & (m1["cloud_seed"][at] == m0["cloud_seed"])
    life0 = np.sin(math.pi * m0["cloud_age"] / m0["cloud_life"]) ** 2
    life1 = np.sin(math.pi * m1["cloud_age"] / m1["cloud_life"]) ** 2
    out["clouds"] = {"alive_at_both": float(both.mean()),
                     "dust_of_second_borne_by_them": float(life1[at[both]].sum() / life1.sum()),
                     "pattern_kept": float((life0[both] * life1[at[both]]).sum() / math.sqrt((life0 ** 2).sum() * (life1 ** 2).sum()))}
    i0 = np.nonzero(both & (m0["galaxy"] == g))[0][::10]
    i1 = at[i0]
    c0, c1 = m0["cloud_centre"][i0].astype(np.float64), m1["cloud_centre"][i1].astype(np.float64)
    gal = np.full(len(i0), g, np.int8)
    back, _ = flow.advect(c1, gal, fields, f1, f0, False)
    d = np.linalg.norm(back - c0, axis=1) * 1000
    out["clouds"]["carried_back_pc"] = [float(x) for x in np.percentile(d, [50, 90])]
    print(f"clouds: {both.mean():.0%} live through both moments and bear {out['clouds']['dust_of_second_borne_by_them']:.0%} of the "
          f"second's dust; a cloud carried back lands {np.median(d):.0f} pc from itself (median), {np.percentile(d, 90):.0f} pc at "
          f"the 90th centile; weights alone keep {out['clouds']['pattern_kept']:.2f} of the pattern")

    take = Take(os.path.expanduser(views["take"]))
    out["field"] = {}
    for e in shared:
        q = []
        for m, c, frame in ((m0, c0, f0), (m1, c1, f1)):
            k = list(int(x) for x in m["epochs"]).index(e)
            mine = np.nonzero(m["galaxy"] == g)[0]
            _, i = cKDTree(m["now"][mine]).query(c, k=24, workers=-1)
            q.append(c - m["back"][k][mine][i].mean(1) - (take.centres[frame, g] - take.centres[e, g]))
        direct = [flow.advect(c, gal, fields, frame, e, False)[0] for c, frame in ((c0, f0), (c1, f1))]
        slip = np.linalg.norm(q[0] - q[1], axis=1) * 1000
        base = np.linalg.norm(direct[0] - direct[1], axis=1) * 1000
        w0 = np.sin(math.pi * (f0 - m0["epochs"]) / flow.EPOCH) ** 2
        w1 = np.sin(math.pi * (f1 - m1["epochs"]) / flow.EPOCH) ** 2
        kept = w0[list(m0["epochs"]).index(e)] * w1[list(m1["epochs"]).index(e)] / math.sqrt((w0 ** 2).sum() * (w1 ** 2).sum())
        out["field"][str(e)] = {"slip_pc": [float(x) for x in np.percentile(slip, [50, 90])],
                                "slip_carried_directly_pc": [float(x) for x in np.percentile(base, [50, 90])],
                                "pattern_kept": float(kept)}
        print(f"field: the copy of frame {e} is at both moments; the same matter reads its origin {np.median(slip):.0f} pc apart "
              f"(median), {np.percentile(slip, 90):.0f} pc at the 90th centile ({np.median(base):.0f} and {np.percentile(base, 90):.0f} pc "
              f"when each point is carried back by itself); weights alone keep {kept:.2f} of the pattern")

    if a.draw:
        cols = {w: [np.load(os.path.join(a.draw, a.view, f"{m['myr']:.0f}", f"{w}-column.npy")).astype(np.float64)
                    for m in (m0, m1)] for w in a.ways.split(",")}
        H, W = next(iter(cols.values()))[0].shape
        cams = [R.camera(view, m0, views, W, H, 0.0), R.camera(view, m1, views, W, H, R.turned(view, m0, m1, views))]
        P = R.PARAMS
        j0 = np.nonzero(both & (m0["galaxy"] == g))[0]
        j1 = at[j0]
        uv = []
        for m, j, cam in ((m0, j0, cams[0]), (m1, j1, cams[1])):
            c = cam.to_camera(R.settled(m["cloud_centre"][j].astype(np.float64), m["cloud_mid"][j], m["cloud_normal"][j],
                                        m["cloud_sheet"][j], P["settle"]))
            uv.append(np.stack([c[:, 1] / (c[:, 2] * cam.pix) + H / 2 - 0.5, c[:, 0] / (c[:, 2] * cam.pix) + W / 2 - 0.5]))
        ok = np.ones(len(j0), bool)
        for u in uv:
            ok &= (u[0] > 16) & (u[0] < H - 16) & (u[1] > 16) & (u[1] < W - 16)
        pc = cams[0].pix * 40.0 * 1000
        bands = [[2, 8], [8, 32], [32, 128]]
        out["picture"] = {"view": a.view, "tracers": int(ok.sum()), "bands_pc": [[round(x * pc) for x in b] for b in bands], "ways": {}}
        print(f"{a.view}: {ok.sum()} tracers in both pictures, bands of {out['picture']['bands_pc']} pc")

        def F(c):
            return np.log(c + max(np.percentile(c, 95) / 20, 1e-6))

        def at_tracers(img, u):
            return map_coordinates(img, [u[0][ok], u[1][ok]], order=1, mode="nearest")
        for w, c in cols.items():
            row = {"same_matter": [], "another_way": []}
            for fine, coarse in bands:
                later = at_tracers(band(F(c[1]), fine, coarse), uv[1])
                row["same_matter"].append(float(np.corrcoef(at_tracers(band(F(c[0]), fine, coarse), uv[0]), later)[0, 1]))
                others = [np.corrcoef(at_tracers(band(F(o[0]), fine, coarse), uv[0]), later)[0, 1] for k, o in cols.items() if k != w]
                row["another_way"].append(float(np.mean(others)) if others else None)
            out["picture"]["ways"][w] = row
            print(f"  {w:7} " + "  ".join(f"{k} " + " / ".join("nan" if v is None else f"{v:+.2f}" for v in vals) for k, vals in row.items()))
    if a.json:
        json.dump(out, open(a.json, "w"), indent=1)


def cmd_results(a):
    """The figures the note quotes, gathered in one file: what each way read per pixel and how long it took
    (the stats `draw` left), the 3D figures (`cube`), what holds (`hold`) and the scores (`figures.py scores`)."""
    out = {"cost": {}}
    for view in sorted(os.listdir(a.draw)):
        folder = os.path.join(a.draw, view)
        moments = sorted(d for d in os.listdir(folder) if os.path.exists(os.path.join(folder, d, "stats.json"))) \
            if os.path.isdir(folder) else []
        if not moments:
            continue
        stats = json.load(open(os.path.join(folder, moments[0], "stats.json")))
        from PIL import Image
        w, h = Image.open(os.path.join(folder, moments[0], "none.png")).size
        row = {}
        for way in ("clouds", "field", "both"):
            if way not in stats:
                continue
            st = stats[way]
            row[way] = {"seconds": round(st["total_s"], 1), "column_mean": round(st["column_mean"], 3)}
            for key in ("clouds", "clumps"):
                if key in st:
                    row[way][key] = st[key]
            for key, name in (("clump_cells", "clump_cells_per_pixel"), ("field_cells", "field_cells_per_pixel"),
                              ("turbulence_reads", "turbulence_reads_per_pixel"), ("octaves_read", "octaves_per_pixel")):
                if key in st:
                    row[way][name] = round(st[key] / (w * h), 1)
        out["cost"][view] = row
    for name, path in (("volume", a.cube), ("hold", a.hold), ("scores", a.scores)):
        if path and os.path.exists(path):
            out[name] = json.load(open(path))
    json.dump(out, open(a.out, "w"), indent=1)
    for view, row in out["cost"].items():
        for way, st in row.items():
            print(f"{view:14} {way:7} " + "  ".join(f"{k} {v}" for k, v in st.items()))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="what", required=True)
    s = sub.add_parser("prepare")
    s.add_argument("take")
    s.add_argument("--work", required=True)
    s.add_argument("--myr", default="400.75,419.76")
    s.set_defaults(run=cmd_prepare)
    s = sub.add_parser("draw")
    s.add_argument("take")
    s.add_argument("--work", required=True)
    s.add_argument("--out", required=True)
    s.add_argument("--views")
    s.add_argument("--ways", default="none,clouds,field,both")
    s.add_argument("--moments", default="0,1")
    s.add_argument("--width", type=int, default=1920)
    s.add_argument("--depth", type=int, default=160)
    s.add_argument("--white", type=float, default=1.0, help="the white point, in 99.5th centiles of the dust-free light")
    s.add_argument("--glow", type=float, default=0.1, help="the glow of an optical depth of 1, in white points")
    s.add_argument("--set", help="parameters of render.PARAMS, a.b=value,...")
    s.set_defaults(run=cmd_draw)
    s = sub.add_parser("cube")
    s.add_argument("take")
    s.add_argument("--work", required=True)
    s.add_argument("--out", required=True)
    s.add_argument("--places", default="6,0;0,8;-7,-3", help="x,y in NGC 2207's disk (kpc), separated by ;")
    s.add_argument("--ways", default="clouds,field,both")
    s.add_argument("--moment", type=int, default=0)
    s.add_argument("--pc", type=float, default=4.0)
    s.add_argument("--json")
    s.add_argument("--set")
    s.set_defaults(run=cmd_cube)
    s = sub.add_parser("hold")
    s.add_argument("--work", required=True)
    s.add_argument("--draw", help="the folder `draw` wrote, for the pictures' share")
    s.add_argument("--view", default="above-near")
    s.add_argument("--ways", default="clouds,field,both")
    s.add_argument("--json")
    s.set_defaults(run=cmd_hold)
    s = sub.add_parser("results")
    s.add_argument("--draw", required=True)
    s.add_argument("--cube")
    s.add_argument("--hold")
    s.add_argument("--scores")
    s.add_argument("--out", default=os.path.join(HERE, "results.json"))
    s.set_defaults(run=cmd_results)
    a = p.parse_args()
    a.run(a)


if __name__ == "__main__":
    main()
