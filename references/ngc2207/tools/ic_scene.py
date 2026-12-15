"""ic_scene.py <out folder> key=value ...   a scene of #572: the take of #561 with another orbit or another IC 2163.

The base is references/ngc2207/take/r3-561-three-arms (its disks, its arms, its gas and its rule); with no key the
scene comes back as it is. Keys:
  aim, speed, dist, lead, massA, scaleA, massB, scaleB, haloExtent, ic   paper_scene.py's; the base's where not given
  tiltA, turnA, tiltB, turnB   degrees added to the paper's disk angles; the base's where not given
  A.<field>, B.<field>         any field of NGC 2207 (A) or IC 2163 (B): B.diskScaleLength=4.5 B.bulgeFraction=0.05
  sticky.<field>, rule.<field> a field of the scene's stickyGas or starFormationRule
  seed
"""
import json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paper_scene

BASE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "take", "r3-561-three-arms")
ORBIT = ("aim", "speed", "dist", "lead", "massA", "scaleA", "massB", "scaleB", "haloExtent", "ic", "seed")
TILTS = ("tiltA", "turnA", "tiltB", "turnB")
MOVED = ("position", "velocity", "inclination", "positionAngle", "spin", "potential", "haloExtent")


def main(argv):
    out, keys = argv[0], dict(w.partition("=")[::2] for w in argv[1:])
    base = json.load(open(os.path.join(BASE, "scene.json")))
    held = json.load(open(os.path.join(BASE, "view.json")))["keys"]
    orbit = {k: str(keys.get(k, held.get(k))) for k in ORBIT if keys.get(k, held.get(k)) is not None}
    tilts = {k: float(keys.get(k, held.get(k, 0))) for k in TILTS}
    scene, view, flight = paper_scene.build("struck", dict(orbit, pitch="14.5"), os.path.join(BASE, "scene.json"))
    for k, name in enumerate("AB"):
        g, b = scene["galaxies"][k], base["galaxies"][k]
        for f in b:
            if f not in MOVED:
                g[f] = b[f]
        g["inclination"] = round(g["inclination"] + math.radians(tilts["tilt" + name]), 5)
        g["positionAngle"] = round(g["positionAngle"] + math.radians(tilts["turn" + name]), 5)
    for k, v in keys.items():
        part, _, field = k.partition(".")
        if not field:
            if k not in ORBIT + TILTS:
                sys.exit(f"ic_scene.py: unknown key {k}")
            continue
        target = {"A": scene["galaxies"][0], "B": scene["galaxies"][1],
                  "sticky": scene["stickyGas"], "rule": scene["starFormationRule"]}[part]
        target[field] = int(v) if isinstance(target.get(field), int) and v.lstrip("-").isdigit() else float(v)
    view["keys"] = {**orbit, **tilts, **{k: v for k, v in keys.items() if "." in k}}
    os.makedirs(os.path.join(out, "flights"), exist_ok=True)
    for name, body in (("scene.json", scene), ("view.json", view), ("flights/earth.flight.json", flight)):
        with open(os.path.join(out, name), "w") as f:
            json.dump(body, f, indent=2, sort_keys=True); f.write("\n")


if __name__ == "__main__":
    main(sys.argv[1:])
