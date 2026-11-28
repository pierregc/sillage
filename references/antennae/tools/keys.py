#!/usr/bin/env python3
"""keys.py <out flight> <spec>...: a flight of still keys from matches, one second apart.

A spec is match.json[:myr[:aspect[:zoom[:stops]]]], stops an exposure trim on that key. The key's 16:9 frame holds the
picture's height (kpcPerWidth times aspect, the picture's height over its width) divided by zoom,
centred on the picture's centre, from the match's view at fov 0.15, as view2key.py does."""
import json
import math
import sys


def key(match, myr, aspect, zoom, at):
    m = json.load(open(match))
    v = m["view"]
    myr = m["megayears"] if myr is None else myr
    e, a, r = (math.radians(v[k]) for k in ("elevation", "azimuth", "roll"))
    k = v["kpcPerWidth"]
    t = (math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))
    R = (math.cos(a), math.sin(a), 0.0)
    Dn = (math.sin(a) * math.sin(e), -math.cos(a) * math.sin(e), -math.cos(e))
    cx, cy = 0.5 - v["origin"][0], 0.5 * aspect - v["origin"][1]
    sx = k * (math.cos(r) * cx + math.sin(r) * cy)
    sy = k * (-math.sin(r) * cx + math.cos(r) * cy)
    P = [sx * R[i] + sy * Dn[i] for i in range(3)]
    fov = 0.15
    D = (k * aspect / 2 / zoom) / math.tan(fov / 2)
    eye = [P[i] + D * t[i] for i in range(3)]
    return {"at": at, "myr": round(myr, 4), "eye": [round(x, 4) for x in eye],
            "aim": [round(x, 4) for x in P], "fov": fov, "roll": round(r, 5)}


def main():
    out, specs = sys.argv[1], sys.argv[2:]
    keys = []
    for i, spec in enumerate(specs):
        parts = spec.split(":")
        match = parts[0]
        myr = float(parts[1]) if len(parts) > 1 and parts[1] else None
        aspect = float(parts[2]) if len(parts) > 2 and parts[2] else 288 / 256
        zoom = float(parts[3]) if len(parts) > 3 and parts[3] else 1.0
        k = key(match, myr, aspect, zoom, float(i))
        if len(parts) > 4 and parts[4]:
            k["exposure"] = float(parts[4])
        keys.append(k)
    if len(keys) == 1:
        k2 = dict(keys[0]); k2["at"] = 1.0; k2.pop("look", None); keys.append(k2)
    json.dump({"version": 1, "keys": keys}, open(out, "w"), indent=1)


if __name__ == "__main__":
    main()
