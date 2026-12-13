"""clock_row.py <folder> ...: one line a scene of the clock grid (#558), from the judge's along.csv and row.json.

Columns: scene, passage (IC 2163 through NGC 2207's disk plane), the paper's present, mark (the moment IC 2163's
core is nearest its mark on the picture after the passage, and how near), clock = mark minus present (negative:
Sillage is early), window (first and last frame passing the four gates), best (the judge's best moment among them,
else gates aside), its total, the nuclei's separation then, IC 2163's eye there (length, ratio), arms score.
--csv FILE appends the lines, --head writes the header."""
import csv, json, os, sys

COLS = ["scene", "passage", "present", "mark", "mark_kpc", "clock", "win_from", "win_to", "n_pass", "best", "best_gated",
        "total", "sep_kpc", "eye_kpc", "eye_ratio", "arms", "outline", "ic2163", "zones"]


def row(folder):
    along = list(csv.DictReader(open(f"{folder}/along.csv")))
    r = json.load(open(f"{folder}/row.json"))
    view = json.load(open(f"{folder}/view.json"))
    curves = list(csv.DictReader(open(f"{folder}/curves-hires.csv")))
    passage = r["myr"] - r["after_passage"]
    after = [a for a in along if float(a["after_passage"]) > 0 and a["ic2163_offset_kpc"]]
    mk = min(after, key=lambda a: float(a["ic2163_offset_kpc"])) if after else None
    ok = [a for a in along if a["passes"] == "1"]
    sep = min(curves, key=lambda c: abs(float(c["time_myr"]) - r["myr"]))["separation_kpc"]
    p = r["parts"]["ic2163_take"]
    out = dict(scene=os.path.basename(folder.rstrip("/")), passage=round(passage), present=round(view["megayears"]),
               mark=round(float(mk["myr"])) if mk else "", mark_kpc=mk["ic2163_offset_kpc"] if mk else "",
               clock=round(float(mk["myr"]) - view["megayears"]) if mk else "",
               win_from=round(float(ok[0]["myr"])) if ok else "", win_to=round(float(ok[-1]["myr"])) if ok else "",
               n_pass=len(ok), best=round(r["myr"]), best_gated=int(bool(r["passes"])), total=round(r["total"], 3),
               sep_kpc=round(float(sep), 1), eye_kpc=round(p["eye_length"], 1), eye_ratio=round(p["eye_ratio"], 2),
               arms=round(r["scores"]["arms"], 3), outline=round(r["scores"]["outline"], 3),
               ic2163=round(r["scores"]["ic2163"], 3), zones=round(r["scores"]["zones"], 3))
    return out


if __name__ == "__main__":
    args = sys.argv[1:]
    sink = None
    if "--csv" in args:
        i = args.index("--csv"); sink = args[i + 1]; del args[i:i + 2]
    if "--head" in args:
        args.remove("--head")
        print(",".join(COLS))
    for f in args:
        try:
            d = row(f)
        except Exception as e:
            print(f"{f}: {e}", file=sys.stderr); continue
        line = ",".join(str(d[c]) for c in COLS)
        print(line)
        if sink:
            new = not os.path.exists(sink)
            with open(sink, "a") as o:
                if new: o.write(",".join(COLS) + "\n")
                o.write(line + "\n")
