"""judge_check.py <w0.5 scene folder> <w4.19 scene folder> [--picture DIR] [--work DIR] [--out FILE] [--jobs J]:
the judge of the take (judge.py) held against the cases where the answer is known (#557). Prints one table and exits
with status 1 when an expectation fails; rows marked "seen" are figures reported, not expected.

0. Conventions: Earth's view (earth-view.json) puts west and north where frame.py does, position angles of west,
   north and east are 270, 0 and 90, and a disk whose axis points to Earth turns counter-clockwise on the picture.
1. A synthetic picture made from w0.5 itself: its even particles at the old match's moment and view, drawn into the
   seven layers in the picture's grid (light, dust, blue, hii, arms from the same ridge filter, both valid masks all
   seen) with a frame.json whose marks and NGC 2207 disk are that half's. Its odd particles are judged: at the true
   moment from the true view searched 10 degrees round (the truth), 100 Myr earlier from the same view, and against
   the layers mirrored left to right (the marks and the line of nodes mirrored with them).
2. The picture's own layers (--picture DIR) fed back as if they were a take's maps: the map-based parts.
3. Gate 1 on both takes at their old match's moment and view; the particles' own turn between stored frames.
4. Two intact disks before the passage: w0.5 at the old free match's moment (203 Myr), gates off, from the held view
   (expected 0.05 under w0.5's best moment 0 to 120 Myr after the passage) and from the free match's own view (seen).
The synthetic layers are written under --work (default: a folder next to --out, or the current folder)."""
import argparse, json, math, os, sys
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import judge as J  # noqa: E402

rows, failures = [], []


def expect(name, ok, what):
    rows.append((name, "ok" if ok else "FAILED", what))
    if not ok:
        failures.append(name)


def report(name, what):
    rows.append((name, "seen", what))


def save8(a, path):
    ref = np.percentile(a, 99.5)
    Image.fromarray((np.clip(a / max(ref, 1e-12), 0, 1) * 255 + 0.5).astype(np.uint8), "L").save(path)


def synthetic(scene, folder, myr, view, real_frame):
    """The even half of a take drawn into picture layers at a moment and a view, with its frame.json."""
    os.makedirs(folder, exist_ok=True)
    stub = J.Picture.__new__(J.Picture)
    stub.W, stub.H, stub.kpc = 512, 240, real_frame["kpcAcross"]; stub.ppk = stub.W / stub.kpc
    take = J.Take(scene, 1, half=0)
    i = int(np.argmin(abs(take.times - myr)))
    fr = take.frame(i)
    v = J.pinned(view, fr["cores"][0], np.array(real_frame["nuclei"]["ngc2207"]) * stub.W, stub.W)
    maps, geo = J.take_maps(fr, v, stub, take)
    for k, name in (("light", "light"), ("gas", "dust"), ("blue", "blue"), ("hii", "hii")):
        save8(maps[k], os.path.join(folder, f"{name}.png"))
    full = Image.fromarray(np.full((240, 512), 255, np.uint8), "L")
    full.save(os.path.join(folder, "valid-hubble.png")); full.save(os.path.join(folder, "valid-webb.png"))
    layers = {k: np.asarray(Image.open(os.path.join(folder, f"{n}.png")), float) / 255
              for k, n in (("light", "light"), ("gas", "dust"))}
    Image.fromarray(J.ridges(layers, stub.ppk).astype(np.uint8) * 255, "L").save(os.path.join(folder, "arms.png"))
    north = real_frame.get("northRightOfVerticalDeg", 0.0)
    frame = dict(real_frame, nuclei={"ngc2207": [float(geo["c0"][0] / 512), float(geo["c0"][1] / 512)],
                                     "ic2163": [float(geo["c1"][0] / 512), float(geo["c1"][1] / 512)]},
                 disks={"ngc2207": {"inclinationDeg": math.degrees(geo["incl"]),
                                    "lineOfNodesPADeg": J.pa_of_angle(geo["lon"], north)}})
    with open(os.path.join(folder, "frame.json"), "w") as f:
        json.dump(frame, f, indent=1)
    return float(fr["t"]), v


def mirrored(src, dst):
    os.makedirs(dst, exist_ok=True)
    for k in ("light", "dust", "blue", "hii", "arms", "valid-hubble", "valid-webb"):
        Image.open(os.path.join(src, f"{k}.png")).transpose(Image.FLIP_LEFT_RIGHT).save(os.path.join(dst, f"{k}.png"))
    fr = json.load(open(os.path.join(src, "frame.json")))
    north = fr.get("northRightOfVerticalDeg", 0.0)
    fr["nuclei"] = {k: [1 - v[0], v[1]] for k, v in fr["nuclei"].items()}
    d = fr["disks"]["ngc2207"]
    d["lineOfNodesPADeg"] = J.pa_of_angle(math.pi - J.angle_of_pa(d["lineOfNodesPADeg"], north), north)
    json.dump(fr, open(os.path.join(dst, "frame.json"), "w"), indent=1)


def frames_near(take, myr):
    return [int(np.argmin(abs(take.times - myr)))]


def short(r):
    g = "".join("+" if x["pass"] else "-" for x in r["gates"].values())
    s = r["scores"]
    return (f"{r['myr']:6.1f} Myr  gates {g}  outline {s['outline']:.3f} arms {s['arms']:.3f} IC {s['ic2163']:.3f} "
            f"zones {s['zones']:.3f} lum {s['luminosity']:.3f}  total {r['total']:.3f}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("w05"); ap.add_argument("w419")
    ap.add_argument("--picture", default=os.path.join(J.REF, "picture"))
    ap.add_argument("--weights", default=os.path.join(J.REF, "judge-weights.json"))
    ap.add_argument("--work"); ap.add_argument("--out")
    ap.add_argument("--jobs", type=int, default=min(4, os.cpu_count() or 1))
    a = ap.parse_args()
    work = a.work or os.path.join(os.path.dirname(os.path.abspath(a.out)) if a.out else os.getcwd(), "judge-check")
    weights = J.load_weights(a.weights)
    real = J.Picture(a.picture)
    results = {}

    # 0. conventions: Earth's view against frame.py, on the scene's sky axes (x west, y north, z to Earth)
    sys.path.insert(0, HERE)
    import frame as F
    ev = J.read_view(os.path.join(J.REF, "earth-view.json"))
    X, Y, u = J.view_basis(ev)
    west, north = np.array([1.0, 0, 0]), np.array([0, 1.0, 0])
    fw, fn = np.subtract(F.place(1, 0), F.place(0, 0)), np.subtract(F.place(0, 1), F.place(0, 0))
    jw, jn = np.array([west @ X, west @ Y]) / ev["kpcPerWidth"], np.array([north @ X, north @ Y]) / ev["kpcPerWidth"]
    same = np.allclose(fw, jw, atol=1e-9) and np.allclose(fn, jn, atol=1e-9) and np.allclose(u, [0, 0, 1], atol=1e-9)
    pas = [J.sky_pa(d, X, Y, real.north) for d in (west, north, -west)]
    expect("Earth's view places west, north as frame.py does", same,
           f"west to {jw.round(4)}, north to {jn.round(4)} of the width; towards Earth {u.round(3)}")
    expect("position angles: west 270, north 0, east 90", np.allclose(pas, [270, 0, 90], atol=1e-6),
           ", ".join(f"{p:.1f}" for p in pas))
    # a disk turning about +z (towards Earth) takes a point from west to north: right to up, counter-clockwise
    a0, a1 = np.array([west @ X, -(west @ Y)]), np.array([north @ X, -(north @ Y)])
    expect("an axis towards Earth turns counter-clockwise on the picture", a0[0] * a1[1] - a0[1] * a1[0] > 0,
           "spin share + is counter-clockwise, as spin.py says")

    # 1. the synthetic picture
    m = json.load(open(os.path.join(a.w05, "match", "ngc2207.json")))
    truth_view = dict(m["view"])
    syn = os.path.join(work, "synthetic"); mir = os.path.join(work, "synthetic-mirrored")
    t_true, v_true = synthetic(a.w05, syn, m["megayears"], truth_view, real.frame)
    mirrored(syn, mir)
    pic, pmir = J.Picture(syn), J.Picture(mir)
    odd = J.Take(a.w05, 4, half=1)
    i0 = frames_near(odd, t_true)[0]
    truth, _ = J.run(a.w05, truth_view, 10.0, pic, weights, [i0], take=odd, quiet=True, use_gates=False)
    i_early = frames_near(odd, t_true - 100)[0]
    early, _ = J.run(a.w05, truth_view, 10.0, pic, weights, [i_early], take=odd, quiet=True, use_gates=False)
    mirror, _ = J.run(a.w05, truth_view, 10.0, pmir, weights, [i0], take=odd, quiet=True, use_gates=False)
    results["synthetic"] = {"truth": truth, "earlier": early, "mirrored": mirror}
    print("synthetic picture from w0.5's even half, odd half judged")
    for name, r in (("truth", truth), ("100 Myr earlier", early), ("mirrored layers", mirror)):
        print(f"  {name:16s} {short(r)}")
    expect("synthetic: truth high", truth["total"] >= 0.6 and truth["scores"]["outline"] >= 0.6,
           f"total {truth['total']:.3f}, outline {truth['scores']['outline']:.3f} (wanted 0.6 and up)")
    expect("synthetic: earlier clearly lower", early["total"] <= truth["total"] - 0.05,
           f"{early['total']:.3f} against {truth['total']:.3f} (wanted 0.05 lower or more)")
    gate_fail = not mirror["passes"]
    expect("synthetic: mirrored fails a gate or scores clearly lower",
           gate_fail or mirror["total"] <= truth["total"] - 0.05,
           f"gates {'fail' if gate_fail else 'pass'}, {mirror['total']:.3f} against {truth['total']:.3f}")
    off = truth["view_offset"]
    print(f"  the truth's view found {off['tilt_deg']:.1f} degrees and {off['roll_deg']:.1f} of roll from the true one")

    # 2. the picture's own layers fed back
    maps = {k: v for k, v in real.maps.items()}
    back = J.compare(maps, real.geo, real)
    sub = {"outline": back["outline"], "arms on the stars": back["arms_detail"]["stars"]["score"],
           "arms on the gas": back["arms_detail"]["gas"]["score"], "ridges": back["arms_detail"]["ridge"],
           "IC 2163": back["ic2163"], "zones": back["zones"]}
    results["picture_fed_back"] = sub
    print("the picture's layers fed back as a take's maps")
    print("  " + "  ".join(f"{k} {v:.3f}" for k, v in sub.items()))
    expect("picture fed back: near 1", all(v >= 0.95 for k, v in sub.items() if k != "ridges"),
           ", ".join(f"{k} {v:.2f}" for k, v in sub.items() if k != "ridges") + f" (ridges {sub['ridges']:.2f}, reported)")

    # 3. gate 1 on both takes at their old match
    for name, scene, want in (("w0.5", a.w05, True), ("w4.19", a.w419, False)):
        mm = json.load(open(os.path.join(scene, "match", "ngc2207.json")))
        tk = J.Take(scene, 4)
        r, _ = J.run(scene, dict(mm["view"]), 10.0, real, weights, frames_near(tk, mm["megayears"]), take=tk, quiet=True,
                     use_gates=False)
        results[f"spin_{name}"] = r
        g = r["gates"]["spin"]; mo = r["motion"]
        agree = (mo[0]["median_turn_deg"] < 0) == (g["ngc2207"] < 0) and (mo[1]["median_turn_deg"] > 0) == (g["ic2163"] > 0)
        print(f"  {name}: {short(r)}  spin {g['ngc2207']:+.2f} {g['ic2163']:+.2f}, motion "
              f"{mo[0]['median_turn_deg']:+.1f} {mo[1]['median_turn_deg']:+.1f} deg a frame")
        expect(f"{name}: gate 1 {'passes' if want else 'fails'}", g["pass"] == want, f"spin {g['ngc2207']:+.2f}, {g['ic2163']:+.2f}")
        expect(f"{name}: motion agrees with the axes", agree,
               f"median turn {mo[0]['median_turn_deg']:+.1f} and {mo[1]['median_turn_deg']:+.1f} deg a frame")

    # 4. two intact disks before the passage
    tk = J.Take(a.w05, 4)
    free = json.load(open(os.path.join(a.w05, "match", "ngc2207-free.json")))
    held = dict(m["view"])
    idx = [i for i in range(len(tk.times)) if 0 <= tk.times[i] - tk.peri <= 120]
    post, _ = J.run(a.w05, held, 10.0, real, weights, idx, take=tk, quiet=True, use_gates=False, jobs=a.jobs)
    e_held, _ = J.run(a.w05, held, 10.0, real, weights, frames_near(tk, free["megayears"]), take=tk, quiet=True, use_gates=False)
    e_free, _ = J.run(a.w05, dict(free["view"]), 10.0, real, weights, frames_near(tk, free["megayears"]), take=tk,
                      quiet=True, use_gates=False)
    results["early"] = {"post_passage_best": post, "early_held_view": e_held, "early_free_view": e_free}
    print("two intact disks before the passage (w0.5, gates off)")
    for name, r in (("best after the passage", post), ("203 Myr, held view", e_held), ("203 Myr, free view", e_free)):
        print(f"  {name:24s} {short(r)}")
    expect("early disks clearly below the passage (held view)", e_held["total"] <= post["total"] - 0.05,
           f"{e_held['total']:.3f} against {post['total']:.3f}, outline {e_held['scores']['outline']:.3f} against "
           f"{post['scores']['outline']:.3f}")
    report("early disks from the old free view (not held)",
           f"{e_free['total']:.3f} against {post['total']:.3f}: outline {e_free['scores']['outline']:.3f}, "
           f"arms {e_free['scores']['arms']:.3f} against {post['scores']['arms']:.3f}")
    a5, a4 = results["spin_w0.5"], results["spin_w4.19"]
    report("w0.5 against w4.19 with no gate", f"{a5['total']:.3f} against {a4['total']:.3f} at their old matches")

    print()
    w = max(len(r[0]) for r in rows)
    for name, status, what in rows:
        print(f"{name:{w}s}  {status:6s}  {what}")
    if a.out:
        json.dump(results, open(a.out, "w"), indent=1)
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
