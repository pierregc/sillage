"""bench_plots.py <sweep.csv> <out dir>   (#559) what the score follows.

params.png   the total over each key, every scene of rounds 1 and 2 (grey: a gate drops the whole window; blue: gated),
             with the rank correlation of each key with the total among the scenes that have one
gates.csv    how many scenes each gate dropped: scenes whose window frames it fails all of; scenes no frame passes;
             scenes with no frame in the window; the number that pass; also written to stdout as a table
noisy.csv    for the scenes run again at 500 k with another seed: both totals, the scene's lead over the last scene
             kept (the best 30's lowest total at 200 k), and noisy=1 where the total moved by more than that lead"""
import csv, os, sys
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from bench_row import KEYS, GATES


def num(v):
    return 0.75 if v == "northwest" else 0.25 if v == "table" else float(v)


def rank(a):
    return np.argsort(np.argsort(a)).astype(float)


def main(sweep, out):
    os.makedirs(out, exist_ok=True)
    rows = list(csv.DictReader(open(sweep)))
    small = [r for r in rows if r["round"] in ("1", "2")]
    have = [r for r in small if r["total"]]
    fig, axes = plt.subplots(3, 7, figsize=(26, 11), sharey=True)
    for ax, k in zip(axes.flat, KEYS):
        for gated, col in ((0, "#999999"), (1, "#1f6fb5")):
            pts = [(num(r[k]), float(r["total"])) for r in have if r["gated"] == str(gated) and r[k] != ""]
            if pts:
                x, y = zip(*pts); ax.scatter(x, y, s=10, c=col, alpha=0.7, label="gated" if gated else "no gate pass")
        g = [(num(r[k]), float(r["total"])) for r in have if r["gated"] == "1" and r[k] != ""]
        rho = ""
        if len(g) > 4:
            x, y = zip(*g); rho = f"  rho {np.corrcoef(rank(np.array(x)), rank(np.array(y)))[0, 1]:+.2f}"
        ax.set_title(k + rho, fontsize=10)
    axes.flat[0].legend(fontsize=8)
    fig.supylabel("total, the best gated frame of the window"); fig.tight_layout()
    fig.savefig(os.path.join(out, "params.png"), dpi=80)

    n = len(small)
    empty = [r for r in small if r["n_window"] in ("", "0")]
    full = [r for r in small if r["n_window"] not in ("", "0")]
    passing = [r for r in full if r["n_pass"] != "0"]
    lines = [("scenes judged", n), ("no frame in the window", len(empty)), ("some frame passes all four gates", len(passing))]
    never = [r for r in full if r["n_pass"] == "0"]
    lines.append(("no frame passes (all four gates, together)", len(never)))
    for g in GATES:
        lines.append((f"gate {g} drops every frame of the window", sum(1 for r in full if int(r[f"drop_{g}"]) == int(r["n_window"]))))
    for g in GATES:
        lines.append((f"gate {g} is the only one failing somewhere", sum(1 for r in never if int(r[f"drop_{g}"]) > 0 and all(int(r[f"drop_{h}"]) == 0 for h in GATES if h != g))))
    with open(os.path.join(out, "gates.csv"), "w", newline="") as f:
        w = csv.writer(f); w.writerow(["measure", "scenes"]); w.writerows(lines)
    for a, b in lines:
        print(f"{b:5d}  {a}")

    big = {r["scene"].rsplit("-n", 1)[0]: r for r in rows if r["round"] == "3" and r["total"]}
    first = {r["scene"]: r for r in small if r["total"]}
    kept = sorted((float(r["total"]) for r in first.values() if r["gated"] == "1"), reverse=True)
    names = [n for n in big if n in first]
    if names:
        last_kept = min(float(first[n]["total"]) for n in names)   # the last scene kept for the 500 k round
        with open(os.path.join(out, "noisy.csv"), "w", newline="") as f:
            w = csv.writer(f); w.writerow(["scene", "total_200k", "total_500k", "move", "lead", "gated_500k", "noisy"])
            for n in sorted(names, key=lambda n: -float(big[n]["total"])):
                a, b = float(first[n]["total"]), float(big[n]["total"])
                lead = a - last_kept
                w.writerow([n, a, b, round(b - a, 4), round(lead, 4), big[n]["gated"], int(abs(b - a) > lead)])
        print(f"last kept at 200 k: {last_kept:.4f}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
