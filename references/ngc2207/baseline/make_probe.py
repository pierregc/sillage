#!/usr/bin/env python3
"""The flight that tries the dust's order in depth on the NGC 2207 film's 8 M take (#582).

What #355 and #396 found on the Mice, drawn again here: a camera that comes down on a disk from
77 kpc, enters it, crosses its mid-plane and backs away edge on to 98 kpc. The four slabs swept
the disk on the way in (their boundaries moving through the matter, #396) and blinked its lane on
the way out (the lane and its bulge sharing a slab, then not, #355).

- probe-frozen.flight.json: at the film's frozen moment, 400.75 Myr.
- probe-flowing.flight.json: the same path with time running from 397 to 407 Myr.

Every point is carried by NGC 2207 (galaxy 0), in its disk's axes: x and y in the plane, z along
the spin, which points away from Earth. Run: uv run references/ngc2207/baseline/make_probe.py
"""
import json
from pathlib import Path

INSIDE = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "subframes": 2}   # the film's
UP = [0.26, 0.13, 0.96]                  # against the disk's spin, so its lane lies level edge on
PATH = [                                 # seconds, eye, aim
    (0, [10, -30, -70], [0, 0, 0]),      # the pair from 77 kpc, on Earth's side
    (7, [8, -14, -8], [0, 0, 0]),        # down on the disk
    (12, [6, -10, -1.2], [-2, 2, 0]),    # 1.2 kpc over the plane, inside the disk
    (16, [4.5, -8, 0.4], [-4, 4, 0]),    # through the mid-plane
    (20, [8, -16, 1.5], [0, 0, 0]),      # out, looking back at the bulge along the plane
    (26, [14, -45, 3], [0, 0, 0]),       # backing away edge on
    (32, [22, -95, 6], [0, 0, 0]),       # the disk edge on from 98 kpc
]
TIMES = {"frozen": (400.75, 400.75), "flowing": (397.0, 407.0)}


def flight(first, last):
    keys = []
    for index, (at, eye, aim) in enumerate(PATH):
        key = {"at": at}
        if index == 0:
            key["myr"] = first
        if index == len(PATH) - 1:
            key["myr"] = last
        key["eye"] = {"galaxy": 0, "offset": eye, "disk": True}
        key["aim"] = {"galaxy": 0, "offset": aim, "disk": True}
        key["up"] = UP
        if index == 0:
            key["fov"] = 0.5
        keys.append(key)
    return {"version": 1, "inside": INSIDE, "keys": keys}


if __name__ == "__main__":
    here = Path(__file__).parent
    for name, (first, last) in TIMES.items():
        (here / f"probe-{name}.flight.json").write_text(json.dumps(flight(first, last), indent=1) + "\n")
