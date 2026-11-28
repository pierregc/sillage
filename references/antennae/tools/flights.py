"""flights.py <scene folder> [places.json]: the Antennae film's one continuous flight (#528), two minutes,
<scene>/flights/film.flight.json. The approach and both passages, time slow round each and fast between;
time easing into a freeze on the wide picture's view (held 10 s); closing on the heart at Hubble's framing
(held 8 s); a walk inside with time frozen, along the edge of NGC 4039's disk, down through it into the blue
overlap region, by NGC 4038's core and into a red region; out to the heart turned upright; then time runs again through the
merger to the settled remnant. The places come from places.py at the freeze (its output as JSON, or run
here). Prints the holds for picture-film.py film."""
import json, math, os, subprocess, sys

scene = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
ref = os.path.join(here, "..")
film = os.path.join(here, "../../../scripts/picture-film.py")


def key(match, aspect):
    return json.loads(subprocess.check_output(
        ["python3", film, "key", f"{ref}/{match}", "--aspect", aspect, "--fit", "height"]))


W = key("match.json", "2400x2700")       # the wide panel, held at its height
H = key("match-hubble.json", "3915x3885")  # Hubble's picture
T = W["myr"]
places = json.load(open(sys.argv[2])) if len(sys.argv) > 2 else json.loads(
    subprocess.check_output(["python3", f"{here}/places.py", scene, str(T)]))
C0, C1 = places["cores"]
R1, B = places["red"]["at"], places["blue"]["at"]


def unit(v):
    n = math.sqrt(sum(x * x for x in v))
    return [x / n for x in v]


def add(*terms):
    return [round(sum(k * v[i] for k, v in terms), 4) for i in range(3)]


t = unit([H["eye"][i] - H["aim"][i] for i in range(3)])       # Hubble's line of sight, towards the eye
r = unit([-t[1], t[0], 0.0])                                    # level, to the right
u = [t[1] * r[2] - t[2] * r[1], t[2] * r[0] - t[0] * r[2], t[0] * r[1] - t[1] * r[0]]  # up
mid = [(C0[i] + C1[i]) / 2 for i in range(3)]
w = unit([W["eye"][i] - W["aim"][i] for i in range(3)])         # the wide view's line of sight


def turned(v, yaw, pitch):
    x, y, z = v
    x, y = x * math.cos(yaw) - y * math.sin(yaw), x * math.sin(yaw) + y * math.cos(yaw)
    h = math.hypot(x, y); e = math.atan2(z, h) + pitch; a = math.atan2(y, x)
    return [math.cos(e) * math.cos(a), math.cos(e) * math.sin(a), math.sin(e)]


O = [0.0, 0.0, 0.0]  # the pair's centre of mass stays near the origin
# The approach is seen from 55 degrees above the orbit's plane (the x-y plane, where the two centres
# move until the first passage), across the line between them, and turns into the wide view by 25 s.
d0 = unit([math.cos(math.radians(55)), 0.0, math.sin(math.radians(55))])


def slerp(a, b, s):
    c = max(-1.0, min(1.0, sum(a[i] * b[i] for i in range(3))))
    o = math.acos(c)
    if o < 1e-6:
        return a
    return [(math.sin((1 - s) * o) * a[i] + math.sin(s * o) * b[i]) / math.sin(o) for i in range(3)]
# NGC 4039's disk, the flatter of the two at the freeze: its plane's normal, the direction in it towards
# NGC 4038 and the one across
n1 = unit(places["planes"][1]["normal"])
d1 = unit([C0[i] - C1[i] for i in range(3)])
d1 = unit([d1[i] - sum(d1[j] * n1[j] for j in range(3)) * n1[i] for i in range(3)])
e1 = [n1[1] * d1[2] - n1[2] * d1[1], n1[2] * d1[0] - n1[0] * d1[2], n1[0] * d1[1] - n1[1] * d1[0]]


def edge(eye, aim):
    """The roll that lays NGC 4039's plane level across the frame, seen from eye towards aim."""
    f = unit([aim[i] - eye[i] for i in range(3)])
    def up(v):
        return unit([v[i] - sum(v[j] * f[j] for j in range(3)) * f[i] for i in range(3)])
    a, b = up([0, 0, 1]), up(n1)
    cross = [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    return round(math.atan2(sum(cross[i] * f[i] for i in range(3)), sum(a[i] * b[i] for i in range(3))), 4)


heart = 13 / math.tan(0.15)  # 26 kpc tall at fov 0.3, the two bodies filling the frame
wide_hold, hubble_hold = (32.0, 10.0), (46.0, 8.0)
keys = [
    # 1. the approach, the first passage (201 Myr), the tails growing, the return and the second (535)
    {"at": 0, "myr": 160, "eye": add((1, O), (110, d0)), "aim": O, "fov": 0.6, "roll": 0},
    {"at": 8, "myr": 212, "eye": add((1, O), (100, slerp(d0, w, 0.3))), "aim": O},
    {"at": 14, "myr": 290, "eye": add((1, O), (130, slerp(d0, w, 0.55))), "aim": O, "fov": 0.55},
    {"at": 20, "myr": 450, "eye": add((1, O), (200, slerp(d0, w, 0.8))), "aim": O, "fov": 0.45,
     "roll": round(0.5 * W["roll"], 4)},
    {"at": 25, "myr": 535, "eye": add((0.55, W["aim"]), (0.45, W["eye"])), "aim": W["aim"], "fov": 0.3,
     "roll": round(0.8 * W["roll"], 4)},
    {"at": 29, "myr": T - 7},
    # 2. the freeze on the wide picture's view
    dict({"at": wide_hold[0], "myr": T}, **{k: W[k] for k in ("eye", "aim", "fov", "roll")}),
    dict({"at": sum(wide_hold), "myr": T}, **{k: W[k] for k in ("eye", "aim", "fov", "roll")}),
    # 3. into the heart at Hubble's framing, two and a half stops down
    dict({"at": hubble_hold[0], "myr": T, "exposure": -2.5}, **{k: H[k] for k in ("eye", "aim", "fov", "roll")}),
    dict({"at": sum(hubble_hold), "myr": T, "exposure": -2.5}, **{k: H[k] for k in ("eye", "aim", "fov", "roll")}),
    # 4. inside, time frozen: along the edge of NGC 4039's disk, just above its plane, then down through it
    # into the overlap region between the nuclei, by NGC 4038's core and into the red region beside it
    {"at": 60, "eye": add((1, C1), (14, e1), (0.5, n1)), "aim": C1, "fov": 0.6, "roll": edge(add((1, C1), (14, e1), (0.5, n1)), C1),
     "exposure": 0, "pace": "nearness"},
    {"at": 66, "eye": add((1, C1), (6, e1), (0.2, n1)), "aim": add((1, C1), (-2, e1)),
     "roll": edge(add((1, C1), (6, e1), (0.2, n1)), add((1, C1), (-2, e1))), "pace": "nearness"},
    {"at": 71, "eye": add((1, C1), (1.6, e1), (0.12, n1)), "aim": add((1, C1), (1.5, d1)), "fov": 0.8,
     "roll": edge(add((1, C1), (1.6, e1), (0.12, n1)), add((1, C1), (1.5, d1))), "pace": "nearness"},
    {"at": 75, "eye": add((1, C1), (1.2, d1), (-0.4, n1)), "aim": B, "pace": "nearness"},
    {"at": 79, "eye": add((1, B), (0.9, t)), "aim": C0, "roll": 0, "pace": "nearness"},
    {"at": 83, "eye": add((1, C0), (1.0, r), (0.4, t)), "aim": R1, "pace": "nearness"},
    {"at": 87, "eye": add((1, R1), (0.4, t)), "aim": add((1, R1), (-3, t), (0.6, r))},
    {"at": 91, "myr": T, "eye": add((1, mid), (8, t)), "aim": mid, "fov": 0.6, "exposure": -1.5},
    # 5. the heart, upright: out until the two bodies fill the frame, level with the frame's top
    {"at": 98, "myr": T, "eye": add((1, mid), (heart, t)), "aim": mid, "fov": 0.3, "roll": 0, "exposure": -2.5},
    # 6. the future: time runs through the merger (601) to the settled remnant (675), the frame widening
    {"at": 120, "myr": 700, "eye": add((1, O), (2.2 * heart, t)), "aim": O, "fov": 0.3, "roll": 0, "exposure": -2.5},
]
inside = {"field": [6, 14], "glowHaze": 5, "glowFade": 0.5, "stars": 128, "subframes": 2}
os.makedirs(f"{scene}/flights", exist_ok=True)
json.dump({"version": 1, "inside": inside, "keys": keys}, open(f"{scene}/flights/film.flight.json", "w"), indent=1)
print(json.dumps({"freeze": T, "wide_hold": "%g:%g" % wide_hold, "hubble_hold": "%g:%g" % hubble_hold,
                  "seconds": keys[-1]["at"], "places": places}))
