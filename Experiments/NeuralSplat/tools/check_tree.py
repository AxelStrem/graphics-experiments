"""Checks each mesh's splat tree against the views rendered for its nodes.

    python check_tree.py [<weights dir | mesh weights dir>] [--only a,b] [--step 2] [--sheet]

For every node, root included (whose views are the mesh's impostor dataset), it reads
every --step-th view of the node's dataset (render_dataset.gd --trees) and finds, for
each covered pixel, the surface point it hits and whose region that point is in
(splat_tree.assign, the rule training uses too). It reports:
- own: the share of the node's covered pixels that are its own region's; the rest are
  other parts of the mesh, in front of it or around it. And "in splat": the same share
  among the covered pixels whose ray crosses the node's splat, the rays its network is
  trained and drawn on.
- outside: own pixels whose point lies outside the node's splat (its 3-sigma ellipsoid),
  and the largest whitened radius among own pixels. The splat must hold its whole region,
  so a mesh fails if any own pixel lies more than --tol (default 2%) outside it.
- that every view of the node's dataset is there and that the node has own pixels.

With --sheet it writes Experiments/NeuralSplat/data/_preview/<mesh>/nodes.png: for each
node, the view with the most own pixels among those read, its own pixels tinted with the
node's colour, the rest dimmed, and the splat's outline.
"""
import argparse
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import splat_tree as st  # noqa: E402
import cv2  # noqa: E402

TILE = 192


def ellipse_outline(node, k, meta, view, size):
    """The splat's silhouette in a view's pixels: the ellipsoid seen along -d."""
    c = np.asarray(meta["center"], np.float64)
    r = float(meta["radius"])
    basis = np.stack([view["right"], view["up"]], 1)
    a = node["R"] @ np.diag((k * node["s"]) ** 2) @ node["R"].T
    t = np.linspace(0, 2 * np.pi, 96)
    pts = np.linalg.cholesky(basis.T @ a @ basis) @ np.stack([np.cos(t), np.sin(t)])
    uv = (pts.T + (node["mu"] - c) @ basis) / r
    return np.stack([(uv[:, 0] + 1) * 0.5 * size, (1 - uv[:, 1]) * 0.5 * size], -1)


def check_node(tree, node, name, args):
    folder = st.node_dataset(tree, node, name)
    if not os.path.isfile(os.path.join(folder, "views.json")):
        return None, ["node %d: no views at %s" % (node["id"], folder)], None
    meta = st.load_views(folder)
    problems = []
    views = meta["views"]
    missing = [v["index"] for v in views
               if not os.path.isfile(os.path.join(folder, "albedo_%04d.png" % v["index"]))
               or not os.path.isfile(os.path.join(folder, "depth_%04d.exr" % v["index"]))]
    if missing:
        problems.append("node %d: %d views missing" % (node["id"], len(missing)))
        return None, problems, None
    covered = own = outside = through = own_through = 0
    worst = 0.0
    best = (-1, None)
    for view in views[::args.step]:
        cov, alb, pos = st.read_view(folder, meta, view)
        pts = pos[cov]
        if len(pts) == 0:
            continue
        mine = st.assign(tree, pts)[node["level"]] == node["id"]
        covered += len(pts)
        own += int(mine.sum())
        # Whether each pixel's ray crosses the splat: in the whitened frame, the line's
        # closest approach to the origin is inside the unit sphere.
        wp = st.whiten(node, pts, tree["k"])
        wd = (np.asarray(view["d"], np.float64) @ node["R"]) / (tree["k"] * node["s"])
        wd /= np.linalg.norm(wd)
        hit = ((wp - np.outer(wp @ wd, wd)) ** 2).sum(1) < 1.0
        through += int(hit.sum())
        own_through += int((hit & mine).sum())
        if mine.any():
            m = np.sqrt((st.whiten(node, pts[mine], tree["k"]) ** 2).sum(1))
            worst = max(worst, float(m.max()))
            outside += int((m > 1.0 + args.tol).sum())
        if args.sheet and mine.sum() > best[0]:
            mask = np.zeros(cov.shape, bool)
            mask[cov] = mine
            best = (int(mine.sum()), (view, cov, alb, mask))
    if own == 0:
        problems.append("node %d: no own pixels in any view" % node["id"])
    if outside:
        problems.append("node %d: %d own pixels outside its splat (largest radius %.4f)" % (node["id"], outside, worst))
    stats = {"covered": covered, "own": own, "through": through, "own_through": own_through,
             "outside": outside, "worst": worst}
    tile = None
    if args.sheet and best[1] is not None:
        view, cov, alb, mask = best[1]
        size = cov.shape[0]
        col = st.node_colors(len(tree["nodes"]))[node["id"]][::-1] / 255.0  # BGR -> RGB
        rgb = np.where(cov[..., None], alb * 0.35 + 0.1, 0.15)
        rgb[mask] = alb[mask] * 0.5 + col * 0.5
        img = (np.clip(rgb[..., ::-1], 0, 1) * 255).astype(np.uint8).copy()
        poly = ellipse_outline(node, tree["k"], meta, view, size)
        cv2.polylines(img, [poly.astype(np.int32)], True, (255, 255, 255), 1, cv2.LINE_AA)
        img = cv2.resize(img, (TILE, TILE), interpolation=cv2.INTER_AREA)
        cv2.putText(img, "node %d (L%d)" % (node["id"], node["level"]), (4, 14),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.4, (255, 255, 255), 1, cv2.LINE_AA)
        tile = img
    return stats, problems, tile


def check_mesh(tree_path, args):
    tree = st.load_tree(tree_path)
    name = tree["mesh_name"]
    t0 = time.time()
    problems, tiles, lines = [], [], []
    for node in tree["nodes"]:
        stats, probs, tile = check_node(tree, node, name, args)
        problems += probs
        if tile is not None:
            tiles.append(tile)
        if stats is not None:
            lines.append("    node %2d  L%d  own %5.1f%% of %8d covered, %5.1f%% in splat  outside %d  largest radius %.4f" % (
                node["id"], node["level"], 100.0 * stats["own"] / max(stats["covered"], 1), stats["covered"],
                100.0 * stats["own_through"] / max(stats["through"], 1), stats["outside"], stats["worst"]))
    print("  %s: %s, %.1f s" % (name, "ok" if not problems else "FAILED", time.time() - t0))
    for line in lines:
        print(line)
    for p in problems:
        print("    problem: " + p)
    if args.sheet and tiles:
        cols = 7
        while len(tiles) % cols:
            tiles.append(np.zeros_like(tiles[0]))
        rows = [np.concatenate(tiles[i:i + cols], 1) for i in range(0, len(tiles), cols)]
        out = os.path.join(st.SPLAT_DATA, "_preview", name, "nodes.png")
        os.makedirs(os.path.dirname(out), exist_ok=True)
        cv2.imwrite(out, np.concatenate(rows, 0))
    return not problems


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("weights", nargs="?", default=st.SPLAT_WEIGHTS)
    ap.add_argument("--only", default="")
    ap.add_argument("--step", type=int, default=2, help="read every n-th view")
    # The splats are fitted to the surface the root's 256 px views sample. A sliver seen
    # edge-on in them can show a little more of itself in a node's closer views: up to
    # 1.8% past the splat for the PropShowcase meshes, on a few pixels.
    ap.add_argument("--tol", type=float, default=0.02, help="how far outside the unit sphere, whitened, an own pixel may lie")
    ap.add_argument("--sheet", action="store_true")
    args = ap.parse_args()
    if os.path.isfile(os.path.join(args.weights, "tree.json")):
        trees = [os.path.join(args.weights, "tree.json")]
    else:
        trees = [os.path.join(args.weights, n, "tree.json") for n in sorted(os.listdir(args.weights))
                 if os.path.isfile(os.path.join(args.weights, n, "tree.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        trees = [t for t in trees if os.path.basename(os.path.dirname(t)) in only]
    failed = [t for t in trees if not check_mesh(t, args)]
    print("check_tree: %d meshes, %d failed" % (len(trees), len(failed)))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
