"""How many pixels one ray for a block of them could stand for, from micro_test.gd's `count_blocks`.

    python Experiments/RayMarch/tools/micro_count.py <out>

For blocks of 4, 8 and 16 pixels it predicts each pixel's place and normal from the four rays around it, and
compares them with the pixel's own. In percent of the pixels that show the form:
  near    the place is right within 4 pixels' width, near enough for one more call of the formula to put it right
  exact   within one pixel's width
  normal  near, and the normal is right within 15 degrees
"""
import sys
from pathlib import Path

import numpy as np

WIDE, HIGH = 1920, 1080
tan = np.tan(np.radians(30.0))
pixel = 2.0 * tan / HIGH
x = ((np.arange(WIDE) + 0.5) / WIDE * 2 - 1) * tan * WIDE / HIGH
y = ((np.arange(HIGH) + 0.5) / HIGH * 2 - 1) * tan
long = np.sqrt(1 + x[None, :] ** 2 + y[:, None] ** 2).astype(np.float32)


def normals(a):
    n = np.stack([a[..., 1], a[..., 2], 1 - abs(a[..., 1]) - abs(a[..., 2])], -1)
    fold = np.maximum(-n[..., 2:], 0)
    n[..., :2] -= np.where(n[..., :2] >= 0, fold, -fold)
    return n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-6)


print(f"{'':24s}{'covers':>7s}" + "".join(f"{f'{b}: near':>10s}{'exact':>7s}{'normal':>7s}" for b in (4, 8, 16)))
for path in sorted(Path(sys.argv[1]).glob("*.raw")):
    a = np.fromfile(path, np.float16).reshape(HIGH, WIDE, 4).astype(np.float32)
    hit = a[..., 0] > 0
    n = normals(a)
    # Over its depth, a plane is straight on the screen.
    inverse = np.where(hit, long / np.maximum(a[..., 0], 1e-6), 0)
    line = f"{path.stem:24s}{100 * hit.mean():6.0f}%"
    for b in (4, 8, 16):
        rows, cols = np.arange(b // 2, HIGH, b), np.arange(b // 2, WIDE, b)
        v = (np.arange(HIGH) - b // 2) / b
        u = (np.arange(WIDE) - b // 2) / b
        r = np.clip(v.astype(int), 0, len(rows) - 2)
        c = np.clip(u.astype(int), 0, len(cols) - 2)
        fv, fu = np.clip(v - r, 0, 1)[:, None], np.clip(u - c, 0, 1)[None, :]
        got = 0
        slope = 0
        all_hit = np.ones((HIGH, WIDE), bool)
        for dy, wy in ((0, 1 - fv), (1, fv)):
            for dx, wx in ((0, 1 - fu), (1, fu)):
                at = np.ix_(rows[r + dy], cols[c + dx])
                w = (wy * wx).astype(np.float32)
                got = got + w * inverse[at]
                slope = slope + w[..., None] * n[at]
                all_hit &= hit[at]
        t = np.where(all_hit, long / np.maximum(got, 1e-6), -1)
        off = abs(t - a[..., 0]) / (pixel * np.maximum(a[..., 0], 1e-6))
        slope = slope / np.maximum(np.linalg.norm(slope, axis=-1, keepdims=True), 1e-6)
        same = (slope * n).sum(-1) > np.cos(np.radians(15))
        near = hit & all_hit & (off < 4)
        whole = hit.sum()
        line += f"{100 * near.sum() / whole:9.0f}%{100 * (near & (off < 1)).sum() / whole:6.0f}%{100 * (near & same).sum() / whole:6.0f}%"
    print(line)
