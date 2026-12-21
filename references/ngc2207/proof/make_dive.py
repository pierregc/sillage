#!/usr/bin/env python3
"""The dive of #593, written as a flight and an overlay.

Into NGC 2207's disk at the film's frozen moment (400.75 Myr of the 8 M take), with everything of
#577 and #578 on: from 48 kpc, where both galaxies show, down onto the western arm, through its
dust into the plane, along the arm among the young stars' groups, past its largest open cluster at
25 pc, up out of the disk to a globular cluster, past it at 450 pc and over it until the arm lies
behind it; then thirty seconds with time running, a million years a second, the camera held on
the disk. The look is the film's with the clouds, references/ngc2207/baseline/lanes-clouds.look.json,
and the inside block the film's (references/ngc2207/flights/film.flight.json) with everything of the
epic on.

The places, worked out once on the take (scripts/dust-clouds.py's reader, frames 63 and 64
blended at 400.75 Myr):

- SPOT, the arm where #589's dive ended; N and ARM, the plane and the arm there: the normal of the
  disk's particles within 2 kpc and the long axis of its stars younger than 60 Myr in that plane.
- CLUSTER, the largest open cluster of #591 on the arm (six members, founder 2292333): its
  founder's place at 400.75 Myr plus where its groups drew it at frame 63.
- GLOBULAR, globular cluster 425593 of the 300 `Globulars.choose` gives galaxy 0, standing for
  1,195 particles, 2.3 kpc over the arm's plane.
- CENTRE, X, Y, SPIN, NGC 2207's disk as `sillage-render flight --at 400.75` prints it, for the
  keys that ride the disk while time runs. Its axes hold their direction (they turn by under 4
  degrees in the thirty million years), so a key held in them would watch the arm's matter stream
  past at 180 km/s, 5 kpc in the thirty seconds; OMEGA turns the keys with it instead: the median
  angular speed about SPIN of the disk's matter within 1 kpc of SPOT, from frames 63 and 64, the
  galaxy's own drift taken off (0.84 degrees a Myr at 12.4 kpc).

Run: uv run references/ngc2207/proof/make_dive.py <out folder>; it writes dive.flight.json and
dive.overlay.json there.
"""
import json
import math
import sys
from pathlib import Path

MYR = 400.75
SPOT = (18.33, 7.57, -1.85)
N = (0.445, 0.001, 0.895)
ARM = (0.568, 0.773, -0.283)
CLUSTER = (18.3096, 7.8118, -1.9312)
GLOBULAR = (17.849, 8.055, 0.981)
CENTRE = (6.56, 4.75, 0.99)
X = (0.2704, 0.9416, -0.2007)
Y = (-0.9272, 0.3108, 0.209)
SPIN = (-0.2592, -0.1296, -0.9571)
FAR = (0.698, 0.223, 0.683)              # from the arm up to where #589's dive began
OMEGA = 0.01468                          # radians a Myr: the arm's matter round the disk's spin


def add(*vs):
    return tuple(sum(c) for c in zip(*vs))


def mul(k, v):
    return tuple(k * c for c in v)


def sub(a, b):
    return add(a, mul(-1, b))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(v):
    n = math.sqrt(dot(v, v))
    return mul(1 / n, v)


SIDE = unit(cross(N, ARM))


def local(s, side, h):
    """A point s kpc along the arm from SPOT, `side` across it in its plane and h over it."""
    return add(SPOT, mul(s, ARM), mul(side, SIDE), mul(h, N))


def world(p):
    return [round(c, 4) for c in p]


def disk(p):
    """The same point carried by NGC 2207's disk."""
    d = sub(p, CENTRE)
    return {"galaxy": 0, "offset": [round(dot(d, X), 4), round(dot(d, Y), 4), round(dot(d, SPIN), 4)], "disk": True}


def turned(v, angle):
    """v turned by angle (radians) about the disk's spin, as the disk's own matter turns."""
    c, s = math.cos(angle), math.sin(angle)
    return add(mul(c, v), mul(s, cross(SPIN, v)), mul((1 - c) * dot(SPIN, v), SPIN))


def riding(p, myr):
    """The point p of the frozen moment carried by the disk's matter to myr: turned round the disk's
    centre at the arm's angular speed, then held in the disk's axes."""
    return disk(add(CENTRE, turned(sub(p, CENTRE), OMEGA * (myr - MYR))))


def flight():
    c = CLUSTER
    cs, cside, ch = dot(sub(c, SPOT), ARM), dot(sub(c, SPOT), SIDE), dot(sub(c, SPOT), N)
    g = GLOBULAR
    # Every key gives the arm's normal as its up: a key with an up and no roll after one without
    # (roll 0) turns the horizon in one frame at that key, as an up is eased only between two keys
    # that both give one.
    up = [round(v, 4) for v in N]
    # The globular's frame: u from the arm up through it, w level with the arm's plane and square to u,
    # on the side away from the disk's centre. The camera comes up along u looking at it, passes it on
    # the w side looking level across it, and goes over it until the arm lies behind it, panning and
    # tilting without rolling: a w with any height would swing the line of sight near the plane's
    # normal on the way, and the horizon with it. Nearer than about 300 pc the globular's stars thin
    # out over the whole frame and it no longer reads as a ball: the pass is at 450 pc.
    u = unit(sub(g, SPOT))
    w = unit(cross(N, u))
    if dot(w, sub(g, CENTRE)) < 0:
        w = mul(-1, w)
    r = 0.45
    beside = add(g, mul(r, w))
    def arc(share):                             # a quarter turn round it, from beside to over it
        a = share * math.pi / 2
        return add(g, mul(r * math.cos(a), w), mul(r * math.sin(a), u))
    rise_eye = local(-0.85, 0.3, 0.3)
    keys = [
        # Down from where both galaxies show onto the western arm, paced by the nearness of the matter
        # so that the near field drifts at one rate from 48 kpc to the arm.
        {"at": 0, "myr": MYR, "eye": world(add(SPOT, mul(40, FAR))), "aim": world(mul(0.5, add(CENTRE, SPOT))),
         "fov": 0.7, "up": up, "pace": "nearness"},
        {"at": 7, "eye": world(add(SPOT, mul(14, FAR))), "aim": world(SPOT), "fov": 0.65, "up": up,
         "pace": "nearness"},
        {"at": 13, "eye": world(local(2.4, 0.9, 1.6)), "aim": world(local(cs, cside, ch)), "fov": 0.6, "up": up,
         "pace": "nearness"},
        # Down through the dust into the plane, then along the arm, the disk level.
        {"at": 18, "eye": world(local(1.1, 0.35, 0.25)), "aim": world(local(-0.5, 0.1, -0.05)), "up": up},
        {"at": 21, "eye": world(local(0.6, 0.16, -0.05)), "aim": world(local(-0.6, 0.1, -0.1)), "up": up},
        # The open cluster 25 pc to the side.
        {"at": 24, "eye": world(local(cs, cside - 0.025, ch)), "aim": world(local(-0.8, 0.08, -0.1)), "up": up},
        {"at": 30, "eye": world(local(-0.6, 0.08, -0.08)), "aim": world(local(-1.6, 0.1, -0.1)), "up": up},
        # Up out of the plane, still looking down the arm, then up to the globular: a camera that turned
        # to it while still in the plane would look at an empty sky for seconds.
        {"at": 33, "eye": world(rise_eye), "aim": world(local(-2.0, 0.3, 0.0)), "up": up},
        # Towards it, slowing as it nears: the speed about a quarter of the distance each second.
        {"at": 37, "eye": world(sub(beside, mul(1.6, u))), "aim": world(g), "up": up},
        {"at": 40, "eye": world(sub(beside, mul(0.8, u))), "aim": world(g), "up": up},
        {"at": 43, "eye": world(sub(beside, mul(0.3, u))), "aim": world(g), "up": up},
        # Past it and over it, the aim held on it, until the arm lies behind it.
        {"at": 45.5, "eye": world(arc(0)), "aim": world(g), "up": up},
        {"at": 47.83, "eye": world(arc(1 / 3)), "aim": world(g), "up": up},
        {"at": 50.17, "eye": world(arc(2 / 3)), "aim": world(g), "up": up},
        {"at": 52.5, "eye": world(arc(1)), "aim": world(g), "up": up},
    ]
    # Then time runs, a million years a second, the camera riding the disk's matter so that the arm
    # and its groups stay in view, rising slowly away from the globular, which keeps to its own orbit.
    for at in range(56, 87, 5):
        myr = MYR + (at - 56)
        eye = add(g, mul(0.6 + 0.02 * (at - 56), u))
        keys.append({"at": at, "myr": round(myr, 2), "eye": riding(eye, myr), "aim": riding(SPOT, myr),
                     "up": [round(v, 4) for v in turned(N, OMEGA * (myr - MYR))]})
    return {
        "version": 1,
        "inside": {
            "field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "subframes": 2,
            "starField": True, "starGroups": True, "globulars": 300, "openClusters": 0.5,
            # From a few kiloparsecs the particles between the arms stand apart, each drawn at the
            # look's kernel ceiling: widened to cover their neighbours, the light there is smooth
            # (#610). A tenth of the lone stars, the bright first, stay points.
            "neighbours": 16, "lonePoints": 0.1,
        },
        "keys": keys,
    }


def overlay():
    cues = [
        (0.5, 6, "NGC 2207, 400 million years into its collision with IC 2163",
         "Simulated: gravity, where the matter goes, when its stars form"),
        (8.5, 4.6, "What a particle cannot hold is drawn from the run",
         "the dust clouds on its gas, the stars inside each particle, the clusters"),
        (15, 2.6, "Down through the dust of the western arm", None),
        (19.5, 2.6, "Young stars in the groups they were born in", "drawn from the run's star formation"),
        (24, 3.5, "An open cluster", "its young stars drawn at their founder's place"),
        (31, 3, "Up out of the disk", None),
        (39.5, 5, "A globular cluster", "drawn on an old halo particle: its stars stand for the particle's light"),
        (56.5, 6, "Time runs: a million years a second", "the young groups drift apart, the clouds follow the gas"),
        (71, 6, "Simulated: gravity and star formation",
         "drawn from them: the clouds, the stars inside each particle, the clusters"),
    ]
    return {
        "clock": {},
        "scale": {"speed": True},
        "cues": [
            {"at": at, "seconds": seconds, "text": text} | ({"subtitle": sub} if sub else {})
            for at, seconds, text, sub in cues
        ],
    }


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    (out / "dive.flight.json").write_text(json.dumps(flight(), indent=1) + "\n")
    (out / "dive.overlay.json").write_text(json.dumps(overlay(), indent=1) + "\n")
    print(out / "dive.flight.json", out / "dive.overlay.json")


if __name__ == "__main__":
    main()
