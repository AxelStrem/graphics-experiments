"""Builds each mesh's splat occupancy texture: for every node of its splat tree, which rays
(d, p) of the node's whitened frame can have their first hit on the node's own part of
the surface, so the splat shader discards the rest before it runs the node's network.

    python build_occupancy.py [<weights dir | mesh weights dir>] [--only a,b]
                              [--dirs 16] [--disc 64] [--sub 10] [--beta 12]
                              [--reach 1] [--max-val-miss 0.002] [--threads 12]

It is the neural impostor's occupancy (Experiments/NeuralImpostor/tools/build_occupancy.py,
whose lookup it imports and whose builder it follows), node by node: in a node's whitened
frame x' = diag(1 / (k s)) R^T (x - mu) its splat is the unit sphere, the network sees
the ray as d (to the eye) and p (closest to the origin, |p| < 1), and its surface lies at
p + t d, |t| <= 1, exactly the impostor's setting. The points it marks are the node's own
surface points: those of its training views (tools/splat_tree.py's node_dataset) whose
first hit is in its region (splat_tree.assign, as train_splats.py decides a ray's
target), whitened.

Visibility. Marking every own point for every direction, as the impostor does, leaves a
leaf's texture about 70% occupied where its network covers 25-35%: whitening stretches a
patch's thin axis as much as the others, so the patch fills its sphere from nearly every
direction, while most of those rays first hit another part in front (or the patch's
back, which the dataset culls). The ray's first hit is a property of the ray, so the
texture can hold it: a point is marked for a direction part (centre e) only if a training
view within --beta degrees of e (in the whitened frame) saw it as the node's own first
hit. Every training pixel stays covered (its own view is within the part's half angle of
e, which --beta must exceed), and the held-out views measure what lies between views: an
own pixel of a validation view that the texture discards is a hole, and a mesh whose
share of such pixels exceeds --max-val-miss is not written.

Point spacing. The impostor merges its points on a grid of 1/128 of the radius, about its
dataset's pixel. A node's views are framed on its sphere in mesh space, and whitening
stretches each axis by 1 / (k s_j), so in the whitened frame the gap between neighbouring
samples is up to the pixel's size in mesh space over min(k s). Points are merged on a
grid of that size, and the dilation adds the grid's half diagonal, so the samples' holes
stay covered for a flat node too.

Resolution. The occupied region of a leaf is mostly slivers between the parts in front
of it, and the dilation (half the direction part's angle times |s|, plus the grid's half
diagonal: about 0.05 of the sphere's radius) widens slivers a lot, so a finer disc than
the impostor's and smaller direction parts pay: on the barrel's leaf 7, disc 32 / sub 6
leaves 64% of the rays occupied, disc 64 / sub 10 49%, and the ray data alone (no
dilation) about 30%. --reach scales the dilation below the bound, for trying: the
validation views then say how many holes that opens.

Layout. One R8 texture per mesh, a tile per node, the node's index in tree.json's nodes
(its id): tile i is at column i % cols, row i // cols, each tile the impostor's texture of
(dirs * disc)^2 texels. It writes <mesh>/occupancy.png and tree.json's "occupancy":
{"dirs", "disc", "cols", "beta_deg", "tiles"} with each node's figures;
tools/import_weights.gd then saves occupancy.res, which NeuralSplat loads.

Printed per node: the share of all rays crossing the splat that the texture discards
(the work saved); of random crossing rays the node's network covers (alpha logit above
the shader's threshold: -coverage_bias below the root, 0 at the root), the share the
texture discards (there the network draws what is hidden or absent); and the own pixels
of the training views (must be 0) and of the validation views that it discards.
"""
import argparse
import concurrent.futures
import importlib.util
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SPLAT_DIR = os.path.dirname(HERE)
PROJECT_DIR = os.path.dirname(os.path.dirname(SPLAT_DIR))
IMPOSTOR_DIR = os.path.join(PROJECT_DIR, "Experiments", "NeuralImpostor")
# The imported modules are other experiments' tools: leave no __pycache__ beside them.
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(IMPOSTOR_DIR, "train"))
import splat_tree as st  # noqa: E402
import train as imp  # noqa: E402  (the packed network's evaluation)

# The impostor's lookup and builder helpers. Its module has this file's name, so it is
# loaded from its path under another.
_spec = importlib.util.spec_from_file_location(
    "impostor_occupancy", os.path.join(IMPOSTOR_DIR, "tools", "build_occupancy.py"))
imp_occ = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(imp_occ)

# The shader's coverage threshold below the root (neural_splat.gd's coverage_bias).
COVERAGE_BIAS = 2.0


def read_own(tree, node, folder, meta, view, cell):
    """One view of a node, in its whitened frame: the grid keys of its own surface points,
    its direction d, the p of its own pixels whose ray crosses the splat, and the number
    of its pixels whose ray crosses the splat."""
    cov, _, pos = st.read_view(folder, meta, view)
    own = cov.copy()
    if node["parent"] >= 0 and cov.any():
        own[cov] = st.assign(tree, pos[cov])[node["level"]] == node["id"]
    ks = tree["k"] * node["s"]
    size = cov.shape[0]
    c = np.asarray(meta["center"], np.float64)
    r = float(meta["radius"])
    t = 2.0 * (np.arange(size) + 0.5) / size - 1.0
    o = c + r * (t[None, :, None] * np.asarray(view["right"], np.float64)
                 - t[:, None, None] * np.asarray(view["up"], np.float64))
    ow = ((o - node["mu"]) @ node["R"]) / ks
    dw = (np.asarray(view["d"], np.float64) @ node["R"]) / ks
    dn = dw / np.linalg.norm(dw)
    p = ow - (ow @ dn)[..., None] * dn
    cross = (p ** 2).sum(-1) < 1.0
    pts = st.whiten(node, pos[own], tree["k"])
    # Points beyond the sphere (and its grid's reach) no crossing ray can hit within the
    # network's depth range.
    pts = pts[np.linalg.norm(pts, axis=1) <= 1.0 + cell]
    keys = np.unique(np.floor(pts / cell).astype(np.int32), axis=0)
    return keys, dn, p[own & cross], int(cross.sum())


class NodeData:
    """A node's own surface points from its training views, merged on the grid of its
    whitened pixel size, with the points each training view saw; and every view's own
    pixel rays, for the checks."""

    def __init__(self, tree, node, mesh_name, threads):
        folder = st.node_dataset(tree, node, mesh_name)
        meta = st.load_views(folder)
        pixel = 2.0 * float(meta["radius"]) / float(meta["size"])
        self.cell = max(imp_occ.POINT_CELL, pixel / float((tree["k"] * node["s"]).min()))
        views = meta["views"]
        with concurrent.futures.ThreadPoolExecutor(threads) as ex:
            parts = list(ex.map(lambda v: read_own(tree, node, folder, meta, v, self.cell), views))
        train = [i for i, v in enumerate(views) if v.get("split", "train") == "train"]
        val = [i for i, v in enumerate(views) if v.get("split", "train") != "train"]
        keys = np.concatenate([parts[i][0] for i in train])
        uniq, inv = np.unique(keys, axis=0, return_inverse=True)
        inv = inv.reshape(-1)
        self.points = (uniq + 0.5) * self.cell
        bounds = np.cumsum([0] + [len(parts[i][0]) for i in train])
        self.view_points = [inv[bounds[j]:bounds[j + 1]] for j in range(len(train))]
        self.view_dirs = np.stack([parts[i][1] for i in train])
        self.crossing = sum(q[3] for q in parts)

        def rays(ids):
            if not ids:
                return np.zeros((0, 3)), np.zeros((0, 3))
            return (np.concatenate([np.broadcast_to(parts[i][1], parts[i][2].shape) for i in ids]),
                    np.concatenate([parts[i][2] for i in ids]))
        self.train_d, self.train_p = rays(train)
        self.val_d, self.val_p = rays(val)


def build(data, n_dirs, n_disc, sub, beta, reach=1.0):
    """The node's occupancy texture, and the smallest and largest dilation in texels.

    As the impostor's build(): for each direction cell and each of its sub x sub parts,
    every surface point s is marked where a ray of the part's centre direction e through
    it reads the texture, and the mask is dilated by |s| sin(the part's half angle) plus
    the grid's half diagonal. Here only the points that a training view within beta of e
    saw are marked, and the dilation is scaled by reach."""
    occ = np.zeros((n_dirs * n_disc, n_dirs * n_disc), bool)
    texel = 2.0 / n_disc
    gap = data.cell * math.sqrt(3) * 0.5
    points = data.points
    s_max = float(np.linalg.norm(points, axis=1).max()) + gap if len(points) else 0.0
    pts = points.astype(np.float32)
    cos_beta = math.cos(beta)
    spans = []
    for cy in range(n_dirs):
        for cx in range(n_dirs):
            c = imp_occ.cell_centre(np.array([cx]), np.array([cy]), n_dirs)
            right, up = imp_occ.frame(c)
            centres, angles = imp_occ.subcells(cx, cy, n_dirs, sub)
            assert angles.max() < beta, "--beta must exceed a direction part's half angle"
            near = (data.view_dirs @ centres.T) >= cos_beta
            mask = np.zeros((n_disc, n_disc), bool)
            for k, e in enumerate(centres):
                seen = [data.view_points[j] for j in np.nonzero(near[:, k])[0]]
                if not seen:
                    continue
                sel = np.unique(np.concatenate(seen))
                q = pts[sel]
                along = q @ e.astype(np.float32)
                u = q @ right[0].astype(np.float32) - along * float(e @ right[0])
                v = q @ up[0].astype(np.float32) - along * float(e @ up[0])
                tu = np.clip(np.floor((u * 0.5 + 0.5) * n_disc).astype(np.int64), 0, n_disc - 1)
                tv = np.clip(np.floor((v * 0.5 + 0.5) * n_disc).astype(np.int64), 0, n_disc - 1)
                mask[tv, tu] = True
            # A small margin for float rounding at the texel and cell borders.
            radius = (s_max * math.sin(float(angles.max())) + gap) * reach + 1e-3
            k = int(math.ceil(radius / texel))
            spans.append(k)
            occ[cy * n_disc:(cy + 1) * n_disc, cx * n_disc:(cx + 1) * n_disc] = imp_occ.dilate(mask, k)
    return occ, min(spans), max(spans)


def random_rays(n, seed):
    """n rays uniform over the unit disc perpendicular to a uniform direction, as the
    quad's pixels see the splat."""
    rng = np.random.default_rng(seed)
    d = rng.normal(size=(n, 3))
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    a = rng.normal(size=(n, 3))
    a -= (a * d).sum(1, keepdims=True) * d
    a /= np.linalg.norm(a, axis=1, keepdims=True)
    return d, a * np.sqrt(rng.random((n, 1)))


def network_cut(tex, net, node, occ, n_dirs, n_disc, n=100000, seed=0):
    """Of n random crossing rays, the share the texture discards; of those the node's
    network covers, the share the texture discards; and the share the network covers."""
    import torch
    d, p = random_rays(n, seed)
    x = imp.encode(torch.from_numpy(d).float(), torch.from_numpy(p).float(),
                   net["freqs"], net["dir_freqs"]).numpy()
    rows = tex[node["row"]:node["row"] + net["rows_per_node"]]
    logit = imp.mlp_from_texels(rows, net["layout"], net["activation"], x)[:, 0]
    covered = logit > (-COVERAGE_BIAS if node["parent"] >= 0 else 0.0)
    keep = imp_occ.lookup(occ, d, p, n_dirs, n_disc) > 0
    return float((~keep).mean()), float((covered & ~keep).sum()) / max(1, covered.sum()), float(covered.mean())


def build_mesh(mesh_dir, args):
    name = os.path.basename(os.path.normpath(mesh_dir))
    tree_path = os.path.join(mesh_dir, "tree.json")
    raw = json.load(open(tree_path))
    if "net" not in raw:
        print("  %s: not trained, skipped" % name)
        return True
    tree = st.load_tree(tree_path)
    nodes = tree["nodes"]
    assert all(n["id"] == i for i, n in enumerate(nodes)), "node ids must be their indices"
    net = raw["net"]
    tex = np.fromfile(os.path.join(mesh_dir, "weights.bin"), "<f4").reshape(-1, net["tex_width"], 4)
    side = args.dirs * args.disc
    cols = int(math.ceil(math.sqrt(len(nodes))))
    rows = (len(nodes) + cols - 1) // cols
    atlas = np.zeros((rows * side, cols * side), np.uint8)
    tiles = []
    val_missed = val_total = 0
    ok = True
    print("  %s: %d nodes, %d x %d texels" % (name, len(nodes), cols * side, rows * side))
    for n in nodes:
        data = NodeData(tree, n, name, args.threads)
        occ, k_min, k_max = build(data, args.dirs, args.disc, args.sub, math.radians(args.beta), args.reach)
        lookup = imp_occ.lookup
        tr_missed = int((lookup(occ, data.train_d, data.train_p, args.dirs, args.disc) == 0).sum())
        va_missed = int((lookup(occ, data.val_d, data.val_p, args.dirs, args.disc) == 0).sum())
        val_missed += va_missed
        val_total += len(data.val_d)
        empty, cut, net_cov = network_cut(tex, st.node_net(raw, n), n, occ, args.dirs, args.disc)
        print("    node %2d L%d  points %6d  grid %.4f  dilation %d-%d  empty %5.1f%% of rays  "
              "net covers %5.1f%%, %5.2f%% of that cut  own pixels missed: train %d, val %d of %d (%.3f%%)" % (
                  n["id"], n["level"], len(data.points), data.cell, k_min, k_max, 100 * empty,
                  100 * net_cov, 100 * cut, tr_missed, va_missed, len(data.val_d),
                  100.0 * va_missed / max(1, len(data.val_d))))
        sys.stdout.flush()
        if tr_missed:
            print("    FAILED: node %d's texture discards rays of its own training pixels" % n["id"])
            ok = False
        i = n["id"]
        atlas[(i // cols) * side:(i // cols + 1) * side, (i % cols) * side:(i % cols + 1) * side] = occ * 255
        tiles.append({"id": i, "level": n["level"], "empty_rays": round(empty, 4), "net_cut": round(cut, 5),
                      "val_missed": va_missed, "val_own_rays": len(data.val_d)})
    val_share = val_missed / max(1, val_total)
    by_level = {}
    for t in tiles:
        by_level.setdefault(t["level"], []).append(t["empty_rays"])
    print("    empty share by level: %s; validation own pixels discarded %.3f%%" % (
        ", ".join("L%d %.1f%%" % (lv, 100 * float(np.mean(v))) for lv, v in sorted(by_level.items())),
        100 * val_share))
    if val_share > args.max_val_miss:
        print("    FAILED: more than %.3f%% of the validation views' own pixels discarded" % (100 * args.max_val_miss))
        ok = False
    if not ok:
        print("    not written")
        return False
    import cv2
    cv2.imwrite(os.path.join(mesh_dir, "occupancy.png"), atlas)
    raw["occupancy"] = {"dirs": args.dirs, "disc": args.disc, "cols": cols, "sub": args.sub,
                        "beta_deg": args.beta, "reach": args.reach,
                        "val_missed": round(val_share, 6), "tiles": tiles}
    with open(tree_path, "w", newline="\n") as f:
        json.dump(raw, f, indent="\t")
    return True


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("weights", nargs="?", default=st.SPLAT_WEIGHTS)
    ap.add_argument("--only", default="")
    ap.add_argument("--dirs", type=int, default=16)
    ap.add_argument("--disc", type=int, default=64)
    ap.add_argument("--sub", type=int, default=10)
    ap.add_argument("--reach", type=float, default=1.0,
                    help="scale of the dilation; below 1 it is no longer a bound, and the validation views measure the holes")
    ap.add_argument("--beta", type=float, default=12.0,
                    help="degrees from a direction within which a training view's sight of a point counts")
    ap.add_argument("--max-val-miss", type=float, default=0.002,
                    help="largest share of the validation views' own pixels the texture may discard")
    ap.add_argument("--threads", type=int, default=12, help="threads reading the views")
    args = ap.parse_args()

    if os.path.isfile(os.path.join(args.weights, "tree.json")):
        dirs = [args.weights]
    else:
        dirs = [os.path.join(args.weights, n) for n in sorted(os.listdir(args.weights))
                if os.path.isfile(os.path.join(args.weights, n, "tree.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        dirs = [d for d in dirs if os.path.basename(os.path.normpath(d)) in only]
    if not dirs:
        print("build_occupancy: no splat trees found")
        return 1
    print("build_occupancy: %d meshes, %d x %d direction cells of %d x %d texels a node, sub %d, beta %g deg, reach %g" % (
        len(dirs), args.dirs, args.dirs, args.disc, args.disc, args.sub, args.beta, args.reach))
    failed = sum(0 if build_mesh(d, args) else 1 for d in dirs)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
