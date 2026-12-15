"""first_look.py <scene folder> <out.png> [n=12000] [coulomb=X] [until=MYR]: a cloud check of a
paper scene's conventions (paper_scene.py), not a run. Test particles on circular orbits in the two
galaxies' rigid mass profiles; the centres on their mutual orbit, with Chandrasekhar's friction of
each halo on the other's mass inside the separation (coulomb: the Coulomb logarithm, 1 by default,
0 for none; dispersion the circular speed over root two, as Struck et al. take it), which stands in
for the live halos. Drawn from Earth: the orbit's whole track, then the first passage and the paper's present in the
picture's frame, the picture's nuclei as rings. Prints one JSON
line of what the conventions give: the orbit's sense on the sky, which galaxy is in front, where
IC 2163 goes through NGC 2207's plane, each disk's sense from Earth, and where IC 2163 ends."""
import json, math, os, sys
import numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import frame
import paper_scene as ps

TU = ps.MYR


def axis(g):
    i, p = g["inclination"], g["positionAngle"]
    a = np.array([math.sin(i) * math.sin(p), -math.sin(i) * math.cos(p), math.cos(i)])
    return a * (1 if g["spin"] == "prograde" else -1)


def profile(g):
    M, a, f, ext = g["potential"]["mass"], g["potential"]["scaleRadius"], g["diskMassFraction"], g["haloExtent"]
    halo = M * (1 - f) / ps.kept(ext)
    mb = M * f * g["bulgeFraction"]; md = M * f - mb
    ad = g["diskScaleLength"]; ab = g["bulgeExtent"] * ad
    def mass(r):
        rh = np.minimum(r, ext * a)
        return halo * (rh / (rh + a)) ** 2 + mb * (r / (r + ab)) ** 2 + md * (1 - np.exp(-r / ad) * (1 + r / ad))
    def density(r):
        return np.where(r < ext * a, halo * a / (2 * math.pi * r * (r + a) ** 3), 0.0)
    return mass, density


def run(scene, moments, n, coulomb, dt=0.02):
    g = scene["galaxies"]
    mass, density = zip(*(profile(k) for k in g))
    C = np.array([k["position"] for k in g], float); CV = np.array([k["velocity"] for k in g], float)
    total = [k["potential"]["mass"] for k in g]
    rng = np.random.default_rng(1); P, V, who = [], [], []
    for k in range(2):
        s = axis(g[k]); t = np.cross(s, [1, 0, 0.3]); t /= np.linalg.norm(t); w = np.cross(s, t)
        ad, cut = g[k]["diskScaleLength"], g[k]["diskTruncation"]
        R = rng.gamma(2, ad, 4 * n); R = R[(R < cut * ad) & (R > 0.3)][:n]; phi = rng.uniform(0, 2 * np.pi, len(R))
        p = (np.cos(phi)[:, None] * t + np.sin(phi)[:, None] * w) * R[:, None]
        P.append(p + C[k]); V.append(np.cross(s, p / R[:, None]) * np.sqrt(mass[k](R) / R)[:, None] + CV[k])
        who.append(np.full(len(R), k))
    P, V, who = np.vstack(P), np.vstack(V), np.concatenate(who)

    def accel(P, C):
        a = np.zeros_like(P)
        for c, m in zip(C, mass):
            d = P - c; r = np.linalg.norm(d, axis=1) + 0.2
            a -= (m(r) / r ** 3)[:, None] * d
        return a

    def centres(C, CV):
        d = C[1] - C[0]; r = np.linalg.norm(d); u = CV[1] - CV[0]; speed = np.linalg.norm(u)
        pull = (mass[0](r) + mass[1](r)) / r ** 3 * d
        x = speed / math.sqrt((mass[0](r) + mass[1](r)) / r)
        slowed = math.erf(x) - 2 * x / math.sqrt(math.pi) * math.exp(-x * x)
        drag = 4 * math.pi * coulomb * slowed * (density[0](r) * mass[1](r) + density[1](r) * mass[0](r)) * u / speed ** 3
        rel = -pull - drag
        return np.array([-rel * total[1], rel * total[0]]) / (total[0] + total[1])

    track, shots, t = [], [], 0.0
    while len(shots) < len(moments):
        if t * TU >= moments[len(shots)] - 1e-9:
            shots.append((P.copy(), V.copy(), C.copy(), CV.copy()))
        track.append((t * TU, C[1] - C[0], CV[1] - CV[0]))
        V += accel(P, C) * dt / 2; CV += centres(C, CV) * dt / 2
        P += V * dt; C += CV * dt; t += dt
        V += accel(P, C) * dt / 2; CV += centres(C, CV) * dt / 2
    return track, shots, who


def facts(scene, view, track, shot, who):
    g = scene["galaxies"]
    times = np.array([t for t, _, _ in track]); rel = np.array([d for _, d, _ in track]); vel = np.array([u for _, _, u in track])
    sep = np.linalg.norm(rel, axis=1); close = int(np.argmin(sep))
    turn = np.cross(rel, vel)[:, 2]
    nA = axis(g[0]); nA = nA if nA[2] > 0 else -nA
    side = rel @ nA
    cross = next((k for k in range(1, len(side)) if side[k - 1] > 0 >= side[k]), None)
    P, V, C, CV = shot
    out = dict(
        orbitOnSky="counter-clockwise" if np.all(turn > 0) else "clockwise" if np.all(turn < 0) else "mixed",
        farthestAfterKpc=round(float(sep[close:].max()), 1),
        atZ0=None if not np.any(rel[:, 2] <= 0) else dict(
            myr=round(float(times[np.argmax(rel[:, 2] <= 0)])),
            kpc=[round(float(c), 1) for c in rel[np.argmax(rel[:, 2] <= 0)]],
            kms=[round(float(c) * ps.KMS) for c in vel[np.argmax(rel[:, 2] <= 0)]]),
        closestKpc=round(float(sep[close]), 1), closestMyr=round(float(times[close]), 0),
        ic2163InFrontAtStart=bool(rel[0][2] > 0), ic2163BehindAtPresent=bool((C[1] - C[0])[2] < 0),
        crossesNgc2207PlaneNearToFar=None if cross is None else dict(
            myr=round(float(times[cross])), paDeg=round(math.degrees(math.atan2(-rel[cross][0], rel[cross][1])) % 360),
            kpc=round(float(sep[cross]), 1)),
        turns={},
    )
    for k in range(2):
        d, u = P[who == k] - C[k], V[who == k] - CV[k]
        near = np.linalg.norm(d, axis=1) < g[k]["diskScaleLength"] * 2
        lz = np.cross(d[near], u[near])[:, 2]
        out["turns"][g[k]["name"]] = "counter-clockwise" if np.median(lz) > 0 else "clockwise"
    d = C[1] - C[0]
    out["present"] = dict(myr=view["megayears"], separationKpc=round(float(np.hypot(d[0], d[1])), 1),
                          paDeg=round(math.degrees(math.atan2(-d[0], d[1])) % 360, 1), behindKpc=round(float(-d[2]), 1))
    return out


def draw(scene, view, track, shots, who, moments, path, width=640, wide=3.0):
    """The orbit's whole track in a frame `wide` times the picture's, then each moment in the
    picture's own frame."""
    height = round(width * frame.ASPECT)
    mark = frame.NUCLEI["ngc2207"]

    def spot(d, zoom):
        x, y = frame.place(d[..., 0] / zoom, d[..., 1] / zoom)
        centre = (0.5, 0.5 * frame.ASPECT) if zoom > 1 else mark
        return (np.asarray(x) + centre[0]) * width, (np.asarray(y) + centre[1]) * width

    def panel(shot, myr, zoom):
        P, V, C, CV = shot
        px = np.zeros((height, width, 3))
        for k, colour in ((0, (1.0, 0.75, 0.45)), (1, (0.45, 0.75, 1.0))):
            x, y = spot(P[who == k] - C[0], zoom)
            for dx in (0, 1):
                for dy in (0, 1):
                    ix, iy = x.astype(int) + dx, y.astype(int) + dy
                    ok = (ix >= 0) & (ix < width) & (iy >= 0) & (iy < height)
                    np.add.at(px, (iy[ok], ix[ok]), np.array(colour) * 0.25)
        im = Image.fromarray((np.clip(px, 0, 1) * 255).astype(np.uint8)); dr = ImageDraw.Draw(im)
        shown = [(t, d) for t, d, _ in track if zoom > 1 or t <= myr]
        dr.line([tuple(float(c) for c in spot(d, zoom)) for _, d in shown], fill=(90, 200, 90), width=1)
        if zoom > 1:
            for t, d in shown[:: max(1, round(100 / (track[1][0] - track[0][0])))]:
                x, y = (float(c) for c in spot(d, zoom))
                dr.ellipse([x - 2, y - 2, x + 2, y + 2], fill=(90, 200, 90)); dr.text((x + 4, y - 5), f"{t:.0f}", fill=(90, 200, 90))
        else:
            for name, colour in (("ngc2207", (255, 190, 110)), ("ic2163", (110, 190, 255))):
                x, y = frame.NUCLEI[name]
                dr.ellipse([x * width - 6, y * width - 6, x * width + 6, y * width + 6], outline=colour)
        nx, ny = frame.direction(0)
        dr.line([(width - 30, height - 12), (width - 30 + nx * 40, height - 12 + ny * 40)], fill=(220, 220, 220))
        dr.text((width - 44, height - 62), "N", fill=(220, 220, 220))
        across = frame.KPC * zoom
        dr.text((6, 4), f"{view['model']}  {myr:.0f} Myr  {across:.0f} kpc across" + ("  the orbit, a dot every 100 Myr" if zoom > 1 else ""), fill=(230, 230, 230))
        return im

    panels = [panel(shots[-1], moments[-1], wide)] + [panel(s, m, 1.0) for s, m in zip(shots, moments)]
    sheet = Image.new("RGB", (width, height * len(panels) + 4 * (len(panels) - 1)), (40, 40, 40))
    for k, im in enumerate(panels):
        sheet.paste(im, (0, k * (height + 4)))
    sheet.save(path)


def main(argv):
    folder, path, keys = argv[0], argv[1], dict(a.split("=", 1) for a in argv[2:])
    scene = json.load(open(os.path.join(folder, "scene.json"))); view = json.load(open(os.path.join(folder, "view.json")))
    present = float(keys.get("until", view["megayears"]))
    coulomb = float(keys.get("coulomb", 1))
    track, _, _ = run(scene, [present], 10, coulomb)
    sep = [np.linalg.norm(d) for _, d, _ in track]
    dips = [k for k in range(1, len(sep) - 1) if sep[k - 1] > sep[k] <= sep[k + 1]]
    passage = track[dips[0]][0] if dips else view["passageMyr"]
    moments = [float(passage), present]
    track, shots, who = run(scene, moments, int(keys.get("n", 12000)), coulomb)
    out = facts(scene, view, track, shots[-1], who)
    draw(scene, view, track, shots, who, moments, path)
    print(json.dumps(out))


if __name__ == "__main__":
    main(sys.argv[1:])
