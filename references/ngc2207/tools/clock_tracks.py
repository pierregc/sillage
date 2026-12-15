"""clock_tracks.py <out.png> <scene folder>[:label] ...: IC 2163's track on the sky round NGC 2207, from Earth (#558).

x is west to the right and y north up, in kpc, from each scene's curves-hires.csv (the scenes' axes are the sky's);
a dot every 50 Myr with its time, a ring where the picture has IC 2163 (14.1 kpc at position angle 98), the paper's
present marked by a square on each track. One panel for all the scenes, or `--split N` panels of N scenes."""
import csv, json, math, os, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

MARK = (-14.14 * math.sin(math.radians(97.9)), 14.14 * math.cos(math.radians(97.9)))   # east: negative x


def track(folder):
    rows = list(csv.DictReader(open(f"{folder}/curves-hires.csv")))
    t = [float(r["time_myr"]) for r in rows]
    x = [float(r["x_1"]) - float(r["x_0"]) for r in rows]
    y = [float(r["y_1"]) - float(r["y_0"]) for r in rows]
    return t, x, y


def main(argv):
    split = 0
    if "--split" in argv:
        i = argv.index("--split"); split = int(argv[i + 1]); del argv[i:i + 2]
    out, items = argv[0], argv[1:]
    groups = [items[k:k + split] for k in range(0, len(items), split)] if split else [items]
    fig, axes = plt.subplots(1, len(groups), figsize=(6.2 * len(groups), 6.8), squeeze=False)
    cycle = plt.rcParams["axes.prop_cycle"].by_key()["color"]
    for ax, group in zip(axes[0], groups):
        for n, item in enumerate(group):
            folder, _, label = item.partition(":")
            t, x, y = track(folder)
            view = json.load(open(f"{folder}/view.json"))
            present = view["megayears"]
            c = cycle[n % len(cycle)]
            last = max(i for i, v in enumerate(t) if v <= present + 120)
            ax.plot(x[:last], y[:last], color=c, lw=1.3, label=label or os.path.basename(folder.rstrip("/")))
            for mark in range(50, int(t[last]), 50):
                i = min(range(len(t)), key=lambda k: abs(t[k] - mark))
                ax.plot(x[i], y[i], ".", color=c, ms=4)
                if n == 0:
                    ax.annotate(str(mark), (x[i], y[i]), fontsize=6, color="gray", xytext=(2, 2), textcoords="offset points")
            i = min(range(len(t)), key=lambda k: abs(t[k] - present))
            ax.plot(x[i], y[i], "s", color=c, ms=6, mfc="none")
        ax.plot(*MARK, "o", mfc="none", mec="k", ms=14)
        ax.plot(0, 0, "k+", ms=10)
        ax.set_aspect("equal"); ax.set_xlim(-35, 35); ax.set_ylim(-35, 35)
        ax.set_xlabel("kpc west of NGC 2207 (as the picture)"); ax.set_ylabel("kpc north")
        ax.grid(alpha=0.25); ax.legend(fontsize=7, loc="lower left")
    fig.suptitle("IC 2163 round NGC 2207 from Earth: dots every 50 Myr, squares the paper's present, ring the picture")
    fig.tight_layout(rect=(0, 0, 1, 0.95)); fig.savefig(out, dpi=130)


main(sys.argv[1:])
