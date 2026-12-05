"""Sanity checks of a neural impostor dataset written by render_dataset.gd.

    python check_dataset.py <dataset dir> [--sheet]

For every mesh folder it checks that each view has its three images, that the coverage
of the albedo pass matches that of the data passes, that normals are unit length and, on
average over the views, face the camera, and that depth stays inside [-1, 1] and is 0
where nothing is covered. With --sheet it also writes <mesh>/sheet.png: albedo, normal
and depth of a few views side by side, to look at.

Reading EXR needs OpenCV (cv2), with OPENCV_IO_ENABLE_OPENEXR set before it is imported.
"""
import json
import os
import sys

os.environ["OPENCV_IO_ENABLE_OPENEXR"] = "1"
import cv2  # noqa: E402
import numpy as np  # noqa: E402


def read_exr(path):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise IOError("cannot read " + os.path.basename(path))
    img = img.astype(np.float32)
    # OpenCV gives BGR(A); the dataset is RGB.
    if img.ndim == 3:
        img = img[..., [2, 1, 0]] if img.shape[2] == 3 else img[..., [2, 1, 0, 3]]
    return img


def read_png(path):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise IOError("cannot read " + os.path.basename(path))
    return img[..., [2, 1, 0, 3]].astype(np.float32) / 255.0


def check_mesh(folder, sheet):
    meta = json.load(open(os.path.join(folder, "views.json")))
    problems = []
    facing, mismatch, depth_min, depth_max, outside = [], [], 1e9, -1e9, 0.0
    tiles = []
    n_views = len(meta["views"])
    for k, view in enumerate(meta["views"]):
        tag = "%04d" % view["index"]
        alb = read_png(os.path.join(folder, "albedo_%s.png" % tag))
        nrm = read_exr(os.path.join(folder, "normal_%s.exr" % tag))
        dep = read_exr(os.path.join(folder, "depth_%s.exr" % tag))
        cov = alb[..., 3] > 0.5
        n = nrm[..., :3]
        data_cov = np.linalg.norm(n, axis=-1) > 0.5
        mismatch.append(np.mean(cov != data_cov))
        if cov.any():
            d = np.array(view["d"], np.float32)
            nd = n[cov] @ d
            facing.append(np.mean(nd > 0.0))
            length = np.linalg.norm(n[cov], axis=-1)
            if abs(length.mean() - 1.0) > 0.01:
                problems.append("view %s: normal length %.3f" % (tag, length.mean()))
            z = dep[..., 0][cov]
            depth_min, depth_max = min(depth_min, z.min()), max(depth_max, z.max())
        else:
            problems.append("view %s: nothing covered" % tag)
        outside = max(outside, float(np.abs(dep[..., 0][~data_cov]).max(initial=0.0)))
        if sheet and k % max(1, n_views // 6) == 0 and len(tiles) < 6:
            rgb = alb[..., :3] * alb[..., 3:4] + 0.25 * (1.0 - alb[..., 3:4])
            nrm_vis = np.where(data_cov[..., None], n * 0.5 + 0.5, 0.25)
            dep_vis = np.where(data_cov, dep[..., 0] * 0.5 + 0.5, 0.25)
            tiles.append(np.concatenate([rgb, nrm_vis, np.repeat(dep_vis[..., None], 3, -1)], 1))
    if depth_min < -1.0 or depth_max > 1.0:
        problems.append("depth out of [-1, 1]: %.3f .. %.3f" % (depth_min, depth_max))
    if outside > 0.0:
        problems.append("depth not 0 outside coverage: %.3f" % outside)
    if max(mismatch) > 0.002:
        problems.append("coverage of albedo and normal passes differs in %.2f%% of pixels" % (100 * max(mismatch)))
    # Smooth vertex normals face slightly away on thin slivers seen edge-on (an open mesh
    # seen from below), so a single view may score low; the mean over views may not.
    if np.mean(facing) < 0.95:
        problems.append("normals facing the camera in only %.0f%% of covered pixels" % (100 * np.mean(facing)))
    if sheet and tiles:
        img = np.clip(np.concatenate(tiles, 0), 0, 1)
        cv2.imwrite(os.path.join(folder, "sheet.png"), (img[..., ::-1] * 255).astype(np.uint8))
    print("%-48s views %4d  facing %.3f (worst view %.2f)  coverage diff %.4f%%  depth %.2f..%.2f  %s" % (
        os.path.basename(folder), n_views, float(np.mean(facing)), min(facing, default=1.0), 100 * float(np.mean(mismatch)),
        depth_min, depth_max, "OK" if not problems else "; ".join(problems)))
    return not problems


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        print(__doc__)
        return 2
    root = args[0]
    ok = True
    for name in sorted(os.listdir(root)):
        folder = os.path.join(root, name)
        if os.path.isfile(os.path.join(folder, "views.json")):
            ok = check_mesh(folder, "--sheet" in sys.argv) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
