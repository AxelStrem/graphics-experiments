"""Shared code of the neural splat tools: reading a dataset view, and a mesh's splat tree.

A splat tree (tree.json, written by build_tree.py) splits a mesh's surface into regions,
level by level. Each node is a 3D Gaussian: its mean `mu`, its axes `R` (the columns of a
3 x 3 rotation) and its scales `s`, all in the mesh's local space. Its splat is the
ellipsoid of k = 3 standard deviations, which holds every surface point of its region;
the whitened frame x' = diag(1 / (k s)) R^T (x - mu) maps that ellipsoid to the unit
sphere.

Regions: the root's region is the whole surface. A node's children split its region by
nearest centroid: a point of the node's region belongs to the child whose `centroid` is
the nearest of its siblings'. So whether a point is a node's own is decided by walking
down from the root, and `assign` does exactly that for many points at once; the
training (train/) and the checks share it, so they cannot disagree.

Dataset views are the ones render_dataset.gd writes (its header gives the format): the
covered pixel in column i, row j of a W x W view hits the surface at
    center + radius * (u * right + v * up + depth * d),
    u = 2 (i + 0.5) / W - 1,  v = 1 - 2 (j + 0.5) / W.
"""
import json
import os

os.environ["OPENCV_IO_ENABLE_OPENEXR"] = "1"
import cv2  # noqa: E402
import numpy as np  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
SPLAT_DIR = os.path.dirname(HERE)
PROJECT_DIR = os.path.dirname(os.path.dirname(SPLAT_DIR))
IMPOSTOR_DATA = os.path.join(PROJECT_DIR, "Experiments", "NeuralImpostor", "data")
SPLAT_DATA = os.path.join(SPLAT_DIR, "data")
SPLAT_WEIGHTS = os.path.join(SPLAT_DIR, "weights")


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


def load_views(folder):
    with open(os.path.join(folder, "views.json")) as f:
        return json.load(f)


def read_view(folder, meta, view, normals=False):
    """One view's coverage (H x W bool), albedo (H x W x 3, sRGB), and the surface point
    of every pixel in the mesh's local space (H x W x 3; meaningless where uncovered).
    With normals, also the object-space normals.

    A pixel is covered only where the albedo pass and the data passes both cover it. On
    a few silhouette pixels they disagree (check_dataset.py allows 0.2%), and where only
    the albedo covers it, its depth reads 0: a point on the plane through the centre,
    which may lie far from the surface."""
    tag = "%04d" % view["index"]
    alb = read_png(os.path.join(folder, "albedo_%s.png" % tag))
    dep = read_exr(os.path.join(folder, "depth_%s.exr" % tag))
    nrm = read_exr(os.path.join(folder, "normal_%s.exr" % tag))[..., :3]
    size = alb.shape[0]
    c = np.asarray(meta["center"], np.float32)
    r = float(meta["radius"])
    d = np.asarray(view["d"], np.float32)
    right = np.asarray(view["right"], np.float32)
    up = np.asarray(view["up"], np.float32)
    t = 2.0 * (np.arange(size, dtype=np.float32) + 0.5) / size - 1.0
    u = t[None, :, None]
    v = -t[:, None, None]
    pos = c + r * (u * right + v * up + dep[..., :1] * d)
    cov = (alb[..., 3] > 0.5) & ((nrm ** 2).sum(-1) > 0.25)
    out = (cov, alb[..., :3], pos)
    if normals:
        out += (nrm,)
    return out


def load_tree(path):
    with open(path) as f:
        tree = json.load(f)
    for n in tree["nodes"]:
        n["mu"] = np.asarray(n["mu"], np.float64)
        n["R"] = np.asarray(n["R"], np.float64)
        n["s"] = np.asarray(n["s"], np.float64)
        n["centroid"] = np.asarray(n["centroid"], np.float64)
    return tree


def node_net(raw_tree, node):
    """The network description of a node's level in a trained tree.json: its entry of
    `net_levels` (train_splats.py --level-arch: each level may have its own width, depth
    and encoding), or `net` for a tree trained before levels had their own."""
    levels = raw_tree.get("net_levels")
    if levels:
        return levels[min(int(node["level"]), len(levels) - 1)]
    return raw_tree["net"]


def assign(tree, points):
    """For each point, the node whose region it is in at every level: an int array of
    shape (levels, n). A point stays with a node that has no children at deeper levels."""
    nodes = tree["nodes"]
    levels = tree["levels"]
    points = np.asarray(points, np.float64)
    label = np.zeros((levels, len(points)), np.int32)
    cur = np.zeros(len(points), np.int32)
    for level in range(1, levels):
        nxt = cur.copy()
        for n in nodes:
            if n["level"] != level - 1 or not n["children"]:
                continue
            sel = np.nonzero(cur == n["id"])[0]
            if sel.size == 0:
                continue
            cents = np.stack([nodes[c]["centroid"] for c in n["children"]])
            dist = ((points[sel, None, :] - cents[None]) ** 2).sum(-1)
            nxt[sel] = np.asarray(n["children"], np.int32)[dist.argmin(1)]
        cur = nxt
        label[level] = cur
    return label


def whiten(node, points, k):
    """Points in the node's whitened frame, where its splat is the unit sphere."""
    return ((np.asarray(points, np.float64) - node["mu"]) @ node["R"]) / (k * node["s"])


def node_dataset(tree, node, mesh_name):
    """The folder of a node's training views: the impostor dataset for the root."""
    if node["parent"] < 0:
        return os.path.join(IMPOSTOR_DATA, mesh_name)
    return os.path.join(SPLAT_DATA, mesh_name, "node_%02d" % node["id"])


def node_colors(count):
    """Distinct, bright colours for drawing nodes (BGR, 0..255)."""
    hues = (np.arange(count) * 0.61803399) % 1.0
    hsv = np.stack([hues * 180, np.full(count, 200), np.full(count, 255)], -1).astype(np.uint8)
    return cv2.cvtColor(hsv[None], cv2.COLOR_HSV2BGR)[0].astype(np.int32)
