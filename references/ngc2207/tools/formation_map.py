#!/usr/bin/env python3
"""Where a take's gas forms its stars (#561): the figures and the maps behind the choice of a star formation rule.

formation_map.py radii <take folder> <myr>
formation_map.py map   <out.jpg> <myr> <max age Myr> <take folder>...
formation_map.py cells <out.jpg> <myr> <take folder> <gas particle mass> <cell gas>

`radii` prints, by age, how many stars the gas has formed in each galaxy and how far from its nucleus (median, share
inside 1 and 3 kpc), then where the gas left is. `map` draws each take's unformed gas in red, 60 kpc across around the
pair in the simulation's own x and y, and the stars younger than the age in cyan. `cells` emulates the density a rule
with `gasCell` reads (the unformed gas of the smallest octree cell around a particle that holds that many, over the
cell's volume) and draws the gas over the densities that hold 10, 20, 35 and 50 % of it: where such a rule would form.
The gas particle mass is in code units, a galaxy's mass times its `diskMassFraction` and `dustMassFraction` over its
gas particles. Needs numpy and Pillow."""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import judge as J  # noqa: E402

AGES = ((0, 5), (5, 10), (10, 25), (25, 50), (50, 100), (100, 300), (300, 1e9))
HALF, RED, CYAN = 30.0, (0.9, 0.45, 0.4), (0.3, 0.9, 1.0)


def load(folder, myr):
    """The take at the frame nearest `myr`. A take over 2 GB is read one particle in four, as the judge reads it."""
    every = 1 if os.path.getsize(os.path.join(folder, "take.sillage")) < 2e9 else 4
    take = J.Take(folder, every=every)
    frame = take.frame(int(np.argmin(abs(take.times - myr))))
    return take, frame, every


def radii(folder, myr):
    take, fr, _ = load(folder, myr)
    t = fr["t"]; form = take.form[take.gas]; galaxy = take.galaxy[take.gas]; xyz = fr["gas"]
    formed = form <= t
    print(f"{t:.0f} Myr: {int(formed.sum())} of {len(form)} gas particles read have formed stars ({formed.mean():.1%})")
    for lo, hi in AGES:
        cells = []
        for k in (0, 1):
            m = formed & (form > t - hi) & (form <= t - lo) & (galaxy == k)
            r = np.linalg.norm(xyz[m] - fr["cores"][k], axis=1)
            cells.append(f"{int(m.sum()):7d}  r50 {np.median(r) if m.any() else 0:5.1f}  <1 kpc {np.mean(r < 1) if m.any() else 0:.2f}"
                         f"  <3 kpc {np.mean(r < 3) if m.any() else 0:.2f}")
        print(f"age {lo:>4}-{hi:<6g}", " | ".join(cells))
    for k in (0, 1):
        r = np.linalg.norm(xyz[~formed & (galaxy == k)] - fr["cores"][k], axis=1)
        print(f"gas left, galaxy {k}: r50 {np.median(r):.1f}  r90 {np.percentile(r, 90):.1f}  <3 kpc {np.mean(r < 3):.2f}")


def grey(counts):
    g = np.log1p(counts) / np.log1p(max(np.percentile(counts, 99.9), 1))
    return np.stack([g * c for c in RED], -1).clip(0, 1)


def pixels(xyz, centre, n):
    x = ((xyz[:, 0] - centre[0] + HALF) / (2 * HALF) * n).astype(int)
    y = ((centre[1] + HALF - xyz[:, 1]) / (2 * HALF) * n).astype(int)
    return x, y, (x >= 0) & (x < n) & (y >= 0) & (y < n)


def sheet(tiles, out, cols):
    from PIL import Image
    n = tiles[0].size[0]; rows = (len(tiles) + cols - 1) // cols
    page = Image.new("RGB", (cols * n, rows * n))
    for k, im in enumerate(tiles):
        page.paste(im, ((k % cols) * n, (k // cols) * n))
    page.save(out, quality=88)
    print(out)


def tile(rgb, label):
    from PIL import Image, ImageDraw
    im = Image.fromarray((rgb * 255).astype(np.uint8))
    ImageDraw.Draw(im).text((8, 6), label, fill=(255, 255, 255))
    return im


def draw_map(out, myr, age, folders, n=900):
    tiles = []
    for folder in folders:
        take, fr, _ = load(folder, myr)
        t = fr["t"]; form = take.form[take.gas]; xyz = fr["gas"]
        formed = form <= t; young = formed & (form > t - age)
        centre = (fr["cores"][0] + fr["cores"][1]) / 2
        x, y, ok = pixels(xyz, centre, n)
        counts = np.zeros((n, n)); m = ok & ~formed; np.add.at(counts, (y[m], x[m]), 1)
        rgb = grey(counts)
        m = ok & young
        for dy in (-1, 0, 1):   # a knot is three pixels wide
            for dx in (-1, 0, 1):
                rgb[(y[m] + dy).clip(0, n - 1), (x[m] + dx).clip(0, n - 1)] = CYAN
        tiles.append(tile(rgb, f"{os.path.basename(os.path.normpath(folder))}  {t:.0f} Myr  {int(young.sum())} under {age:.0f} Myr, "
                               f"{int(formed.sum())} formed of {len(form)}"))
    sheet(tiles, out, min(3, len(tiles)))


def cell_density(xyz, mass, need, every, root=1024.0, depth=16):
    """Each particle's gas density as a rule with `gasCell` reads it: the deepest octree cell holding `need`."""
    q = np.floor((xyz + root / 2) / root * 2 ** depth).astype(np.int64).clip(0, 2 ** depth - 1)
    density = np.zeros(len(xyz)); done = np.zeros(len(xyz), bool)
    for level in range(depth, 2, -1):
        c = q >> (depth - level)
        _, inverse, count = np.unique((c[:, 0] << 40) | (c[:, 1] << 20) | c[:, 2], return_inverse=True, return_counts=True)
        held = count[inverse] * every
        ok = ~done & (held >= need)
        density[ok] = held[ok] * mass / (root / 2 ** level) ** 3
        done |= ok
    return density


def draw_cells(out, myr, folder, mass, need, n=800):
    take, fr, every = load(folder, myr)
    t = fr["t"]; xyz = fr["gas"][take.form[take.gas] > t]
    density = cell_density(xyz, mass, need, every)
    print("density at the 10th, 25th, 50th, 75th, 90th, 95th and 99th percentile of the gas:",
          " ".join(f"{v:.2e}" for v in np.percentile(density, [10, 25, 50, 75, 90, 95, 99])))
    centre = (fr["cores"][0] + fr["cores"][1]) / 2
    x, y, ok = pixels(xyz, centre, n)
    counts = np.zeros((n, n)); np.add.at(counts, (y[ok], x[ok]), 1)
    tiles = []
    for share in (0.1, 0.2, 0.35, 0.5):
        threshold = np.percentile(density, 100 * (1 - share))
        rgb = grey(counts); m = ok & (density >= threshold); rgb[y[m], x[m]] = CYAN
        tiles.append(tile(rgb, f"{os.path.basename(os.path.normpath(folder))} {t:.0f} Myr: gas over {threshold:.2e} "
                               f"({share:.0%} of it), cells of {need}"))
    sheet(tiles, out, 2)


def main(argv):
    if len(argv) >= 3 and argv[0] == "radii":
        radii(argv[1], float(argv[2]))
    elif len(argv) >= 5 and argv[0] == "map":
        draw_map(argv[1], float(argv[2]), float(argv[3]), argv[4:])
    elif len(argv) == 6 and argv[0] == "cells":
        draw_cells(argv[1], float(argv[2]), argv[3], float(argv[4]), int(argv[5]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
