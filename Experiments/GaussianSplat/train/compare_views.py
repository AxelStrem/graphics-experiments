"""PSNR and SSIM of frames rendered in Godot from a splat copy against the reference
frames of the same cameras: the end-to-end check, through GDGS, tonemapping and glow.

    python compare_views.py <views dir> <replay dir> [--json out.json] [--sheet out.png]

<views dir> is what tools/render_views.gd wrote (transforms.json, images/); <replay dir>
is what its --replay mode wrote from the copy. Every replayed frame is compared with the
frame of the same name in images/, on 8-bit sRGB, per split (val, shot). --sheet lays the
shots and the first held-out views out, reference above replay.
"""
import argparse
import json
import math
import os
import sys

import cv2
import numpy as np


def ssim(a, b):
    a, b = a.astype(np.float64) / 255.0, b.astype(np.float64) / 255.0
    blur = lambda x: cv2.GaussianBlur(x, (11, 11), 1.5)  # noqa: E731
    ma, mb = blur(a), blur(b)
    saa, sbb, sab = blur(a * a) - ma * ma, blur(b * b) - mb * mb, blur(a * b) - ma * mb
    c1, c2 = 0.01 ** 2, 0.03 ** 2
    s = ((2 * ma * mb + c1) * (2 * sab + c2)) / ((ma * ma + mb * mb + c1) * (saa + sbb + c2))
    return float(s.mean())


def psnr(a, b):
    mse = np.mean((a.astype(np.float64) - b.astype(np.float64)) ** 2) / 255.0 ** 2
    return 10.0 * math.log10(1.0 / max(mse, 1e-12))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("views")
    ap.add_argument("replay")
    ap.add_argument("--json", default="")
    ap.add_argument("--sheet", default="")
    args = ap.parse_args()
    with open(os.path.join(args.views, "transforms.json")) as f:
        meta = json.load(f)
    result, sheet_rows = {}, []
    for fr in meta["frames"]:
        name = os.path.basename(fr["file_path"])
        path = os.path.join(args.replay, name)
        if not os.path.exists(path):
            continue
        got = cv2.imread(path)
        ref = cv2.imread(os.path.join(args.views, fr["file_path"]))
        entry = result.setdefault(fr["split"], {"frames": {}})
        entry["frames"][fr["kind"] + ":" + name] = {"psnr": round(psnr(ref, got), 3), "ssim": round(ssim(ref, got), 4)}
        if args.sheet and (fr["split"] == "shot" or len(sheet_rows) < 8):
            sheet_rows.append(cv2.resize(np.vstack([ref, got]), None, fx=0.25, fy=0.25, interpolation=cv2.INTER_AREA))
    for split, entry in result.items():
        vals = list(entry["frames"].values())
        entry["psnr"] = round(float(np.mean([v["psnr"] for v in vals])), 3)
        entry["ssim"] = round(float(np.mean([v["ssim"] for v in vals])), 4)
        print("%-5s %3d frames  PSNR %.2f dB  SSIM %.4f" % (split, len(vals), entry["psnr"], entry["ssim"]))
    if args.json:
        with open(args.json, "w") as f:
            json.dump(result, f, indent=2)
    if args.sheet and sheet_rows:
        cols = 4
        h, w = sheet_rows[0].shape[:2]
        rows = []
        for r in range(0, len(sheet_rows), cols):
            chunk = sheet_rows[r:r + cols] + [np.zeros((h, w, 3), np.uint8)] * (cols - len(sheet_rows[r:r + cols]))
            rows.append(np.hstack(chunk))
        cv2.imwrite(args.sheet, np.vstack(rows))
    return 0 if result else 1


if __name__ == "__main__":
    sys.exit(main())
