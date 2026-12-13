"""bench_pick.py top <sweep.csv> <n> <out plan.csv> [--rounds 1,2]   the best n scenes for the next round, as a plan:
the best total among scenes that pass the gates in the window, at most three a family (bench_plan.FAMILY).
bench_pick.py finalists <sweep.csv> <n> [--per-family 3]               the same list, printed, families numbered
Only rows of the sizes and rounds named count (default: rounds 1 and 2, the 200 k runs)."""
import csv, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bench_plan

KEYS = list(bench_plan.ROUND1)


def load(path, rounds=("1", "2")):
    return [r for r in csv.DictReader(open(path)) if r["round"] in rounds and r["gated"] == "1" and r["total"]]


def ranked(rows, per_family=3):
    """Best first, at most `per_family` a family; a family is the first scene whose circle (FAMILY) it is in."""
    heads, count, out = [], {}, []
    for r in sorted(rows, key=lambda r: -float(r["total"])):
        f = next((i for i, h in enumerate(heads) if bench_plan.distance(r, h) <= bench_plan.FAMILY), None)
        if f is None:
            heads.append(r); f = len(heads) - 1
        if count.get(f, 0) < per_family:
            count[f] = count.get(f, 0) + 1
            out.append((f, r))
    return out


if __name__ == "__main__":
    a = sys.argv[1:]
    cmd = a[0]
    rounds = ("1", "2")
    if "--rounds" in a:
        i = a.index("--rounds"); rounds = tuple(a[i + 1].split(",")); del a[i:i + 2]
    per = 3
    if "--per-family" in a:
        i = a.index("--per-family"); per = int(a[i + 1]); del a[i:i + 2]
    rows = ranked(load(a[1], rounds), per)[:int(a[2])]
    if cmd == "top":
        with open(a[3], "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=["name"] + KEYS); w.writeheader()
            for _, r in rows:
                w.writerow(dict(name=r["scene"], **{k: r[k] for k in KEYS}))
        print(f"{len(rows)} scenes -> {a[3]}")
    else:
        for fam, r in rows:
            print(f"F{fam:02d} {r['scene']:22s} total {r['total']} myr {r['myr']} clock {r['clock']}")
