"""Lays one shot of the baseline, plain splats and the three shadow variants side by side.

    python Experiments/GaussianSplat/tools/shadow_sheet.py . <Shot> <out.png> <scale>

Run from the project folder; reads Screenshots/<variant>/PropShowcase/<Shot>.png.
"""
import sys
from PIL import Image, ImageDraw

root, shot, out, scale = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
cols = [
    ("baseline", "Screenshots/baseline"),
    ("plain splats", "Screenshots/gaussian_splat"),
    ("mesh shadows", "Screenshots/gaussian_splat_shadows/mesh"),
    ("baked shadows", "Screenshots/gaussian_splat_shadows/baked"),
    ("both", "Screenshots/gaussian_splat_shadows/both"),
]
ims = []
for label, d in cols:
    im = Image.open(f"{root}/{d}/PropShowcase/{shot}.png").convert("RGB")
    im = im.resize((int(im.width * scale), int(im.height * scale)), Image.LANCZOS)
    ImageDraw.Draw(im).text((8, 8), label, fill=(255, 255, 0))
    ims.append(im)
w, h = ims[0].size
sheet = Image.new("RGB", (w * 3, h * 2), (0, 0, 0))
for i, im in enumerate(ims):
    sheet.paste(im, ((i % 3) * w, (i // 3) * h))
sheet.save(out)
