#!/usr/bin/env python3
"""The baseline views of the dust in volume (#580), written as flight files.

At the frozen moment of the NGC 2207 film's 8 M take (400.75 Myr), two flights:

- views.flight.json: one key a view, drawn as stills with --flight-keys. Twelve round the pair
  (the turn), then four close views (the arm from 3 kpc and from 0.3 kpc, along the dust layer,
  inside IC 2163). Between its keys the camera jumps; it is not meant as a video.
- turn.flight.json: the whole turn as a video, a key every 10 degrees, time frozen.

The turn is about the picture's horizontal through the pair, so the two galaxies stay side by
side: it starts on Earth's view, tips south, crosses edge on for each disk, passes behind the
pair and comes back. The twelve stills sit at Earth's view, at the four edge-on crossings and
between them.

The galaxies' axes are those `sillage-render flight <G8M> --at 400.75` prints; time is frozen, so
they hold for every key. Run: uv run references/ngc2207/baseline/make_flights.py
"""
import json
import math
from pathlib import Path

MYR = 400.75
CENTRE = (-1.526, 3.486, 0.0)            # the Earth flight's aim, between the two galaxies
EARTH_UP = (-0.206204, 0.978509, 0.0)    # the picture's north on screen (roll 11.9 degrees)
EARTH = (0.0, 0.0, 1.0)                  # towards Earth
SPIN = {                                 # from `flight --at 400.75`
    "NGC 2207": (-0.26, -0.13, -0.96),
    "IC 2163": (-0.07, -0.48, 0.87),
}
# IC 2163's visible disk is about 22 degrees off the axes `flight` prints for it (its spin, summed
# over the whole torn galaxy, is not its inner disk's): its edge-on angles are measured instead, on
# a sweep every 4 degrees where the disk is thinnest. NGC 2207's printed axes match its picture.
MEASURED_EDGES = {"IC 2163": [142.0, 318.0]}
DISTANCE = 90.0                          # kpc from the centre
FOV = 0.5                                # vertical, radians: about 75 kpc across in 16:9

INSIDE = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "subframes": 2}   # the film's (G8M/flights/film.flight.json), less its #576 glow trims


def unit(v):
    n = math.sqrt(sum(c * c for c in v))
    return tuple(c / n for c in v)


def direction(deg):
    """Where the eye stands from the centre, `deg` degrees tipped from Earth towards the south."""
    t = math.radians(deg)
    d = tuple(math.cos(t) * e - math.sin(t) * u for e, u in zip(EARTH, EARTH_UP))
    up = tuple(math.cos(t) * u + math.sin(t) * e for e, u in zip(EARTH, EARTH_UP))
    return unit(d), unit(up)


def edge_on(spin):
    """The angles in [0, 360) where the line of sight lies in the disk's plane."""
    e = sum(a * b for a, b in zip(EARTH, spin))
    u = sum(a * b for a, b in zip(EARTH_UP, spin))
    # cos t * e - sin t * u = 0
    t = math.degrees(math.atan2(e, u)) % 180.0
    return [t, t + 180.0]


def r(v, n=3):
    return [round(c, n) for c in v]


def turn_key(at, deg, myr=True):
    d, up = direction(deg)
    key = {"at": at}
    if myr:
        key["myr"] = MYR
    key.update({"eye": r(tuple(c + DISTANCE * x for c, x in zip(CENTRE, d))), "aim": list(CENTRE),
                "fov": FOV, "up": r(up, 4)})
    return key


def views():
    edges = {name: MEASURED_EDGES.get(name) or edge_on(s) for name, s in SPIN.items()}
    a0, a1 = edges["NGC 2207"]
    b0, b1 = edges["IC 2163"]
    marks = sorted([(a0, "edge-on NGC 2207"), (a1, "edge-on NGC 2207, other side"),
                    (b0, "edge-on IC 2163"), (b1, "edge-on IC 2163, other side")])
    angles = [(0.0, "Earth's view")]
    # fill each gap between the marks so that the twelve stills are spread round the turn
    stops = [0.0] + [m[0] for m in marks] + [360.0]
    labels = ["Earth's view"] + [m[1] for m in marks]
    share = 12 - len(stops) + 1          # stills left once Earth and the four edges are placed
    gaps = [stops[i + 1] - stops[i] for i in range(len(stops) - 1)]
    extra = [0] * len(gaps)
    for _ in range(share):               # give each still to the widest gap per still
        i = max(range(len(gaps)), key=lambda k: gaps[k] / (extra[k] + 1))
        extra[i] += 1
    for i, gap in enumerate(gaps):
        for j in range(1, extra[i] + 1):
            angles.append((stops[i] + gap * j / (extra[i] + 1), None))
        if i + 1 < len(stops) - 1:
            angles.append((stops[i + 1], labels[i + 1]))
    angles.sort()
    return angles


CLOSE = [
    # NGC 2207's outer arm at a grazing angle: the film's camera at 1:40 (G8M/flights/film.flight.json
    # between its keys at 97 and 104 s), 4.8 kpc off the plane; #580 says about 3
    ("arm from the film at 1:40", {"eye": {"galaxy": 0, "offset": [19.9, -0.66, -4.8], "disk": True},
                                   "aim": {"galaxy": 0, "offset": [9.48, -12.35, 0.0], "disk": True},
                                   "fov": 0.6, "up": [0.39, -0.12, 0.91]}),
    # the same from 0.3 kpc off the plane
    ("arm from 0.3 kpc", {"eye": {"galaxy": 0, "offset": [19.9, -0.66, -0.3], "disk": True},
                          "aim": {"galaxy": 0, "offset": [9.48, -12.35, 0.0], "disk": True},
                          "fov": 0.6, "up": [0.39, -0.12, 0.91]}),
    # in the mid-plane on the arm, looking along it, the disk level
    ("along the dust layer", {"eye": {"galaxy": 0, "offset": [9.74, -12.69, 0.0], "disk": True},
                              "aim": {"galaxy": 0, "offset": [3.67, -10.37, 0.0], "disk": True},
                              "fov": 0.9, "up": [0.26, 0.13, 0.96]}),
    # 6 kpc out in IC 2163's visible plane, looking at its bulge through the lanes. World points,
    # since its printed disk axes are 24 degrees off what is seen (MEASURED_EDGES): the eye stands
    # on the line of the measured edge-on view at 142 degrees, which lies in the plane, so it is in
    # the disk whatever the plane's tilt the other way; up is that turn view's. The centre is
    # galaxy 1's, [-8.39, 4.19, -0.64].
    ("inside IC 2163", {"eye": [-7.63, 0.58, -5.37], "aim": [-8.39, 4.19, -0.64], "fov": 0.9,
                        "up": [0.163, -0.771, 0.616]}),
]


def main():
    here = Path(__file__).parent
    names = []
    keys = []
    for i, (deg, label) in enumerate(views()):
        keys.append(turn_key(i, deg))
        names.append({"at": i, "view": f"turn-{i:02d}", "degrees": round(deg, 1),
                      "what": label or "between"})
    for j, (label, cam) in enumerate(CLOSE):
        at = len(keys)
        keys.append({"at": at, "myr": MYR, **cam})
        names.append({"at": at, "view": f"close-{j}", "what": label})
    (here / "views.flight.json").write_text(json.dumps(
        {"version": 1, "inside": INSIDE, "keys": keys}, indent=1) + "\n")
    (here / "views.json").write_text(json.dumps(
        {"myr": MYR, "take": "~/claude-workspace/ngc2207/c562/G8M", "views": names}, indent=1) + "\n")

    seconds_per_10 = 1.0                 # 36 s for the turn
    turn = [turn_key(round(k * seconds_per_10, 3), k * 10.0, myr=(k in (0, 36))) for k in range(37)]
    (here / "turn.flight.json").write_text(json.dumps(
        {"version": 1, "inside": INSIDE, "keys": turn}, indent=1) + "\n")
    for n in names:
        print(n)


if __name__ == "__main__":
    main()
