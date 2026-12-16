#!/usr/bin/env python3
"""wholesky.py: the whole sky from a place inside a Sillage galaxy, drawn as Gaia's maps are (#588).

  wholesky.py draw SCENE --myr T --galaxy G --radius R --azimuth DEG --look LOOK --out SKY.png
                         [--height KPC] [--face PX] [--width PX] [--exposure STOPS] [--inside JSON] [--take FILE]
  wholesky.py ring SCENE --myr T --galaxy G --radius R --look LOOK --out RING.png
  wholesky.py stitch SKY.png                     the faces of a sky drawn before, stitched again
  wholesky.py seams SKY.png                      how far the faces disagree where they overlap
  wholesky.py figures OUT.json SKY.png...        sky.py's figures and score, the gap split by cause (CAUSES)
  wholesky.py sheet [--crop] OUT.jpg SKY.png...  the references and the skies one above the other
  wholesky.py dark OUT.jpg SKY.png...            the dark clouds sky.py finds on each sky

`draw` stands an eye in galaxy G of the scene's take at moment T, R kiloparsecs from its centre in its
plane at azimuth DEG (degrees in the disk's own axes, those `sillage-render flight` prints) and HEIGHT
above it (0.02, the Sun's 20 pc), and has the renderer draw six square views from there, the faces of a
cube, as one flight with time frozen (`export --flight --flight-keys`, under the GPU lock). Nothing in the
renderer changes: each face is a frame a flight would draw. The faces are then stitched off the engine
into the projection of Gaia's maps: equirectangular in the galaxy's own coordinates, its centre in the
middle, longitude growing to the left, north up. North is the side the disk turns clockwise from, as the
Milky Way does from its north pole, so a star of the disk ahead of the eye on its orbit is at l = 90.

The faces are drawn a little wider than 90 degrees (`MARGIN`), so that each pixel of the sky is read
from the face it falls nearest the middle of, away from the edges where the bloom lacks the light of
the next face; `seams` measures how well two faces agree where both see the sky.

The flight is drawn with the film's inside settings (`INSIDE`, from the NGC 2207 film's flight) but
with the automatic exposure off and one subframe: the automatic exposure would trim each face by
itself, and the sky must be one exposure. `--exposure` trims all six alike, in stops.

`ring` draws the disk face-on and prints, round the circle of radius R, its light by azimuth with the
densest and faintest places: where an arm crosses the circle and where the eye stands between two.

Writes SKY.png (sRGB, 8 bits, `--width` x half of it), SKY.json (the place, the frame, the seams),
and keeps the faces and the flight in SKY-faces/. Measure it with `sky.py measure SKY.png`.

  P="uv run --with numpy --with scipy --with pillow"
  $P references/milky-way/tools/wholesky.py draw ~/claude-workspace/ngc2207/c562/G8M --myr 400.75 \
      --galaxy 0 --radius 10 --azimuth 285 --look references/milky-way/inside/visible.look.json --out sky.png
"""
import argparse
import json
import math
import os
import re
import subprocess
import sys

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
RENDER = os.environ.get("SILLAGE_RENDER", os.path.join(REPO, ".build", "dev", "sillage-render"))
LOCK = os.path.join(REPO, "scripts", "gpu-lock.sh")

MARGIN = 1.1                  # tan of a face's half field: 2 atan(1.1) = 95.5 degrees
FOV = 2 * math.atan(MARGIN)
FAR = 1000.0                  # kpc to the aim point: the eye is anchored on the disk, the aim fixed in the world
# The NGC 2207 film's inside block (references/ngc2207/flights/film.flight.json), the automatic exposure
# off and no motion blur: the six faces are one exposure of one frozen moment.
INSIDE = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 24, "subframes": 1, "exposure": 0}
# The cube's faces, in the world's axes: the direction each looks along and its up.
FACES = [("+x", (1, 0, 0), (0, 0, 1)), ("-x", (-1, 0, 0), (0, 0, 1)),
         ("+y", (0, 1, 0), (0, 0, 1)), ("-y", (0, -1, 0), (0, 0, 1)),
         ("+z", (0, 0, 1), (0, 1, 0)), ("-z", (0, 0, -1), (0, 1, 0))]


# ---------------------------------------------------------------- the take

def disk_frame(scene, myr, galaxy, take=None):
    """Galaxy G's centre and disk axes at T, as `sillage-render flight` prints them (to 0.01)."""
    cmd = [RENDER, "flight", scene, "--at", f"{myr}"] + (["--take", take] if take else [])
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"flight: {out.stderr.strip() or out.stdout.strip()}")
    vec = r"\[([-\d.]+), ([-\d.]+), ([-\d.]+)\]"
    pat = re.compile(rf"galaxy {galaxy}\s+centre {vec}\s+disk x {vec} y {vec} spin {vec}")
    m = pat.search(out.stdout)
    if not m:
        sys.exit(f"flight printed no galaxy {galaxy}:\n{out.stdout}")
    v = [float(x) for x in m.groups()]
    c, x, y, s = (np.array(v[i:i + 3]) for i in range(0, 12, 3))
    # the printed axes are rounded: make them orthonormal again, the spin kept
    s = s / np.linalg.norm(s)
    x = x - (x @ s) * s
    x /= np.linalg.norm(x)
    y = y - (y @ s) * s - (y @ x) * x
    y /= np.linalg.norm(y)
    return c, x, y, s


def galactic_frame(x, y, s, azimuth):
    """The sky's axes at the eye: X towards the centre in the plane, Z north (against the spin, so that the
    disk turns clockwise seen from it, as the Milky Way does), Y = Z x X, the way the disk turns (l = 90)."""
    a = math.radians(azimuth)
    out = math.cos(a) * x + math.sin(a) * y
    X = -out / np.linalg.norm(out)
    Z = -s
    Y = np.cross(Z, X)
    return X, Y / np.linalg.norm(Y), Z


# ---------------------------------------------------------------- the camera

def camera(forward, up):
    f = np.asarray(forward, float)
    f = f / np.linalg.norm(f)
    u = np.asarray(up, float)
    u = u - (u @ f) * f
    u /= np.linalg.norm(u)
    r = np.cross(f, u)          # the renderer's right: forward x up (checked by `seams`)
    return f, u, r


def project(d, face, n):
    """Directions d (..., 3) in the world -> (row, col) on a face n pixels square, and the depth along it."""
    f, u, r = camera(face[1], face[2])
    t = math.tan(FOV / 2)
    z = d @ f
    with np.errstate(divide="ignore", invalid="ignore"):
        x = (d @ r) / z / t
        y = (d @ u) / z / t
    col = (x + 1) / 2 * n - 0.5
    row = (1 - y) / 2 * n - 0.5
    return row, col, z


def bilinear(img, row, col):
    n = img.shape[0]
    row = np.clip(row, 0, n - 1.001)
    col = np.clip(col, 0, n - 1.001)
    r0 = np.floor(row).astype(int)
    c0 = np.floor(col).astype(int)
    fr = (row - r0)[..., None]
    fc = (col - c0)[..., None]
    return (img[r0, c0] * (1 - fr) * (1 - fc) + img[r0 + 1, c0] * fr * (1 - fc)
            + img[r0, c0 + 1] * (1 - fr) * fc + img[r0 + 1, c0 + 1] * fr * fc)


def srgb_to_linear(v):
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4).astype(np.float32)


def linear_to_srgb(v):
    v = np.clip(v, 0, 1)
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - 0.055)


def read_face(path):
    a = np.asarray(Image.open(path).convert("RGB"), dtype=np.uint8)
    lut = srgb_to_linear(np.arange(256) / 255.0)
    return lut[a]


# ---------------------------------------------------------------- stitching

def stitch(faces, frame, width, ss=2):
    """Six faces (linear light, in FACES order) -> an equirectangular sky width x width/2 in the galactic
    frame (X, Y, Z as world vectors), each pixel the mean of ss x ss directions in linear light."""
    X, Y, Z = (np.asarray(v, float) for v in frame)
    height = width // 2
    n = faces[0].shape[0]
    out = np.zeros((height, width, 3), np.float32)
    axes = np.array([f[1] for f in FACES], float)
    block = max(1, 400_000 // (width * ss * ss))
    for j0 in range(0, height, block):
        j1 = min(height, j0 + block)
        acc = np.zeros((j1 - j0, width, 3), np.float32)
        for sj in range(ss):
            for si in range(ss):
                jj = np.arange(j0, j1)[:, None] + (sj + 0.5) / ss
                ii = np.arange(width)[None, :] + (si + 0.5) / ss
                b, l = np.broadcast_arrays(np.radians(90.0 - jj * 180.0 / height), np.radians(180.0 - ii * 360.0 / width))
                cb = np.cos(b)
                d = ((cb * np.cos(l))[..., None] * X + (cb * np.sin(l))[..., None] * Y + np.sin(b)[..., None] * Z)
                which = np.argmax(d @ axes.T, axis=-1)
                for k, face in enumerate(FACES):
                    m = which == k
                    if not m.any():
                        continue
                    row, col, _ = project(d[m], face, n)
                    acc[m] += bilinear(faces[k], row, col)
        out[j0:j1] = acc / (ss * ss)
    return out


def seams(faces):
    """For each pair of neighbouring faces, the light both see in the strip their margins share, compared:
    the median relative difference of the two readings (each face smoothed over n / 600 pixels) over the
    brighter half of the strip, and the same for the faces flipped left to right (a renderer whose right
    is up x forward), which must be far worse."""
    from scipy import ndimage
    n = faces[0].shape[0]
    # each face blurred over a few pixels, so that a point star read off two pixel grids reads alike
    faces = [np.stack([ndimage.gaussian_filter(f[..., c], n / 600) for c in range(3)], 2) for f in faces]
    rng = np.random.default_rng(0)
    rows = {}
    for flip in (False, True):
        diffs = []
        for a in range(6):
            for b in range(a + 1, 6):
                fa, fb = np.array(FACES[a][1]), np.array(FACES[b][1])
                if abs(fa @ fb) > 0.5:
                    continue
                # directions within the margins of both: 45 to 47.7 degrees from each axis
                d = rng.normal(size=(200_000, 3))
                d /= np.linalg.norm(d, axis=1)[:, None]
                za, zb = d @ fa, d @ fb
                keep = (za > 0) & (zb > 0)
                d = d[keep]
                ra, ca, _ = project(d, FACES[a], n)
                rb, cb, _ = project(d, FACES[b], n)
                ok = (ra > 1) & (ra < n - 2) & (ca > 1) & (ca < n - 2) & (rb > 1) & (rb < n - 2) & (cb > 1) & (cb < n - 2)
                if flip:
                    ca, cb = n - 1 - ca, n - 1 - cb
                A = bilinear(faces[a], ra[ok], ca[ok]).sum(1)
                B = bilinear(faces[b], rb[ok], cb[ok]).sum(1)
                lit = (A + B) > np.percentile(A + B, 50)
                diffs.append(float(np.median(np.abs(A[lit] - B[lit]) / (A[lit] + B[lit] + 1e-9) * 2)))
        rows["flipped" if flip else "as drawn"] = round(float(np.median(diffs)), 3)
    return rows


# ---------------------------------------------------------------- drawing

def flight_file(path, eye_offset, galaxy, eye_world, myr, exposure, inside, faces=FACES):
    keys = []
    for i, (name, fwd, up) in enumerate(faces):
        aim = (np.asarray(eye_world) + FAR * np.asarray(fwd, float)).round(4).tolist()
        keys.append({"at": i, "myr": myr, "eye": {"galaxy": galaxy, "offset": [round(v, 4) for v in eye_offset], "disk": True},
                     "aim": aim, "up": list(map(float, up)), "fov": round(FOV, 6), "exposure": exposure})
    json.dump({"version": 1, "near": 0.001, "inside": inside, "keys": keys}, open(path, "w"), indent=1)


def run_export(scene, look, flight, keys_dir, size, label, take=None):
    cmd = [LOCK, "run", label, RENDER, "export", scene, "--look", look, "--flight", flight,
           "--flight-keys", keys_dir, "--width", str(size), "--height", str(size)]
    if take:
        cmd += ["--take", take]
    print(" ".join(cmd), flush=True)
    out = subprocess.run(cmd, capture_output=True, text=True)
    sys.stdout.write("".join(l + "\n" for l in out.stdout.splitlines() if not l.startswith("frame")))
    if out.returncode != 0:
        sys.exit(f"export failed ({out.returncode}): {out.stderr.strip()}")


def faces_in(keys_dir):
    names = sorted(p for p in os.listdir(keys_dir) if p.startswith("key-") and p.endswith(".png"))
    if len(names) != 6:
        sys.exit(f"{keys_dir}: {len(names)} faces, not 6")
    return [read_face(os.path.join(keys_dir, p)) for p in names]


def write_sky(path, rgb):
    Image.fromarray((linear_to_srgb(rgb) * 255 + 0.5).astype(np.uint8)).save(path)


def portable(path):
    """A path as it reads on any checkout: inside the repository, relative to it; under the home, from ~."""
    full = os.path.abspath(os.path.expanduser(path))
    if full.startswith(REPO + os.sep):
        return os.path.relpath(full, REPO)
    home = os.path.expanduser("~")
    return "~" + full[len(home):] if full.startswith(home + os.sep) else full


def draw(a):
    scene = os.path.expanduser(a.scene)
    c, x, y, s = disk_frame(scene, a.myr, a.galaxy, a.take)
    az = math.radians(a.azimuth)
    offset = [a.radius * math.cos(az), a.radius * math.sin(az), a.height]
    eye = c + offset[0] * x + offset[1] * y + offset[2] * s
    frame = galactic_frame(x, y, s, a.azimuth)
    base = os.path.splitext(a.out)[0]
    fdir = base + "-faces"
    os.makedirs(fdir, exist_ok=True)
    for p in os.listdir(fdir):
        if p.startswith("key-"):
            os.remove(os.path.join(fdir, p))
    inside = dict(INSIDE, **(json.loads(a.inside) if a.inside else {}))
    flight = os.path.join(fdir, "sky.flight.json")
    flight_file(flight, offset, a.galaxy, eye, a.myr, a.exposure, inside)
    run_export(scene, a.look, flight, fdir, a.face, f"588 whole sky {os.path.basename(base)}", a.take)
    faces = faces_in(fdir)
    sky = stitch(faces, frame, a.width)
    write_sky(a.out, sky)
    place = {"label": a.label or os.path.basename(base), "what": a.what, "scene": portable(a.scene),
             "take": a.take and portable(a.take), "myr": a.myr, "galaxy": a.galaxy, "radius_kpc": a.radius,
             "azimuth_deg": a.azimuth, "height_kpc": a.height, "look": portable(a.look), "exposure": a.exposure,
             "face_px": a.face, "width_px": a.width, "inside": inside,
             "disk": {"centre": c.round(3).tolist(), "x": x.round(4).tolist(), "y": y.round(4).tolist(), "spin": s.round(4).tolist()},
             "eye_world": eye.round(3).tolist(),
             "frame": {"towards_centre": frame[0].round(10).tolist(), "l90": frame[1].round(10).tolist(), "north": frame[2].round(10).tolist()},
             "seams": seams(faces)}
    json.dump(place, open(base + ".json", "w"), indent=1)
    print(f"sky        {a.out}  ({a.width} x {a.width // 2}), seams {place['seams']}")


def restitch(a):
    base = os.path.splitext(a.sky)[0]
    place = json.load(open(base + ".json"))
    fr = place["frame"]
    frame = (np.array(fr["towards_centre"]), np.array(fr["l90"]), np.array(fr["north"]))
    faces = faces_in(base + "-faces")
    write_sky(a.sky, stitch(faces, frame, a.width or place["width_px"]))
    print(a.sky)


def check_seams(a):
    base = os.path.splitext(a.sky)[0]
    print(json.dumps(seams(faces_in(base + "-faces"))))


def ring(a):
    """The disk face-on from 3 R above its centre, and its light round the circle of radius R."""
    scene = os.path.expanduser(a.scene)
    c, x, y, s = disk_frame(scene, a.myr, a.galaxy, a.take)
    dist = 3.0 * a.radius
    fov = 2 * math.atan(1.6 * a.radius / dist)
    base = os.path.splitext(a.out)[0]
    fdir = base + "-faces"
    os.makedirs(fdir, exist_ok=True)
    flight = os.path.join(fdir, "ring.flight.json")
    keys = [{"at": i, "myr": a.myr, "eye": {"galaxy": a.galaxy, "offset": [0, 0, dist], "disk": True},
             "aim": {"galaxy": a.galaxy}, "up": x.round(4).tolist(), "fov": round(fov, 6)} for i in (0, 1)]
    json.dump({"version": 1, "inside": {"exposure": 0, "subframes": 1}, "keys": keys}, open(flight, "w"), indent=1)
    for p in os.listdir(fdir):
        if p.startswith("key-"):
            os.remove(os.path.join(fdir, p))
    run_export(scene, a.look, flight, fdir, a.face, "588 ring", a.take)
    img = read_face(os.path.join(fdir, sorted(p for p in os.listdir(fdir) if p.startswith("key-"))[0]))
    n = img.shape[0]
    t = math.tan(fov / 2)
    f, u, r = camera(-s, x)

    def to_px(P):
        d = P - (c + dist * s)
        z = d @ f
        return (1 - (d @ u) / z / t) / 2 * n - 0.5, ((d @ r) / z / t + 1) / 2 * n - 0.5

    th = np.radians(np.arange(0, 360, 1.0))
    prof = np.zeros(len(th))
    for dr in np.linspace(-0.6, 0.6, 7):
        P = c + (a.radius + dr) * (np.cos(th)[:, None] * x + np.sin(th)[:, None] * y)
        rr, cc = to_px(P)
        prof += bilinear(img, rr, cc) @ np.array([0.2126, 0.7152, 0.0722])
    k = np.exp(-0.5 * (np.arange(-15, 16) / 5.0) ** 2)
    sm = np.convolve(np.r_[prof[-15:], prof, prof[:15]], k / k.sum(), mode="same")[15:-15]
    hi, lo = int(np.argmax(sm)), int(np.argmin(sm))
    # the picture, the circle and the two places marked
    from PIL import ImageDraw
    im = Image.fromarray((linear_to_srgb(img) * 255).astype(np.uint8))
    dr_ = ImageDraw.Draw(im)
    P = c + a.radius * (np.cos(th)[:, None] * x + np.sin(th)[:, None] * y)
    rr, cc = to_px(P)
    dr_.line(list(zip(cc, rr)) + [(cc[0], rr[0])], fill=(90, 160, 255), width=2)
    for i, col in ((hi, (255, 200, 60)), (lo, (120, 255, 160))):
        dr_.ellipse([cc[i] - 12, rr[i] - 12, cc[i] + 12, rr[i] + 12], outline=col, width=4)
    im.save(a.out)
    out = {"radius_kpc": a.radius, "azimuth_deg": th.round(0).tolist(), "light": (sm / sm.mean()).round(3).tolist(),
           "densest_deg": hi, "faintest_deg": lo, "contrast": round(float(sm[hi] / sm[lo]), 2)}
    json.dump(out, open(base + ".json", "w"))
    print(f"ring       {a.out}: densest at {hi} deg ({sm[hi] / sm.mean():.2f} of the mean), faintest at {lo} deg "
          f"({sm[lo] / sm.mean():.2f}); light by 30 deg: " + " ".join(f"{d}:{sm[d] / sm.mean():.2f}" for d in range(0, 360, 30)))


# ---------------------------------------------------------------- beside the references

def _sky_module():
    import importlib.util
    spec = importlib.util.spec_from_file_location("sky", os.path.join(HERE, "sky.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


REFERENCES = (("Gaia_EDR3_flux_cartesian_4k.png", "Gaia EDR3, the colour of the sky (ESA)",
               "ESA/Gaia/DPAC, acknowledgement A. Moitinho, CC BY-SA 3.0 IGO"),
              ("eso0932a.jpg", "The Milky Way panorama, a photograph (ESO)", "ESO/S. Brunier, CC BY 4.0"),
              ("gaia-linear.png", "Gaia DR3's counts drawn in linear light (#587, tools/catalogue.py)",
               "data: ESA/Gaia/DPAC; Yale Bright Star Catalogue"))


# What each figure's gap is the work of: the ticket of #577 or #578 whose change should move it.
CAUSES = {
    "dust (#577)": ("band_width_inner", "centre_contrast", "dark_share", "dark_depth", "dark_size", "dark_largest",
                    "dark_slope", "cluster_glow_1", "cluster_glow_4", "cluster_red_1"),
    "young groups (#589)": ("cluster_blue_1", "cluster_blue_4", "blue_over_glow"),
    "brightness (#590)": ("star_span", "top100_share", "point_share"),
    "colour (#590)": ("colour_plane", "colour_gradient", "colour_centre", "colour_spread", "colour_bright",
                      "colour_variety"),
    "place and exposure": ("band_width_outer", "plane_to_pole", "band_level", "pole_level"),
}


def gaps(zs):
    """Per cause, its share of the summed distance (sum of |z|) and the score once its figures are closed."""
    total = sum(abs(v) for v in zs.values()) or 1.0
    out = {}
    for cause, names in CAUSES.items():
        left = np.array([abs(v) if k not in names else 0.0 for k, v in zs.items()])
        out[cause] = {"share": round(sum(abs(zs[k]) for k in names if k in zs) / total, 3),
                      "score_closed": round(float(np.mean(left ** 4) ** 0.25), 2) if len(left) else 0.0}
    return out


def figures(a):
    """Every sky's figures (sky.py) and score against the references, with the gap split by cause, into one JSON."""
    sky = _sky_module()
    tg = sky.targets_file()
    rows = {}
    for path in a.skies:
        f = sky.measure(path)
        sc, zs, _ = sky.score(f, tg)
        rows[os.path.basename(path)] = {"score": round(sc, 2), "figures": {k: (round(v, 3) if v is not None else None)
                                        for k, v in sky.clean(f).items()},
                                        "z": {k: round(v, 2) for k, v in zs.items()}, "causes": gaps(zs)}
        print(f"{os.path.basename(path):34} score {sc:5.2f}   " +
              "  ".join(f"{k} {zs[k]:+.1f}" for k in sorted(zs, key=lambda k: -abs(zs[k]))[:4]), flush=True)
    refs = {k: {r: v for r, v in t["references"].items()} for k, t in tg["figures"].items()}
    json.dump({"targets": refs, "tolerance": {k: t["tolerance"] for k, t in tg["figures"].items()},
               "causes": {k: list(v) for k, v in CAUSES.items()}, "skies": rows}, open(a.json, "w"), indent=1)
    print(a.json)


def sheet(a):
    """The references and the skies one above the other, same projection, each with its credit or its place;
    with --crop, the band's centre (|l| < 60, |b| < 20) at full size instead."""
    from PIL import ImageDraw, ImageFont
    sky = _sky_module()

    def font(size):
        for p in ("/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Helvetica.ttc",
                  "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
        return ImageFont.load_default()

    def tile(path, title, sub):
        im = Image.open(path).convert("RGB")
        if a.crop:
            w, h = im.size
            im = im.crop((int(w * 120 / 360), int(h * 70 / 180), int(w * 240 / 360), int(h * 110 / 180)))
        im = im.resize((a.width, int(im.height * a.width / im.width)), Image.Resampling.LANCZOS)
        out = Image.new("RGB", (im.width, im.height + 74), (12, 12, 14))
        out.paste(im, (0, 74))
        d = ImageDraw.Draw(out)
        d.text((12, 8), title, fill=(235, 235, 235), font=font(26))
        d.text((12, 42), sub, fill=(160, 160, 160), font=font(20))
        return out

    tiles = [tile(os.path.join(sky.PICTURES, f), t, "Credit: " + c) for f, t, c in REFERENCES
             if os.path.exists(os.path.join(sky.PICTURES, f))]
    for path in a.skies:
        base = os.path.splitext(path)[0]
        place = json.load(open(base + ".json")) if os.path.exists(base + ".json") else {}
        label = place.get("label", os.path.basename(base))
        sub = (f"Sillage: {place.get('what', '')}  {place.get('radius_kpc', '')} kpc from the centre, azimuth "
               f"{place.get('azimuth_deg', '')} deg, {place.get('myr', '')} Myr; look {os.path.basename(place.get('look', ''))}"
               if place else "Sillage")
        tiles.append(tile(path, label, sub))
    w = max(t.width for t in tiles)
    out = Image.new("RGB", (w, sum(t.height for t in tiles)), (12, 12, 14))
    y = 0
    for t in tiles:
        out.paste(t, (0, y))
        y += t.height
    out.save(a.out, quality=90)
    print(a.out, out.size)


def dark(a):
    """Each sky's band (|b| < 25) with the dark clouds sky.py finds outlined, as sheet.py dark draws the references."""
    sky = _sky_module()
    rows = slice(int((90 - 25) / sky.STEP), int((90 + 25) / sky.STEP))
    out = []
    for path in a.skies:
        f = sky.measure(path, extra=True)
        mp = f["_maps"]
        Y = mp["Y"][rows]
        rgb = np.repeat(sky.linear_to_srgb(Y / np.percentile(Y, 99.7))[..., None], 3, axis=2)
        d = mp["dark"][rows]
        edge = d & ~(np.roll(d, 1, 0) & np.roll(d, -1, 0) & np.roll(d, 1, 1) & np.roll(d, -1, 1))
        rgb[d] = rgb[d] * 0.55 + np.array([0.0, 0.25, 0.45]) * 0.45
        rgb[edge] = [1.0, 0.75, 0.1]
        band = mp["band"][rows]
        rgb[band & ~(np.roll(band, 1, 0) & np.roll(band, -1, 0))] = [0.9, 0.2, 0.2]
        im = Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).resize((a.width, a.width * 50 // 360))
        from PIL import ImageDraw
        dr = ImageDraw.Draw(im)
        dr.text((10, 6), f"{os.path.basename(path)}: dark share {f['dark_share']:.2f}, depth {f['dark_depth']:.2f}, "
                         f"median cloud 10^{f['dark_size']:.1f} sq deg", fill=(255, 255, 255))
        out.append(im)
    sheet_im = Image.new("RGB", (a.width, sum(i.height for i in out)))
    y = 0
    for i in out:
        sheet_im.paste(i, (0, y))
        y += i.height
    sheet_im.save(a.out, quality=90)
    print(a.out)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("draw", "ring"):
        d = sub.add_parser(name)
        d.add_argument("scene")
        d.add_argument("--myr", type=float, required=True)
        d.add_argument("--galaxy", type=int, default=0)
        d.add_argument("--radius", type=float, required=True, help="kpc from the disk's centre, in its plane")
        d.add_argument("--look", required=True)
        d.add_argument("--out", required=True)
        d.add_argument("--take", help="another take than the scene's")
        if name == "draw":
            d.add_argument("--azimuth", type=float, required=True, help="degrees, in the disk's axes from its x")
            d.add_argument("--height", type=float, default=0.02, help="kpc above the plane, along the spin")
            d.add_argument("--face", type=int, default=2160, help="pixels of a face")
            d.add_argument("--width", type=int, default=4000, help="pixels of the sky's width")
            d.add_argument("--exposure", type=float, default=0.0, help="stops, on all six faces")
            d.add_argument("--inside", help="JSON fields over the flight's inside block")
            d.add_argument("--label", help="the sky's title on the sheets")
            d.add_argument("--what", default="", help="where the eye stands, in words, for the sheets")
        else:
            d.add_argument("--face", type=int, default=1600)
    for name in ("stitch", "seams"):
        d = sub.add_parser(name)
        d.add_argument("sky")
        if name == "stitch":
            d.add_argument("--width", type=int)
    d = sub.add_parser("figures")
    d.add_argument("json")
    d.add_argument("skies", nargs="+")
    d = sub.add_parser("sheet")
    d.add_argument("out")
    d.add_argument("skies", nargs="+")
    d.add_argument("--crop", action="store_true")
    d.add_argument("--width", type=int, default=2400)
    d = sub.add_parser("dark")
    d.add_argument("out")
    d.add_argument("skies", nargs="+")
    d.add_argument("--width", type=int, default=2400)
    a = p.parse_args()
    {"dark": dark, "draw": draw, "ring": ring, "stitch": restitch, "seams": check_seams, "figures": figures,
     "sheet": sheet}[a.cmd](a)


if __name__ == "__main__":
    main()
