"""Builds each mesh's tree of Gaussian splats from its neural impostor dataset.

    python build_tree.py [<impostor dataset dir | mesh dir>] [--out <weights dir>]
                         [--levels 3] [--branch 4] [--only a,b] [--sheet]

The dataset is Experiments/NeuralImpostor/data (tools/render_dataset.gd); it is the
default. For each mesh, every covered pixel of every `--step`-th train view gives a
surface point. The points are thinned to one per voxel of one dataset pixel, so that
each stands for about the same area, then to at most `--points` at random.

The tree (splat_tree.py gives what it means):
- The root's region is all the points. A node is split by k-means (k = --branch, on
  positions only) into children, down to --levels levels in all, unless its region holds
  fewer than --min-points of all the points or its splat is smaller than --min-radius of
  the mesh's radius.
- A node's splat is the smallest ellipsoid holding its region's points (Khachiyan's
  algorithm on their convex hull), with no semi-axis below --floor of the mesh's radius,
  and each semi-axis grown by one dataset pixel, so that surface between the sampled
  points stays inside too. Its Gaussian has that centre and those axes, and k = 3
  standard deviations on each semi-axis: s = semi-axis / 3.

Per mesh, <out>/<mesh>/tree.json holds the mesh and its object frame (from views.json)
and per node: id, parent, level, children, centroid (its k-means centre; the root's is
its mean), mu, R (3 x 3, columns the axes, longest first, a rotation), s (k s are the
semi-axes), growth (how far the ellipsoid was grown to hold every point after the
iteration stopped), the number of points in its
region and the share of all points, and `frame`: the sphere (centre mu, radius
k max(s) x 1.02) its training views are framed on. With --sheet, a preview goes to
Experiments/NeuralSplat/data/_preview/<mesh>/tree.png: a row per level, the points
seen down the x, y and z axes, coloured by node, with each splat's outline.
"""
import argparse
import json
import os
import sys
import time

import numpy as np
from scipy.spatial import ConvexHull

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import splat_tree as st  # noqa: E402
import cv2  # noqa: E402  (splat_tree sets the EXR switch before it is imported)

K_SIGMA = 3.0
FRAME_MARGIN = 1.02


def gather_points(folder, step, max_points, rng):
    meta = st.load_views(folder)
    train = [v for v in meta["views"] if v["split"] == "train"][::step]
    pts, cols = [], []
    for view in train:
        cov, alb, pos = st.read_view(folder, meta, view)
        pts.append(pos[cov])
        cols.append(alb[cov])
    pts = np.concatenate(pts).astype(np.float64)
    cols = np.concatenate(cols)
    pixel = 2.0 * meta["radius"] / meta["size"]
    # One point per voxel of one dataset pixel: views overlap, and the points of a
    # surface seen in many of them would otherwise outweigh the rest.
    keys = np.floor((pts - pts.min(0)) / pixel).astype(np.int64)
    _, first = np.unique(keys, axis=0, return_index=True)
    pts, cols = pts[first], cols[first]
    raw = len(first)
    if len(pts) > max_points:
        pick = rng.choice(len(pts), max_points, replace=False)
        pts, cols = pts[pick], cols[pick]
    return meta, pts, cols, pixel, raw


def kmeans(points, k, rng, iters=40):
    """Plain k-means with k-means++ seeding. Returns the centres, after a last
    assignment, and each point's cluster; empty clusters are dropped."""
    centres = [points[rng.integers(len(points))]]
    for _ in range(1, k):
        d2 = np.min(((points[:, None] - np.asarray(centres)[None]) ** 2).sum(-1), 1)
        if d2.sum() <= 0.0:
            break
        centres.append(points[rng.choice(len(points), p=d2 / d2.sum())])
    centres = np.asarray(centres)
    for _ in range(iters):
        lab = ((points[:, None] - centres[None]) ** 2).sum(-1).argmin(1)
        new = np.array([points[lab == j].mean(0) if np.any(lab == j) else centres[j]
                        for j in range(len(centres))])
        if np.allclose(new, centres):
            break
        centres = new
    lab = ((points[:, None] - centres[None]) ** 2).sum(-1).argmin(1)
    keep = [j for j in range(len(centres)) if np.any(lab == j)]
    centres = centres[keep]
    lab = ((points[:, None] - centres[None]) ** 2).sum(-1).argmin(1)
    return centres, lab


def mvee(points, tol=1e-4, max_iter=5000):
    """Khachiyan's minimum-volume enclosing ellipsoid of the points: its centre and the
    matrix A with (x - c)^T A (x - c) <= 1 inside."""
    n, dim = points.shape
    q = np.vstack([points.T, np.ones(n)])
    u = np.full(n, 1.0 / n)
    for _ in range(max_iter):
        x = (q * u) @ q.T
        m = np.einsum("ij,ji->i", q.T @ np.linalg.inv(x), q)
        j = int(m.argmax())
        step = (m[j] - dim - 1.0) / ((dim + 1.0) * (m[j] - 1.0))
        u *= 1.0 - step
        u[j] += step
        if step < tol:
            break
    c = points.T @ u
    a = np.linalg.inv((points.T * u) @ points - np.outer(c, c)) / dim
    return c, a


def fit_gaussian(points, floor, pixel):
    """The node's splat: the smallest ellipsoid holding its region's points, with no
    semi-axis below `floor`, grown by `pixel`. Its Gaussian has sigma = semi-axis / k.

    The ellipsoid of k = 3 standard deviations of the points themselves is not used: for
    points spread over a surface it reaches well past them (3 sigma of an even spread is
    1.7 times its half-width), larger than the mesh's bounding sphere for the root."""
    mu0 = points.mean(0)
    w, v = np.linalg.eigh(np.cov((points - mu0).T) if len(points) > 3 else np.eye(3) * floor ** 2)
    pts = points
    # A flat region has no volume: thicken it by the floor along its normal, so that the
    # ellipsoid exists and keeps its minimum thickness.
    if np.sqrt(max(w[0], 0.0)) < floor:
        pts = np.vstack([points + floor * v[:, 0], points - floor * v[:, 0]])
    try:
        hull = pts[ConvexHull(pts, qhull_options="QJ").vertices]
    except Exception:
        hull = pts[np.random.default_rng(0).choice(len(pts), min(len(pts), 4000), replace=False)]
    c, a = mvee(hull)
    # Its axes, longest first, as a rotation; Khachiyan stops a little short, so grow
    # it until it holds every point exactly.
    ev, rot = np.linalg.eigh(a)
    order = np.argsort(ev)
    ev, rot = ev[order], rot[:, order]
    if np.linalg.det(rot) < 0.0:
        rot[:, 2] = -rot[:, 2]
    semi = np.maximum(1.0 / np.sqrt(np.maximum(ev, 1e-30)), floor)
    y = (points - c) @ rot / semi
    growth = max(1.0, float(np.sqrt((y ** 2).sum(1)).max()))
    # An ellipsoid grown by `pixel` on every semi-axis holds every point within `pixel`
    # of the smaller one (the Minkowski sum with a ball lies inside it).
    semi = semi * growth + pixel
    return c, rot, semi / K_SIGMA, growth


def build(points, radius, pixel, args, rng):
    n_all = len(points)
    nodes = []

    def add(idx, parent, level, centroid):
        mu, rot, s, growth = fit_gaussian(points[idx], args.floor * radius, pixel)
        node = {
            "id": len(nodes), "parent": parent, "level": level, "children": [],
            "centroid": centroid if centroid is not None else points[idx].mean(0),
            "mu": mu, "R": rot, "s": s, "growth": growth,
            "points": int(len(idx)), "share": len(idx) / n_all,
            "frame": {"center": mu, "radius": K_SIGMA * float(s.max()) * FRAME_MARGIN},
        }
        nodes.append(node)
        return node

    queue = [(add(np.arange(n_all), -1, 0, None), np.arange(n_all))]
    while queue:
        node, idx = queue.pop(0)
        if node["level"] + 1 >= args.levels:
            continue
        if len(idx) < args.min_points * n_all or K_SIGMA * node["s"].max() < args.min_radius * radius:
            continue
        centres, lab = kmeans(points[idx], args.branch, rng)
        if len(centres) < 2:
            continue
        for j, c in enumerate(centres):
            child = add(idx[lab == j], node["id"], node["level"] + 1, c)
            node["children"].append(child["id"])
            queue.append((child, idx[lab == j]))
    return nodes


def to_json(x):
    if isinstance(x, np.ndarray):
        return x.tolist()
    if isinstance(x, dict):
        return {k: to_json(v) for k, v in x.items()}
    if isinstance(x, list):
        return [to_json(v) for v in x]
    if isinstance(x, (np.floating, np.integer)):
        return x.item()
    return x


def draw_sheet(tree, points, path, tile=360):
    """A row per level, the points seen down x, y and z, coloured by node, with every
    splat of that level outlined."""
    nodes = tree["nodes"]
    labels = st.assign(tree, points)
    colors = st.node_colors(len(nodes))
    # Framed on the root's splat, which holds everything else.
    centre = nodes[0]["mu"]
    half = K_SIGMA * float(nodes[0]["s"].max()) * 1.05
    rows = []
    for level in range(tree["levels"]):
        tiles = []
        for axis in range(3):
            i, j = [a for a in range(3) if a != axis]
            img = np.full((tile, tile, 3), 40, np.uint8)
            # Far points first, so near ones cover them.
            order = np.argsort(points[:, axis])
            xy = (points[order][:, [i, j]] - centre[[i, j]]) / half
            px = ((xy[:, 0] * 0.5 + 0.5) * (tile - 1)).astype(int)
            py = ((0.5 - xy[:, 1] * 0.5) * (tile - 1)).astype(int)
            img[py, px] = colors[labels[level][order]]
            t = np.linspace(0, 2 * np.pi, 96)
            for n in nodes:
                if n["level"] != level:
                    continue
                a = n["R"] @ np.diag((K_SIGMA * n["s"]) ** 2) @ n["R"].T
                sub = a[np.ix_([i, j], [i, j])]
                ell = np.linalg.cholesky(sub + 1e-12 * np.eye(2)) @ np.stack([np.cos(t), np.sin(t)])
                ell = (ell.T + n["mu"][[i, j]] - centre[[i, j]]) / half
                poly = np.stack([(ell[:, 0] * 0.5 + 0.5) * (tile - 1),
                                 (0.5 - ell[:, 1] * 0.5) * (tile - 1)], -1)
                cv2.polylines(img, [poly.astype(np.int32)], True,
                              tuple(int(c) for c in colors[n["id"]]), 1, cv2.LINE_AA)
            cv2.putText(img, "level %d, down %s" % (level, "xyz"[axis]), (6, 16),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.45, (230, 230, 230), 1, cv2.LINE_AA)
            tiles.append(img)
        rows.append(np.concatenate(tiles, 1))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    cv2.imwrite(path, np.concatenate(rows, 0))


def build_mesh(folder, args):
    rng = np.random.default_rng(args.seed)
    t0 = time.time()
    meta, points, cols, pixel, raw = gather_points(folder, args.step, args.points, rng)
    nodes = build(points, float(meta["radius"]), pixel, args, rng)
    name = meta["mesh_name"]
    tree = {
        "mesh_name": name,
        "mesh": meta["mesh"],
        "materials": meta["materials"],
        "center": meta["center"],
        "radius": meta["radius"],
        "k": K_SIGMA,
        "levels": 1 + max(n["level"] for n in nodes),
        "branch": args.branch,
        "points": int(len(points)),
        "source": os.path.relpath(folder, st.PROJECT_DIR).replace("\\", "/"),
        "regions": "a point is a node's own if, at every level from the root down, it is "
                   "nearest to that node's ancestor's centroid among its siblings' centroids",
        "frame": "x' = diag(1 / (k s)) R^T (x - mu) maps the splat (3 sigma) to the unit sphere",
        "nodes": nodes,
    }
    out = os.path.join(args.out, name)
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, "tree.json"), "w") as f:
        json.dump(to_json(tree), f, indent="\t")
    per_level = [sum(1 for n in nodes if n["level"] == lv) for lv in range(tree["levels"])]
    print("  %s: %d points (%d before the cap), nodes per level %s, %.1f s" % (
        name, len(points), raw, per_level, time.time() - t0))
    for n in nodes:
        print("    node %2d  level %d  parent %2d  share %5.1f%%  semi-axes %s  growth %.3f" % (
            n["id"], n["level"], n["parent"], 100 * n["share"],
            np.array2string(K_SIGMA * n["s"] / meta["radius"], precision=3), n["growth"]))
    root_vol = np.prod(K_SIGMA * nodes[0]["s"]) / meta["radius"] ** 3
    print("    root splat / bounding sphere volume: %.2f" % root_vol)
    if args.sheet:
        sheet_tree = st.load_tree(os.path.join(out, "tree.json"))
        draw_sheet(sheet_tree, points, os.path.join(st.SPLAT_DATA, "_preview", name, "tree.png"))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("data", nargs="?", default=st.IMPOSTOR_DATA)
    ap.add_argument("--out", default=st.SPLAT_WEIGHTS)
    ap.add_argument("--levels", type=int, default=3)
    ap.add_argument("--branch", type=int, default=4)
    ap.add_argument("--step", type=int, default=1, help="use every n-th train view")
    ap.add_argument("--points", type=int, default=200000)
    ap.add_argument("--min-points", type=float, default=0.02)
    ap.add_argument("--min-radius", type=float, default=0.05)
    ap.add_argument("--floor", type=float, default=0.03)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--only", default="")
    ap.add_argument("--sheet", action="store_true")
    args = ap.parse_args()
    if os.path.isfile(os.path.join(args.data, "views.json")):
        folders = [args.data]
    else:
        folders = [os.path.join(args.data, n) for n in sorted(os.listdir(args.data))
                   if os.path.isfile(os.path.join(args.data, n, "views.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        folders = [f for f in folders if os.path.basename(f) in only]
    print("build_tree: %d meshes, %d levels, branch %d -> %s" % (len(folders), args.levels, args.branch, args.out))
    for folder in folders:
        build_mesh(folder, args)


if __name__ == "__main__":
    main()
