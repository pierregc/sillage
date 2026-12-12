"""blind_sheet.py <scene folders...> --out sheet.jpg --key key.json [--view FILE | --view scene:REL] [--span DEG]
[--picture DIR] [--image FILE] [--after-passage LO:HI] [--no-gates] [--seed N] [--jobs J]:
a sheet for ranking scenes by eye with no names and no scores (#557).

Each scene is judged (judge.py, the same options) and drawn at its judged moment and view as a plain density picture
in the picture's frame: old stars cream, gas red, stars formed 10 to 100 Myr ago blue, knots under 10 Myr pink, each
on an asinh stretch. The tiles are shuffled and labelled A, B, C..., the picture itself is one more tile labelled
"picture", and the key (letter to scene, moment, gates and scores) is written to --key, apart from the sheet.
--view scene:match/ngc2207.json takes each scene's own file (for takes that are not in the sky's frame)."""
import argparse, json, os, random, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import judge as J  # noqa: E402

TW, TH, BAND = 768, 360, 40
COLOURS = {"light": (1.0, 0.88, 0.72), "gas": (1.0, 0.30, 0.25), "blue": (0.45, 0.65, 1.0), "hii": (1.0, 0.45, 0.85)}
GAINS = {"light": 1.0, "gas": 0.8, "blue": 0.7, "hii": 0.7}


class Frame:
    def __init__(self, w, h, kpc):
        self.W, self.H, self.kpc = w, h, kpc
        self.ppk = w / kpc


def render(take, i, view, kpc):
    fr = take.frame(i)
    maps, _ = J.take_maps(fr, view, Frame(TW, TH, kpc), take)
    rgb = np.zeros((TH, TW, 3))
    for k, c in COLOURS.items():
        a = J.blur(maps[k], 1.2)
        ref = np.percentile(a[a > 0], 99.5) if (a > 0).any() else 1.0
        v = np.arcsinh(a / max(ref, 1e-12) * 30) / np.arcsinh(30) * GAINS[k]
        rgb += np.clip(v, 0, 1.5)[..., None] * np.array(c)
    return Image.fromarray((np.clip(rgb, 0, 1) ** 0.9 * 255).astype(np.uint8), "RGB")


def font(size):
    for f in ("DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "Arial Bold.ttf",
              "/System/Library/Fonts/Helvetica.ttc"):
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            pass
    return ImageFont.load_default()


def labelled(im, text):
    tile = Image.new("RGB", (TW, TH + BAND), (18, 18, 18))
    tile.paste(im.resize((TW, TH)), (0, BAND))
    ImageDraw.Draw(tile).text((12, 6), text, fill=(235, 235, 235), font=font(26))
    return tile


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("scenes", nargs="+")
    ap.add_argument("--out", required=True); ap.add_argument("--key", required=True)
    ap.add_argument("--view", default=os.path.join(J.REF, "earth-view.json"))
    ap.add_argument("--span", type=float, default=10.0)
    ap.add_argument("--picture", default=os.path.join(J.REF, "picture"))
    ap.add_argument("--weights", default=os.path.join(J.REF, "judge-weights.json"))
    ap.add_argument("--image", default=os.path.join(J.REPO, "references/catalogue/images/heic2414a.jpg"))
    ap.add_argument("--after-passage"); ap.add_argument("--from", dest="lo", type=float); ap.add_argument("--to", dest="hi", type=float)
    ap.add_argument("--stride", type=int, default=1); ap.add_argument("--every", type=int, default=4)
    ap.add_argument("--no-gates", action="store_true")
    ap.add_argument("--seed", type=int)
    ap.add_argument("--jobs", type=int, default=min(4, os.cpu_count() or 1))
    a = ap.parse_args()
    pic = J.Picture(a.picture); weights = J.load_weights(a.weights)
    entries = []
    for s in a.scenes:
        vf = os.path.join(s, a.view[6:]) if a.view.startswith("scene:") else a.view
        take = J.Take(s, a.every)
        idx = J.window(take, a)
        best, rows = J.run(s, J.read_view(vf), a.span, pic, weights, idx, a.every, not a.no_gates, take, quiet=True, jobs=a.jobs)
        row = best or max(rows, key=lambda r: r["total"])
        im = render(take, row["frame"], row["view"], pic.kpc)
        entries.append((s, row, best is None, im))
        print(f"{os.path.basename(os.path.normpath(s))}: {row['myr']:.1f} Myr, total {row['total']:.3f}"
              f"{' (fails a gate)' if best is None else ''}", file=sys.stderr)
    rng = random.Random(a.seed) if a.seed is not None else random.SystemRandom()
    rng.shuffle(entries)
    letters = [chr(ord("A") + k) for k in range(len(entries))]
    tiles = [labelled(Image.open(a.image).convert("RGB"), "picture")]
    key = {"sheet": os.path.basename(a.out), "letters": {}}
    for L, (s, row, dropped, im) in zip(letters, entries):
        tiles.append(labelled(im, L))
        key["letters"][L] = {"scene": os.path.abspath(s), "myr": row["myr"], "after_passage": row["after_passage"],
                             "passes": row["passes"] and not dropped, "total": row["total"], "scores": row["scores"],
                             "gates": {k: v["pass"] for k, v in row["gates"].items()}, "view": row["view"]}
    cols = 3 if len(tiles) > 4 else 2
    nrow = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * TW + (cols + 1) * 8, nrow * (TH + BAND) + (nrow + 1) * 8), (0, 0, 0))
    for k, t in enumerate(tiles):
        sheet.paste(t, (8 + (k % cols) * (TW + 8), 8 + (k // cols) * (TH + BAND + 8)))
    sheet.save(a.out, quality=90)
    json.dump(key, open(a.key, "w"), indent=1)
    print(f"{a.out}: {len(entries)} scenes and the picture; key in {a.key}")


if __name__ == "__main__":
    main()
