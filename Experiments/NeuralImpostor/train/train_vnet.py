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
Previews go to data/_preview_vnet/<config>/<mesh>/ as train.py's; with offsets (o1) also
grid.png, the held-out views with the bent grid drawn over them.

Offsets (o1, vnet.py): the grid's vertices move, and a pixel no longer tells its cell, so
training samples the grid's own parameter space instead of pixels. A step takes --views
train views, runs the vertex net on every vertex of each, and draws points in the
triangles, half of them in cells the view's mesh covers. A point lands where the bent
triangle puts it, its target is read from the view's images there (grid_sample, so the
loss reaches the offsets), and it counts for its triangle's screen area over its rest
area, so the loss still stands for the screen. Triangles that shrink below --fold-eps of
their rest area, or fold over, are penalised (--fold); --sil pulls vertices near the
silhouette onto it. Metrics, previews and reference views rasterise the bent grid as the
GPU does (VNet.render_bent).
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
        if c["o"]:
            # The offsets start at zero, so training starts from the flat grid of the
            # base and bends it only as far as the loss asks.
            with torch.no_grad():
                self.vertex[-1].weight[c["k"]:] = 0.0
                self.vertex[-1].bias[c["k"]:] = 0.0
            xy, border, tris = grid_mesh(c["n"])
            self.register_buffer("grid_xy", xy, persistent=False)
            self.register_buffer("grid_free", (~border).float().unsqueeze(1), persistent=False)
            self.register_buffer("tris", tris, persistent=False)
            # A pixel of a bent grid does not know its cell: train.render_view asks the
            # net to draw the whole view.
            self.render_view = self.render_bent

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
        out = self.vertex_features(d.repeat(3, 1), torch.cat(corners, 0)).view(3, b, -1)[..., :self.cfg["k"]]
        return sum(w.unsqueeze(1) * out[i] for i, w in enumerate(weights))

    def forward(self, d, p):
        return _run(self.pixel, self.pixel_input(self.features(d, p), d, p))

    # --- offsets (o1) ---

    def bent_grid(self, d):
        """For directions d [V, 3]: every grid vertex's K features [V, G, K], and its
        displaced position in object units over the radius [V, G, 3], as the shader
        moves it: the vertex net runs on the undisplaced vertex's ray."""
        c = self.cfg
        v, g = d.shape[0], self.grid_xy.shape[0]
        right, up = grid_frame(d)
        m = vnet.MARGIN
        xy = self.grid_xy.unsqueeze(0).expand(v, g, 2)
        rest = m * (xy[..., 0:1] * right[:, None] + xy[..., 1:2] * up[:, None])
        out = self.vertex_features(d.repeat_interleave(g, 0), rest.reshape(-1, 3)).view(v, g, -1)
        off = vnet.OFFSET_MAX * torch.tanh(out[..., c["k"]:]) * self.grid_free
        moved = xy + off
        pos = m * (moved[..., 0:1] * right[:, None] + moved[..., 1:2] * up[:, None])
        return out[..., :c["k"]], pos

    def pixel_raw(self, feat, d, p):
        return _run(self.pixel, self.pixel_input(feat, d, p))

    @torch.no_grad()
    def render_bent(self, d, right, up, size):
        """One view through the bent grid, rasterised as the GPU draws it: each pixel takes
        the first triangle (in the mesh's order) that covers it, and no triangle, nothing."""
        feat, pos = self.bent_grid(d.view(1, 3))
        feat, pos = feat[0], pos[0]
        uv = torch.stack([(pos * right).sum(1), (pos * up).sum(1)], 1)
        rd, rp = train.view_rays(d, right, up, size, d.device)
        q = torch.stack([(rp * right).sum(1), (rp * up).sum(1)], 1)
        tri, w = rasterize(uv, self.tris, q)
        hit = tri >= 0
        raw = torch.zeros(q.shape[0], 8, device=d.device)
        raw[:, 0] = -30.0
        if hit.any():
            corners = self.tris[tri[hit]]
            f = (w[hit].unsqueeze(2) * feat[corners]).sum(1)
            raw[hit] = torch.cat([self.pixel_raw(f[k:k + 65536], rd[hit][k:k + 65536], rp[hit][k:k + 65536])
                                  for k in range(0, f.shape[0], 65536)])
        alpha, albedo, normal, depth = train.decode(raw)
        s = (size, size)
        return alpha.reshape(s), albedo.reshape(s + (3,)), normal.reshape(s + (3,)), depth.reshape(s)


def grid_mesh(n):
    """The grid in quad units: vertices [(n+1)^2, 2] in [-1, 1]^2, row by row from -y, the
    border mask, and the triangles [2 n^2, 3], each counter-clockwise, cell by cell as
    Godot's PlaneMesh lists them: per cell the one below the (0, 0)-(1, 1) diagonal, then
    the one above."""
    t = torch.linspace(-1.0, 1.0, n + 1)
    gy, gx = torch.meshgrid(t, t, indexing="ij")
    xy = torch.stack([gx, gy], -1).reshape(-1, 2)
    border = xy.abs().max(1).values > 1.0 - 1e-6
    iy, ix = torch.meshgrid(torch.arange(n), torch.arange(n), indexing="ij")
    c00 = (iy * (n + 1) + ix).reshape(-1)
    c10, c01 = c00 + 1, c00 + n + 1
    c11 = c01 + 1
    below = torch.stack([c00, c10, c11], 1)
    above = torch.stack([c00, c11, c01], 1)
    tris = torch.stack([below, above], 1).reshape(-1, 3)
    return xy, border, tris


def tri_areas(uv, tris):
    """Signed areas of triangles [..., T] from vertex positions uv [..., G, 2]."""
    a, b, c = uv[..., tris[:, 0], :], uv[..., tris[:, 1], :], uv[..., tris[:, 2], :]
    e1, e2 = b - a, c - a
    return 0.5 * (e1[..., 0] * e2[..., 1] - e1[..., 1] * e2[..., 0])


def rasterize(uv, tris, q, chunk=32):
    """For points q [N, 2]: the first triangle of tris covering each (-1 for none) and the
    point's barycentric weights in it [N, 3]."""
    n = q.shape[0]
    best = torch.full((n,), -1, dtype=torch.long, device=q.device)
    best_w = torch.zeros(n, 3, device=q.device)
    for t0 in range(0, tris.shape[0], chunk):
        t = tris[t0:t0 + chunk]
        a, b, c = uv[t[:, 0]], uv[t[:, 1]], uv[t[:, 2]]
        e1, e2 = (b - a)[:, None], (c - a)[:, None]
        qa = q[None] - a[:, None]
        den = e1[..., 0] * e2[..., 1] - e1[..., 1] * e2[..., 0]
        den = torch.where(den.abs() < 1e-12, torch.full_like(den, 1e-12), den)
        w1 = (qa[..., 0] * e2[..., 1] - qa[..., 1] * e2[..., 0]) / den
        w2 = (e1[..., 0] * qa[..., 1] - e1[..., 1] * qa[..., 0]) / den
        w0 = 1.0 - w1 - w2
        eps = -1e-6
        inside = (w0 >= eps) & (w1 >= eps) & (w2 >= eps)
        anyin = inside.any(0)
        first = inside.float().argmax(0)
        take = anyin & (best < 0)
        if take.any():
            idx = first[take]
            cols = torch.nonzero(take).squeeze(1)
            best[take] = t0 + idx
            best_w[take] = torch.stack([w0[idx, cols], w1[idx, cols], w2[idx, cols]], 1)
    return best, best_w


# --- training the bent grid (o1) --------------------------------------------------

class BentData:
    """What a step of o1 training reads besides the dataset: the train views' targets as
    images [V, 8, S, S] to sample anywhere, the grid cells each view's mesh covers, and
    (for --sil) each view's distance to the silhouette, in view units."""

    def __init__(self, ds, n, sil):
        nt = len(ds.train_ids)
        self.img = ds.tgt[:nt].permute(0, 3, 1, 2).contiguous()
        alpha = self.img[:, :1].float()
        # A cell counts as covered if any pixel near its centre is.
        s = ds.size
        k = max(1, int(round(s / n * vnet.MARGIN)))
        pooled = F.max_pool2d(alpha, k | 1, stride=1, padding=(k | 1) // 2)
        c = (torch.arange(n, device=alpha.device).float() + 0.5) / n * 2.0 - 1.0
        cy, cx = torch.meshgrid(c, c, indexing="ij")
        grid = torch.stack([cx * vnet.MARGIN, -cy * vnet.MARGIN], -1).reshape(1, n * n, 1, 2).expand(nt, -1, -1, -1)
        cov = torch.cat([F.grid_sample(pooled[i:i + 64], grid[i:i + 64], align_corners=False)
                         for i in range(0, nt, 64)])
        self.cell_p = (cov.view(nt, n * n) > 0.5).float() + 1e-6
        self.dist = None
        if sil > 0:
            dist = np.zeros((nt, s, s), np.float16)
            a8 = (alpha[:, 0] > 0.5).cpu().numpy().astype(np.uint8)
            kern = np.ones((3, 3), np.uint8)
            for i in range(nt):
                edge = a8[i] != cv2.erode(a8[i], kern)
                dist[i] = cv2.distanceTransform((~edge).astype(np.uint8), cv2.DIST_L2, 5) * (2.0 / s)
            self.dist = torch.from_numpy(dist).to(alpha.device)


def weighted_loss(raw, tgt, w):
    """train.loss_fn with a weight per sample: the screen area each one stands for."""
    alpha, albedo, normal, depth = train.decode(raw)
    cov = tgt[:, 0]
    bce = (F.binary_cross_entropy_with_logits(raw[:, 0], cov, reduction="none") * w).sum() / w.sum().clamp(min=1e-6)
    wc = cov * w
    wc = wc / wc.sum().clamp(min=1e-6)
    l_alb = ((albedo - tgt[:, 1:4]).abs().sum(1) * wc).sum()
    l_nrm = ((normal - tgt[:, 4:7]).abs().sum(1) * wc).sum()
    l_dep = ((depth - tgt[:, 7]).abs() * wc).sum()
    return bce + l_alb + 0.5 * l_nrm + 0.5 * l_dep


def bent_step(net, ds, bd, args):
    """The loss of one o1 step. Points are drawn in the grid's own parameter space - a
    triangle, then a uniform point in it - half of them in cells the view's mesh covers;
    each lands where the bent triangle puts it, reads its target there, and counts for
    the triangle's screen area over its rest area, so the loss stands for the screen."""
    c = net.cfg
    n, nviews = c["n"], args.views
    per = args.batch // nviews
    dev = ds.d.device
    vids = torch.randint(len(ds.train_ids), (nviews,), device=dev)
    d, right, up = ds.d[vids], ds.right[vids], ds.up[vids]
    feat, pos = net.bent_grid(d)
    uv = torch.stack([(pos * right[:, None]).sum(2), (pos * up[:, None]).sum(2)], 2)
    rest = 0.5 * (2.0 * vnet.MARGIN / n) ** 2
    area = tri_areas(uv, net.tris) / rest

    half = per // 2
    cells = torch.cat([torch.multinomial(bd.cell_p[vids], half, replacement=True),
                       torch.randint(n * n, (nviews, per - half), device=dev)], 1)
    tid = cells * 2 + torch.randint(2, cells.shape, device=dev)
    r1, r2 = torch.rand(2, nviews, per, device=dev)
    flip = r1 + r2 > 1.0
    r1, r2 = torch.where(flip, 1.0 - r1, r1), torch.where(flip, 1.0 - r2, r2)
    w = torch.stack([1.0 - r1 - r2, r1, r2], 2)
    corners = net.tris[tid]
    vi = torch.arange(nviews, device=dev)[:, None, None]
    q = (w.unsqueeze(3) * uv[vi, corners]).sum(2)
    f = (w.unsqueeze(3) * feat[vi, corners]).sum(2)
    sw = area.gather(1, tid).clamp(min=0.0)

    grid = torch.stack([q[..., 0], -q[..., 1]], 2).unsqueeze(2)
    tgt = F.grid_sample(bd.img[vids].float(), grid, align_corners=False).squeeze(3).permute(0, 2, 1)
    p = q[..., 0:1] * right[:, None] + q[..., 1:2] * up[:, None]
    dd = d[:, None].expand(-1, per, -1)
    raw = net.pixel_raw(f.reshape(-1, c["k"]), dd.reshape(-1, 3), p.reshape(-1, 3))
    loss = weighted_loss(raw, tgt.reshape(-1, 8), sw.reshape(-1))
    fold = F.relu(args.fold_eps - area).mean()
    loss = loss + args.fold * fold
    sil = torch.zeros((), device=dev)
    if bd.dist is not None:
        g = torch.stack([uv[..., 0], -uv[..., 1]], 2).unsqueeze(2)
        dist = F.grid_sample(bd.dist[vids].float().unsqueeze(1), g, align_corners=False,
                             padding_mode="border").view(nviews, -1)
        # Only vertices already near the outline are pulled: the rest of the grid would
        # otherwise crowd toward it from across the quad.
        reach = 2.0 * 2.0 * vnet.MARGIN / n
        sil = (dist.clamp(max=reach) * net.grid_free.view(1, -1)).mean()
        loss = loss + args.sil * sil
    return loss, fold, sil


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
    if c["o"]:
        # A bent grid's pixel cannot be asked for alone: check both nets apart, the vertex
        # net on grid vertices (features and offsets) and the pixel net on its own input.
        d = F.normalize(torch.randn(64, 3, device=ds.d.device), dim=1)
        right, up = grid_frame(d)
        g = net.grid_xy.shape[0]
        xy = net.grid_xy.unsqueeze(0).expand(64, g, 2)
        rest = (vnet.MARGIN * (xy[..., 0:1] * right[:, None] + xy[..., 1:2] * up[:, None])).reshape(-1, 3)
        dv = d.repeat_interleave(g, 0)
        x = train.encode(dv, rest, vnet.FREQS, vnet.DIR_FREQS)
        got = train.mlp_from_texels(tex, layout["vertex"], "relu", x.cpu().numpy())
        err = np.abs(got - net.vertex_features(dv, rest).cpu().numpy()).max()
        assert err < 1e-3, "packed vertex net disagrees with the model by %g" % err
        dp, p, _ = ds.sample(4096)
        feat = torch.randn(4096, c["k"], device=dp.device)
        x = net.pixel_input(feat, dp, p).cpu().numpy()
        got = train.mlp_from_texels(tex, layout["pixel"], "relu", x)
        err = np.abs(got - net.pixel_raw(feat, dp, p).cpu().numpy()).max(1)
    else:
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
                 "p": c["p"], "l": c["l"], "f": c["f"], "o": c["o"], "margin": vnet.MARGIN,
                 "offset_max": vnet.OFFSET_MAX if c["o"] else 0.0,
                 "vertex_width": vnet.VERTEX_WIDTH, "vertex_layers": vnet.VERTEX_LAYERS,
                 "freqs": vnet.FREQS, "dir_freqs": vnet.DIR_FREQS},
        "encoding": "vertex net: train.py's encoding of the grid vertex's ray (undisplaced); "
                    "with o1 its last 2 outputs r give the vertex's offset OFFSET_MAX * tanh(r) along "
                    "(right, up) in quad half-sizes, border vertices fixed; pixel net: "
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

@torch.no_grad()
def offset_stats(net, ds):
    """How far the held-out views' vertices moved, in cells, and the share of triangles
    that folded over."""
    n = net.cfg["n"]
    ids = torch.tensor(ds.val_ids, device=ds.d.device)
    d = ds.d[ids]
    _, pos = net.bent_grid(d)
    right, up = grid_frame(d)
    uv = torch.stack([(pos * right[:, None]).sum(2), (pos * up[:, None]).sum(2)], 2)
    cells = (uv / vnet.MARGIN - net.grid_xy.unsqueeze(0)).norm(dim=2) * (n / 2.0)
    free = net.grid_free.view(1, -1) > 0
    return {"offset_mean_cells": cells[free.expand_as(cells)].mean().item(),
            "offset_max_cells": cells.max().item(),
            "folded": (tri_areas(uv, net.tris) <= 0).float().mean().item()}


@torch.no_grad()
def grid_sheet(net, ds, path, size=384):
    """The held-out views as the bent grid draws them, its edges over them in white, and
    the mesh's own albedo beside them with the same edges: where the grid went."""
    tiles = []
    for k in ds.val_ids[:train.REF_VIEWS]:
        d, right, up = ds.d[k], ds.right[k], ds.up[k]
        alpha, albedo, _, _ = net.render_bent(d, right, up, size)
        t = ds.tgt[k].float()
        gt = F.interpolate(t.permute(2, 0, 1)[None], size=(size, size), mode="nearest")[0].permute(1, 2, 0)
        _, pos = net.bent_grid(d.view(1, 3))
        uv = torch.stack([(pos[0] * right).sum(1), (pos[0] * up).sum(1)], 1).cpu().numpy()
        pix = np.stack([(uv[:, 0] + 1) * 0.5 * size, (1 - uv[:, 1]) * 0.5 * size], 1)
        row = []
        for img in (train._over_grey(albedo, alpha), train._over_grey(gt[..., 1:4], gt[..., 0])):
            a = np.ascontiguousarray((img.clamp(0, 1).cpu().numpy()[..., ::-1] * 255).astype(np.uint8))
            for tri in net.tris.cpu().numpy():
                pts = (pix[tri] * 16).astype(np.int32)
                cv2.polylines(a, [pts], True, (255, 255, 255), 1, cv2.LINE_AA, shift=4)
            row.append(a)
        tiles.append(np.concatenate(row, 1))
    cv2.imwrite(path, np.concatenate(tiles, 0))


def train_mesh(folder, args, device):
    name = os.path.basename(os.path.normpath(folder))
    t0 = time.time()
    ds = train.Dataset(folder, device)
    load_s = time.time() - t0

    torch.manual_seed(0)
    net = VNet(args.cfg).to(device)
    opt = torch.optim.Adam(net.parameters(), lr=args.lr)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.steps, eta_min=args.lr * 0.02)
    bent = net.cfg["o"]
    bd = BentData(ds, net.cfg["n"], args.sil) if bent else None
    t0 = time.time()
    for step in range(args.steps):
        if bent:
            loss, fold, sil = bent_step(net, ds, bd, args)
        else:
            d, p, tgt = ds.sample(args.batch)
            loss = train.loss_fn(net(d, p), tgt)
        opt.zero_grad(set_to_none=True)
        loss.backward()
        opt.step()
        sched.step()
        if args.verbose and step % 2000 == 0:
            print("    step %5d  loss %.4f" % (step, loss.item()) +
                  ("  fold %.4f  sil %.4f" % (fold.item(), sil.item()) if bent else ""))
    torch.cuda.synchronize()
    train_s = time.time() - t0

    metrics = train.evaluate(net, ds)
    if bent:
        metrics.update(offset_stats(net, ds))
    preview = os.path.join(args.preview, name)
    os.makedirs(preview, exist_ok=True)
    train.contact_sheet(net, ds, os.path.join(preview, "sheet.png"))
    metrics["orbit_jump"] = train.orbit(net, ds, os.path.join(preview, "orbit.png"))
    if bent:
        grid_sheet(net, ds, os.path.join(preview, "grid.png"))
    info = export(net, ds, args, metrics, os.path.join(args.out, name), train_s)
    print("%-48s %s params %6d  pixel MACs %4d  load %4.1fs  train %5.1fs  IoU %.3f  albedo %5.2f dB  "
          "normal %4.1f deg  depth %.3f  orbit jump x%.1f" % (
              name, args.cfg["name"], info["params"], info["macs_per_pixel"], load_s, train_s,
              metrics["alpha_iou"], metrics["albedo_psnr"], metrics["normal_deg"], metrics["depth_mae"],
              metrics["orbit_jump"]) +
          ("  offset mean %.2f max %.2f cells  folded %.4f" % (
              metrics["offset_mean_cells"], metrics["offset_max_cells"], metrics["folded"]) if bent else ""))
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
    ap.add_argument("--views", type=int, default=64, help="o1: views per step, the batch split among them")
    ap.add_argument("--fold", type=float, default=10.0, help="o1: weight of the folded-triangle penalty")
    ap.add_argument("--fold-eps", type=float, default=0.1, help="o1: a triangle smaller than this part of its rest area counts as folding")
    ap.add_argument("--sil", type=float, default=0.0, help="o1: weight of the pull of vertices toward the silhouette")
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
