"""How much the ray marched detail flickers, from raymarch_test.gd's `dolly` frames.

    python Experiments/RayMarch/tools/shimmer.py <out>/dolly [reference|smooth]

In a slow move, a pixel's brightness changes little from frame to frame. For each setting
it prints the mean difference to the supersampled reference (its error, in levels of 255),
and the mean change of that error between frames: the flicker that the reference, which
shows the same move, does not have. Lower is steadier. Where only a solid moves (*_mover),
it looks at the part of the picture around it.

"reference" (the default) has all the detail there is, "smooth" only the levels that the
default setting shows: against it, the error is aliasing, blur and ghosting alone.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

root = Path(sys.argv[1])
against = sys.argv[2] if len(sys.argv) > 2 else "reference"


def load(folder):
    return np.stack([np.asarray(Image.open(f).convert("L"), np.float32) for f in sorted(folder.glob("*.png"))])


for ref_dir in sorted(root.glob("*_" + against)):
    shot = ref_dir.name[: -len("_" + against)]
    ref = load(ref_dir)
    part = np.s_[:, :, :]
    if shot.endswith("_mover"):
        ys, xs = np.nonzero(np.ptp(ref, axis=0) > 8)
        pad = ref.shape[2] // 40
        part = np.s_[:, max(ys.min() - pad, 0):ys.max() + pad, max(xs.min() - pad, 0):xs.max() + pad]
    print(shot, "x".join(str(n) for n in ref[part].shape[:0:-1]))
    for d in sorted(root.glob(shot + "_*")):
        if d.name in (shot + "_reference", shot + "_smooth"):
            continue
        err = (load(d) - ref)[part]
        flicker = np.abs(np.diff(err, axis=0))
        print(f"  {d.name[len(shot) + 1:]:12s} error {np.abs(err).mean():5.2f}  flicker {flicker.mean():5.2f}  "
              f"pixels jumping over 30 levels {100 * (flicker > 30).mean():5.2f}%")
