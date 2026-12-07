"""Puts the captures of one scene from several runs side by side, a row a shot.

    python Experiments/NeuralSplat/tools/side_by_side.py <scene> <label>=<dir> [<label>=<dir> ...] --out <png> [--width 640]

Each <dir> is a capture output folder (Tools/capture/capture.tscn --out), holding
<scene>/<Shot>.png. The shots are those of the first folder, in name order; a column
missing a shot gets a grey tile. Each tile is scaled to --width pixels across and
labelled with its column's label and the shot's name. For example, the neural splats
against the baseline and the impostors:

    python Experiments/NeuralSplat/tools/side_by_side.py PropShowcase \
        baseline=Screenshots/baseline impostor=Screenshots/neural_impostor \
        splat=Screenshots/neural_splat levels=Screenshots/neural_splat_levels \
        --out Screenshots/neural_splat/PropShowcase_side_by_side.png
"""

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageDraw


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("scene")
    ap.add_argument("columns", nargs="+", help="<label>=<capture folder>")
    ap.add_argument("--out", required=True)
    ap.add_argument("--width", type=int, default=640)
    args = ap.parse_args()

    cols = []
    for c in args.columns:
        label, sep, folder = c.partition("=")
        if not sep:
            print(f"side_by_side: column {c!r} is not <label>=<dir>", file=sys.stderr)
            return 2
        cols.append((label, Path(folder) / args.scene))
    shots = sorted(p.name for p in cols[0][1].glob("*.png"))
    if not shots:
        print(f"side_by_side: no shots in {cols[0][1]}", file=sys.stderr)
        return 1

    first = Image.open(cols[0][1] / shots[0])
    w = args.width
    h = round(first.height * w / first.width)
    sheet = Image.new("RGB", (w * len(cols), h * len(shots)), (0, 0, 0))
    draw = ImageDraw.Draw(sheet)
    for r, shot in enumerate(shots):
        for c, (label, folder) in enumerate(cols):
            path = folder / shot
            if path.exists():
                tile = Image.open(path).convert("RGB").resize((w, h), Image.LANCZOS)
            else:
                tile = Image.new("RGB", (w, h), (64, 64, 64))
            sheet.paste(tile, (c * w, r * h))
            text = f"{label}  {Path(shot).stem}"
            x, y = c * w + 6, r * h + 4
            # A dark box under the label keeps it legible over bright sky.
            box = draw.textbbox((x, y), text)
            draw.rectangle((box[0] - 3, box[1] - 2, box[2] + 3, box[3] + 2), fill=(0, 0, 0))
            draw.text((x, y), text, fill=(255, 255, 255))
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    sheet.save(args.out)
    print(f"side_by_side: {len(shots)} shots x {len(cols)} columns -> {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
