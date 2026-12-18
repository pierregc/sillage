# sheet.py <combo sheet> <combo after dir> <clouds dir> <out>: before / volume and star field / the clouds too
import sys
from PIL import Image, ImageDraw, ImageFont
combo, after, clouds, out = sys.argv[1:5]
rows = [("00-000", "Vue de la Terre"), ("01-003", "NGC 2207 par la tranche"), ("02-005", "IC 2163 par la tranche"),
        ("03-012", "Le bras du film à 1:40"), ("04-013", "Un bras à 0,3 kpc"), ("05-015", "Dans IC 2163")]
cw, ch, gap, top, lab = 1400, 788, 30, 190, 56
font = lambda s: ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", s)
old = Image.open(combo).convert("RGB")
sheet = Image.new("RGB", (3 * cw + 2 * gap, top + len(rows) * (ch + lab)), (7, 8, 13))
d = ImageDraw.Draw(sheet)
d.text((10, 18), "Sillage : la poussière en nuages (#583), à côté du rendu du 16 décembre", fill=(236, 232, 223), font=font(52))
d.text((10, 88), "NGC 2207 à 400,75 Myr, look visible, poussière ×3. Seule la poussière change entre le milieu et la droite : la dentelle plate "
       "est remplacée par des nuages nés sur le gaz.", fill=(168, 163, 154), font=font(26))
for j, name in enumerate(["Avant : 4 tranches, étoiles uniformes", "16 décembre : volume (#582) + champ d'étoiles (#590)",
                          "Avec les nuages (#583)"]):
    d.text((j * (cw + gap) + 10, 140), name, fill=(236, 232, 223), font=font(32))
for i, (key, what) in enumerate(rows):
    y = top + i * (ch + lab)
    d.text((10, y + 10), what, fill=(240, 162, 60), font=font(34))
    cells = [old.crop((0, 150 + i * (ch + lab) + lab, cw, 150 + (i + 1) * (ch + lab))),
             Image.open(f"{after}/key-{key}.00s.png"), Image.open(f"{clouds}/key-{key}.00s.png")]
    for j, im in enumerate(cells):
        sheet.paste(im.convert("RGB").resize((cw, ch), Image.LANCZOS), (j * (cw + gap), y + lab))
sheet.save(out, quality=88)
print(sheet.size)
