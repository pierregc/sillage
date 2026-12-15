#!/usr/bin/env python3
"""look_bench.py plan  <bench dir> <space.json> <n> [--seed N] [--around <bench dir>:<top>[:<shrink>]]
look_bench.py run   <bench dir> --scene <take folder> [--flight earth] [--width 1920] [--jobs 6]
look_bench.py table <bench dir> [--top 20]
look_bench.py sheet <bench dir> <out.jpg> [--top 11] [--picture heic2414a.jpg] [--names a,b,c]
look_bench.py one   <look.json> <out.png> --scene <take folder> [--flight earth] [--width 1920]
look_bench.py flight <take folder>            (flights/earth.flight.json at the moment and view of the judge's row.json)
look_bench.py closeups <still 4K.png> <out.jpg> --picture heic2414a.jpg [--label TEXT]

A bench of looks (#561): stills only, a few seconds each, no simulation. `plan` draws n looks as a Latin hypercube over
the fields of a space file round its base look; `run` draws each look's still of the take at the frozen moment
(sillage-render export --flight-keys, under the GPU lock, resumed where it stopped) and judges it with frame_judge.py;
`table` prints the ranking and what each field did (rank correlation with the total and with each part); `sheet` puts
the best beside the picture; `closeups` cuts the four places of the ticket out of a 4K still beside the picture's
(IC 2163's eye, NGC 2207's core, an outer arm with its blue clusters, the arm crossing in front of IC 2163). `--around` packs a second round about the best looks of a first, each range shrunk.

The space file:
  {"base": "ngc2207-webb.look.json",                    a look file, beside the space file or absolute
   "set": {"starCount": 0, "look.spikeIntensity": 0},     fixed changes to the base
   "vary": {"look.brightness": [0.1, 0.8, "log"],        a range, linear or log
            "look.nebulae": [0, 30],
            "look.dustGlowColour": {"a": [0.05, 0.2], "b": [0.0, 0.1]},   a colour: OKLab a and b, brightest channel 1
            "palette.knot": {"a": [-0.05, 0.0], "b": [-0.15, -0.03]},      both galaxies' ramps; palette0. or palette1. for one
            "look.spikePattern": ["even", "webb"]}}       a choice
numpy and Pillow only."""
import argparse
import copy
import csv
import json
import math
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..")
sys.path.insert(0, HERE)
ASPECT = 2983 / 6353


def lab_colour(a, b, L=0.75):
    """A linear sRGB colour from OKLab a and b, scaled so its brightest channel is 1."""
    l_, m_, s_ = L + 0.3963377774 * a + 0.2158037573 * b, L - 0.1055613458 * a - 0.0638541728 * b, L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    rgb = np.array([4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s])
    rgb = np.clip(rgb, 0.0, None)
    return [round(float(v), 4) for v in rgb / max(rgb.max(), 1e-6)]


def put(look, key, value):
    """Sets look.<field>, a top-level field, or palette[.<field>] (both ramps), palette0.<field>, palette1.<field>."""
    head, _, field = key.partition(".")
    if head == "look":
        look["look"][field] = value
    elif head.startswith("palette"):
        for i in ([0, 1] if head == "palette" else [int(head[7:])]):
            look["palette"][i][field] = value
    elif not field:
        look[head] = value
    else:
        raise SystemExit(f"unknown key {key}")


def axes(vary):
    """Every scalar axis of the space: (key, part, lo, hi, log) with part None, 'a', 'b' or 'choice'."""
    out = []
    for key, spec in vary.items():
        if isinstance(spec, dict):
            for part in ("a", "b"):
                out.append((key, part, spec[part][0], spec[part][1], False))
        elif isinstance(spec[0], str):
            out.append((key, "choice", 0, len(spec), False))
        else:
            out.append((key, None, spec[0], spec[1], len(spec) > 2 and spec[2] == "log"))
    return out


def realise(base, fixed, vary, units):
    """A look from the base, the fixed changes and one point of the unit cube; the second result is its row."""
    look, row, colours = copy.deepcopy(base), {}, {}
    for k, v in fixed.items():
        put(look, k, v)
    for (key, part, lo, hi, log), u in zip(axes(vary), units):
        if part == "choice":
            v = vary[key][min(int(u * hi), hi - 1)]
            put(look, key, v); row[key] = v
        elif part in ("a", "b"):
            colours.setdefault(key, {})[part] = lo + u * (hi - lo)
            row[f"{key}.{part}"] = round(lo + u * (hi - lo), 4)
        else:
            v = math.exp(math.log(lo) + u * (math.log(hi) - math.log(lo))) if log else lo + u * (hi - lo)
            v = round(v, 4)
            put(look, key, v); row[key] = v
    for key, ab in colours.items():
        put(look, key, lab_colour(ab["a"], ab["b"]))
    return look, row


def read_table(bench):
    path = os.path.join(bench, "table.csv")
    return list(csv.DictReader(open(path))) if os.path.exists(path) else []


def plan(a):
    space = json.load(open(a.space))
    base_path = space["base"] if os.path.isabs(space["base"]) else os.path.join(os.path.dirname(os.path.abspath(a.space)), space["base"])
    base, fixed, vary = json.load(open(base_path)), space.get("set", {}), space["vary"]
    ax = axes(vary)
    rng = np.random.default_rng(a.seed)
    os.makedirs(os.path.join(a.bench, "looks"), exist_ok=True)
    cube = np.stack([(rng.permutation(a.n) + rng.random(a.n)) / a.n for _ in ax], axis=1)
    if a.around:
        src, top, *rest = a.around.split(":")
        shrink = float(rest[0]) if rest else 0.5
        best = sorted(read_table(src), key=lambda r: -float(r["total"]))[:int(top)]
        centres = []
        for r in best:
            c = []
            for key, part, lo, hi, log in ax:
                name = key if part in (None, "choice") else f"{key}.{part}"
                if name not in r or r[name] == "":
                    c.append(0.5)
                elif part == "choice":
                    c.append((vary[key].index(r[name]) + 0.5) / hi)
                else:
                    v = float(r[name])
                    c.append((math.log(v) - math.log(lo)) / (math.log(hi) - math.log(lo)) if log else (v - lo) / (hi - lo))
            centres.append(np.clip(c, 0, 1))
        for i in range(a.n):
            c = centres[i % len(centres)]
            cube[i] = np.clip(c + (cube[i] - 0.5) * shrink, 0, 1)
            for j, (key, part, *_r) in enumerate(ax):
                if part == "choice":
                    cube[i, j] = c[j]
    rows = []
    for i in range(a.n):
        look, row = realise(base, fixed, vary, cube[i])
        name = f"{a.prefix}{i:03d}"
        look["name"] = name
        json.dump(look, open(os.path.join(a.bench, "looks", name + ".look.json"), "w"), indent=1, sort_keys=True)
        rows.append({"look": name, **row})
    with open(os.path.join(a.bench, "plan.csv"), "a" if os.path.exists(os.path.join(a.bench, "plan.csv")) and a.append else "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader() if f.tell() == 0 else None
        w.writerows(rows)
    json.dump(space, open(os.path.join(a.bench, "space.json"), "w"), indent=1)
    print(f"{a.n} looks over {len(ax)} axes in {a.bench}/looks")


def still(look, out, scene, flight="earth", width=1920):
    """One still: the first key of the flight, at the picture's shape, under the machine's GPU lock."""
    height = round(width * ASPECT / 2) * 2
    with tempfile.TemporaryDirectory() as d:
        cmd = [os.path.join(ROOT, ".build", "dev", "sillage-render"), "export", scene,
               "--look", look, "--flight", flight, "--width", str(width), "--height", str(height), "--flight-keys", d]
        if not os.environ.get("LOOK_BENCH_LOCKED"):  # `run` takes the lock once for its whole batch
            cmd = [os.path.join(HERE, "gpu.sh"), "look still"] + cmd
        r = subprocess.run(cmd, capture_output=True, text=True)
        keys = sorted(f for f in os.listdir(d) if f.startswith("key-00"))
        if r.returncode or not keys:
            sys.stderr.write(r.stdout[-2000:] + r.stderr[-2000:])
            return False
        os.replace(os.path.join(d, keys[0]), out)
    return True


def _judge(path):
    import frame_judge
    return frame_judge.judge(path, frame_judge.load_targets())


def run(a):
    if not os.environ.get("LOOK_BENCH_LOCKED"):  # one turn on the GPU for the batch, not one a still
        os.environ["LOOK_BENCH_LOCKED"] = "1"
        os.execv(os.path.join(HERE, "gpu.sh"), [os.path.join(HERE, "gpu.sh"), "look bench", sys.executable] + sys.argv)
    looks = sorted(f[:-10] for f in os.listdir(os.path.join(a.bench, "looks")) if f.endswith(".look.json"))
    os.makedirs(os.path.join(a.bench, "stills"), exist_ok=True)
    judged_path = os.path.join(a.bench, "judged.json")
    judged = json.load(open(judged_path)) if os.path.exists(judged_path) else {}
    todo = []
    for n in looks:
        png = os.path.join(a.bench, "stills", n + ".png")
        if not os.path.exists(png):
            if os.path.exists(os.path.join(a.bench, "STOP")):
                break
            if not still(os.path.join(a.bench, "looks", n + ".look.json"), png, a.scene, a.flight, a.width):
                print("failed", n); continue
        if n not in judged:
            todo.append(n)
    with ProcessPoolExecutor(a.jobs) as pool:
        for n, row in zip(todo, pool.map(_judge, [os.path.join(a.bench, "stills", n + ".png") for n in todo])):
            judged[n] = {"total": row["total"], "parts": row["parts"], "figures": row["figures"], "pieces": row["pieces"]}
    json.dump(judged, open(judged_path, "w"))
    plan_rows = {r["look"]: r for r in csv.DictReader(open(os.path.join(a.bench, "plan.csv")))} if os.path.exists(os.path.join(a.bench, "plan.csv")) else {}
    rows = []
    for n, j in judged.items():
        f = j["figures"]
        rows.append({"look": n, "total": j["total"], **j["parts"],
                     "lit": f["ruler"]["lit"], "L50": f["ruler"]["L50"], "L99": f["ruler"]["L99"], "saturated": f["ruler"]["saturated"],
                     "red": f["classes"]["red"], "blue": f["classes"]["blue"], "pale": f["classes"]["pale"],
                     "blueKnots": f["knots"]["count"], "veinPc": f["veins"]["thicknessPc"],
                     **{k: v for k, v in plan_rows.get(n, {}).items() if k != "look"}})
    rows.sort(key=lambda r: -r["total"])
    fields = []
    for r in rows:
        fields += [k for k in r if k not in fields]
    with open(os.path.join(a.bench, "table.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader(); w.writerows(rows)
    print(f"{len(rows)} looks judged; best {rows[0]['look']} {rows[0]['total']}")


def ranks(v):
    order = np.argsort(v); r = np.empty(len(v)); r[order] = np.arange(len(v)); return r


def table(a):
    rows = read_table(a.bench)
    parts = ["total", "zones", "palette", "light", "arms", "detail", "knots"]
    print("  ".join(f"{p:>7s}" for p in parts) + "  look")
    for r in rows[:a.top]:
        print("  ".join(f"{float(r[p]):7.3f}" for p in parts) + "  " + r["look"])
    keys = [k for k in rows[0] if "." in k or k in ("starCount", "supersample")]
    print("\nrank correlation of each field with the total and the parts")
    print(f"{'field':34s}" + "".join(f"{p:>8s}" for p in parts))
    for k in keys:
        try:
            v = np.array([float(r[k]) for r in rows])
        except ValueError:
            continue
        if np.ptp(v) == 0:
            continue
        line = f"{k:34s}"
        for p in parts:
            line += f"{np.corrcoef(ranks(v), ranks(np.array([float(r[p]) for r in rows])))[0, 1]:+8.2f}"
        print(line)


def sheet(a):
    from PIL import Image, ImageDraw, ImageFont
    Image.MAX_IMAGE_PIXELS = None
    rows = read_table(a.bench)
    by = {r["look"]: r for r in rows}
    names = a.names.split(",") if a.names else [r["look"] for r in rows[:a.top]]
    tw = 960; th = round(tw * ASPECT)
    font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 22) if os.path.exists("/System/Library/Fonts/Helvetica.ttc") else ImageFont.load_default()
    tiles = []
    if a.picture:
        tiles.append(("Webb + Hubble (heic2414a)", Image.open(a.picture).convert("RGB").resize((tw, th), Image.LANCZOS)))
    if a.blind:  # letters in a shuffled order; the key goes beside the sheet, for after the ranking
        random.Random(a.blind).shuffle(names)
        json.dump({chr(65 + i): {"look": n, "total": float(by[n]["total"])} for i, n in enumerate(names)},
                  open(os.path.splitext(a.out)[0] + ".key.json", "w"), indent=1)
    for i, n in enumerate(names):
        im = Image.open(os.path.join(a.bench, "stills", n + ".png")).convert("RGB").resize((tw, th), Image.LANCZOS)
        tiles.append((chr(65 + i) if a.blind else f"{n}   {float(by[n]['total']):.3f}" if n in by else n, im))
    cols = a.cols; rws = (len(tiles) + cols - 1) // cols
    out = Image.new("RGB", (cols * tw, rws * th))
    for i, (label, im) in enumerate(tiles):
        ImageDraw.Draw(im).text((10, 8), label, font=font, fill=(255, 255, 255), stroke_width=2, stroke_fill=(0, 0, 0))
        out.paste(im, ((i % cols) * tw, (i // cols) * th))
    out.save(a.out, quality=88)
    print(a.out, out.size)


def flight(a):
    """The Earth flight of a judged take: the picture's frame at the judge's best moment."""
    import paper_scene
    row = json.load(open(os.path.join(a.scene, "row.json")))
    os.makedirs(os.path.join(a.scene, "flights"), exist_ok=True)
    out = os.path.join(a.scene, "flights", "earth.flight.json")
    json.dump(paper_scene.earth_flight(row["view"], row["myr"], ASPECT), open(out, "w"), indent=1)
    print(out, row["myr"], "Myr")


# The four places, as (name, x and y of the centre in fractions of the frame's width, kpc across).
PLACES = [("IC 2163's eye", 0.3691, 0.2213, 15.0), ("NGC 2207's core", 0.6569, 0.2415, 11.0),
          ("an outer arm and its blue clusters", 0.66, 0.105, 12.0), ("the arm across IC 2163", 0.477, 0.217, 8.0)]


def closeups(a):
    from PIL import Image, ImageDraw, ImageFont
    Image.MAX_IMAGE_PIXELS = None
    still_im, pic = Image.open(a.still).convert("RGB"), Image.open(a.picture).convert("RGB")
    tw, th = 1280, 800
    font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 26) if os.path.exists("/System/Library/Fonts/Helvetica.ttc") else ImageFont.load_default()
    out = Image.new("RGB", (2 * tw, len(PLACES) * th))
    for row, (name, cx, cy, kpc) in enumerate(PLACES):
        for col, (im, label) in enumerate(((pic, "Webb + Hubble"), (still_im, a.label))):
            w = kpc / 49.0 * im.size[0]; h = w * th / tw
            x, y = cx * im.size[0] - w / 2, cy * im.size[0] - h / 2
            tile = im.crop((round(x), round(y), round(x + w), round(y + h))).resize((tw, th), Image.LANCZOS)
            ImageDraw.Draw(tile).text((14, 10), f"{label}: {name}, {kpc:.0f} kpc across", font=font, fill=(255, 255, 255),
                                      stroke_width=2, stroke_fill=(0, 0, 0))
            out.paste(tile, (col * tw, row * th))
    out.save(a.out, quality=90)
    print(a.out, out.size)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("plan"); p.add_argument("bench"); p.add_argument("space"); p.add_argument("n", type=int)
    p.add_argument("--seed", type=int, default=561); p.add_argument("--around"); p.add_argument("--prefix", default="r1-")
    p.add_argument("--append", action="store_true")
    p = sub.add_parser("run"); p.add_argument("bench"); p.add_argument("--scene", required=True); p.add_argument("--flight", default="earth")
    p.add_argument("--width", type=int, default=1920); p.add_argument("--jobs", type=int, default=6)
    p = sub.add_parser("table"); p.add_argument("bench"); p.add_argument("--top", type=int, default=20)
    p = sub.add_parser("sheet"); p.add_argument("bench"); p.add_argument("out"); p.add_argument("--top", type=int, default=11)
    p.add_argument("--picture"); p.add_argument("--names"); p.add_argument("--cols", type=int, default=3); p.add_argument("--blind", type=int, default=0, help="a seed: letters in a shuffled order, the key beside the sheet")
    p = sub.add_parser("one"); p.add_argument("look"); p.add_argument("out"); p.add_argument("--scene", required=True)
    p.add_argument("--flight", default="earth"); p.add_argument("--width", type=int, default=1920)
    p = sub.add_parser("closeups"); p.add_argument("still"); p.add_argument("out"); p.add_argument("--picture", required=True)
    p.add_argument("--label", default="Sillage")
    p = sub.add_parser("flight"); p.add_argument("scene")
    a = ap.parse_args()
    if a.cmd == "flight":
        return flight(a)
    if a.cmd == "closeups":
        return closeups(a)
    if a.cmd == "one":
        sys.exit(0 if still(a.look, a.out, a.scene, a.flight, a.width) else 1)
    {"plan": plan, "run": run, "table": table, "sheet": sheet}[a.cmd](a)


if __name__ == "__main__":
    main()
