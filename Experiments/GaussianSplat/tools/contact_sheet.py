"""Lays one shot of every splat look side by side, labelled, in one image.

    python Experiments/GaussianSplat/tools/contact_sheet.py <Scene> <Shot> [--cols 4] [--width 480]

Reads Screenshots/baseline/<Scene>/<Shot>.png, the unstyled splats
(Screenshots/gaussian_splat/<Scene>/<Shot>.png, if captured) and every
Screenshots/gaussian_splat_<look>/<Scene>/<Shot>.png that capture_looks.tscn wrote, and
writes Screenshots/gaussian_splat_looks_<Scene>_<Shot>.png. Run from the project folder.
Needs Pillow.
"""

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

LOOKS_DIR = Path("Experiments/GaussianSplat/looks")
SHOTS = Path("Screenshots")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("scene")
    parser.add_argument("shot")
    parser.add_argument("--cols", type=int, default=4)
    parser.add_argument("--width", type=int, default=480)
    args = parser.parse_args()

    tiles = [("baseline (meshes)", SHOTS / "baseline"), ("splats, no style", SHOTS / "gaussian_splat")]
    tiles += [(p.stem, SHOTS / f"gaussian_splat_{p.stem}") for p in sorted(LOOKS_DIR.glob("*.tres"))]
    tiles = [(label, d / args.scene / f"{args.shot}.png") for label, d in tiles]
    tiles = [(label, f) for label, f in tiles if f.exists()]
    if len(tiles) < 3:
        print(f"contact_sheet: no look captures of {args.scene}/{args.shot}", file=sys.stderr)
        return 1

    first = Image.open(tiles[0][1])
    w = args.width
    h = round(first.height * w / first.width)
    label_h = 22
    rows = (len(tiles) + args.cols - 1) // args.cols
    sheet = Image.new("RGB", (args.cols * w, rows * (h + label_h)), (24, 24, 24))
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype("arial.ttf", 15)
    except OSError:
        font = ImageFont.load_default()
    for i, (label, f) in enumerate(tiles):
        x = (i % args.cols) * w
        y = (i // args.cols) * (h + label_h)
        sheet.paste(Image.open(f).convert("RGB").resize((w, h), Image.LANCZOS), (x, y + label_h))
        draw.text((x + 6, y + 3), label, fill=(235, 235, 235), font=font)
    out = SHOTS / f"gaussian_splat_looks_{args.scene}_{args.shot}.png"
    sheet.save(out)
    print(f"contact_sheet: {out} ({len(tiles)} tiles)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
