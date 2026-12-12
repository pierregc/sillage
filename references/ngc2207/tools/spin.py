"""spin.py <scene folder> [match name | view.json] [myr]: the sense each disk turns in on the picture, read from the take at
the matched moment (the axis its particles turn about, r x v, as the take keeps it) against the matched view.
The share of the axis towards the viewer: + counter-clockwise on the picture, - clockwise, NGC 2207 then IC 2163.
The rule is the picture's own: trailing arms that unwind outwards counter-clockwise on NGC 2207, so it turns
clockwise, and clockwise on IC 2163 and its tail, so it turns counter-clockwise; opposite senses, as in Struck et
al. 2005, where the orbit is seen nearly face on, NGC 2207 retrograde to it and IC 2163 prograde. A scene that breaks
it ends with status 1: `same sense`, or `mirrored` when both turn against the picture.
After references/antennae/tools/spin.py."""
import json, math, struct, sys

MYR = 4.71  # Physics.megayearsPerTimeUnit

def axes(folder, myr):
    """Each galaxy's disk axis in the stored frame nearest myr (RecordingFile.swift, versions 6 and 7)."""
    with open(f"{folder}/take.sillage", "rb") as f:
        magic, version, length = f.read(8), *struct.unpack("<QQ", f.read(16))
        if magic != b"SILLAGE\n" or version < 6: sys.exit(f"spin.py: {folder}/take.sillage is not a take it reads")
        head = json.loads(f.read(length))
        n, g, frames = head["particleCount"], head["galaxyCount"], head["frameCount"]
        at = 24 + length + 7 * 4 * n            # the frames: time, origin, extent, the first galaxy's centre
        f.seek(at); fr = struct.unpack(f"<{8 * frames}f", f.read(32 * frames))
        i = min(range(frames), key=lambda k: abs(fr[8 * k] * MYR - myr))
        f.seek(at + 32 * frames + 12 * (g - 1) * frames + 16 * g * i)  # past the other centres: axis, disruption
        d = struct.unpack(f"<{4 * g}f", f.read(16 * g))
    return fr[8 * i] * MYR, [d[4 * k:4 * k + 3] for k in range(g)]

def towards_viewer(view):
    """PhotoMatch.View.towardsViewer."""
    e, a = math.radians(view["elevation"]), math.radians(view["azimuth"])
    return [math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)]

def senses(folder, view, myr):
    u = towards_viewer(view)
    return [sum(p * q for p, q in zip(x, u)) / math.hypot(*x) for x in axes(folder, myr)[1]]

def verdict(s):
    return "same sense" if s[0] * s[1] >= 0 else "ok" if s[0] < 0 else "mirrored"

if __name__ == "__main__":
    folder = sys.argv[1]; name = sys.argv[2] if len(sys.argv) > 2 else "ngc2207"
    m = json.load(open(f"{folder}/{name}" if name.endswith(".json") else f"{folder}/match/{name}.json"))
    s = senses(folder, m["view"], float(sys.argv[3]) if len(sys.argv) > 3 else m["megayears"])
    print(f"{s[0]:+.2f} {s[1]:+.2f} {verdict(s)}")
    sys.exit(0 if verdict(s) == "ok" else 1)
