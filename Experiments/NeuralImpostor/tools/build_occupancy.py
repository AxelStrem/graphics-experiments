"""Builds each mesh's occupancy texture: which rays (d, p) can hit the mesh at all, so the
impostor shader discards the rest before it runs the network.

    python build_occupancy.py <dataset dir | mesh dir> [--weights weights dir]
                              [--dirs 16] [--disc 32] [--only a,b]

The dataset is the one tools/render_dataset.gd writes; the texture goes beside the mesh's
trained network, <weights>/<mesh>/occupancy.png, and net.json gets its grid sizes as
"occupancy": {"dirs": N_d, "disc": N_p}. tools/import_weights.gd then saves it as
occupancy.res, which NeuralImpostor loads.

Layout. Directions are binned on an octahedral map of N_d x N_d cells. Cell (cx, cy) is
the square of texels [cx * N_p, (cx + 1) * N_p) x [cy * N_p, (cy + 1) * N_p) of the
(N_d N_p)^2 texture, R8: 255 where a ray may hit the mesh, 0 where none can. Inside a
cell, a ray's p is projected onto the plane perpendicular to the cell's centre direction
c and read on an N_p x N_p grid over [-1, 1]^2 in the frame
    right = normalize(cross(ref, c)), up = cross(c, right),
    ref = (0, 1, 0), or (1, 0, 0) where |c.y| > 0.99,
which neural_impostor.gdshader computes the same way.

Why it is conservative. A ray (d, p) that hits the mesh at s has s = p + t d, |t| <= 1,
so its projection q_s onto c's plane lies within |t| * |d - (d.c) c| <= sin(angle(d, c))
of the shader's lookup point q0 = p - (p.c) c. The builder takes the mesh's surface
points from every view of the dataset, projects them onto each cell's plane and marks
every texel within sin(theta) of them, theta the largest angle between c and any
direction of the cell, plus the spacing of the points and half a texel for rounding.
Surface the dataset never saw (deep cavities) is not covered: no ray of the training data
reached it either.

Checks, printed per mesh: every covered pixel of every view of the dataset must land on an
occupied texel (it fails the mesh otherwise), and of random rays the network covers
(alpha logit > 0), the share the texture would discard: there the network draws something
the mesh does not have.
"""
import argparse
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
# Importing train.py must not leave a __pycache__ beside it in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(EXPERIMENT, "train"))
import train  # noqa: E402  (the dataset reader and the packed network's evaluation)

# Surface points closer than this (in units of the radius) are merged before projecting.
POINT_CELL = 1.0 / 128.0


# --- the lookup, as the shader does it ------------------------------------------------

def oct_encode(d):
    """Unit vectors [N, 3] -> octahedral coordinates [N, 2] in [-1, 1]."""
    p = d / np.abs(d).sum(1, keepdims=True)
    xy = p[:, :2].copy()
    neg = p[:, 2] < 0
    sx = np.where(xy[neg, 0] >= 0, 1.0, -1.0)
    sy = np.where(xy[neg, 1] >= 0, 1.0, -1.0)
    xy[neg] = np.stack([(1 - np.abs(p[neg, 1])) * sx, (1 - np.abs(p[neg, 0])) * sy], 1)
    return xy


def oct_decode(uv):
    """Octahedral coordinates [N, 2] -> unit vectors [N, 3]."""
    z = 1 - np.abs(uv[:, 0]) - np.abs(uv[:, 1])
    x, y = uv[:, 0].copy(), uv[:, 1].copy()
    neg = z < 0
    sx = np.where(x[neg] >= 0, 1.0, -1.0)
    sy = np.where(y[neg] >= 0, 1.0, -1.0)
    x[neg], y[neg] = (1 - np.abs(uv[neg, 1])) * sx, (1 - np.abs(uv[neg, 0])) * sy
    v = np.stack([x, y, z], 1)
    return v / np.linalg.norm(v, axis=1, keepdims=True)


def cell_of(d, n_dirs):
    """The direction cell (cx, cy) of each unit vector."""
    c = np.floor((oct_encode(d) * 0.5 + 0.5) * n_dirs).astype(np.int64)
    return np.clip(c, 0, n_dirs - 1)


def cell_centre(cx, cy, n_dirs):
    uv = np.stack([(cx + 0.5) / n_dirs * 2 - 1, (cy + 0.5) / n_dirs * 2 - 1], -1).astype(np.float64)
    return oct_decode(uv.reshape(-1, 2))


def frame(c):
    """right, up [N, 3] of each cell centre direction c [N, 3]."""
    ref = np.where(np.abs(c[:, 1:2]) > 0.99, [[1.0, 0.0, 0.0]], [[0.0, 1.0, 0.0]])
    right = np.cross(ref, c)
    right /= np.linalg.norm(right, axis=1, keepdims=True)
    return right, np.cross(c, right)


def lookup(occ, d, p, n_dirs, n_disc):
    """The texel each ray reads, as neural_impostor.gdshader does; returns its value."""
    cell = cell_of(d, n_dirs)
    c = cell_centre(cell[:, 0], cell[:, 1], n_dirs)
    right, up = frame(c)
    q = p - (p * c).sum(1, keepdims=True) * c
    uv = np.stack([(q * right).sum(1), (q * up).sum(1)], 1)
    t = np.clip(np.floor((uv * 0.5 + 0.5) * n_disc).astype(np.int64), 0, n_disc - 1)
    return occ[cell[:, 1] * n_disc + t[:, 1], cell[:, 0] * n_disc + t[:, 0]]


# --- building -------------------------------------------------------------------------

def surface_points(folder):
    """The mesh's surface points in the object frame (units of the radius), from every
    covered pixel of every view, merged on a grid of POINT_CELL; and the rays of those
    pixels, (d, p), for the check."""
    meta = json.load(open(os.path.join(folder, "views.json")))
    size = meta["size"]
    jj, ii = np.meshgrid(np.arange(size), np.arange(size), indexing="ij")
    u = 2.0 * (ii + 0.5) / size - 1.0
    v = 1.0 - 2.0 * (jj + 0.5) / size
    keys, rays_d, rays_p = [], [], []
    for view in meta["views"]:
        tag = "%04d" % view["index"]
        cov = train._read(os.path.join(folder, "albedo_%s.png" % tag), False)[..., 3] > 0.5
        dep = train._read(os.path.join(folder, "depth_%s.exr" % tag), True)[..., 0]
        d = np.array(view["d"], np.float64)
        r = np.array(view["right"], np.float64)
        up = np.array(view["up"], np.float64)
        p = u[cov, None] * r + v[cov, None] * up
        s = p + dep[cov, None].astype(np.float64) * d
        keys.append(np.unique(np.floor(s / POINT_CELL).astype(np.int32), axis=0))
        rays_d.append(np.broadcast_to(d, p.shape))
        rays_p.append(p)
    cells = np.unique(np.concatenate(keys), axis=0)
    points = (cells + 0.5) * POINT_CELL
    return points, np.concatenate(rays_d), np.concatenate(rays_p)


def subcells(cx, cy, n_dirs, sub, samples=9):
    """A direction cell split into sub x sub parts on the octahedral map: each part's
    centre direction [sub^2, 3] and the largest angle between it and any direction of the
    part [sub^2] (from samples x samples points on the part, a little more for between
    them)."""
    t = (np.arange(sub) + 0.5) / sub
    a, b = np.meshgrid((cx + t) / n_dirs * 2 - 1, (cy + t) / n_dirs * 2 - 1, indexing="ij")
    centres = oct_decode(np.stack([a.reshape(-1), b.reshape(-1)], 1))
    w = 1.0 / (sub * n_dirs) * 2
    s = np.arange(samples) / (samples - 1) - 0.5
    sa, sb = np.meshgrid(s * w, s * w, indexing="ij")
    angles = np.empty(len(centres))
    for k, (u0, v0) in enumerate(zip(a.reshape(-1), b.reshape(-1))):
        dirs = oct_decode(np.stack([u0 + sa.reshape(-1), v0 + sb.reshape(-1)], 1))
        angles[k] = np.arccos(np.clip(dirs @ centres[k], -1, 1)).max() * (1 + 2.0 / samples)
    return centres, angles


def dilate(mask, k):
    """Chebyshev dilation of a boolean image by k texels."""
    if k <= 0:
        return mask
    out = mask.copy()
    h, w = mask.shape
    pad = np.pad(mask, k)
    for dy in range(-k, k + 1):
        for dx in range(-k, k + 1):
            out |= pad[k + dy:k + dy + h, k + dx:k + dx + w]
    return out


def build(points, n_dirs, n_disc, sub):
    """The occupancy texture, and the smallest and largest dilation used, in texels.

    For each direction cell and each of its sub x sub parts, every surface point s is
    marked where a ray of the part's centre direction e through it reads the texture:
    q = s - (s.e) e, in the cell centre's frame. A ray of another direction d of the part
    through s reads within |s| sin(angle(d, e)) of there (the projection (s.d) d runs on a
    circle of diameter |s| as d turns), so the mask is dilated by that much, plus the
    spacing of the merged points."""
    occ = np.zeros((n_dirs * n_disc, n_dirs * n_disc), bool)
    texel = 2.0 / n_disc
    gap = POINT_CELL * math.sqrt(3) * 0.5
    s_max = float(np.linalg.norm(points, axis=1).max()) + gap
    pts = points.astype(np.float32)
    reach = []
    for cy in range(n_dirs):
        for cx in range(n_dirs):
            c = cell_centre(np.array([cx]), np.array([cy]), n_dirs)
            right, up = frame(c)
            centres, angles = subcells(cx, cy, n_dirs, sub)
            axes = np.concatenate([right, up, centres]).astype(np.float32)
            proj = pts @ axes.T
            mask = np.zeros((n_disc, n_disc), bool)
            for k, e in enumerate(centres):
                along = proj[:, 2 + k]
                u = proj[:, 0] - along * float(e @ right[0])
                v = proj[:, 1] - along * float(e @ up[0])
                tu = np.clip(np.floor((u * 0.5 + 0.5) * n_disc).astype(np.int64), 0, n_disc - 1)
                tv = np.clip(np.floor((v * 0.5 + 0.5) * n_disc).astype(np.int64), 0, n_disc - 1)
                mask[tv, tu] = True
            # A small margin for float rounding at the texel and cell borders.
            radius = s_max * math.sin(float(angles.max())) + gap + 1e-3
            k = int(math.ceil(radius / texel))
            reach.append(k)
            occ[cy * n_disc:(cy + 1) * n_disc, cx * n_disc:(cx + 1) * n_disc] = dilate(mask, k)
    return occ, min(reach), max(reach)


# --- checks ---------------------------------------------------------------------------

def network_cut(weights_dir, occ, n_dirs, n_disc, n=200000, seed=0):
    """Of n random rays inside the sphere that the network covers, the share the texture
    discards; and the share of all rays inside the sphere it discards."""
    net = json.load(open(os.path.join(weights_dir, "net.json")))
    tex = np.fromfile(os.path.join(weights_dir, "weights.bin"), "<f4").reshape(-1, net["tex_width"], 4)
    rng = np.random.default_rng(seed)
    d = rng.normal(size=(n, 3))
    d /= np.linalg.norm(d, axis=1, keepdims=True)
    # Uniform over the unit disc perpendicular to d, as the quad's pixels see it.
    a = rng.normal(size=(n, 3))
    a -= (a * d).sum(1, keepdims=True) * d
    a /= np.linalg.norm(a, axis=1, keepdims=True)
    p = a * np.sqrt(rng.random((n, 1)))
    import torch
    x = train.encode(torch.from_numpy(d).float(), torch.from_numpy(p).float(),
                     net["freqs"], net["dir_freqs"]).numpy()
    covered = train.mlp_from_texels(tex, net["layout"], net["activation"], x)[:, 0] > 0
    keep = lookup(occ, d, p, n_dirs, n_disc) > 0
    return float((covered & ~keep).sum()) / max(1, covered.sum()), float((~keep).mean()), float(covered.mean())


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("dataset")
    ap.add_argument("--weights", default=os.path.join(EXPERIMENT, "weights"))
    ap.add_argument("--dirs", type=int, default=16)
    ap.add_argument("--disc", type=int, default=32)
    ap.add_argument("--sub", type=int, default=6)
    ap.add_argument("--only", default="")
    args = ap.parse_args()

    if os.path.isfile(os.path.join(args.dataset, "views.json")):
        folders = [args.dataset]
    else:
        folders = [os.path.join(args.dataset, n) for n in sorted(os.listdir(args.dataset))
                   if os.path.isfile(os.path.join(args.dataset, n, "views.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        folders = [f for f in folders if os.path.basename(os.path.normpath(f)) in only]
    if not folders:
        print("build_occupancy: no mesh folders found")
        return 1

    import cv2
    failed = 0
    print("build_occupancy: %d meshes, %d x %d direction cells of %d x %d texels" % (
        len(folders), args.dirs, args.dirs, args.disc, args.disc))
    for folder in folders:
        name = os.path.basename(os.path.normpath(folder))
        out = os.path.join(args.weights, name)
        if not os.path.isfile(os.path.join(out, "net.json")):
            print("  %s: no trained network in %s, skipped" % (name, args.weights))
            continue
        points, rays_d, rays_p = surface_points(folder)
        occ, k_min, k_max = build(points, args.dirs, args.disc, args.sub)
        missed = int((lookup(occ, rays_d, rays_p, args.dirs, args.disc) == 0).sum())
        cut, empty, net_cov = network_cut(out, occ, args.dirs, args.disc)
        print("  %-48s points %7d  dilation %d-%d texels  empty %5.1f%% of rays  "
              "net covers %5.1f%%, %.2f%% of that cut  dataset pixels missed %d of %d" % (
                  name, len(points), k_min, k_max, 100 * empty, 100 * net_cov, 100 * cut,
                  missed, len(rays_d)))
        if missed:
            print("    FAILED: the texture discards rays the mesh covers; not written")
            failed += 1
            continue
        cv2.imwrite(os.path.join(out, "occupancy.png"), occ.astype(np.uint8) * 255)
        net_path = os.path.join(out, "net.json")
        net = json.load(open(net_path))
        net["occupancy"] = {"dirs": args.dirs, "disc": args.disc,
                            "empty_rays": round(empty, 4), "net_cut": round(cut, 5)}
        with open(net_path, "w") as f:
            json.dump(net, f, indent="\t")
        sys.stdout.flush()
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
