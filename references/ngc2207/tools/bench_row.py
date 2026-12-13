"""bench_row.py <sweep.csv> <scene folder> [--size N --seed N --round R]: one row of #559's sweep from a judged scene.

The scene's keys (view.json), the passage (IC 2163 through NGC 2207's disk plane), the frames of the window
(passage + 180 to + 320 Myr, #558) with their gates, and the moment: the best total among the window's frames that pass
the four gates (gated=1), else the best total of the window with gated=0. Every score of that frame, its offset
from the pose mark, and how many window frames each gate drops. total is empty when the window holds no frame."""
import csv, json, os, sys

KEYS = ["aim", "speed", "dist", "massA", "scaleA", "massB", "scaleB", "haloExtent", "tiltA", "turnA", "tiltB", "turnB",
        "diskA", "diskB", "gas", "armStrength", "pitch", "sfShare", "sfBoost", "sfFloor", "ic"]
GATES = ["spin", "behind", "orbit", "nuclei"]
SCORES = ["outline", "arms", "ic2163", "zones", "luminosity"]
LO, HI = 180.0, 320.0
COLS = (["scene", "round", "particles", "seed"] + KEYS +
        ["passage", "n_window", "n_pass", "gated", "myr", "after_passage", "total"] + SCORES +
        ["mark", "mark_kpc", "clock"] + [f"drop_{g}" for g in GATES] + ["nuclei_kpc", "eye_kpc", "seconds"])


def row(folder, size="", seed="", rnd=""):
    along = list(csv.DictReader(open(f"{folder}/along.csv")))
    r = json.load(open(f"{folder}/row.json"))
    view = json.load(open(f"{folder}/view.json"))
    keys = view.get("keys", {})
    out = dict(scene=os.path.basename(folder.rstrip("/")), round=rnd, particles=size, seed=seed or keys.get("seed", ""))
    for k in KEYS:
        out[k] = keys.get(k, "")
    passage = r["myr"] - r["after_passage"]
    out["passage"] = round(passage, 1)
    after = [a for a in along if float(a["after_passage"]) > 0 and a["ic2163_offset_kpc"]]
    if after:
        mk = min(after, key=lambda a: float(a["ic2163_offset_kpc"]))
        out.update(mark=round(float(mk["myr"])), mark_kpc=mk["ic2163_offset_kpc"],
                   clock=round(float(mk["myr"]) - view["megayears"]))
    win = [a for a in along if LO <= float(a["after_passage"]) <= HI]
    out["n_window"] = len(win)
    for g in GATES:
        out[f"drop_{g}"] = sum(1 for a in win if a[g] != "1")
    ok = [a for a in win if a["passes"] == "1"]
    out["n_pass"] = len(ok)
    pool = ok or win
    if pool:
        b = max(pool, key=lambda a: float(a["total"]))
        out.update(gated=int(bool(ok)), myr=round(float(b["myr"]), 1), after_passage=round(float(b["after_passage"]), 1),
                   total=b["total"], **{s: b[s] for s in SCORES}, nuclei_kpc=b["ic2163_offset_kpc"])
        curves = list(csv.DictReader(open(f"{folder}/curves-hires.csv")))
        sep = min(curves, key=lambda c: abs(float(c["time_myr"]) - float(b["myr"])))["separation_kpc"]
        out["nuclei_kpc"] = round(float(sep), 1)
    p = r.get("parts", {}).get("ic2163_take") or {}
    if "eye_length" in p and pool and abs(r["myr"] - float(out["myr"])) < 1:
        out["eye_kpc"] = round(p["eye_length"], 1)
    out["seconds"] = r.get("seconds", "")
    return out


if __name__ == "__main__":
    a = sys.argv[1:]
    opt = {k: a[a.index(k) + 1] for k in ("--size", "--seed", "--round") if k in a}
    for k in opt:
        i = a.index(k); del a[i:i + 2]
    sink, folder = a[0], a[1]
    d = row(folder, opt.get("--size", ""), opt.get("--seed", ""), opt.get("--round", ""))
    new = not os.path.exists(sink)
    with open(sink, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=COLS, extrasaction="ignore", restval="")
        if new: w.writeheader()
        w.writerow(d)
