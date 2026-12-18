#!/usr/bin/env python3
"""make_groups.py: the young stars' groups of the engines' small take, for the galaxy-inside fixture (#592).

scripts/star-groups.py carries a young star's place along the gas's flow between two stored frames, and the
small take holds one moment. This writes its records by the same rules at a scale its 81 young particles reach,
over a disk a few kiloparsecs across: in the order of their births each joins the complex, then the association,
of the nearest star born before it within the radius and the span of birth times, or founds one, anchored where
it stands, with no flow (velocity 0, its map the identity). The format is star-groups.py's.

    uv run --with numpy --with scipy python Tests/Fixtures/galaxy-inside/make_groups.py
"""
import importlib.util
import os
import struct

import numpy as np

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.normpath(os.path.join(here, "..", "..", ".."))
spec = importlib.util.spec_from_file_location("star_groups", os.path.join(root, "scripts", "star-groups.py"))
sg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sg)
dc = sg.dc

OLDEST = 150.0
# The complexes' and the associations' radii, kpc, and the span of birth times each takes, Myr: the take's young
# particles stand a few kiloparsecs apart and were born over all of the last 150 Myr.
LEVELS = [(5.0, OLDEST), (2.5, OLDEST)]

take = dc.Take(os.path.join(here, "..", "engines", "frames"))
frame = 0
now = take.times[frame]
formation = take.formation
age = (now - formation) * sg.MYR
young = np.nonzero(np.isfinite(formation) & (formation > -1e8) & (formation < 1e8) & (age >= 0) & (age < OLDEST))[0]
young = young[np.argsort(formation[young], kind="stable")]
place = take.positions(frame, young)

founders = []
for radius, span in LEVELS:
    founder = np.empty(len(young), np.int64)
    for k in range(len(young)):
        best, nearest = k, radius
        for j in range(k):
            if founder[j] != j or (formation[young[k]] - formation[young[j]]) * sg.MYR > span:
                continue
            distance = float(np.linalg.norm(place[k] - place[j]))
            if distance < nearest:
                best, nearest = j, distance
        founder[k] = best
    founders.append(founder)

records = np.zeros(len(young), sg.RECORD)
records["anchor"] = place
records["deformation"] = np.array([1, 0, 0, 0, 1, 0, 0, 0, 1], np.float16)
records["complex"] = place[founders[0]] - place
records["association"] = place[founders[1]] - place
records["formed"] = formation[young]
records["particle"] = young
records["founders"][:, 0] = young[founders[0]]
records["founders"][:, 1] = young[founders[1]]
records["galaxy"] = take.galaxy[young]
index = np.arange(len(young))
records["founder"] = (founders[0] == index) * 1 + (founders[1] == index) * 2
records = records[np.argsort(records["particle"])]

out = os.path.join(here, "groups")
os.makedirs(out, exist_ok=True)
with open(os.path.join(out, f"frame-{frame:04d}.groups"), "wb") as f:
    f.write(b"SILLAGEG" + struct.pack("<IIIfff", sg.VERSION, len(records), frame, now, sg.MYR, OLDEST))
    f.write(records.tobytes())
sizes = np.bincount(founders[1])
print(f"{len(young)} young stars in {len(set(founders[0]))} complexes and {len(set(founders[1]))} associations;"
      f" associations of 5 or more: {(sizes >= 5).sum()}, of 2 to 4: {((sizes >= 2) & (sizes < 5)).sum()}")
