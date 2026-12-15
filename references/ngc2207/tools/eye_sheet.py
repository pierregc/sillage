"""eye_sheet.py <out.jpg> <scene>@<Myr|best>[:label] ... [--columns N]: the take's maps in the picture's frame, no renderer
(#572). Each tile: the stars' light (grey, 2.2 decades), the gas not yet formed (red), the stars under 100 Myr (blue),
from the scene's view.json with NGC 2207 on its mark. The first tile is the picture's own layers. `best` is the frame of
eye.csv that passes the four gates with the best IC 2163 score."""
import csv, os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import judge as J


def tone(m, decades, top=99.7):
    m = J.blur(m.astype(float), 0.8); r = np.percentile(m[m > 0], top) if (m > 0).any() else 1
    return np.clip(1 + np.log10(np.maximum(m / r, 1e-9)) / decades, 0, 1)


def tile(light, gas, blue, label, pic, marks):
    L, G, B = tone(light, 2.2), tone(gas, 1.6), tone(blue, 1.4)
    rgb = np.stack([0.75 * L + 0.75 * G, 0.75 * L + 0.2 * G + 0.25 * B, 0.65 * L + 0.2 * G + 0.8 * B], -1)
    im = Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).resize((pic.W * 2, pic.H * 2), Image.LANCZOS)
    d = ImageDraw.Draw(im)
    for x, y in marks:
        d.ellipse([2 * x - 5, 2 * y - 5, 2 * x + 5, 2 * y + 5], outline=(0, 255, 0))
    d.text((8, 6), label, fill=(255, 255, 255), font=ImageFont.load_default(20))
    return im


def main(argv):
    out, cols = argv[0], 2
    if "--columns" in argv:
        i = argv.index("--columns"); cols = int(argv[i + 1]); del argv[i:i + 2]
    pic = J.Picture(os.path.join(J.REF, "picture"))
    tiles = [tile(pic.maps["light"], pic.maps["gas"], pic.maps["blue"], "picture (light, dust, blue layers)", pic, pic.nuclei)]
    for spec in argv[1:]:
        s, _, rest = spec.partition("@"); t, _, label = rest.partition(":")
        if t == "best":
            rows = list(csv.DictReader(open(os.path.join(s, "eye.csv"))))
            good = [r for r in rows if r["gates"] == "++++"] or rows
            t = max(good, key=lambda r: float(r["ic2163"]))["myr"]
        take = J.Take(s); fr = take.frame(int(np.argmin(abs(take.times - float(t)))))
        v = J.pinned(J.read_view(os.path.join(s, "view.json")), fr["cores"][0], pic.nuclei[0], pic.W)
        m, geo = J.take_maps(fr, v, pic, take)
        name = label or os.path.basename(os.path.normpath(s))
        after = "" if take.peri is None else f", {fr['t'] - take.peri:+.0f} after the passage"
        tiles.append(tile(m["light"], m["gas"], m["blue"] + m["hii"], f"{name}  {fr['t']:.0f} Myr{after}", pic, pic.nuclei))
    w, h = tiles[0].size; rows = -(-len(tiles) // cols)
    sheet = Image.new("RGB", (w * cols, h * rows))
    for k, t in enumerate(tiles):
        sheet.paste(t, (k % cols * w, k // cols * h))
    sheet.save(out, quality=90)


if __name__ == "__main__":
    main(sys.argv[1:])
