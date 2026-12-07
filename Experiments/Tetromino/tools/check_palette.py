"""Checks that captures of the palette tetromino mosaic hold only palette colours (needs numpy,
Pillow; ffmpeg for clips).

  python check_palette.py [--preset EARTH_16|CUBE_8 | --colours 1a1c20,45474a,...] [--tol N] [--every N] <png or mp4> ...

For each file: the number of distinct colours, and the share of pixels within --tol (per
channel, 0-255 sRGB) of a palette colour. A still should be 100 % at the default tolerance
of 1, which allows for the 16-bit float frame. A clip is lossy, chroma-subsampled H.264,
which smears colours across piece edges, so give it a loose tolerance (24, say) and expect
less than 100 %: its number is for comparing variants, not a proof. Of a clip, every 10th
frame is checked (--every).

The palettes are read from palette/tetromino_palette_effect.gd, so they cannot drift apart.
"""
import argparse
import re
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image

EFFECT = Path(__file__).resolve().parent.parent / "palette" / "tetromino_palette_effect.gd"


def preset(name):
    text = EFFECT.read_text(encoding="utf-8")
    m = re.search(r"const %s := \[(.*?)\]" % re.escape(name), text, re.S)
    if not m:
        raise SystemExit("no palette %s in %s" % (name, EFFECT.name))
    return re.findall(r'"([0-9a-fA-F]{6})"', m.group(1))


def frames(path, every):
    if path.suffix.lower() != ".mp4":
        yield np.asarray(Image.open(path).convert("RGB"), dtype=np.int16)
        return
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
         "-of", "csv=p=0", str(path)], capture_output=True, text=True, check=True).stdout.strip().split(",")
    w, h = int(probe[0]), int(probe[1])
    proc = subprocess.Popen(["ffmpeg", "-v", "error", "-i", str(path), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                            stdout=subprocess.PIPE)
    size = w * h * 3
    n = 0
    while True:
        buf = proc.stdout.read(size)
        if len(buf) < size:
            break
        n += 1
        if (n - 1) % every:
            continue
        yield np.frombuffer(buf, np.uint8).reshape(h, w, 3).astype(np.int16)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--preset", default="EARTH_16")
    parser.add_argument("--colours", help="comma-separated sRGB hex colours, instead of --preset")
    parser.add_argument("--tol", type=int, default=1)
    parser.add_argument("--every", type=int, default=10, help="check every Nth frame of a clip")
    args = parser.parse_args()
    hexes = args.colours.split(",") if args.colours else preset(args.preset)
    pal = np.array([[int(h[i:i + 2], 16) for i in (0, 2, 4)] for h in hexes], dtype=np.int16)

    for path in args.files:
        shares = []
        distinct = 0
        for f in frames(path, max(args.every, 1)):
            px = f.reshape(-1, 3)
            # Per channel distance to the nearest palette colour (Chebyshev).
            d = np.abs(px[:, None, :] - pal[None, :, :]).max(-1).min(-1)
            shares.append((d <= args.tol).mean())
            p32 = px.astype(np.int32)
            distinct = max(distinct, len(np.unique(p32[:, 0] * 65536 + p32[:, 1] * 256 + p32[:, 2])))
        s = np.array(shares)
        print("%s: %d frame(s), up to %d distinct colours, within %d of the palette: mean %.2f%%, min %.2f%%" % (
            path, len(s), distinct, args.tol, s.mean() * 100, s.min() * 100))


if __name__ == "__main__":
    main()
