"""flights.py <scene folder> [places.json]: the Antennae film's one continuous flight (#528, #544, #545),
<scene>/flights/film.flight.json. The approach and both passages, time slow round each and fast between;
time easing into a freeze on the Kitt Peak picture's view (held); from the same eye an optical zoom onto
Hubble's framing (held), the sky thinning as a longer lens sees it; a dive along the line of sight that
widens the lens; the walk inside flown as a pilot would (pilot.py), time frozen: down onto NGC 4039's
edge, along its plane past its core, through the disk into the blue overlap region, by NGC 4038's core,
into a red region, out in a climbing turn that comes back over the pair; a stop; then time runs again
through the merger to the settled remnant while the camera backs away slowly to the end, its up carried,
never rolled. The places come from places.py at the freeze. Keys eased through (`"ease": "through"`).
Prints the holds for compose.py."""
import json, math, os, subprocess, sys
import numpy as np

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import pilot
from clock import clock

scene = sys.argv[1]
ref = os.path.join(here, "..")
film = os.path.join(here, "../../../scripts/picture-film.py")
STEP = 1 / 6


def key(match, aspect, fit):
    return json.loads(subprocess.check_output(
        ["python3", film, "key", match, "--aspect", aspect, "--fit", fit]))


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


def r4(v):
    return [round(float(x), 4) for x in v]


W = key(f"{ref}/match-kp.json", "1420x799", "width")       # the Kitt Peak picture, cut to the frame's shape
T = W["myr"]
H = key(f"{ref}/match-hubble.json", "3915x3885", "height")  # Hubble's own view at the same moment
eye_w, eye_h = np.array(W["eye"]), np.array(H["eye"])

passages = [p["myr"] for p in clock(scene)["pericentres"]]
P1, P2 = passages[0], passages[1]
places = json.load(open(sys.argv[2])) if len(sys.argv) > 2 else json.loads(
    subprocess.check_output(["python3", f"{here}/places.py", scene, str(T)]))
C0, C1 = (np.array(c) for c in places["cores"])
B, R1 = np.array(places["blue"]["at"]), np.array(places["red"]["at"])
mid = (C0 + C1) / 2
t = unit(eye_h - np.array(H["aim"]))                          # Hubble's line of sight, towards the eye
# NGC 4039's disk: its spin towards the eye, the way in its plane to NGC 4038, the one across
z = unit(places["planes"][1]["normal"]); z = z if z @ t > 0 else -z
x = unit((C0 - C1) - ((C0 - C1) @ z) * z); y = np.cross(z, x)
axes = np.stack([x, y, z])
inframe = lambda p: axes @ (np.asarray(p, float) - C1)
b, c0, r1, m = inframe(B), inframe(C0), inframe(R1), inframe(mid)

# 1. the approach, the first passage, the tails growing, the return and the second, time slow round each
O = np.zeros(3)                       # the pair's centre of mass stays near the origin
d0 = np.array([math.cos(math.radians(55)), 0.0, math.sin(math.radians(55))])
w = unit(eye_w - np.array(W["aim"]))


def slerp(a, b, s):
    o = math.acos(max(-1.0, min(1.0, float(a @ b))))
    return a if o < 1e-6 else (math.sin((1 - s) * o) * a + math.sin(s * o) * b) / math.sin(o)


wide_hold, hubble_hold = (32.0, 10.0), (60.0, 8.0)
keys = [
    {"at": 0, "myr": 160, "eye": r4(O + 110 * d0), "aim": r4(O), "fov": 0.6, "roll": 0, "exposure": 0},
    {"at": 8, "myr": round(P1 + 11, 2), "eye": r4(O + 100 * slerp(d0, w, 0.3)), "aim": r4(O), "fov": 0.55},
    {"at": 14, "myr": round(P1 + 90, 2), "eye": r4(O + 130 * slerp(d0, w, 0.55)), "aim": r4(O), "fov": 0.5},
    {"at": 20, "myr": round(P2 - 60, 2), "eye": r4(O + 200 * slerp(d0, w, 0.8)), "aim": r4(O), "fov": 0.4,
     "roll": round(0.5 * W["roll"], 4)},
    {"at": 25, "myr": round(min(P2 + 8, T - 12), 2), "eye": r4(0.55 * np.array(W["aim"]) + 0.45 * eye_w), "aim": W["aim"], "fov": 0.3,
     "roll": round(0.8 * W["roll"], 4)},
    {"at": 29, "myr": round(T - 5, 2)},
    # 2. the freeze on the Kitt Peak picture's view
    dict({"at": wide_hold[0], "myr": T}, **{k: W[k] for k in ("eye", "aim", "fov", "roll")}),
    dict({"at": sum(wide_hold), "myr": T}, **{k: W[k] for k in ("eye", "aim", "fov", "roll")}),
    dict({"at": hubble_hold[0], "myr": T, "exposure": -2.5}, **{k: H[k] for k in ("eye", "aim", "fov", "roll")}),
    dict({"at": sum(hubble_hold), "myr": T, "exposure": -2.5}, **{k: H[k] for k in ("eye", "aim", "fov", "roll")}),
]


# 3. from the Kitt Peak view round the pair to Hubble's, time frozen: the eye swings on a sphere from one
# direction to the other (azimuth and elevation eased together, the shorter way), its distance and lens
# going from the one framing to the other, the aim sliding between the two centres, the up carried and
# turned onto Hubble's by the end.
def direction(eye, aim):
    d = unit(np.asarray(eye, float) - np.asarray(aim, float))
    return math.atan2(d[0], -d[1]), math.asin(max(-1.0, min(1.0, d[2]))), float(np.linalg.norm(np.asarray(eye) - np.asarray(aim)))


aw, ew, rw = direction(W["eye"], W["aim"])
ah, eh, rh = direction(H["eye"], H["aim"])
swung = (ah - aw + math.pi) % (2 * math.pi) - math.pi
f_w, f_h = unit(np.array(W["aim"]) - eye_w), unit(np.array(H["aim"]) - eye_h)
up_w, up_h = pilot.up_of(f_w, W["roll"]), pilot.up_of(f_h, H["roll"])
lt_w, lt_h = math.log(math.tan(W["fov"] / 2)), math.log(math.tan(H["fov"] / 2))
swing, up, before, last = [], up_w, f_w, 0.0
n = int(round((hubble_hold[0] - sum(wide_hold)) / STEP))
for i in range(1, n):
    u = i / n
    e = u * u * (3 - 2 * u)
    a, el = aw + swung * e, ew + (eh - ew) * e
    aim = np.array(W["aim"]) + (np.array(H["aim"]) - np.array(W["aim"])) * e
    d = np.array([math.sin(a) * math.cos(el), -math.cos(a) * math.cos(el), math.sin(el)])
    eye = aim + d * rw * (rh / rw) ** e
    f = unit(aim - eye)
    up = pilot.carried(up, before, f); before = f
    want = pilot.carried(up_h, f_h, f)
    angle = math.atan2(float(np.cross(up, want) @ f), float(up @ want))
    angle += 2 * math.pi * round((last - angle) / (2 * math.pi)); last = angle
    blend = pilot.S.about(up, f, angle * e)
    swing.append({"at": round(sum(wide_hold) + i * STEP, 4), "eye": r4(eye), "aim": r4(aim),
                  "fov": round(2 * math.atan(math.exp(lt_w + (lt_h - lt_w) * e)), 6), "up": r4(blend),
                  "roll": round(pilot.roll_near(f, blend, W["roll"]), 4), "exposure": round(-2.5 * e, 3)})
keys[-4]["up"] = keys[-3]["up"] = r4(up_w)
keys[-2]["up"] = keys[-1]["up"] = r4(up_h)
keys = keys[:-2] + swing + keys[-2:]

# 5. the walk, flown first: it says where the dive has to bring the eye, and how fast
O3 = np.zeros(3)
def wp(at, look=None, most=30, tempo=1.0, **kw):
    return dict({"at": r4(at), "look": None if look is None else r4(look), "most": most, "tempo": tempo}, **kw)


start = np.array([-13.0, -1.0, 18.0])                      # above NGC 4039's far edge, on the eye's side
heading = unit(axes @ (C1 + axes.T @ start - eye_h))        # straight on from Hubble's eye
side = 1.0 if r1[1] >= 0 else -1.0                 # the red region's side of the line between the cores
Y = np.array([1.0, side, 1.0])
route = [
    wp(start, None, heading=r4(heading), lead=5),
    wp([-12, -1, 6], None),
    wp([-8, -0.8, 1.3], None, tempo=0.8),
    wp([-3, -0.6, 0.35], None, tempo=0.7),
    # straight on between the two cores, just above the planes
    wp([0.5 * c0[0], -0.4, 0.2], None, tempo=0.7),
    wp(c0 + [3.0, -0.3, 0.4], None, tempo=0.8),
    # one turn back on the left wing, close round NGC 4038 so that it stays in the frame, the pair
    # coming back ahead
    wp(c0 + [4.0, 0.8, 0.8], c0, most=30, tempo=0.9),
    wp(c0 + [4.5, 4.5, 1.6], c0, most=30, tempo=0.9),
    wp(c0 + [1.5, 6.5, 2.6], m, most=25, tempo=0.9),
    wp(c0 + [1.5, 6.5, 2.6] + 0.45 * (m - c0 - [1.5, 6.5, 2.6]) + [0, 0, 1.0], m, most=10, tempo=0.6),
]
fov_in = 0.7
walk, report = pilot.walk(scene, T, (C1, x, y, z), route, 0.0, seconds=36, up=up_h, fov=fov_in, stop=2.5,
                          ship={"turn": 12, "roll": 5.0, "bank": 2.5, "wing": 30})

# 4. the dive from Hubble's eye to the walk's start, straight along the line, the lens widening as the
# subject nears: the distance falls on a curve of its logarithm that leaves the hold at rest and arrives at
# the walk's own speed, and the view turns from Hubble's centre to where the walk first looks
s0 = np.array(walk[0]["eye"]); v0 = np.linalg.norm(np.array(walk[1]["eye"]) - s0) / STEP
f0 = unit(np.array(walk[0]["aim"]) - s0)
L = float(np.linalg.norm(s0 - eye_h)); c = float(np.linalg.norm(s0 - mid))
dive_s = 8.0
at0 = sum(hubble_hold)
lt_h, lt_in = math.log(math.tan(H["fov"] / 2)), math.log(math.tan(fov_in / 2))
lo, hi = math.log(c), math.log(L + c)
along = unit(s0 - eye_h)
aim_h = np.array(H["aim"])
turns = 2 * math.pi * round((H["roll"] - walk[0]["roll"]) / (2 * math.pi))
for kk in walk:
    kk["roll"] = round(kk["roll"] + turns, 4)
for n in range(1, int(round(dive_s / STEP))):
    u = n * STEP / dive_s
    ln = hi + (lo - hi) * (3 * u * u - 2 * u ** 3) - (v0 / c) * dive_s * (u ** 3 - u * u)
    q = max(math.exp(ln) - c, 0.0)
    share = (hi - ln) / (hi - lo)
    eye = s0 - along * q
    look = slerp(unit(aim_h - eye), f0, share ** 2)
    keys.append({"at": round(at0 + n * STEP, 4), "eye": r4(eye), "aim": r4(eye + 3 * look),
                 "fov": round(2 * math.atan(math.exp(lt_h + (lt_in - lt_h) * share)), 5),
                 "roll": round(H["roll"] + (walk[0]["roll"] - H["roll"]) * share, 4),
                 "up": r4(pilot.up_of(look, H["roll"] + (walk[0]["roll"] - H["roll"]) * share)),
                 "exposure": round(-2.5 * (1 - share), 3)})
walk_at = at0 + dive_s
for kk in walk:
    kk = dict(kk, at=round(kk["at"] + walk_at, 4))
    kk.pop("myr", None)
    keys.append(kk)
keys[-1]["myr"] = T
walk_end = keys[-1]["at"]

# 6. the future: time runs through the merger (601) to the settled remnant, the camera backing away along
# its line of sight, which turns slowly towards the pictures' while the frame widens; its up carried
heart = 13 / math.tan(0.15)
far, seconds = 3.6 * heart, 27.0
e_end = np.array(walk[-1]["eye"]); f_end = unit(np.array(walk[-1]["aim"]) - e_end)
r0 = float(np.linalg.norm(e_end - mid)); d_start = unit(e_end - mid)
a1 = e_end + f_end * r0                                       # where the walk last looked
n = int(seconds / STEP)
prev_f, up = f_end, np.array(walk[-1]["up"])
roll = walk[-1]["roll"]
lt0, lt1 = math.log(math.tan(fov_in / 2)), math.log(math.tan(0.15))
sm = lambda v: v * v * (3 - 2 * v)
for i in range(1, n + 1):
    e = sm(i / n)                                               # eased in from the stop and out at the end
    centre = mid + (O - mid) * sm(min(1.0, 3 * e))
    eye = centre + slerp(d_start, t, e) * r0 * (far / r0) ** e
    aim = a1 + (centre - a1) * sm(min(1.0, 2.5 * e))
    f = unit(aim - eye)
    up = pilot.carried(up, prev_f, f); prev_f = f
    roll = pilot.roll_near(f, up, roll)
    keys.append({"at": round(walk_end + i * STEP, 4), "eye": r4(eye), "aim": r4(aim),
                 "fov": round(2 * math.atan(math.exp(lt0 + (lt1 - lt0) * e)), 5), "roll": round(roll, 4),
                 "up": r4(up),
                 "exposure": round(-2.5 * sm(min(1.0, 2 * e)), 3)})
keys[-1]["myr"] = 700
# time held a few seconds more while the eye backs out of the matter, so the stars close by are not set
# moving while they cross the frame
for k in keys:
    if abs(k["at"] - (walk_end + 8.0)) < STEP / 2:
        k["myr"] = T
inside = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 128, "subframes": 2}
os.makedirs(f"{scene}/flights", exist_ok=True)
json.dump({"version": 1, "ease": "through", "inside": inside, "keys": keys},
          open(f"{scene}/flights/film.flight.json", "w"), indent=1)
print(json.dumps({"freeze": T, "wide_hold": "%g:%g" % wide_hold, "hubble_hold": "%g:%g" % hubble_hold,
                  "dive": round(dive_s, 2), "walk": [round(walk_at, 2), round(walk_end, 2)],
                  "seconds": keys[-1]["at"], "walk_report": report}))
