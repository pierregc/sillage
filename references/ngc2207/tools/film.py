"""The flight of the NGC 2207 film (#562), for a take whose frozen moment is Earth's view: <take>/flights/film.flight.json.

One continuous take: the approach seen at an angle while time runs from before the first passage and eases into a
freeze on the picture's view (where the montage puts heic2414a beside the frame); down into IC 2163's eye and through
its disk; across to NGC 2207 and along one of its arms, low over the plane, from the outer end in to the core; a turn
over the disk; then a pull back framing both while time runs on to the end of the take.

Everything is read from the take, so the same command writes the flight of another take of the pair:
  <take>/curves-hires.csv, clip.json   the moments (first passage, end)
  <earth flight>                        the frozen moment and Earth's view (earth_frame.py's key)
  sillage-render flight --arms          the disks' axes and the arm to fly along, at the frozen moment
Every key carries its `up`, so the camera never leans on the world's z (which is the line of sight here).

usage: film.py <take folder> <earth.flight.json> [--render <sillage-render>] [--out <flight.json>]
"""
import argparse, csv, json, math, os, re, subprocess, sys

import numpy as np

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from judge import first_passage, read_track  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("take")
ap.add_argument("earth")
ap.add_argument("--render", default=os.path.join(here, "../../../.build/dev/sillage-render"))
ap.add_argument("--out")
ap.add_argument("--hold", type=float, default=9.0, help="seconds the frozen view is held for the picture")
args = ap.parse_args()
S = args.take


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


# the frozen moment and Earth's view
E = json.load(open(args.earth))["keys"][0]
M = float(E["myr"])
u = unit(np.subtract(E["eye"], E["aim"]))            # from the aim towards the eye: towards Earth
U = unit(E["up"]); U = unit(U - (U @ u) * u)           # the picture's up
R = np.cross(U, u)                                     # the picture's right, as seen from Earth
# the film is 16:9 with the picture's width across it (picture-film.py key --fit width)
width = 2 * np.linalg.norm(np.subtract(E["eye"], E["aim"])) * math.tan(E["fov"] / 2) * 6353 / 2983
FOV = 0.15
D = (width * 9 / 16 / 2) / math.tan(FOV / 2)
AIM = np.array(E["aim"], float)

# the moments
track = read_track(S)
rows = list(csv.DictReader(open(f"{S}/curves-hires.csv")))
t = track["t"]
c0 = np.array([[float(r[f"{a}_0"]) for a in "xyz"] for r in rows])
c1 = np.array([[float(r[f"{a}_1"]) for a in "xyz"] for r in rows])


def centres(myr):
    return np.array([np.interp(myr, t, c0[:, k]) for k in range(3)]), np.array([np.interp(myr, t, c1[:, k]) for k in range(3)])


# the disks at the frozen moment, and the densest point of NGC 2207's rings from 3 to 18 kpc
radii = list(range(3, 19))
out = subprocess.check_output([args.render, "flight", S, "--at", f"{M}", "--arms", ",".join(map(str, radii))], text=True)
axes, arm = {}, []
for line in out.splitlines():
    m = re.match(r"galaxy (\d)\s+centre \[(.*?)\]\s+disk x \[(.*?)\] y \[(.*?)\] spin \[(.*?)\]", line)
    if m:
        g = int(m.group(1)); axes[g] = [np.array([float(x) for x in m.group(k).split(",")]) for k in (2, 3, 4, 5)]
        continue
    m = re.match(r"\s+densest at ([\d.]+) kpc\s+\{\"galaxy\": 0, \"offset\": \[(.*?)\]", line)
    if m and g == 0:
        arm.append((float(m.group(1)), [float(x) for x in m.group(2).split(",")][:2]))
spin0 = unit(axes[0][3]); spin1 = unit(axes[1][3])
UP0 = spin0 if spin0 @ u > 0 else -spin0
# the first passage as judge.py dates it, against NGC 2207's axis at the take's start
first = subprocess.check_output([args.render, "flight", S, "--at", f"{t[0]}"], text=True)
axis_start = [np.array([float(x) for x in m.split(",")]) for m in re.findall(r"galaxy 0 .*spin \[(.*?)\]", first)][0]
peri = first_passage(track, axis_start)
END = json.load(open(f"{S}/clip.json"))["story"]["endMyr"] - 0.5
START = max(t[0] + 0.5, peri - 100)

# one arm, from the outside in: the densest points of successive rings while each is within 50 degrees of the last
arm.sort(key=lambda a: -a[0])
chain = [arm[0]]
for r, p in arm[1:]:
    a0 = math.atan2(chain[-1][1][1], chain[-1][1][0]); a1 = math.atan2(p[1], p[0])
    if abs((a1 - a0 + math.pi) % (2 * math.pi) - math.pi) > math.radians(50):
        break
    chain.append((r, p))
if len(chain) < 6:
    sys.exit(f"film.py: no arm of 6 rings found at {M} Myr: {chain}")


def world(g, off):
    """A disk offset of galaxy g at the frozen moment, in the world's axes, from its centre."""
    x, y, s = axes[g][1], axes[g][2], axes[g][3]
    return off[0] * x + off[1] * y + off[2] * s


def direction(theta, phi):
    """A direction theta degrees off Earth's line of sight, towards phi degrees round it (0 the picture's right,
    90 its top)."""
    th, ph = math.radians(theta), math.radians(phi)
    return math.cos(th) * u + math.sin(th) * (math.cos(ph) * R + math.sin(ph) * U)


def squared(up, sight):
    up = np.asarray(up, float); sight = unit(sight)
    return unit(up - (up @ sight) * sight)


def r3(v):
    return [round(float(x), 3) for x in v]


def g(i, off, disk=False):
    o = {"galaxy": i, "offset": r3(off)}
    if disk:
        o["disk"] = True
    return o


keys = []


def key(at, eye, aim, up_world, myr=None, **kw):
    """eye and aim as (galaxy, offset, disk) or world points; up in the world, squared to the line of sight."""
    def place(p):
        if isinstance(p, dict):
            return p
        return r3(p)

    def where(p, when):
        if isinstance(p, dict):
            c = centres(when)[p["galaxy"]]
            if "offset" not in p:
                return c
            return c + (world(p["galaxy"], p["offset"]) if p.get("disk") else np.array(p["offset"]))
        return np.asarray(p, float)

    when = myr if myr is not None else M
    k = {"at": round(at, 2)}
    if myr is not None:
        k["myr"] = round(myr, 3)
    k["eye"] = place(eye); k["aim"] = place(aim)
    k.update(kw)
    k["up"] = r3(squared(up_world, where(aim, when) - where(eye, when)))
    keys.append(k)


def mid(myr, w=0.5):
    a, b = centres(myr)
    return a + w * (b - a)


# 1. the approach, seen at an angle from below the picture, the camera swinging round to Earth's line of sight and
# closing while time eases into the freeze
H = 30.0
approach = [  # at, myr, degrees off the line of sight, round it, distance, fov
    (0, START, 68, -100, 150, 0.6),
    (9, peri - 15, 55, -80, 125, None),
    (16, peri + 0.5 * (M - peri), 32, -60, 100, None),
    (24, M - 8, 10, -40, 0.45 * D, 0.3),
]
for at, myr, th, ph, dist, fov in approach:
    a = mid(myr)
    kw = {"fov": fov} if fov else {}
    c0m, _ = centres(myr)
    key(at, g(0, a - c0m + dist * direction(th, ph)), g(0, a - c0m), U, myr=myr, **kw)
key(H, AIM + D * u, AIM, U, myr=M, fov=FOV)
key(H + args.hold, AIM + D * u, AIM, U)

# 2. over to IC 2163, face on from its spin's side that Earth sees, and down into its eye
s1 = 1 if spin1 @ u > 0 else -1                        # disk z towards Earth
I = {"galaxy": 1}
key(50, g(1, [6, -5, 46 * s1], True), I, U, fov=0.6)
key(53, g(1, [4, -3, 26 * s1], True), g(1, [1, -0.6, 0], True), U, pace="nearness")
key(63, g(1, [1.2, -0.8, 3.2 * s1], True), g(1, [1.2, -0.8, -30 * s1], True), U)
# 3. inside it, turning towards NGC 2207, rising out on the near side
N = {"galaxy": 0}
key(70, g(1, [1.0, -0.6, 2.0 * s1], True), N, UP0)
key(77, g(1, [1.5, -1.0, 4.0 * s1], True), N, UP0)

# 4. across to the outer end of NGC 2207's arm, then along it, low over the plane, in to the core
s0 = 1 if spin0 @ u > 0 else -1                        # NGC 2207's disk z towards Earth
up0 = s0 * spin0
outer = np.array(chain[0][1]); nxt = np.array(chain[2][1])
back = unit(outer - nxt)
start = outer + 6 * back
key(97, g(0, [start[0], start[1], 6.0 * s0], True), g(0, [nxt[0], nxt[1], 0], True), up0)
pts = [np.array(p) for _, p in chain]
at = 104.0
for i in range(0, len(pts) - 2, 2):
    here_, ahead = pts[i], pts[min(i + 3, len(pts) - 1)]
    key(at, g(0, [here_[0], here_[1], 3.2 * s0], True), g(0, [ahead[0], ahead[1], 0], True), up0,
        pace="nearness" if i == 0 else None)
    at += 4.0
for k in keys:
    if k.get("pace") is None:
        k.pop("pace", None)
inner = pts[-1]
key(at + 2, g(0, [inner[0] * 0.5, inner[1] * 0.5, 3.5 * s0], True), N, up0)
# 5. a turn low over the disk, round the core
r = np.linalg.norm(inner) + 6
a0 = math.atan2(inner[1], inner[0])
for j, (da, h) in enumerate([(70, 4.0), (150, 5.0), (230, 6.5)]):
    a = a0 + math.radians(da) * (1 if chain[0][1][0] * chain[-1][1][1] - chain[0][1][1] * chain[-1][1][0] < 0 else -1)
    key(at + 9 + 7 * j, g(0, [r * math.cos(a), r * math.sin(a), h * s0], True), N, up0)
TURN = at + 9 + 7 * 2
key(TURN + 4, g(0, 70 * direction(35, -70)), N, U, myr=M)

# 6. back out to frame both, time running again to the end of the take
wB = 0.31
key(TURN + 14, g(0, mid(M + 15, wB) - centres(M + 15)[0] + 120 * direction(40, -70)), g(0, mid(M + 15, wB) - centres(M + 15)[0]),
    U, myr=M + 15, fov=0.6)
fin = mid(END, wB)
key(TURN + 14 + min(45.0, max(20.0, (END - M) / 15)), fin + 95 * direction(30, -80), fin, U, myr=END)

# lighter than the Cartwheel's, as the first film: these wide disks put most of the 8 M in the near field
inside = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "subframes": 2, "glowInside": 0.3, "glowWithin": [2, 10]}
dest = args.out or f"{S}/flights/film.flight.json"
os.makedirs(os.path.dirname(dest), exist_ok=True)
json.dump({"version": 1, "inside": inside, "keys": keys}, open(dest, "w"), indent=1)
print(f"start {START:.1f} passage {peri:.1f} frozen {M} end {END:.1f}; arm {chain[0][0]:.0f} to {chain[-1][0]:.0f} kpc, "
      f"{len(keys)} keys, {keys[-1]['at']} s -> {dest}")
