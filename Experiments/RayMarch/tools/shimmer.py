"""How much the ray marched detail flickers, from raymarch_test.gd's `dolly` frames.

    python Experiments/RayMarch/tools/shimmer.py <out>/dolly

In a slow move, a pixel's brightness changes little from frame to frame. For each setting
it prints the mean difference to the supersampled reference (its error, in levels of 255),
and the mean change of that error between frames: the flicker that the reference, which
shows the same move, does not have. Lower is steadier.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

root = Path(sys.argv[1])


def load(folder):
    return np.stack([np.asarray(Image.open(f).convert("L"), np.float32) for f in sorted(folder.glob("*.png"))])


for ref_dir in sorted(root.glob("*_reference")):
    shot = ref_dir.name[: -len("_reference")]
    ref = load(ref_dir)
    print(shot)
    for d in sorted(root.glob(shot + "_*")):
        if d == ref_dir:
            continue
        err = load(d) - ref
        flicker = np.abs(np.diff(err, axis=0))
        print(f"  {d.name[len(shot) + 1:]:8s} error {np.abs(err).mean():5.2f}  flicker {flicker.mean():5.2f}  "
              f"pixels jumping over 30 levels {100 * (flicker > 30).mean():5.2f}%")
