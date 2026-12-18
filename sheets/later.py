# later.py <dir> <out>: the same crop of two stills 5 Myr apart, side by side
import sys
from PIL import Image, ImageDraw, ImageFont
d, out = sys.argv[1:3]
font = lambda s: ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", s)
box = (1900, 600, 3100, 1500)
cw, ch, top = 1800, 1350, 150
sheet = Image.new("RGB", (2 * cw + 30, top + ch), (7, 8, 13)); g = ImageDraw.Draw(sheet)
g.text((10, 18), "Les mêmes nuages 5 Myr plus tard", fill=(236, 232, 223), font=font(52))
g.text((10, 88), "NGC 2207 vue de la Terre, détail à l'échelle 1,5. Gauche : 400,75 Myr. Droite : 405,75 Myr. Les nuages doivent se retrouver un à un, déplacés avec le bras.",
       fill=(168, 163, 154), font=font(26))
for j, n in enumerate(["key-00-000.00s.png", "key-01-001.00s.png"]):
    sheet.paste(Image.open(f"{d}/{n}").convert("RGB").crop(box).resize((cw, ch), Image.LANCZOS), (j * (cw + 30), top))
sheet.save(out, quality=88); print(sheet.size)
