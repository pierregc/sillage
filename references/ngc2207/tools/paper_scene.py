"""NGC 2207 and IC 2163 as Struck et al. 2005 or Poitras et al. 2026 modelled them, seen from Earth.

usage: paper_scene.py <out folder> <struck|poitras> [key=value ...]

Writes <out>/scene.json, <out>/view.json and <out>/flights/earth.flight.json. The scene's axes are
the sky's, as both papers': x west, y north, z towards Earth. It has no `encounters`: the positions
and velocities are the paper's own, moved to the centre of mass, so explore runs them as written.
The galaxies' other fields (arms, dust, clumps, disk sizes) come from --template, by default the
committed references/ngc2207/scene.json, whose disks are the picture's.

Keys:
  ic=table|northwest   IC 2163's disk. `table` is both papers' angles as written (near side
                       north-east). `northwest` mirrors its axis east-west: the near side Struck's
                       text and the HI give (north by north-west).
  lead=MYR             start that much before the paper's start, the two centres run back on their
                       orbit in the scene's own mass profiles, without friction.
  haloExtent=N         both halos' edge, in scale radii.
  massA, scaleA, massB, scaleB   a halo by hand instead of the fit (1e10 solar masses, kpc).
  dist=F, speed=F      the start separation and the start speed times F (#558).
  aim=DEG              the start velocity turned by DEG in the orbit's plane (#558).
  pitch=DEG            NGC 2207's arm pitch (default: the mean of the picture's traced arms when
                       picture/arms.json is there, else the template's).
  seed=N

Struck's halos are rigid, with a flat rotation curve: v^2 = V^2 r^2 / (core^2 + r^2), 170 km/s
and a 2 kpc core for NGC 2207, the table's mass ratio and a 4 kpc core for IC 2163. Sillage's halo
is a live Hernquist one: its mass and scale are fitted so the galaxy's whole rotation curve (halo,
disk and bulge) follows the paper's from 3 kpc to the starting separation. Poitras's halos are NFW
of concentration 20: the Hernquist halo of the same mass and inner density (Springel, Di Matteo and
Hernquist 2005), cut at the virial radius.
"""
import json, math, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.join(HERE, "..")
G = 4.30091e-6  # kpc (km/s)^2 / Msun
MASS = 1e10
KMS = 207.4  # Sillage's velocity unit, km/s (Physics.kilometersPerSecondPerVelocityUnit)
MYR = 4.71  # its time unit, Myr (Physics.megayearsPerTimeUnit)

# Struck, Kaufman, Brinks, Thomasson, Elmegreen and Elmegreen 2005, MNRAS 364, 69
# (arXiv:astro-ph/0508660), Table 3 and section 3. A right-handed frame, x-y the sky, z towards the
# observer, A fixed at the origin; rotations counter-clockwise seen from the positive axis.
STRUCK = dict(
    cite="Struck et al. 2005, MNRAS 364, 69 (arXiv:astro-ph/0508660)",
    position=(23.0, 0.0, 4.0), velocity=(-25.0, 210.0, -25.0),
    tilts=((("x", 25.0), ("z", 70.0)), (("y", 55.0), ("z", -40.0))),
    rotation=170.0, cores=(2.0, 4.0), massInside=(15.0, 11.0), diskRadius=19.6,
    passage=100.0, present=380.0,
)

# Poitras et al. 2026 (arXiv:2601.03421), Tables 2 and 3 and section 5. Live NFW halos, c = 20;
# (theta, phi) the direction of each disk's angular momentum; the whole model turned 85 degrees
# clockwise about z after the run to lie as the sky.
POITRAS = dict(
    cite="Poitras et al. 2026 (arXiv:2601.03421)",
    position=(85.0, -25.0, 4.0), velocity=(-25.0, 185.0, 4.0),
    momenta=((195.0, 15.0), (305.0, 230.0)), turn=-85.0,
    halo=(387.0, 194.0), stars=(12.63, 5.751), gas=(0.875, 0.249), c=20.0, hubble=70.0,
    passage=280.0, present=440.0,
)


def rotate(axis, degrees, v):
    c, s = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))
    x, y, z = v
    if axis == "x":
        return (x, c * y - s * z, s * y + c * z)
    if axis == "y":
        return (c * x + s * z, y, -s * x + c * z)
    return (c * x - s * y, s * x + c * y, z)


def unit(v):
    n = math.sqrt(sum(c * c for c in v))
    return tuple(c / n for c in v)


def kept(extent):
    return (extent / (extent + 1)) ** 2


def enclosed(g, r):
    """The mass inside r of a galaxy as Sillage builds it: a Hernquist halo holding its whole
    share inside haloExtent, a Hernquist bulge, an exponential disk."""
    M, a, f = g["potential"]["mass"], g["potential"]["scaleRadius"], g["diskMassFraction"]
    stellar = M * f
    bulge = stellar * g["bulgeFraction"]
    ad, ab = g["diskScaleLength"], g["bulgeExtent"] * g["diskScaleLength"]
    rh = min(r, g["haloExtent"] * a)
    return (M * (1 - f) / kept(g["haloExtent"]) * (rh / (rh + a)) ** 2
            + bulge * (r / (r + ab)) ** 2 + (stellar - bulge) * (1 - math.exp(-r / ad) * (1 + r / ad)))


def speed(g, r):
    return math.sqrt(enclosed(g, r) / r) * KMS


def fit_flat(g, flat, core, upto):
    """Mass and scale radius whose rotation curve follows flat * r / sqrt(core^2 + r^2), km/s,
    from 3 kpc to `upto`."""
    radii = [3 + (upto - 3) * k / 40 for k in range(41)]
    want = [flat * r / math.sqrt(core * core + r * r) for r in radii]

    def miss(m, a):
        g["potential"]["mass"], g["potential"]["scaleRadius"] = m, a
        return sum((speed(g, r) - w) ** 2 for r, w in zip(radii, want))

    best = (float("inf"), 0, 0)
    m, a, dm, da = 30.0, 10.0, 16.0, 6.0
    for _ in range(40):
        for mm in (m - dm, m, m + dm):
            for aa in (a - da, a, a + da):
                if mm > 1 and aa > 1:
                    best = min(best, (miss(mm, aa), mm, aa))
        _, m, a = best
        dm, da = dm * 0.7, da * 0.7
    g["potential"]["mass"], g["potential"]["scaleRadius"] = round(m, 3), round(a, 3)
    return math.sqrt(best[0] / len(radii))


def hernquist_from_nfw(m200, c, hubble):
    """The virial radius (200 times the critical density) and the Hernquist scale whose inner
    density is the NFW halo's (Springel, Di Matteo and Hernquist 2005, eq. 2)."""
    r200 = (G * m200 * MASS / (100 * (hubble / 1000) ** 2)) ** (1 / 3)
    return r200, r200 / c * math.sqrt(2 * (math.log(1 + c) - c / (1 + c)))


def run_back(galaxies, position, velocity, myr):
    """The relative orbit run back `myr`, in Sillage units, each centre in the other's profile."""
    x, v, dt = list(position), list(velocity), -0.01
    def pull(x):
        r = math.sqrt(sum(c * c for c in x))
        k = -(enclosed(galaxies[0], r) + enclosed(galaxies[1], r)) / r ** 3
        return [k * c for c in x]
    for _ in range(int(round(myr / MYR / -dt))):
        a = pull(x)
        v = [v[i] + a[i] * dt / 2 for i in range(3)]
        x = [x[i] + v[i] * dt for i in range(3)]
        a = pull(x)
        v = [v[i] + a[i] * dt / 2 for i in range(3)]
    return x, v


def sillage_disk(momentum, spin):
    """Sillage's inclination and positionAngle (radians) for a disk of that angular momentum:
    its axis is (sin i sin p, -sin i cos p, cos i) and it turns about axis * (+1 prograde,
    -1 retrograde)."""
    axis = unit(momentum) if spin == "prograde" else tuple(-c for c in unit(momentum))
    return math.acos(max(-1.0, min(1.0, axis[2]))), math.atan2(axis[0], -axis[1])


def near_side(momentum):
    """Position angle (north through east, degrees) of the disk's side nearest Earth, and its
    inclination to the sky."""
    n = unit(momentum) if momentum[2] > 0 else tuple(-c for c in unit(momentum))
    return math.degrees(math.atan2(n[0], -n[1])) % 360, math.degrees(math.acos(n[2]))


def build(model, keys, template=None):
    paper = STRUCK if model == "struck" else POITRAS
    template = template or os.path.join(REF, "scene.json")
    scene = json.load(open(template))
    scene.pop("encounters", None)
    scene["solver"] = "barnesHut"
    scene["name"] = "NGC 2207 and IC 2163, " + ("Struck et al. 2005" if model == "struck" else "Poitras et al. 2026")
    if "seed" in keys:
        scene["seed"] = int(keys["seed"])
    g = scene["galaxies"][:2]
    scene["galaxies"] = g
    frame = json.load(open(os.path.join(REF, "picture", "frame.json")))

    position, velocity = paper["position"], paper["velocity"]
    if model == "struck":
        momenta = []
        for tilts, sign in zip(paper["tilts"], (-1, 1)):  # retrograde for NGC 2207, prograde for IC 2163
            n = (0.0, 0.0, 1.0)
            for axis, degrees in tilts:
                n = rotate(axis, degrees, n)
            momenta.append(tuple(sign * c for c in n))
        ratio = paper["massInside"][1] / paper["massInside"][0]
        upto = math.sqrt(sum(c * c for c in position))
        misses = [fit_flat(g[0], paper["rotation"], paper["cores"][0], upto),
                  fit_flat(g[1], paper["rotation"] * math.sqrt(ratio), paper["cores"][1], upto)]
        halo = dict(fit="rotation curve, 3 kpc to the starting separation", rmsKms=[round(m, 1) for m in misses])
    else:
        momenta = []
        for theta, phi in paper["momenta"]:
            t, p = math.radians(theta), math.radians(phi)
            momenta.append(rotate("z", paper["turn"], (math.sin(t) * math.cos(p), math.sin(t) * math.sin(p), math.cos(t))))
        position, velocity = rotate("z", paper["turn"], position), rotate("z", paper["turn"], velocity)
        halo = dict(fit="Hernquist of the NFW halo's mass and inner density, cut at the virial radius", r200=[])
        for k in range(2):
            r200, a = hernquist_from_nfw(paper["halo"][k], paper["c"], paper["hubble"])
            extent = r200 / a
            baryons = paper["stars"][k] + paper["gas"][k]
            total = paper["halo"][k] * kept(extent) + baryons
            g[k]["potential"] = dict(mass=round(total, 3), profile="hernquist", scaleRadius=round(a, 3))
            g[k]["diskMassFraction"] = round(baryons / total, 5)
            g[k]["dustMassFraction"] = round(paper["gas"][k] / baryons, 5)
            g[k]["haloExtent"] = round(extent, 3)
            halo["r200"].append(round(r200, 1))

    for k, name in enumerate("AB"):
        if "mass" + name in keys:
            g[k]["potential"]["mass"] = float(keys["mass" + name])
        if "scale" + name in keys:
            g[k]["potential"]["scaleRadius"] = float(keys["scale" + name])
        if "haloExtent" in keys:
            g[k]["haloExtent"] = float(keys["haloExtent"])

    if keys.get("ic", "table") == "northwest":
        momenta[1] = (-momenta[1][0], momenta[1][1], momenta[1][2])
    elif keys.get("ic", "table") != "table":
        sys.exit("ic is table or northwest")

    arms = os.path.join(REF, "picture", "arms.json")
    if "pitch" in keys:
        g[0]["armPitch"] = math.radians(float(keys["pitch"]))
    elif os.path.exists(arms):
        traced = json.load(open(arms))["ngc2207"]["arms"].values()
        g[0]["armPitch"] = round(math.radians(sum(a["pitchDeg"] for a in traced) / len(traced)), 4)
    g[0]["armCount"] = 2

    x = [c * float(keys.get("dist", 1)) for c in position]
    v = [c * float(keys.get("speed", 1)) / KMS for c in velocity]
    if "aim" in keys:       # the start velocity turned by this many degrees in the orbit's plane (Rodrigues)
        n = unit((x[1] * v[2] - x[2] * v[1], x[2] * v[0] - x[0] * v[2], x[0] * v[1] - x[1] * v[0]))
        c, sn = math.cos(math.radians(float(keys["aim"]))), math.sin(math.radians(float(keys["aim"])))
        cross = (n[1] * v[2] - n[2] * v[1], n[2] * v[0] - n[0] * v[2], n[0] * v[1] - n[1] * v[0])
        dot = sum(a * b for a, b in zip(n, v))
        v = [v[i] * c + cross[i] * sn + n[i] * dot * (1 - c) for i in range(3)]
    lead = float(keys.get("lead", 0))
    if lead:
        x, v = run_back(g, x, v, lead)
    mA, mB = g[0]["potential"]["mass"], g[1]["potential"]["mass"]
    for k, (share, spin) in enumerate(((-mB / (mA + mB), "retrograde"), (mA / (mA + mB), "prograde"))):
        g[k]["position"] = [round(share * c, 4) for c in x]
        g[k]["velocity"] = [round(share * c, 5) for c in v]
        g[k]["spin"] = spin
        i, p = sillage_disk(momenta[k], spin)
        g[k]["inclination"], g[k]["positionAngle"] = round(i, 5), round(p, 5)

    present = paper["present"] + lead
    nuclei = frame["nuclei"]
    origin = [(mA * nuclei["ngc2207"][k] + mB * nuclei["ic2163"][k]) / (mA + mB) for k in range(2)]
    look = dict(elevation=90, azimuth=0, roll=frame["northRightOfVerticalDeg"],
                kpcPerWidth=frame["kpcAcross"], origin=[round(c, 4) for c in origin])
    orbit = (x[1] * v[2] - x[2] * v[1], x[2] * v[0] - x[0] * v[2], x[0] * v[1] - x[1] * v[0])
    view = dict(
        model=model, cite=paper["cite"], picture=frame["picture"],
        axes="x west, y north, z towards Earth",
        megayears=present, passageMyr=paper["passage"] + lead, leadMyr=lead, view=look,
        ic=keys.get("ic", "table"), halo=halo,
        momenta={g[k]["name"]: [round(c, 4) for c in unit(momenta[k])] for k in range(2)},
        orbitMomentum=[round(c, 4) for c in unit(orbit)],
        nearSidePADeg={g[k]["name"]: round(near_side(momenta[k])[0], 1) for k in range(2)},
        inclinationDeg={g[k]["name"]: round(near_side(momenta[k])[1], 1) for k in range(2)},
        rotationKms={g[k]["name"]: {str(r): round(speed(g[k], r)) for r in (3, 5, 10, 20)} for k in range(2)},
    )
    if keys:
        view["keys"] = dict(keys)
    return scene, view, earth_flight(look, present, frame["height"] / frame["width"])


def earth_flight(view, myr, aspect, fov=0.02):
    """The flight that holds the picture's frame: the eye far down the line of sight, since the
    picture is seen from 35 Mpc, with the picture's up as the camera's own, as a camera that
    looks straight down needs (docs/notes/flights.md)."""
    e, a, r = (math.radians(view[k]) for k in ("elevation", "azimuth", "roll"))
    towards = (math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))
    right = (math.cos(a), math.sin(a), 0.0)
    down = (math.sin(a) * math.sin(e), -math.cos(a) * math.sin(e), -math.cos(e))
    k = view["kpcPerWidth"]
    cx, cy = 0.5 - view["origin"][0], 0.5 * aspect - view["origin"][1]
    sx, sy = k * (math.cos(r) * cx + math.sin(r) * cy), k * (-math.sin(r) * cx + math.cos(r) * cy)
    aim = [sx * right[i] + sy * down[i] for i in range(3)]
    distance = k * aspect / 2 / math.tan(fov / 2)
    key = dict(at=0, myr=myr, eye=[round(aim[i] + distance * towards[i], 3) for i in range(3)],
               aim=[round(c, 3) for c in aim], fov=fov, roll=round(r, 5),
               up=[round(-math.sin(r) * right[i] - math.cos(r) * down[i], 6) for i in range(3)])
    return dict(version=1, keys=[key, dict(key, at=1)])


def main(argv):
    if len(argv) < 2 or argv[1] not in ("struck", "poitras"):
        sys.exit(__doc__)
    out, model, template, keys = argv[0], argv[1], None, {}
    rest = argv[2:]
    while rest:
        word = rest.pop(0)
        if word == "--template":
            template = rest.pop(0)
        else:
            name, _, value = word.partition("=")
            keys[name] = value
    scene, view, flight = build(model, keys, template)
    os.makedirs(os.path.join(out, "flights"), exist_ok=True)
    for name, body in (("scene.json", scene), ("view.json", view), ("flights/earth.flight.json", flight)):
        with open(os.path.join(out, name), "w") as f:
            json.dump(body, f, indent=2, sort_keys=True)
            f.write("\n")
    print(json.dumps({k: view[k] for k in ("megayears", "momenta", "orbitMomentum", "nearSidePADeg", "inclinationDeg", "rotationKms", "halo")}))


if __name__ == "__main__":
    main(sys.argv[1:])
