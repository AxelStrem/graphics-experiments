"""Trains the neural impostor's vertex/pixel split (vnet.py; README, "Vertex/pixel split").

    python train_vnet.py <dataset dir | mesh dir> [--config n16_k8[,n8_k4...]] [--out weights root]
                         [--preview root] [--steps 15000] [--batch 65536] [--only a,b]

One network in two parts per mesh. The vertex net sees a grid vertex's ray, encoded as
train.py encodes a ray, and gives K values. Training models what the GPU does with them:
for a pixel's ray it finds the pixel's grid cell and the triangle of that cell it lies in
(vnet.py gives the grid and the split), runs the vertex net on the triangle's three corner
rays and blends their outputs barycentrically at the pixel. The pixel net sees
    the K blended values, d.xyz, p.xyz, sin/cos(2^j pi p.xyz) for j < f, zero-padded,
and gives train.py's 8 outputs, decoded and scored the same way. Both are trained
together through the interpolation.

The dataset's views are orthographic, so the corner rays share the pixel's d and their p
is the grid point itself. The game's camera is a perspective one: near it, a vertex's ray
is no longer on the training grid, and the look drifts from what was trained.

Exported per mesh, by default to Experiments/NeuralImpostor/weights_vnet/<config>/<mesh>/:
    weights.bin  train.py's float RGBA texels, both nets: the vertex net from texel 0,
                 the pixel net from `pixel_base`, the start of the row after it; each
                 laid out as train.py lays out its layers.
    net.json     as train.py's, with "vnet" (the config, and the shader folder that draws
                 it), "vertex_layout", "pixel_layout" and "pixel_base" in place of
                 "width", "layers" and "layout".
    ref_NNNN.png the network's albedo and alpha for 4 held-out views, through the grid.
    occupancy.png the mesh's occupancy texture, copied from weights/<mesh>/ if it is
                 there (it depends on the dataset, not on the network).
Previews go to data/_preview_vnet/<config>/<mesh>/ as train.py's.
"""
import argparse
import json
import math
import os
import shutil
import sys
import time

import numpy as np  # noqa: E402
import torch  # noqa: E402
import torch.nn as nn  # noqa: E402
import torch.nn.functional as F  # noqa: E402

import train  # noqa: E402  (sets OPENCV_IO_ENABLE_OPENEXR before cv2 loads)
import vnet  # noqa: E402
import cv2  # noqa: E402

TEX_WIDTH = train.TEX_WIDTH


def grid_frame(d):
    """(right, up) of the grid for directions d [B, 3]: render_dataset.gd's camera axes."""
    y = torch.tensor([0.0, 1.0, 0.0], device=d.device).expand_as(d)
    z = torch.tensor([0.0, 0.0, 1.0], device=d.device).expand_as(d)
    up0 = torch.where((d[:, 1:2].abs() < 0.99), y, z)
    right = F.normalize(torch.linalg.cross(up0, d), dim=1)
    return right, torch.linalg.cross(d, right)


def grid_triangle(p, right, up, n):
    """The grid triangle a pixel's p lies in: its three corners' p and their barycentric
    weights, as the GPU interpolates over vnet.py's grid."""
    m = vnet.MARGIN
    gx = ((p * right).sum(1) / m + 1.0) * 0.5 * n
    gy = ((p * up).sum(1) / m + 1.0) * 0.5 * n
    ix = gx.floor().clamp(0, n - 1)
    iy = gy.floor().clamp(0, n - 1)
    fx, fy = gx - ix, gy - iy
    # The diagonal runs from the cell's (0, 0) corner to its (1, 1) one; the third
    # corner is (1, 0) below it and (0, 1) above.
    below = fx >= fy
    hi, lo = torch.maximum(fx, fy), torch.minimum(fx, fy)
    cx = torch.where(below, ix + 1, ix)
    cy = torch.where(below, iy, iy + 1)

    def corner(x, y):
        return ((2.0 * x / n - 1.0) * m).unsqueeze(1) * right + ((2.0 * y / n - 1.0) * m).unsqueeze(1) * up

    corners = [corner(ix, iy), corner(cx, cy), corner(ix + 1, iy + 1)]
    weights = [1.0 - hi, hi - lo, lo]
    return corners, weights


def _mlp(sizes):
    return nn.ModuleList(nn.Linear(a, b) for a, b in zip(sizes[:-1], sizes[1:]))


def _run(linears, x):
    for k, lin in enumerate(linears):
        x = lin(x)
        if k < len(linears) - 1:
            x = F.relu(x)
    return x


class VNet(nn.Module):
    def __init__(self, c):
        super().__init__()
        self.cfg = c
        self.vertex = _mlp(vnet.vertex_sizes(c))
        self.pixel = _mlp(vnet.pixel_sizes(c))

    def vertex_features(self, d, p):
        return _run(self.vertex, train.encode(d, p, vnet.FREQS, vnet.DIR_FREQS))

    def pixel_input(self, feat, d, p):
        x = torch.cat([feat, d, p] + train._sincos(p, self.cfg["f"]), 1)
        pad = vnet.pixel_input_size(self.cfg) - x.shape[1]
        return F.pad(x, (0, pad)) if pad else x

    def features(self, d, p):
        """The vertex net's outputs interpolated at each pixel ray (d, p)."""
        right, up = grid_frame(d)
        corners, weights = grid_triangle(p, right, up, self.cfg["n"])
        b = d.shape[0]
        out = self.vertex_features(d.repeat(3, 1), torch.cat(corners, 0)).view(3, b, -1)
        return sum(w.unsqueeze(1) * out[i] for i, w in enumerate(weights))

    def forward(self, d, p):
        return _run(self.pixel, self.pixel_input(self.features(d, p), d, p))


# --- export --------------------------------------------------------------------------

def pack(net):
    """Both nets into RGBA texels at vnet.full_layout's offsets."""
    c = net.cfg
    vl, pl, base, end = vnet.full_layout(c, TEX_WIDTH)
    rows = (end + TEX_WIDTH - 1) // TEX_WIDTH
    flat = np.zeros((rows * TEX_WIDTH * 4,), np.float32)
    layout = {"vertex": [], "pixel": []}
    for part, lins, offs in [("vertex", net.vertex, vl), ("pixel", net.pixel, pl)]:
        for lin, (wo, bo) in zip(lins, offs):
            w = lin.weight.detach().cpu().numpy().astype(np.float32)
            b = lin.bias.detach().cpu().numpy().astype(np.float32)
            out_n, in_n = w.shape
            assert in_n % 4 == 0
            flat[wo * 4:wo * 4 + w.size] = w.reshape(-1)
            flat[bo * 4:bo * 4 + b.size] = b
            layout[part].append({"in": in_n, "out": out_n, "w_offset": wo, "b_offset": bo})
    return flat.reshape(rows, TEX_WIDTH, 4), layout, base


@torch.no_grad()
def export(net, ds, args, metrics, out_dir, train_seconds):
    os.makedirs(out_dir, exist_ok=True)
    c = net.cfg
    tex, layout, base = pack(net)
    with open(os.path.join(out_dir, "weights.bin"), "wb") as f:
        f.write(tex.astype("<f4").tobytes())

    # The packing must give back exactly what PyTorch computes, through the grid.
    d, p, _ = ds.sample(4096)
    right, up = grid_frame(d)
    corners, weights = grid_triangle(p, right, up, c["n"])
    feat = 0.0
    for q, wgt in zip(corners, weights):
        x = train.encode(d, q, vnet.FREQS, vnet.DIR_FREQS).cpu().numpy()
        feat = feat + wgt.cpu().numpy()[:, None] * train.mlp_from_texels(tex, layout["vertex"], "relu", x)
    x = net.pixel_input(torch.from_numpy(feat.astype(np.float32)).to(d.device), d, p).cpu().numpy()
    got = train.mlp_from_texels(tex, layout["pixel"], "relu", x)
    err = np.abs(got - net(d, p).cpu().numpy()).max(1)
    assert err.max() < 1e-3, "packed weights disagree with the model by %g" % err.max()

    refs = []
    for k in ds.val_ids[:train.REF_VIEWS]:
        alpha, albedo, _, _ = train.render_view(net, ds.d[k], ds.right[k], ds.up[k], ds.size)
        rgba = torch.cat([albedo, alpha[..., None]], -1).clamp(0, 1).cpu().numpy()
        name = "ref_%04d.png" % ds.meta["views"][k]["index"]
        cv2.imwrite(os.path.join(out_dir, name), (rgba[..., [2, 1, 0, 3]] * 255 + 0.5).astype(np.uint8))
        refs.append({"file": name, "d": ds.d[k].tolist(), "right": ds.right[k].tolist(),
                     "up": ds.up[k].tolist(), "size": ds.size})

    meta = ds.meta
    vsz, psz = vnet.vertex_sizes(c), vnet.pixel_sizes(c)
    net_json = {
        "mesh_name": meta["mesh_name"],
        "mesh": meta["mesh"],
        "materials": meta["materials"],
        "center": meta["center"],
        "radius": meta["radius"],
        "vnet": {"config": c["name"], "shader": vnet.shader_name(c), "n": c["n"], "k": c["k"],
                 "p": c["p"], "l": c["l"], "f": c["f"], "margin": vnet.MARGIN,
                 "vertex_width": vnet.VERTEX_WIDTH, "vertex_layers": vnet.VERTEX_LAYERS,
                 "freqs": vnet.FREQS, "dir_freqs": vnet.DIR_FREQS},
        "encoding": "vertex net: train.py's encoding of the grid vertex's ray; pixel net: "
                    "the K interpolated vertex outputs, d.xyz, p.xyz, then for j < f: "
                    "sin(2^j pi p.xyz), cos(2^j pi p.xyz), zero-padded (train/train_vnet.py)",
        "outputs": "0 alpha logit (covered if > 0), 1-3 albedo (sigmoid, sRGB), "
                   "4-6 object-space normal (normalise), 7 depth (tanh; surface = center + radius * (p + depth * d))",
        "tex_width": TEX_WIDTH,
        "tex_height": int(tex.shape[0]),
        "vertex_layout": layout["vertex"],
        "pixel_layout": layout["pixel"],
        "pixel_base": base,
        "params": int(sum(t.numel() for t in net.parameters())),
        "macs_per_pixel": int(sum(a * b for a, b in zip(psz[:-1], psz[1:]))),
        "macs_per_vertex": int(sum(a * b for a, b in zip(vsz[:-1], vsz[1:]))),
        "steps": args.steps,
        "train_seconds": round(train_seconds, 1),
        "val": {k: round(v, 4) for k, v in metrics.items()},
        "ref_views": refs,
    }
    # The occupancy texture (tools/build_occupancy.py) is built from the dataset, not the
    # network, so the base net's serves this one: copied, so the shader skips the same
    # empty rays and the bench compares like with like.
    base_dir = os.path.join(train.EXPERIMENT, "weights", os.path.basename(os.path.normpath(out_dir)))
    occ_png = os.path.join(base_dir, "occupancy.png")
    if os.path.isfile(occ_png):
        shutil.copyfile(occ_png, os.path.join(out_dir, "occupancy.png"))
        occ = json.load(open(os.path.join(base_dir, "net.json"))).get("occupancy")
        if occ:
            net_json["occupancy"] = {"dirs": occ["dirs"], "disc": occ["disc"], "empty_rays": occ.get("empty_rays"),
                                     "from": "weights/" + os.path.basename(base_dir)}
    with open(os.path.join(out_dir, "net.json"), "w") as f:
        json.dump(net_json, f, indent="\t")
    return net_json


# --- main ----------------------------------------------------------------------------

def train_mesh(folder, args, device):
    name = os.path.basename(os.path.normpath(folder))
    t0 = time.time()
    ds = train.Dataset(folder, device)
    load_s = time.time() - t0

    torch.manual_seed(0)
    net = VNet(args.cfg).to(device)
    opt = torch.optim.Adam(net.parameters(), lr=args.lr)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.steps, eta_min=args.lr * 0.02)
    t0 = time.time()
    for step in range(args.steps):
        d, p, tgt = ds.sample(args.batch)
        loss = train.loss_fn(net(d, p), tgt)
        opt.zero_grad(set_to_none=True)
        loss.backward()
        opt.step()
        sched.step()
        if args.verbose and step % 2000 == 0:
            print("    step %5d  loss %.4f" % (step, loss.item()))
    torch.cuda.synchronize()
    train_s = time.time() - t0

    metrics = train.evaluate(net, ds)
    preview = os.path.join(args.preview, name)
    os.makedirs(preview, exist_ok=True)
    train.contact_sheet(net, ds, os.path.join(preview, "sheet.png"))
    metrics["orbit_jump"] = train.orbit(net, ds, os.path.join(preview, "orbit.png"))
    info = export(net, ds, args, metrics, os.path.join(args.out, name), train_s)
    print("%-48s %s params %6d  pixel MACs %4d  load %4.1fs  train %5.1fs  IoU %.3f  albedo %5.2f dB  "
          "normal %4.1f deg  depth %.3f  orbit jump x%.1f" % (
              name, args.cfg["name"], info["params"], info["macs_per_pixel"], load_s, train_s,
              metrics["alpha_iou"], metrics["albedo_psnr"], metrics["normal_deg"], metrics["depth_mae"],
              metrics["orbit_jump"]))
    sys.stdout.flush()
    del ds
    torch.cuda.empty_cache()
    return metrics


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("dataset")
    ap.add_argument("--config", default="n16_k8", help="a vnet.py configuration name, or several, comma-separated")
    ap.add_argument("--out", default="", help="weights root, each config in its own folder; default weights_vnet")
    ap.add_argument("--preview", default="")
    ap.add_argument("--steps", type=int, default=15000)
    ap.add_argument("--batch", type=int, default=65536)
    ap.add_argument("--lr", type=float, default=vnet.LR)
    ap.add_argument("--only", default="")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    if os.path.isfile(os.path.join(args.dataset, "views.json")):
        folders = [args.dataset]
    else:
        folders = [os.path.join(args.dataset, n) for n in sorted(os.listdir(args.dataset))
                   if os.path.isfile(os.path.join(args.dataset, n, "views.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        folders = [f for f in folders if os.path.basename(os.path.normpath(f)) in only]
    if not folders:
        print("train_vnet: no mesh folders found")
        return 1
    configs = [vnet.config(s) for s in args.config.split(",") if s]
    out_arg, preview_arg = args.out, args.preview
    for c in configs:
        args.cfg = c
        args.out = os.path.join(out_arg or os.path.join(train.EXPERIMENT, "weights_vnet"), c["name"])
        args.preview = os.path.join(preview_arg or os.path.join(train.EXPERIMENT, "data", "_preview_vnet"), c["name"])
        print("train_vnet: %d meshes, %s (vertex %s, pixel %s), %d steps of %d, on %s" % (
            len(folders), c["name"], vnet.vertex_sizes(c), vnet.pixel_sizes(c), args.steps, args.batch, device))
        for folder in folders:
            train_mesh(folder, args, device)
    return 0


if __name__ == "__main__":
    sys.exit(main())
