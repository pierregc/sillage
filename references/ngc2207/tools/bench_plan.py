"""bench_plan.py <out.csv> <count> <seed> [name=lo:hi ...]   round 1 (#559): a Latin hypercube round the clock's base
bench_plan.py <out.csv> <count> <seed> --around <sweep.csv> <families> <shrink>   round 2: the same cube packed round
                                                                              the best scenes of the best families
One row a scene: `name` and its keys. The keys paper_scene.py knows (aim, speed, dist, massA, scaleA, massB, scaleB,
haloExtent, ic) and bench_scene.py's (see there). `ic` is a coin: table under 0.5 of its unit range, northwest above."""
import csv, os, sys
import numpy as np

# The ranges: #558's hand-over for the orbit and halos, the ticket's for the rest. aim last in the order of meaning
# (it brings the pose back); tilts are degrees added to the table's inclination and position angle of each disk.
ROUND1 = {
    "aim": (-15, -5), "speed": (0.95, 1.05), "dist": (0.95, 1.05),
    "massA": (26, 32), "scaleA": (18, 26), "massB": (11, 17), "scaleB": (12, 19), "haloExtent": (10, 16),
    "tiltA": (-15, 15), "turnA": (-15, 15), "tiltB": (-15, 15), "turnB": (-15, 15),
    "diskA": (4.0, 6.0), "diskB": (2.4, 4.2), "gas": (0.6, 1.6),
    "armStrength": (0.5, 0.95), "pitch": (12, 24),
    "sfShare": (0.3, 1.0), "sfBoost": (1.5, 6.0), "sfFloor": (20, 90),
    "ic": (0, 1),
}
ROUND = {"aim": 2, "speed": 3, "dist": 3, "massA": 2, "scaleA": 2, "massB": 2, "scaleB": 2, "haloExtent": 1,
         "tiltA": 1, "turnA": 1, "tiltB": 1, "turnB": 1, "diskA": 2, "diskB": 2, "gas": 2, "armStrength": 2,
         "pitch": 1, "sfShare": 2, "sfBoost": 1, "sfFloor": 0, "ic": 3}
FAMILY = 0.25   # scenes closer than this in the unit cube (rms over the keys) are one family


def label(key, v):
    if key == "ic":
        return "northwest" if float(v) >= 0.5 else "table"
    return v


def unit(row):
    out = []
    for k, (lo, hi) in ROUND1.items():
        v = row[k]
        v = (0.75 if v == "northwest" else 0.25) if k == "ic" else float(v)
        out.append((v - lo) / (hi - lo))
    return np.array(out)


def distance(a, b):
    return float(np.sqrt(np.mean((unit(a) - unit(b)) ** 2)))


def hypercube(n, ranges, rng):
    keys = list(ranges)
    u = np.empty((n, len(keys)))
    for j in range(len(keys)):
        u[:, j] = (rng.permutation(n) + rng.random(n)) / n
    return [{k: round(ranges[k][0] + u[i, j] * (ranges[k][1] - ranges[k][0]), ROUND[k]) for j, k in enumerate(keys)}
            for i in range(n)]


def families(rows, rank="total"):
    """The best scenes, one a family, best first."""
    kept = sorted((r for r in rows if r.get("gated") == "1" and r.get(rank)), key=lambda r: -float(r[rank]))
    top = []
    for r in kept:
        if all(distance(r, t) > FAMILY for t in top):
            top.append(r)
    return top


def main(argv):
    out, count, seed = argv[0], int(argv[1]), int(argv[2])
    rng = np.random.default_rng(seed)
    rows = []
    if "--around" in argv:
        k = argv.index("--around")
        sweep, best, shrink = argv[k + 1], int(argv[k + 2]), float(argv[k + 3])
        top = families(list(csv.DictReader(open(sweep))))[:best]
        for b, r in enumerate(top):
            ranges = {}
            for key, (lo, hi) in ROUND1.items():
                if key == "ic":
                    ranges[key] = (0.75, 0.75) if r["ic"] == "northwest" else (0.25, 0.25)
                    continue
                half, c = (hi - lo) * shrink / 2, float(r[key])
                ranges[key] = (max(lo, c - half), min(hi, c + half))
            for i, p in enumerate(hypercube(max(1, count // len(top)), ranges, rng)):
                rows.append(dict(name=f"r2-{seed}-{b:02d}-{i:02d}", **{k: label(k, v) for k, v in p.items()}))
    else:
        ranges = dict(ROUND1)
        for a in argv[3:]:
            key, span = a.split("=")
            lo, hi = span.split(":")
            ranges[key] = (float(lo), float(hi))
        for i, p in enumerate(hypercube(count, ranges, rng)):
            rows.append(dict(name=f"r1-{seed}-{i:03d}", **{k: label(k, v) for k, v in p.items()}))
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    print(f"{len(rows)} scenes -> {out}")


if __name__ == "__main__":
    main(sys.argv[1:])
