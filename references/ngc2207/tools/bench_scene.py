"""bench_scene.py <out folder> key=value ...   a scene of #559's bench: paper_scene.py's struck scene, then the bench's keys.

paper_scene.py's keys (aim, speed, dist, massA, scaleA, massB, scaleB, haloExtent, ic, pitch, seed) go through as they
are. The bench's own, applied to the written scene.json:
  tiltA, turnA, tiltB, turnB   degrees added to NGC 2207's (A) and IC 2163's (B) inclination and position angle
  diskA, diskB                 the disks' scale length, kpc (the template's 5 and 3.2)
  gas                          times both galaxies' gas mass share (dustMassFraction)
  armStrength                  NGC 2207's arm strength; armContrast its arms' mass contrast
  sfShare, sfBoost, sfFloor    the scene's starFormationRule (#542): density share, compression boost and floor
There is no key for the arms' phase: the pattern has none (#558)."""
import json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paper_scene

OWN = {"tiltA", "turnA", "tiltB", "turnB", "diskA", "diskB", "gas", "armStrength", "armContrast", "sfShare", "sfBoost", "sfFloor"}


def main(argv):
    out, keys = argv[0], dict(w.partition("=")[::2] for w in argv[1:])
    own = {k: float(keys.pop(k)) for k in list(keys) if k in OWN}
    scene, view, flight = paper_scene.build("struck", keys)
    g = scene["galaxies"]
    for k, (t, u) in enumerate((("tiltA", "turnA"), ("tiltB", "turnB"))):
        g[k]["inclination"] = round(g[k]["inclination"] + math.radians(own.get(t, 0)), 5)
        g[k]["positionAngle"] = round(g[k]["positionAngle"] + math.radians(own.get(u, 0)), 5)
    if "diskA" in own: g[0]["diskScaleLength"] = own["diskA"]
    if "diskB" in own: g[1]["diskScaleLength"] = own["diskB"]
    if "gas" in own:
        for x in g: x["dustMassFraction"] = round(min(0.6, x["dustMassFraction"] * own["gas"]), 5)
    if "armStrength" in own: g[0]["armStrength"] = own["armStrength"]
    if "armContrast" in own: g[0]["armMassContrast"] = own["armContrast"]
    if {"sfShare", "sfBoost", "sfFloor"} & set(own):
        scene["starFormationRule"] = dict(densityShare=own.get("sfShare", 1), compressionBoost=own.get("sfBoost", 3),
                                          compressionFloor=own.get("sfFloor", 45))
    view["keys"] = {**keys, **own}
    os.makedirs(os.path.join(out, "flights"), exist_ok=True)
    for name, body in (("scene.json", scene), ("view.json", view), ("flights/earth.flight.json", flight)):
        with open(os.path.join(out, name), "w") as f:
            json.dump(body, f, indent=2, sort_keys=True); f.write("\n")


if __name__ == "__main__":
    main(sys.argv[1:])
