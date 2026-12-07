"""Checks a clip of the dynamic tetromino mosaic made in a debug view (needs numpy, ffmpeg).

  python check_dynamic.py invalid <clip.mp4>   magenta pixels per frame: the INVALID view
  python check_dynamic.py changes <clip.mp4>   share of tinted pixels per frame: the CHANGES view
  python check_dynamic.py fillers <clip.mp4>   share of white pixels per frame: the FILLERS view
                                               of the fixed-colour mosaic

INVALID paints magenta wherever the tiling is broken, so a valid tiling gives 0 pixels in
every frame. CHANGES tints a piece red for 15 frames after it last changed, fading out;
the tinted share of the frame is a measure of how much of the tiling changes per frame (each
change stays visible for up to 15 frames, so the changed share per frame is about 1/8 of it).
FILLERS draws the 1-cell fillers white and the rest dark, so the white share is the share of
the frame in fillers (a little under, for their dark outlines).
A lossy clip blurs the colours, so the thresholds are loose.
"""
import subprocess
import sys

import numpy as np


def frames(path):
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
         "-of", "csv=p=0", path], capture_output=True, text=True, check=True).stdout.strip().split(",")
    w, h = int(probe[0]), int(probe[1])
    proc = subprocess.Popen(["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                            stdout=subprocess.PIPE)
    size = w * h * 3
    while True:
        buf = proc.stdout.read(size)
        if len(buf) < size:
            break
        yield np.frombuffer(buf, np.uint8).reshape(h, w, 3).astype(np.int16)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("invalid", "changes", "fillers"):
        print(__doc__)
        sys.exit(2)
    kind, path = sys.argv[1:]
    counts = []
    for f in frames(path):
        r, g, b = f[..., 0], f[..., 1], f[..., 2]
        if kind == "invalid":
            mask = (r > 200) & (b > 200) & (g < 90)
        elif kind == "fillers":
            mask = (r > 160) & (g > 160) & (b > 160)
        else:
            mask = (r > 150) & (r - np.maximum(g, b) > 110)
        counts.append(mask.mean())
    c = np.array(counts)
    if kind == "invalid":
        n = (c > 0).sum()
        print("%d frames, %d with magenta pixels, most %.0f px" % (len(c), n, c.max() * f.shape[0] * f.shape[1]))
    else:
        print("%d frames, %s share of the frame: mean %.3f%%, p95 %.3f%%, max %.3f%%" % (
            len(c), "white" if kind == "fillers" else "tinted", c.mean() * 100, np.percentile(c, 95) * 100, c.max() * 100))


if __name__ == "__main__":
    main()
