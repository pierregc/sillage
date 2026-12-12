"""geometry.py <scene folder>...: at the matched moment and view, against Struck et al. 2005: the orbit's inclination
on the sky, each disk's, which galaxy is nearer and the distance between the nuclei, on the sky and along the line."""
import csv, json, math, os, sys
import numpy as np
sys.path.insert(0, os.environ["TOOLS"]); from spin import axes, towards_viewer
for s in sys.argv[1:]:
    m = json.load(open(f"{s}/match/ngc2207.json")); u = np.array(towards_viewer(m["view"]))
    R = list(csv.DictReader(open(f"{s}/curves-hires.csv"))); t = np.array([float(r["time_myr"]) for r in R])
    d = np.array([[float(r[f"{a}_1"]) - float(r[f"{a}_0"]) for a in "xyz"] for r in R])
    i = int(np.argmin(abs(t - m["megayears"]))); L = np.cross(d[i], d[i+3] - d[i-3]); L /= np.linalg.norm(L)
    z = d[i] @ u; sky = np.linalg.norm(d[i] - z*u)
    inc = [math.degrees(math.acos(abs(np.array(a) @ u)/np.linalg.norm(a))) for a in axes(s, m["megayears"])[1]]
    print(f"{s.split('-')[-1] if '-w-' not in s else '-0.5':>6}  orbit {math.degrees(math.acos(abs(L@u))):.0f} deg ({'ccw' if L@u>0 else 'cw'})  NGC 2207 {inc[0]:.0f}  IC 2163 {inc[1]:.0f}  "
          f"IC 2163 {'in front' if z>0 else 'behind'} by {abs(z):.1f} kpc, {sky:.1f} kpc apart on the sky")
