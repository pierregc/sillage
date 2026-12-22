#!/usr/bin/env python3
"""make_clouds.py: the dust clouds of the engines' small take, for the dust-volume fixture (#586).

scripts/dust-clouds.py reads the gas's mean flow between stored frames, and the small take holds one moment.
This shows it that moment twice, a time unit apart, so that its gas stands still: each cloud is where its
particle is, neither turned nor stretched. The take's particles stand a kiloparsec apart, too far for a young
star to reach a cloud, so the three clouds nearest each star of the last 40 Myr are moved to 0.1, 0.2 and 0.3 kpc
from it, where its bubble fades them (#585), and are lit by it. The format is dust-clouds.py's. laws.json,
written by hand, gives these few clouds a size of 0.15 kpc and three levels of clumps, enough to be seen at 128x72.

    uv run --with numpy --with scipy python Tests/Fixtures/dust-volume/make_clouds.py
"""
import importlib.util
import os
import tempfile

import numpy as np

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.normpath(os.path.join(here, "..", "..", ".."))
spec = importlib.util.spec_from_file_location("dust_clouds", os.path.join(root, "scripts", "dust-clouds.py"))
dc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dc)


class Still(dc.Take):
    def __init__(self, folder):
        super().__init__(folder)
        self.frames, self.times = 2, np.array([self.times[0] - 1.0, self.times[0]])

    def positions(self, frame, which):
        return super().positions(0, which)


take = Still(os.path.join(here, "..", "engines", "frames"))
gas = np.nonzero(take.component == dc.GAS)[0]
bearers = gas[dc.h64(gas.astype(np.uint64) + np.uint64(977)) % np.uint64(dc.EVERY) == 0]
out = os.path.join(here, "clouds")
os.makedirs(out, exist_ok=True)
file = os.path.join(out, "frame-0000.clouds")
with tempfile.TemporaryDirectory() as work:
    dc.prepare(take, 1, gas, bearers, work, file, print, lace_from=0)

with open(file, "rb") as f:
    head = bytearray(f.read(32))
    records = np.frombuffer(f.read(), dc.RECORD).copy()
# The take's own frame, the first.
head[16:20] = bytes(4)
age = (take.times[1] - take.formation) * dc.MYR
young = np.nonzero(np.isin(take.component, (1, dc.GAS)) & (age > 0.0) & (age < 40.0))[0]
free = np.ones(len(records), bool)
for star, place in zip(young, take.positions(1, young)):
    away = records["centre"] - place
    far = np.linalg.norm(away, axis=1)
    near = np.argsort(np.where(free, far, np.inf), kind="stable")[:3]
    free[near] = False
    records["centre"][near] = place + away[near] / far[near][:, None] * np.array([[0.1], [0.2], [0.3]])
    records["lit"][near] = 3.0
with open(file, "wb") as f:
    f.write(head + records.tobytes())
print(f"{len(young)} young stars, {np.count_nonzero(~free)} clouds in their bubbles")
