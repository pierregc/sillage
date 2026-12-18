# sheet4.py <film|visible> <out>: before / the PR as it was / corrected / a real picture, one view a row
import sys, os
from PIL import Image, ImageDraw, ImageFont
Image.MAX_IMAGE_PIXELS = None
which, out = sys.argv[1:3]
H = os.path.expanduser("~/claude-workspace")
P = H + "/dust-clouds-581/pictures/"
rows = [("00-000", "Vue de la Terre"), ("01-003", "NGC 2207 par la tranche"), ("02-005", "IC 2163 par la tranche"),
        ("03-012", "Le bras du film à 1:40"), ("04-013", "Un bras à 0,3 kpc"), ("05-015", "Dans IC 2163")]
MW = (H + "/dust-clouds-581/fetched/pictures/eso0932a.jpg", "Voie lactée vue de l'intérieur, mosaïque ESO / S. Brunier", "cover")
if which == "film":
    title = "Sillage : nuages, dernière passe, sous le look du film (Webb, lanes)"
    cols = [(H + "/combo-1218/avant", "Avant (film de décembre)"), (H + "/clouds-583/t/fix/lanes-new", "Passe précédente"),
            (H + "/clouds-583/t/last/lanes", "Nouvelle passe"), (None, "Vraie photo")]
    real = [(P + "heic2414b.jpg", "NGC 2207 et IC 2163, Webb (MIRI), cadrage approché", "contain"),
            (P + "weic2427a.jpg", "Sombrero (M104), Webb (MIRI), à 6° de la tranche", "contain"),
            (P + "potw1220a.jpg", "NGC 891, Hubble (pas de tranche vue par Webb dans les références)", "cover"),
            (P + "weic2427a.jpg", "Sombrero (M104), Webb (MIRI) : la vue rasante la plus proche", "cover"),
            None, MW]
else:
    title = "Sillage : nuages, dernière passe, sous le look visible"
    cols = [(H + "/clouds-583/t/fix/visible-before", "Avant (4 tranches, dentelle plate)"), (H + "/clouds-583/t/fix/visible-new", "Passe précédente"),
            (H + "/clouds-583/t/last/visible", "Nouvelle passe"), (None, "Vraie photo")]
    real = [(P + "heic2414a.jpg", "NGC 2207 et IC 2163, Hubble + Webb (pas de Hubble seul en local), cadrage approché", "contain"),
            (P + "potw1220a.jpg", "NGC 891, Hubble (ACS)", "cover"), (P + "potw1228a.jpg", "NGC 4565, Hubble (ACS)", "cover"),
            (P + "heic2506a.jpg", "Sombrero (M104), Hubble : la vue rasante la plus proche", "cover"), None, MW]
cw, ch, top, lab, g, foot = 1200, 675, 150, 56, 24, 130
font = lambda s: ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", s)
sheet = Image.new("RGB", (4 * cw + 3 * g, top + len(rows) * (ch + lab) + foot), (7, 8, 13))
d = ImageDraw.Draw(sheet)
d.text((10, 14), title, fill=(236, 232, 223), font=font(50))
d.text((10, 80), "Colonnes : " + "   |   ".join(c[1] for c in cols) + ".   NGC 2207 à 400,75 Myr, mêmes six vues ; la vraie photo est l'image réelle la plus proche de l'angle.",
       fill=(168, 163, 154), font=font(26))
for i, (k, what) in enumerate(rows):
    y = top + i * (ch + lab)
    d.text((10, y + 10), what, fill=(240, 162, 60), font=font(34))
    for j, (folder, _) in enumerate(cols):
        x = j * (cw + g)
        if folder:
            sheet.paste(Image.open(f"{folder}/key-{k}.00s.png").convert("RGB").resize((cw, ch), Image.LANCZOS), (x, y + lab))
            continue
        r = real[i]
        if r is None:
            d.text((x + 440, y + lab + ch // 2 - 20), "pas d'équivalent", fill=(120, 116, 110), font=font(40))
            continue
        im = Image.open(r[0]).convert("RGB")
        if r[2] == "cover":
            s = max(cw / im.width, ch / im.height)
            im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
            im = im.crop(((im.width - cw) // 2, (im.height - ch) // 2, (im.width - cw) // 2 + cw, (im.height - ch) // 2 + ch))
            sheet.paste(im, (x, y + lab))
        else:
            s = min(0.9 * cw / im.width, 0.9 * ch / im.height)
            im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
            sheet.paste(im, (x + (cw - im.width) // 2, y + lab + (ch - im.height) // 2))
        d.text((x + 10, y + lab + ch - 36), r[1], fill=(236, 232, 223), font=font(24))
y = top + len(rows) * (ch + lab) + 16
d.text((10, y), "Crédits. NGC 2207 : NASA, ESA, CSA, STScI.  Sombrero (Webb) : NASA, ESA, CSA, STScI.  Sombrero (Hubble) : ESA/Hubble & NASA, K. Noll.  "
       "NGC 891 : ESA/Hubble & NASA, remerciements Nick Rose.", fill=(168, 163, 154), font=font(24))
d.text((10, y + 36), "NGC 4565 : ESA/Hubble & NASA.  Voie lactée : ESO/S. Brunier.  Toutes sous CC BY 4.0. Simulations : Sillage.", fill=(168, 163, 154), font=font(24))
sheet.save(out, quality=88); print(sheet.size)
