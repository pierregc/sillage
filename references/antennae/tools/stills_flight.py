#!/usr/bin/env python3
"""stills_flight.py <out> <hubble trim>: the #527 stills as one flight: the wide freeze, Hubble's framing,
deep in a red region, near NGC 4038's core, in the blue overlap region, then the merger, halfway and the
settled remnant from the wide view. The inside eyes look along Hubble's line of sight."""
import json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from keys import key
M = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
out, trim = sys.argv[1], float(sys.argv[2])
T = 573.33
v = json.load(open(f"{M}/match-hubble.json"))["view"]
e, a = math.radians(v["elevation"]), math.radians(v["azimuth"])
t = (math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))  # towards the viewer
R = (math.cos(a), math.sin(a), 0.0)
def inside(at, point, dist, fov, side=0.0):
    eye = [point[i] + dist * t[i] + side * R[i] for i in range(3)]
    return {"at": at, "myr": T, "eye": [round(x, 4) for x in eye], "aim": point, "fov": fov, "roll": round(math.radians(v["roll"]), 5)}
keys = [key(f"{M}/match.json", T, 288 / 256, 1, 0.0),
        key(f"{M}/match-hubble.json", T, 0.9922, 1, 1.0)]
keys[1]["exposure"] = trim
keys += [inside(2.0, [-3.92, 7.35, 0.0], 0.35, 1.0),
         inside(3.0, [-1.89, 4.245, 0.876], 1.2, 1.0, 0.4),
         inside(4.0, [-0.04, -0.26, -1.85], 0.35, 1.0)]
for i, myr in enumerate((601, 638, 675)):
    keys.append(key(f"{M}/match.json", myr, 288 / 256, 1, 5.0 + i))
INSIDE = json.loads(os.environ.get("INSIDE", "{\"field\": [6, 14], \"glowHaze\": 5, \"glowFade\": 0.5, \"stars\": 24, \"subframes\": 2}"))
json.dump({"version": 1, "inside": INSIDE, "keys": keys}, open(out, "w"), indent=1)
