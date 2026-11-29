"""pilot.py: the walk inside flown as a pilot would (#544), by the rules Pierre chose on NGC 2207's
animatics (docs/notes/ship-flights.md, "Between the two"): the course turns at 10 degrees a second, the
head stays within 35 degrees of it, the wings bank into a turn, nothing rolls but the bank.

    from pilot import walk
    keys, report = walk(scene, myr, frame, route, start_at, seconds, up=None, fov=0.7)

`frame` is (origin, x, y, z) in world kpc: a disk's axes, z its spin, which the ship levels on. `route`
is ship-flight.py's: waypoints in those axes, each with its tempo, what the head looks at and how far
round. The speed follows the distance to the take's matter at `myr` (time frozen). `up` is the camera's
up where the walk starts (world), so the walk carries on from the shot before and levels from it at
the ship's rate. Keys every sixth of a second, eye, aim, roll and the ship's up, to be eased through (`"ease":
"through"`), so the bank never pulses; the up holds wherever the view points, the world's vertical
included."""
import importlib.util, math, os, sys
import numpy as np

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
spec = importlib.util.spec_from_file_location("ship", os.path.join(here, "../../../scripts/spikes/ship-flight.py"))
S = importlib.util.module_from_spec(spec)
spec.loader.exec_module(S)

PILOT = {"turn": 10, "head": 14, "pick": 14, "thrust": 0.75, "level": 8, "share": 0.45, "bank": 3.5,
         "wing": 35, "fastest": 9, "roll": 3.0, "floor": 0.3}
EVERY = 1 / 6


def matter(scene, myr, count=24000, seed=5):
    """A sample of the take's particles at `myr`, world kpc, densest where the matter is."""
    from tails import read_frame
    _, xyz, _, _ = read_frame(scene, myr)
    pick = np.random.default_rng(seed).choice(len(xyz), min(count, len(xyz)), replace=False)
    return xyz[pick].astype(np.float64)


def nearness_of(points):
    def nearness(p):
        flat = p.reshape(-1, 3)
        out = np.empty(len(flat))
        for a in range(0, len(flat), 1500):
            d = flat[a:a + 1500, None, :] - points[None, :, :]
            out[a:a + 1500] = np.sqrt((d * d).sum(-1).min(1))
        return out.reshape(p.shape[:-1])
    return nearness


def ups(forward, ahead, start, ship):
    """The ship's up: carried from `start`, levelled on the frame's z at the ship's rate, banked."""
    z, rate = np.array([0, 0, 1.0]), S.RATE
    out, up = [], S.unit(start - forward[0] * np.dot(start, forward[0]))
    for n, f in enumerate(forward):
        if n:
            up = S.unit(S.turned(up, forward[n - 1], f))
            up = S.unit(up - f * np.dot(up, f))
        w = z - f * np.dot(z, f)
        if np.linalg.norm(w) > 0.3:
            level = w / np.linalg.norm(w)
            a = math.atan2(np.dot(np.cross(up, level), f), np.dot(up, level))
            most = math.radians(ship["level"]) / rate * min(1, (np.linalg.norm(w) - 0.3) / 0.3)
            up = S.about(up, f, math.copysign(min(abs(a) / (2 * rate), most), a))
        out.append(up)
    out = np.array(out)
    yaw = np.einsum("ij,ij->i", np.cross(ahead, np.gradient(ahead, 1 / rate, axis=0)), out)
    wing = math.radians(ship["wing"])
    bank = S.smooth(np.clip(ship["bank"] * yaw, -wing, wing), ship["roll"])
    return np.array([S.about(u, f, -b) for u, f, b in zip(out, forward, bank)]), bank


def roll_of(forward, up):
    """Flight.swift's roll for a camera looking along `forward` with `up`: the world's z, levelled
    across the line of sight, turned by it (positive anticlockwise), unwrapped."""
    z = np.array([0, 0, 1.0])
    level = S.unit(z - forward * (forward @ z)[:, None])
    right = np.cross(forward, level)
    return np.unwrap(np.arctan2(-np.einsum("ij,ij->i", up, right), np.einsum("ij,ij->i", up, level)))


def up_of(forward, roll):
    """The camera's up for a key looking along `forward` with `roll`, as Flight.swift makes it."""
    f = np.asarray(forward, float); z = np.array([0, 0, 1.0])
    level = S.unit(z - f * (f @ z)); right = np.cross(f, level)
    return level * math.cos(roll) - right * math.sin(roll)


def carried(up, before, after):
    """`up` carried by the smallest turn from one line of sight to the next."""
    u = S.turned(np.asarray(up, float), np.asarray(before, float), np.asarray(after, float))
    return S.unit(u - after * np.dot(u, after))


def roll_near(forward, up, near):
    """The roll that gives `up` looking along `forward`, the turn nearest `near`."""
    r = roll_of(np.asarray(forward, float)[None], np.asarray(up, float)[None])[0]
    return r + 2 * math.pi * round((near - r) / (2 * math.pi))


def stopping(t, eye, forward, seconds):
    """The run's last stretch flown again on the retro-rockets: what it covered in half of `seconds`,
    now in `seconds`, the speed falling evenly to rest."""
    rate = S.RATE
    j = max(len(t) - int(seconds / 2 * rate), 1)
    arc = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(eye, axis=0), axis=1))])
    v = (arc[j] - arc[j - 1]) * rate
    tau = np.arange(1, int(seconds * rate) + 1) / rate
    s = np.minimum(arc[j] + v * tau - v * tau ** 2 / (2 * seconds), arc[-1])
    tail_e = np.column_stack([np.interp(s, arc, eye[:, i]) for i in range(3)])
    tail_f = S.unit(np.column_stack([np.interp(s, arc, forward[:, i]) for i in range(3)]))
    return (np.concatenate([t[:j], t[j - 1] + tau]), np.vstack([eye[:j], tail_e]),
            np.vstack([forward[:j], tail_f]))


def walk(scene, myr, frame, route, start_at, seconds=None, up=None, fov=0.7, ship=None, points=None, stop=0.0):
    origin, x, y, z = (np.asarray(v, float) for v in frame)
    axes = np.stack([x, y, z])                      # world -> frame: axes @ (p - origin)
    points = matter(scene, myr) if points is None else points
    S.nearness = nearness_of((points - origin) @ axes.T)
    ship = dict(PILOT, **(ship or {}))
    plan = {"ship": ship, "route": route}
    if seconds:
        plan["seconds"] = seconds
    run, report = S.fly(plan)
    t, eye_f, forward_f = run["t"], run["eye"], run["forward"]
    if stop > 0:
        t, eye_f, forward_f = stopping(t, eye_f, forward_f, stop)
    ahead_f = S.unit(np.gradient(eye_f, 1 / S.RATE, axis=0))
    start_up = axes @ np.asarray(up, float) if up is not None else np.array([0, 0, 1.0])
    up_f, bank = ups(forward_f, ahead_f, start_up, ship)
    eye, forward, upw = eye_f @ axes + origin, forward_f @ axes, up_f @ axes
    roll = roll_of(forward, upw)
    steep = float(np.max(np.abs(forward[:, 2])))
    keys = []
    for at in list(np.arange(0, t[-1], EVERY)) + [t[-1]]:
        n = min(int(round(at * S.RATE)), len(t) - 1)
        keys.append({"at": round(start_at + float(at), 4), "eye": [round(float(v), 4) for v in eye[n]],
                     "aim": [round(float(v), 4) for v in eye[n] + 3 * forward[n]],
                     "roll": round(float(roll[n]), 4), "up": [round(float(v), 5) for v in upw[n]]})
    keys[0].update({"myr": myr, "fov": fov})
    keys[-1]["myr"] = myr
    view = np.degrees(np.arccos(np.clip(np.einsum("ij,ij->i", forward[1:], forward[:-1]), -1, 1))) * S.RATE
    report.update({"seconds": round(float(t[-1]), 2), "turn_peak_deg_s": round(float(view.max()), 1),
                   "roll_peak_deg_s": round(float(np.degrees(np.abs(np.diff(roll)).max()) * S.RATE), 1),
                   "bank_peak_deg": round(float(np.degrees(np.abs(bank).max())), 1),
                   "steepest_view_z": round(steep, 3), "keys": len(keys),
                   "end": {"eye": keys[-1]["eye"], "forward": [round(float(v), 4) for v in forward[-1]],
                           "roll": keys[-1]["roll"]}})
    return keys, report
