#!/usr/bin/env python3
"""star-groups.py <scene folder> --myr 395:410 | --frames 63,64 | --all [--work DIR]

The groups a take's young stars are born in (#589, docs/notes/star-groups.md), written beside the take for a
flight's `"starGroups": true` to draw: one file a stored frame, <scene folder>/groups/frame-NNNN.groups.

Young stars are born together, in complexes of a few hundred parsecs that hold associations of about a
hundred, and come apart over tens of megayears (Efremov and Elmegreen 1998, Grasha et al. 2017). A take's
particles cannot show it: a gas particle moves at tens of km/s against its neighbours, so two particles born
50 pc apart are 400 pc apart a few megayears later (measured on NGC 2207's 8 M take). What holds together is
the gas's mean flow, which dust-clouds.py reads (#583). So a young star is carried twice here:

- its **anchor**: its birth place carried by the mean flow since its birth, with the flow's deformation
  since then, the place its stars are drawn round while they are young;
- its **groups**: at its birth it joins the complex, then the association, of a star born a little before
  it close by, or founds one. A group takes members for a span that grows with its size, as Efremov and
  Elmegreen's ages grow with separation (3.3 Myr times the separation in pc to the 0.33): the stars of one
  place born far apart in time are separate generations. Which group a star joins depends only on the stars
  born before it in the same span of time, so the same star gets the same groups whichever frames are written.

A record, one a young star (formed in the last --oldest Myr) at the frame (72 bytes, little endian), sorted by
particle:

    anchor      3 float32   kpc, its birth place carried by the mean flow to the frame
    velocity    3 float32   the mean flow there, kpc a time unit of the take
    deformation 9 float16   the flow's map since its birth, row by row, its stretches held within 4
    complex     3 float16   kpc, its complex's founder against its birth place, where it was born (0 for a founder)
    association 3 float16   kpc, the same for its association
    formed      float32     its formation, time units of the take
    particle    uint32
    founders    2 uint32    the particles that founded its complex and its association
    galaxy      uint8
    founder     uint8       1 if it founded its complex, 2 its association, 3 both

after a header of 32 bytes: "SILLAGEG", version 1 (uint32), the count (uint32), the stored frame (uint32), its
time (float32, time units of the take), megayears to a time unit (float32), and the oldest age kept (float32,
Myr).

The flow fields are dust-clouds.py's, kept in --work (default <scene folder>/clouds/work) and shared with it.

    uv run --with numpy --with scipy scripts/star-groups.py <scene folder> --myr 395:410
"""
import argparse
import importlib.util
import json
import os
import struct
import sys
import time

import numpy as np

_spec = importlib.util.spec_from_file_location("dust_clouds", os.path.join(os.path.dirname(__file__), "dust-clouds.py"))
dc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(dc)

MYR = dc.MYR
VERSION = 1
RECORD = np.dtype([("anchor", "<f4", 3), ("velocity", "<f4", 3), ("deformation", "<f2", 9), ("complex", "<f2", 3),
                   ("association", "<f2", 3), ("formed", "<f4"), ("particle", "<u4"), ("founders", "<u4", 2),
                   ("galaxy", "u1"), ("founder", "u1")])
assert RECORD.itemsize == 72

OLDEST = 150.0               # Myr: the oldest young star written; the engine lets go of its groups before then
SUBSTEPS = 3                 # midpoint steps per stored frame
# The two levels a star joins: the radius a founder gathers its members within (kpc, log-normal by founder),
# and the span of birth times one group takes (Myr), from Efremov and Elmegreen's 3.3 S^0.33 at its diameter.
LEVELS = (
    {"radius": 0.4, "spread": 0.4},      # complexes, 800 pc across: 30 Myr
    {"radius": 0.1, "spread": 0.4},      # associations, 200 pc across: 19 Myr
)
for level in LEVELS:
    level["span"] = 3.3 * (2000.0 * level["radius"]) ** 0.33


def young_kinds(take):
    """The particles that are ever young stars in the take: gas that forms a star, and young knots."""
    form = take.formation
    finite = (form > -1e8) & (form < 1e8)
    return np.nonzero(finite & ((take.component == dc.GAS) | (take.component == 1)))[0]


def bucket(formed_myr, level, index):
    """Which span of birth times a star falls in at a level: the same for every star of the take, so that a
    group is decided by the stars born before it in its span alone."""
    phase = 0.37 * index
    return np.floor(formed_myr / level["span"] + phase).astype(np.int64)


def carry(x, galaxy, fields, start, f_from, f_to):
    """Points at times `start` (within stored frames f_from and f_from + 1) carried along the mean flow to
    stored frame f_to, and the gradient of that map: how a small blob riding with each has turned and
    stretched."""
    x = np.array(x, np.float64)
    F = np.tile(np.eye(3), (len(x), 1, 1))
    t = np.array(start, np.float64)
    for g in range(f_from, f_to):
        a, b = fields[g], fields[g + 1]
        t0, t1 = a.time, b.time
        begin = np.clip(t, t0, t1)
        dt = (t1 - begin) / SUBSTEPS
        for s in range(SUBSTEPS):
            ts = begin + dt * s
            tm = ts + 0.5 * dt
            w0 = ((ts - t0) / (t1 - t0))[:, None]
            wm = ((tm - t0) / (t1 - t0))[:, None]
            va, _ = a.velocity(x, galaxy)
            vb, _ = b.velocity(x, galaxy)
            half = x + 0.5 * dt[:, None] * ((1 - w0) * va + w0 * vb)
            va, la = a.velocity(half, galaxy)
            vb, lb = b.velocity(half, galaxy)
            x = x + dt[:, None] * ((1 - wm) * va + wm * vb)
            A = dt[:, None, None] * ((1 - wm)[:, :, None] * la + wm[:, :, None] * lb)
            F = (np.eye(3) + A + 0.5 * (A @ A)) @ F
        t = np.maximum(t, t1)
    return x, F


class Groups:
    """The founders of one level: where each is carried, its reach, its span, its parent group."""

    def __init__(self):
        self.particle = np.zeros(0, np.int64)
        self.place = np.zeros((0, 3))
        self.velocity = np.zeros((0, 3))
        self.at = np.zeros(0)                # the time place and velocity are for
        self.radius = np.zeros(0)
        self.span = np.zeros(0, np.int64)    # the bucket of birth times it takes members from
        self.galaxy = np.zeros(0, np.int8)
        self.parent = np.zeros(0, np.int64)  # the founder of the group above, -1 for none

    def add(self, particle, place, velocity, at, radius, span, galaxy, parent):
        self.particle = np.append(self.particle, particle)
        self.place = np.vstack([self.place, place[None]])
        self.velocity = np.vstack([self.velocity, velocity[None]])
        self.at = np.append(self.at, at)
        self.radius = np.append(self.radius, radius)
        self.span = np.append(self.span, span)
        self.galaxy = np.append(self.galaxy, galaxy)
        self.parent = np.append(self.parent, parent)

    def keep(self, alive):
        for name in ("particle", "place", "velocity", "at", "radius", "span", "galaxy", "parent"):
            setattr(self, name, getattr(self, name)[alive])


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("scene")
    p.add_argument("--myr", help="first:last, megayears of the take")
    p.add_argument("--frames", help="stored frames, a,b,...")
    p.add_argument("--all", action="store_true")
    p.add_argument("--work")
    p.add_argument("--oldest", type=float, default=OLDEST, help=f"the oldest young star written, Myr ({OLDEST:g})")
    p.add_argument("--reach", help="the complexes' and the associations' radii, kpc: a,b "
                   f"({LEVELS[0]['radius']:g},{LEVELS[1]['radius']:g})")
    p.add_argument("--out", help="the folder written, <scene folder>/groups by default")
    a = p.parse_args()
    if a.reach:
        for level, radius in zip(LEVELS, (float(x) for x in a.reach.split(","))):
            level["radius"] = radius
            level["span"] = 3.3 * (2000.0 * radius) ** 0.33
    scene = os.path.expanduser(a.scene)
    take = dc.Take(scene)
    out = os.path.expanduser(a.out) if a.out else os.path.join(scene, "groups")
    work = os.path.expanduser(a.work) if a.work else os.path.join(scene, "clouds", "work")
    os.makedirs(out, exist_ok=True)
    os.makedirs(work, exist_ok=True)
    myr = take.times * MYR
    if a.all:
        frames = list(range(take.frames))
    elif a.frames:
        frames = [int(x) for x in a.frames.split(",")]
    elif a.myr:
        lo, hi = (float(x) for x in a.myr.split(":"))
        if not (myr[0] <= lo <= hi <= myr[-1]):
            raise SystemExit(f"--myr {a.myr}: the take runs from {myr[0]:.2f} to {myr[-1]:.2f} Myr")
        frames = list(range(int(np.searchsorted(myr, lo, "right")) - 1, int(np.searchsorted(myr, hi, "left")) + 1))
    else:
        raise SystemExit("one of --myr, --frames, --all")
    frames = sorted({f for f in frames if 0 <= f < take.frames})
    if not frames:
        raise SystemExit("no stored frame asked for")
    log = lambda s: print(s, flush=True)   # noqa: E731
    t_start = time.time()

    young = young_kinds(take)
    formed = take.formation[young]
    formed_myr = formed * MYR
    galaxy_of = take.galaxy[young].astype(np.int8)
    # The first birth that can matter: the oldest star written, back to the start of its complex's span.
    oldest = myr[frames[0]] - a.oldest
    span0 = LEVELS[0]["span"]
    first_birth = (np.floor(oldest / span0 + 0.0) - 1.0) * span0
    begin = max(int(np.searchsorted(myr, first_birth, "right")) - 1, 0)
    last = frames[-1]
    order = np.argsort(formed, kind="stable")
    young, formed, formed_myr, galaxy_of = young[order], formed[order], formed_myr[order], galaxy_of[order]
    log(f"{take.path}: {take.frames} stored frames; {len(young)} particles ever young; carrying from stored "
        f"frame {begin} ({myr[begin]:.2f} Myr) to {last} ({myr[last]:.2f} Myr)")

    gas = np.nonzero(take.component == dc.GAS)[0]
    fields = {}

    def field(g):
        if g not in fields:
            fields[g] = dc.flow_field(take, g, gas, work, log)
            for old in [k for k in fields if k < g - 1]:
                del fields[old]
        return fields[g]

    # the young stars being carried
    held = {"particle": np.zeros(0, np.int64), "anchor": np.zeros((0, 3)), "F": np.zeros((0, 3, 3)),
            "formed": np.zeros(0), "galaxy": np.zeros(0, np.int8), "complex": np.zeros((0, 3)),
            "association": np.zeros((0, 3)), "founders": np.zeros((0, 2), np.int64), "founder": np.zeros(0, np.uint8)}
    levels = [Groups() for _ in LEVELS]
    rng_salt = (589, 5890)

    def births(t_lo, t_hi, g):
        """The stars formed in (t_lo, t_hi], their birth places, in order of birth; g the stored frame at or
        before them (positions interpolated between g and g + 1)."""
        lo, hi = np.searchsorted(formed, t_lo, "right"), np.searchsorted(formed, t_hi, "right")
        which = np.arange(lo, hi)
        if not len(which):
            return which, np.zeros((0, 3))
        ids = young[which]
        xa = take.positions(g, ids)
        if g + 1 < take.frames and t_hi > take.times[g]:
            xb = take.positions(g + 1, ids)
            w = np.clip((formed[which] - take.times[g]) / (take.times[g + 1] - take.times[g]), 0.0, 1.0)[:, None]
            place = xa + (xb - xa) * w
        else:
            place = xa
        return which, place

    def join(which, place, here, t_ref):
        """Each new star, in order of birth, joins a complex and an association or founds them."""
        n = len(which)
        complex_off, association_off = np.zeros((n, 3)), np.zeros((n, 3))
        founders, founder = np.zeros((n, 2), np.int64), np.zeros(n, np.uint8)
        if n == 0:
            return complex_off, association_off, founders, founder
        velocity = np.zeros((n, 3))
        for gx in np.unique(galaxy_of[which]):
            m = galaxy_of[which] == gx
            velocity[m], _ = here.velocity(place[m], np.full(m.sum(), gx, np.int8))
        for row in range(n):
            j = which[row]
            ident, t, gx, b = young[j], formed[j], galaxy_of[j], place[row]
            parent = -1
            for k, level in enumerate(LEVELS):
                groups = levels[k]
                span = bucket(formed_myr[j], level, k)
                candidate = (groups.galaxy == gx) & (groups.span == span)
                if k > 0:
                    candidate &= groups.parent == parent
                chosen = -1
                if candidate.any():
                    idx = np.nonzero(candidate)[0]
                    where = groups.place[idx] + groups.velocity[idx] * (t - groups.at[idx])[:, None]
                    reach = np.linalg.norm(where - b, axis=1) / groups.radius[idx]
                    best = int(np.argmin(reach))
                    if reach[best] < 1.0:
                        chosen = idx[best]
                        offset = where[best] - b
                if chosen < 0:
                    u = dc.u01(np.array([ident]), rng_salt[k])[0]
                    v = dc.u01(np.array([ident]), rng_salt[k] + 1)[0]
                    z = np.sqrt(-2.0 * np.log(max(u, 1e-12))) * np.cos(2.0 * np.pi * v)
                    radius = level["radius"] * np.exp(level["spread"] * z)
                    groups.add(ident, b, velocity[row], t, radius, span, gx, parent)
                    chosen = len(groups.particle) - 1
                    offset = np.zeros(3)
                    founder[row] |= 1 << k
                founders[row, k] = groups.particle[chosen]
                (complex_off if k == 0 else association_off)[row] = offset
                parent = groups.particle[chosen]
        return complex_off, association_off, founders, founder

    written = []
    for g in range(begin, last + 1):
        here = field(g)
        t_g = take.times[g]
        if g == begin:
            # what was born before this frame, back to the first span that matters, starts here
            which, place = births(first_birth / MYR - 1e-9, t_g, g)
            place = take.positions(g, young[which]) if len(which) else place
            joined = join(which, place, here, t_g)
            add = {"particle": young[which], "anchor": place, "F": np.tile(np.eye(3), (len(which), 1, 1)),
                   "formed": formed[which], "galaxy": galaxy_of[which], "complex": joined[0],
                   "association": joined[1], "founders": joined[2], "founder": joined[3]}
            for key in held:
                held[key] = np.concatenate([held[key], add[key]])
        if g in frames:
            write(take, g, held, a.oldest, os.path.join(out, f"frame-{g:04d}.groups"), here, log)
            written.append(g)
        if g == last:
            break
        nxt = field(g + 1)
        # the stars already held, carried through the whole interval
        if len(held["particle"]):
            moved = np.zeros_like(held["anchor"])
            Fm = np.zeros_like(held["F"])
            for gx in np.unique(held["galaxy"]):
                m = held["galaxy"] == gx
                moved[m], f = carry(held["anchor"][m], held["galaxy"][m], {g: here, g + 1: nxt},
                                    np.full(m.sum(), t_g), g, g + 1)
                Fm[m] = f @ held["F"][m]
            held["anchor"], held["F"] = moved, Fm
        # the stars born in the interval: join their groups at birth, then carried from their birth
        which, place = births(t_g, take.times[g + 1], g)
        if len(which):
            joined = join(which, place, here, t_g)
            anchor = np.zeros_like(place)
            Fn = np.zeros((len(which), 3, 3))
            for gx in np.unique(galaxy_of[which]):
                m = galaxy_of[which] == gx
                anchor[m], Fn[m] = carry(place[m], galaxy_of[which][m], {g: here, g + 1: nxt}, formed[which][m], g, g + 1)
            add = {"particle": young[which], "anchor": anchor, "F": Fn, "formed": formed[which],
                   "galaxy": galaxy_of[which], "complex": joined[0], "association": joined[1],
                   "founders": joined[2], "founder": joined[3]}
            for key in held:
                held[key] = np.concatenate([held[key], add[key]])
        # the founders move with their own anchors; a group whose span is over takes no one
        t_next = take.times[g + 1]
        for k, level in enumerate(LEVELS):
            groups = levels[k]
            if not len(groups.particle):
                continue
            pos = {int(pid): i for i, pid in enumerate(held["particle"])}
            rows = np.array([pos.get(int(pid), -1) for pid in groups.particle])
            span_now = bucket(np.array([t_next * MYR]), level, k)[0]
            alive = (rows >= 0) & (groups.span >= span_now - 1)
            groups.keep(alive)
            rows = rows[alive]
            if len(rows):
                groups.place = held["anchor"][rows]
                groups.at = np.full(len(rows), t_next)
                vel = np.zeros((len(rows), 3))
                for gx in np.unique(groups.galaxy):
                    m = groups.galaxy == gx
                    vel[m], _ = nxt.velocity(groups.place[m], np.full(m.sum(), gx, np.int8))
                groups.velocity = vel
        # let go of the stars too old to be written again, but not of a founder still gathering
        age = (t_next - held["formed"]) * MYR
        keep = age <= a.oldest + 1e-6
        for groups in levels:
            keep |= np.isin(held["particle"], groups.particle)
        for key in held:
            held[key] = held[key][keep]
    log(f"done in {time.time() - t_start:.0f} s")
    print(json.dumps({"groups": out, "frames": written}))


def write(take, g, held, oldest, out, here, log):
    t = take.times[g]
    age = (t - held["formed"]) * MYR
    rows = np.nonzero((age >= 0.0) & (age <= oldest))[0]
    rows = rows[np.argsort(held["particle"][rows], kind="stable")]
    records = np.zeros(len(rows), RECORD)
    anchor = held["anchor"][rows]
    galaxy = held["galaxy"][rows]
    velocity = np.zeros_like(anchor)
    for gx in np.unique(galaxy):
        m = galaxy == gx
        velocity[m], _ = here.velocity(anchor[m], np.full(m.sum(), gx, np.int8))
    records["anchor"], records["velocity"] = anchor, velocity
    records["deformation"] = dc.tame(held["F"][rows]).reshape(-1, 9)
    records["complex"], records["association"] = held["complex"][rows], held["association"][rows]
    records["formed"], records["particle"] = held["formed"][rows], held["particle"][rows]
    records["founders"], records["galaxy"], records["founder"] = held["founders"][rows], galaxy, held["founder"][rows]
    with open(out + ".part", "wb") as f:
        f.write(b"SILLAGEG" + struct.pack("<IIIfff", VERSION, len(records), g, t, MYR, oldest))
        f.write(records.tobytes())
    os.replace(out + ".part", out)
    founders = np.unique(held["founders"][rows][:, 0])
    log(f"frame {g} at {t * MYR:.2f} Myr: {len(records)} young stars in {len(founders)} complexes and "
        f"{len(np.unique(held['founders'][rows][:, 1]))} associations")


if __name__ == "__main__":
    sys.exit(main())
