"""Trains one small MLP per splat node, all the nodes of a mesh at once, and exports them.

    python train_splats.py [<weights dir | mesh weights dir>] [--only a,b]
                           [--steps 15000] [--batch 4096] [--lr 3e-3] [--threads 12]
                           [--width 64] [--layers 3] [--freqs 6] [--dir-freqs 2]
                           [--level-arch 64x3,64x3,32x2/4] [--verbose]

It reads each mesh's tree (tools/build_tree.py writes Experiments/NeuralSplat/weights/
<mesh>/tree.json) and every node's views (the impostor dataset for the root,
render_dataset.gd --trees for the rest; tools/splat_tree.py says where).

Every node's network is the impostor's (Experiments/NeuralImpostor/train/train.py: its
encoding, its outputs, its loss and its weight layout, imported from there), though each
level may have its own width, depth and number of frequencies (--level-arch; a leaf sees
a small part of the mesh and may need less than the root), and it sees
the ray in the node's whitened frame, x' = diag(1 / (k s)) R^T (x - mu), where the splat
is the unit sphere:
    d  the ray's direction towards the eye, whitened and renormalised;
    p  the whitened ray's point closest to the origin, so |p| < 1 for every ray that
       crosses the splat, and p . d = 0.
Only rays that cross the splat are trained; the shader discards the rest before the
network runs. A ray's target is its first surface hit if that hit lies in the node's
region (splat_tree.assign, the rule check_tree.py uses too), and empty otherwise: where
another part is in front, that part's splat covers the pixel through the depth test.
Outputs, as the impostor's: alpha logit, albedo rgb (sigmoid, sRGB), the mesh-space normal
(normalise), and depth (tanh): the surface is x' = p + depth * d in the whitened frame,
x = mu + R diag(k s) x' in the mesh's space.

All the nodes of a mesh train together, as one batched MLP per architecture (weights
[nodes, out, in], torch.baddbmm): each step takes --batch rays from every node, half of
them from its own hits and half from any ray that crosses its splat, so the nodes of a
mesh cost about as much as a single network of their total batch.

Per mesh it writes, into the mesh's weights folder:
    weights.bin   float32 little-endian RGBA texels, 256 a row: every node's layers in
                  train.py's layout, each node starting on a new row (tree.json gives
                  node["row"]; the layer offsets of tree.json's net.layout are relative
                  to the start of that row).
    tree.json     the tree as build_tree.py wrote it, plus `net` (level 0's architecture
                  and layout, and the texture's size), `net_levels` (each level's
                  architecture and layout; tools/splat_tree.node_net picks a node's),
                  each node's `row`, `val` metrics and `ref_views`, and
                  `levels_val`, the whole mesh composed from each level's nodes.
    ref_NN_VVVV.png  node NN's albedo (sRGB) and sigmoid(alpha) for two of its held-out
                  views (0 where the ray misses the splat): what the Godot shader must
                  reproduce. Each node's ref_views give the view's frame in mesh space.
And Experiments/NeuralSplat/data/_preview/<mesh>/levels.png: held-out views of the
whole mesh (top rows) and close-ups framed on deepest-level nodes (bottom rows); per
row the ground truth, the impostor's single network, then each level, albedo and normal.

Validation metrics, per node on its own held-out views (`val`): coverage IoU of its own
hits, albedo PSNR over its own hits, normal error in degrees and depth error in whitened
units where both cover. Per level, the whole mesh (`levels_val`): `far` on the root's
held-out views, `near` on four held-out views of each deepest-level node; coverage IoU,
albedo PSNR and normal error where both cover, and depth error in units of the mesh's
radius. The impostor's own network is measured the same way beside them.
"""
import argparse
import concurrent.futures
import json
import math
import os
import sys
import time

import numpy as np
import torch
import torch.nn as nn

HERE = os.path.dirname(os.path.abspath(__file__))
SPLAT_DIR = os.path.dirname(HERE)
PROJECT_DIR = os.path.dirname(os.path.dirname(SPLAT_DIR))
# The imported modules are other experiments' tools: leave no __pycache__ beside them.
sys.dont_write_bytecode = True
sys.path.insert(0,os.path.join(SPLAT_DIR, "tools"))
sys.path.insert(0, os.path.join(PROJECT_DIR, "Experiments", "NeuralImpostor", "train"))
import splat_tree as st  # noqa: E402
import train as imp  # noqa: E402
import cv2  # noqa: E402

IMPOSTOR_WEIGHTS = os.path.join(PROJECT_DIR, "Experiments", "NeuralImpostor", "weights")
REF_VIEWS = 2
NEAR_VIEWS = 4
CHUNK = 32768


# --- data ----------------------------------------------------------------------------

def node_frame(node, k):
    """mu, R and k s of a node as float32 numpy arrays."""
    return node["mu"].astype(np.float32), node["R"].astype(np.float32), (k * node["s"]).astype(np.float32)


def read_node_view(tree, node, folder, meta, view, keep_all):
    """One view of a node: its rays that cross the splat, in the whitened frame, with
    their targets (alpha, albedo, normal, depth). With keep_all, the whole image as well."""
    cov, alb, pos, nrm = st.read_view(folder, meta, view, normals=True)
    own = np.zeros(cov.shape, bool)
    if node["parent"] < 0:
        own = cov.copy()
    elif cov.any():
        own[cov] = st.assign(tree, pos[cov])[node["level"]] == node["id"]
    mu, R, ks = node_frame(node, tree["k"])
    size = cov.shape[0]
    c = np.asarray(meta["center"], np.float32)
    r = float(meta["radius"])
    d = np.asarray(view["d"], np.float32)
    t = 2.0 * (np.arange(size, dtype=np.float32) + 0.5) / size - 1.0
    o = c + r * (t[None, :, None] * np.asarray(view["right"], np.float32)
                 - t[:, None, None] * np.asarray(view["up"], np.float32))
    ow = ((o - mu) @ R) / ks
    dw = (d @ R) / ks
    dn = dw / np.linalg.norm(dw)
    p = ow - (ow @ dn)[..., None] * dn
    cross = (p ** 2).sum(-1) < 1.0
    depth = (((pos - mu) @ R) / ks) @ dn
    tgt = np.concatenate([own[..., None], alb, nrm, depth[..., None]], -1).astype(np.float32)
    tgt[~own, 1:] = 0.0
    out = {"d": dn, "p": p[cross].astype(np.float32), "tgt": tgt[cross].astype(np.float16),
           "own": int((own & cross).sum())}
    if keep_all:
        out["full"] = {"cov": cov, "alb": alb, "pos": pos, "nrm": nrm, "own": own, "view": view,
                       "center": meta["center"], "radius": meta["radius"], "size": size}
    return out


class MeshData:
    """Every node's training rays on the GPU, one block per node, and its held-out views
    in full on the CPU."""

    def __init__(self, tree, device, threads):
        name = tree["mesh_name"]
        nodes = tree["nodes"]
        self.device = device
        jobs = []
        metas = []
        for node in nodes:
            folder = st.node_dataset(tree, node, name)
            meta = st.load_views(folder)
            metas.append(meta)
            for view in meta["views"]:
                jobs.append((node["id"], folder, meta, view))
        with concurrent.futures.ThreadPoolExecutor(threads) as pool:
            results = list(pool.map(
                lambda j: read_node_view(tree, nodes[j[0]], j[1], j[2], j[3], j[3]["split"] == "val"), jobs))
        D, P, T, own_idx = [], [], [], []
        self.off, self.cnt, self.own_off, self.own_cnt = [], [], [], []
        self.val = [[] for _ in nodes]
        at = own_at = 0
        for node in nodes:
            mine = [res for job, res in zip(jobs, results) if job[0] == node["id"]]
            start = at
            n_own = 0
            for job, res in zip([j for j in jobs if j[0] == node["id"]], mine):
                if job[3]["split"] == "val":
                    self.val[node["id"]].append(res["full"])
                    continue
                k = len(res["p"])
                D.append(np.broadcast_to(res["d"], (k, 3)))
                P.append(res["p"])
                T.append(res["tgt"])
                own = np.nonzero(res["tgt"][:, 0] > 0.5)[0]
                own_idx.append(own + at)
                at += k
                n_own += len(own)
            self.off.append(start)
            self.cnt.append(at - start)
            self.own_off.append(own_at)
            self.own_cnt.append(n_own)
            own_at += n_own
        self.D = torch.from_numpy(np.concatenate(D).astype(np.float32)).to(device)
        self.P = torch.from_numpy(np.concatenate(P)).to(device)
        self.T = torch.from_numpy(np.concatenate(T)).to(device)
        self.own_idx = torch.from_numpy(np.concatenate(own_idx).astype(np.int64)).to(device)
        # A node with no own hit among its training rays would sample from all of them.
        for n in range(len(nodes)):
            if self.own_cnt[n] == 0:
                print("    warning: node %d has no own hit inside its splat" % n)
        as_t = lambda v: torch.tensor(v, dtype=torch.float64, device=device)  # noqa: E731
        self.t_off, self.t_cnt = as_t(self.off), as_t(self.cnt)
        self.t_own_off, self.t_own_cnt = as_t(self.own_off), as_t(self.own_cnt)
        self.rays = at

    def sample(self, batch):
        """batch rays from every node: d, p [nodes, batch, 3] and targets [nodes, batch, 8]."""
        n = len(self.off)
        half = batch // 2
        dev = self.device
        a = (torch.rand(n, half, device=dev, dtype=torch.float64) * self.t_own_cnt[:, None]).long()
        a = self.own_idx[(a + self.t_own_off[:, None].long()).clamp(max=len(self.own_idx) - 1)]
        no_own = self.t_own_cnt == 0
        b = (torch.rand(n, batch - half, device=dev, dtype=torch.float64) * self.t_cnt[:, None]).long()
        b = b + self.t_off[:, None].long()
        if no_own.any():
            a[no_own] = b[no_own][:, :half]
        flat = torch.cat([a, b], 1)
        return self.D[flat], self.P[flat], self.T[flat].float()


# --- network -------------------------------------------------------------------------

class SplatNets(nn.Module):
    """One impostor network per node, evaluated together: layer l's weights are
    [nodes, out, in]. Only ReLU, the activation the shader code supports."""

    def __init__(self, count, width, layers, freqs, dir_freqs):
        super().__init__()
        self.freqs, self.dir_freqs = freqs, dir_freqs
        sizes = [imp.input_size(freqs, dir_freqs)] + [width] * layers + [8]
        self.ws = nn.ParameterList()
        self.bs = nn.ParameterList()
        for a, b in zip(sizes[:-1], sizes[1:]):
            # nn.Linear's default initialisation, as the impostor's network has.
            bound = 1.0 / math.sqrt(a)
            self.ws.append(nn.Parameter(torch.empty(count, b, a).uniform_(-bound, bound)))
            self.bs.append(nn.Parameter(torch.empty(count, b).uniform_(-bound, bound)))

    def forward(self, d, p, nodes=None):
        """d, p [n, B, 3] -> raw outputs [n, B, 8]; nodes picks which nets (default all)."""
        n, B = d.shape[:2]
        x = imp.encode(d.reshape(-1, 3), p.reshape(-1, 3), self.freqs, self.dir_freqs).reshape(n, B, -1)
        last = len(self.ws) - 1
        for k, (w, b) in enumerate(zip(self.ws, self.bs)):
            if nodes is not None:
                w, b = w[nodes], b[nodes]
            x = torch.baddbmm(b.unsqueeze(1), x, w.transpose(1, 2))
            if k < last:
                x = torch.relu(x)
        return x

    def node_linears(self, n):
        """Node n's layers as nn.Linear modules, for train.py's pack()."""
        out = []
        for w, b in zip(self.ws, self.bs):
            lin = nn.Linear(w.shape[2], w.shape[1])
            lin.weight.data.copy_(w[n].detach())
            lin.bias.data.copy_(b[n].detach())
            out.append(lin)
        return out

    def load_texels(self, n, tex, layout):
        """Sets node n's weights from packed texels (train.py's layout)."""
        flat = tex.reshape(-1)
        with torch.no_grad():
            for w, b, l in zip(self.ws, self.bs, layout):
                wv = flat[l["w_offset"] * 4:l["w_offset"] * 4 + l["in"] * l["out"]].reshape(l["out"], l["in"])
                w[n].copy_(torch.from_numpy(wv.copy()))
                b[n].copy_(torch.from_numpy(flat[l["b_offset"] * 4:l["b_offset"] * 4 + l["out"]].copy()))


def parse_arch(spec, default):
    """'WxL', 'WxL/F' or 'WxL/F/D' (width, layers, freqs, dir_freqs) as a tuple; what the
    spec leaves out is the default's."""
    parts = spec.strip().lower().split("/")
    wl = parts[0].split("x")
    arch = [int(wl[0]), int(wl[1])] + list(default[2:])
    for i, v in enumerate(parts[1:3]):
        arch[2 + i] = int(v)
    assert arch[0] % 4 == 0, "width must be a multiple of 4: %s" % spec
    return tuple(arch)


def level_archs(spec, levels, default):
    """--level-arch: one architecture per level, the last repeated for deeper levels;
    every level the default where the spec is empty."""
    specs = [s for s in spec.split(",") if s.strip()]
    if not specs:
        return [default] * levels
    archs = [parse_arch(s, default) for s in specs]
    return [archs[min(lv, len(archs) - 1)] for lv in range(levels)]


class LevelNets(nn.Module):
    """Every node's network when nodes may differ in architecture: one SplatNets per
    distinct architecture, over the nodes that use it, called as SplatNets is."""

    def __init__(self, archs):
        """archs: per node, (width, layers, freqs, dir_freqs)."""
        super().__init__()
        self.archs = list(archs)
        self.kinds = list(dict.fromkeys(self.archs))
        self.group = [self.kinds.index(a) for a in self.archs]
        self.local = []
        counts = [0] * len(self.kinds)
        for g in self.group:
            self.local.append(counts[g])
            counts[g] += 1
        self.nets = nn.ModuleList(SplatNets(c, *a) for c, a in zip(counts, self.kinds))

    @classmethod
    def from_tree(cls, raw_tree, tex, device):
        """The trained networks of a tree.json, from its weights texels [rows, 256, 4]."""
        nodes = raw_tree["nodes"]
        nets = [st.node_net(raw_tree, n) for n in nodes]
        self = cls([(a["width"], a["layers"], a["freqs"], a["dir_freqs"]) for a in nets]).to(device)
        for n, a in zip(nodes, nets):
            self.load_texels(n["id"], tex[n["row"]:n["row"] + a["rows_per_node"]], a["layout"])
        return self

    def forward(self, d, p, nodes=None):
        """d, p [n, B, 3] -> raw outputs [n, B, 8]; nodes picks which nets (default all)."""
        if len(self.nets) == 1:
            if nodes is None:
                return self.nets[0](d, p)
            local = [self.local[i] for i in self._list(nodes)]
            return self.nets[0](d, p, torch.tensor(local, device=d.device))
        ids = list(range(len(self.archs))) if nodes is None else self._list(nodes)
        out = d.new_empty(d.shape[:2] + (8,))
        for g, net in enumerate(self.nets):
            pos = [i for i, n in enumerate(ids) if self.group[n] == g]
            if not pos:
                continue
            local = torch.tensor([self.local[ids[i]] for i in pos], device=d.device)
            pos_t = torch.tensor(pos, device=d.device)
            out[pos_t] = net(d[pos_t], p[pos_t], local)
        return out

    @staticmethod
    def _list(nodes):
        return nodes.tolist() if torch.is_tensor(nodes) else list(nodes)

    def arch(self, n):
        return self.archs[n]

    def node_linears(self, n):
        return self.nets[self.group[n]].node_linears(self.local[n])

    def load_texels(self, n, tex, layout):
        self.nets[self.group[n]].load_texels(self.local[n], tex, layout)


def decode(raw):
    """train.py's decode on [n, B, 8] outputs."""
    shape = raw.shape[:-1]
    a, alb, nrm, dep = imp.decode(raw.reshape(-1, 8))
    return a.reshape(shape), alb.reshape(shape + (3,)), nrm.reshape(shape + (3,)), dep.reshape(shape)


# --- rays in the mesh's space --------------------------------------------------------

def view_rays(center, radius, view, size, device):
    """Every pixel's ray of a view, row by row from the top: origin and unit direction
    towards the eye, both in the mesh's space [size * size, 3]."""
    t = (2.0 * (torch.arange(size, device=device, dtype=torch.float32) + 0.5) / size - 1.0)
    right = torch.tensor(view["right"], dtype=torch.float32, device=device)
    up = torch.tensor(view["up"], dtype=torch.float32, device=device)
    d = torch.tensor(view["d"], dtype=torch.float32, device=device)
    c = torch.tensor(center, dtype=torch.float32, device=device)
    o = c + float(radius) * (t[None, :, None] * right - t[:, None, None] * up)
    o = o.reshape(-1, 3)
    return o, d.expand_as(o)


class Frames:
    """The nodes' whitened frames on the GPU."""

    def __init__(self, tree, device):
        k = tree["k"]
        f = [node_frame(n, k) for n in tree["nodes"]]
        self.mu = torch.tensor(np.stack([x[0] for x in f]), device=device)
        self.R = torch.tensor(np.stack([x[1] for x in f]), device=device)
        self.ks = torch.tensor(np.stack([x[2] for x in f]), device=device)

    def rays(self, nodes, o, d):
        """Rays [M, 3] (origin, unit direction to the eye, mesh space) in the frames of
        the given nodes: whitened d and p [n, M, 3], and whether each crosses the splat."""
        mu, R, ks = self.mu[nodes, None], self.R[nodes], self.ks[nodes, None]
        ow = torch.bmm(o[None].expand(len(nodes), -1, -1) - mu, R) / ks
        dw = torch.bmm(d[None].expand(len(nodes), -1, -1), R) / ks
        dn = dw / dw.norm(dim=-1, keepdim=True)
        p = ow - (ow * dn).sum(-1, keepdim=True) * dn
        return dn, p, (p * p).sum(-1) < 1.0

    def to_mesh(self, nodes, xw):
        """Whitened points [n, M, 3] back to the mesh's space."""
        return self.mu[nodes, None] + torch.bmm(xw * self.ks[nodes, None], self.R[nodes].transpose(1, 2))


@torch.no_grad()
def eval_nodes(nets, frames, nodes, o, d):
    """Each of the given nodes' outputs on the rays: alpha (0 where the ray misses the
    splat, as the shader discards it), albedo, normal, depth and the hit in mesh space,
    each [n, M, ...]."""
    outs = []
    idx = torch.tensor(nodes, device=o.device)
    for k in range(0, len(o), CHUNK):
        oc, dc = o[k:k + CHUNK], d[k:k + CHUNK]
        dn, p, cross = frames.rays(idx, oc, dc)
        alpha, alb, nrm, dep = decode(nets(dn, p, idx))
        alpha = alpha * cross
        x = frames.to_mesh(idx, p + dep[..., None] * dn)
        outs.append((alpha, alb, nrm, dep, x))
    return [torch.cat(z, 1) for z in zip(*outs)]


@torch.no_grad()
def compose(nets, frames, nodes, o, d):
    """The given nodes drawn together, each pixel taking the covering node nearest the
    eye, as the depth test would: covered [M], albedo, normal and hit [M, 3]."""
    alpha, alb, nrm, _, x = eval_nodes(nets, frames, nodes, o, d)
    covered = alpha > 0.5
    t = ((x - o[None]) * d[None]).sum(-1)
    t = torch.where(covered, t, torch.full_like(t, -1e30))
    best = t.argmax(0)
    pick = lambda v: v.gather(0, best[None, :, None].expand(1, -1, 3))[0]  # noqa: E731
    return covered.any(0), pick(alb), pick(nrm), pick(x)


class Impostor:
    """The neural impostor's network of the same mesh, for comparison."""

    def __init__(self, name, device):
        folder = os.path.join(IMPOSTOR_WEIGHTS, name)
        self.net = None
        if not os.path.isfile(os.path.join(folder, "net.json")):
            return
        info = json.load(open(os.path.join(folder, "net.json")))
        tex = np.fromfile(os.path.join(folder, "weights.bin"), "<f4").reshape(-1, info["tex_width"], 4)
        self.net = SplatNets(1, info["width"], info["layers"], info["freqs"], info["dir_freqs"]).to(device)
        self.net.load_texels(0, tex, info["layout"])
        self.c = torch.tensor(info["center"], dtype=torch.float32, device=device)
        self.r = float(info["radius"])

    @torch.no_grad()
    def draw(self, o, d):
        outs = []
        for k in range(0, len(o), CHUNK):
            oc, dc = o[k:k + CHUNK], d[k:k + CHUNK]
            rel = (oc - self.c) / self.r
            p = rel - (rel * dc).sum(-1, keepdim=True) * dc
            alpha, alb, nrm, dep = decode(self.net(dc[None], p[None]))
            x = self.c + self.r * (p + dep[0, :, None] * dc)
            outs.append((alpha[0] > 0.5, alb[0], nrm[0], x))
        return [torch.cat(z, 0) for z in zip(*outs)]


# --- evaluation ----------------------------------------------------------------------

class Score:
    """Accumulates coverage IoU, albedo PSNR, normal error and depth error."""

    def __init__(self):
        self.inter = self.union = self.se = self.n_alb = self.ang = self.dep = self.n_both = 0.0

    def add(self, gt_cov, pr_cov, alb_mask, alb_err2, both, cos, dep_err):
        self.inter += (gt_cov & pr_cov).sum().item()
        self.union += (gt_cov | pr_cov).sum().item()
        self.se += alb_err2[alb_mask].sum().item()
        self.n_alb += alb_mask.sum().item() * 3
        self.ang += torch.rad2deg(torch.acos(cos.clamp(-1, 1)[both])).sum().item()
        self.dep += dep_err[both].sum().item()
        self.n_both += both.sum().item()

    def result(self):
        mse = self.se / max(self.n_alb, 1)
        return {"iou": round(self.inter / max(self.union, 1), 4),
                "albedo_psnr": round(10 * math.log10(1.0 / max(mse, 1e-10)), 3),
                "normal_deg": round(self.ang / max(self.n_both, 1), 3),
                "depth_err": round(self.dep / max(self.n_both, 1), 5)}


def gt_tensors(v, device):
    g = lambda a: torch.from_numpy(np.ascontiguousarray(a)).to(device).reshape(-1, *a.shape[2:])  # noqa: E731
    return g(v["cov"]), g(v["own"]), g(v["alb"]), g(v["nrm"]), g(v["pos"])


@torch.no_grad()
def eval_node(nets, frames, tree, data, n, device):
    """A node's own metrics on its held-out views."""
    score = Score()
    for v in data.val[n]:
        o, d = view_rays(v["center"], v["radius"], v["view"], v["size"], device)
        alpha, alb, nrm, dep, _ = eval_nodes(nets, frames, [n], o, d)
        _, own, g_alb, g_nrm, g_pos = gt_tensors(v, device)
        dn, p, _ = frames.rays(torch.tensor([n], device=device), o, d)
        g_dep = (frames_whiten(frames, n, g_pos) * dn[0]).sum(-1)
        pr = alpha[0] > 0.5
        both = own & pr
        score.add(own, pr, own, (alb[0] - g_alb) ** 2,
                  both, (nrm[0] * g_nrm).sum(-1), (dep[0] - g_dep).abs())
    return score.result()


def frames_whiten(frames, n, x):
    return ((x - frames.mu[n]) @ frames.R[n]) / frames.ks[n]


@torch.no_grad()
def eval_levels(nets, frames, tree, data, impostor, device):
    """The whole mesh composed from each level, and the impostor, on far and near views.
    Also returns the images of a few views for the preview."""
    levels = tree["levels"]
    by_level = [[n["id"] for n in tree["nodes"] if n["level"] == lv] for lv in range(levels)]
    mesh_r = float(tree["radius"])
    deepest = by_level[-1]
    sets = {"far": data.val[0],
            "near": [v for n in deepest for v in data.val[n][:NEAR_VIEWS]]}
    result, shots = {}, {}
    for key, views in sets.items():
        scores = {"impostor": Score()} if impostor.net is not None else {}
        scores.update({"L%d" % lv: Score() for lv in range(levels)})
        pick = set(range(0, len(views), max(1, len(views) // 3))[:3])
        shots[key] = []
        for i, v in enumerate(views):
            o, d = view_rays(v["center"], v["radius"], v["view"], v["size"], device)
            g_cov, _, g_alb, g_nrm, g_pos = gt_tensors(v, device)
            row = {"gt": (g_cov, g_alb, g_nrm)}
            for name in scores:
                if name == "impostor":
                    cov, alb, nrm, x = impostor.draw(o, d)
                else:
                    cov, alb, nrm, x = compose(nets, frames, by_level[int(name[1:])], o, d)
                both = g_cov & cov
                scores[name].add(g_cov, cov, both, (alb - g_alb) ** 2,
                                 both, (nrm * g_nrm).sum(-1), ((x - g_pos) * d).sum(-1).abs() / mesh_r)
                row[name] = (cov, alb, nrm)
            if i in pick:
                shots[key].append((v["size"], row))
        result[key] = {name: s.result() for name, s in scores.items()}
    return result, shots


def levels_sheet(shots, path, size=192):
    """Rows of views; per row, albedo then normals of: ground truth, impostor, levels."""
    rows = []
    for key in ("far", "near"):
        for s, row in shots[key]:
            tiles = []
            for part in (1, 2):
                for name, (cov, alb, nrm) in row.items():
                    img = alb if part == 1 else nrm * 0.5 + 0.5
                    img = torch.where(cov[:, None], img, torch.full_like(img, 0.25)).reshape(s, s, 3)
                    arr = (img.clamp(0, 1).cpu().numpy()[..., ::-1] * 255 + 0.5).astype(np.uint8)
                    arr = cv2.resize(arr, (size, size), interpolation=cv2.INTER_AREA if s > size else cv2.INTER_NEAREST)
                    if not rows:
                        cv2.putText(arr, name, (4, 14), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (255, 255, 255), 1, cv2.LINE_AA)
                    tiles.append(arr)
            rows.append(np.concatenate(tiles, 1))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    cv2.imwrite(path, np.concatenate(rows, 0))


# --- export --------------------------------------------------------------------------

@torch.no_grad()
def export(nets, frames, tree, raw_tree, data, args, out_dir, train_s, levels_val, node_val, device):
    blocks, rows = [], []
    layouts = {}
    for n in range(len(tree["nodes"])):
        holder = nn.Module()
        holder.linears = nets.node_linears(n)
        tex, lay = imp.pack(holder)
        arch = nets.arch(n)
        layouts.setdefault(arch, (lay, tex.shape[0]))
        assert layouts[arch] == (lay, tex.shape[0])
        rows.append(sum(b.shape[0] for b in blocks))
        blocks.append(tex)
        # The packing must give back exactly what the batched model computes.
        d, p, _ = data.sample(64)
        x = imp.encode(d[n], p[n], arch[2], arch[3]).cpu().numpy()
        ref = nets(d[n:n + 1], p[n:n + 1], torch.tensor([n], device=device))[0].cpu().numpy()
        err = float(np.abs(imp.mlp_from_texels(tex, lay, "relu", x) - ref).max())
        assert err < 1e-3, "node %d: packed weights disagree with the model by %g" % (n, err)
    tex = np.concatenate(blocks, 0)
    with open(os.path.join(out_dir, "weights.bin"), "wb") as f:
        f.write(tex.astype("<f4").tobytes())

    for old in os.listdir(out_dir):
        if old.startswith("ref_") and (old.endswith(".png") or old.endswith(".png.import")):
            os.remove(os.path.join(out_dir, old))
    for n, node in enumerate(raw_tree["nodes"]):
        refs = []
        for v in data.val[n][:REF_VIEWS]:
            o, d = view_rays(v["center"], v["radius"], v["view"], v["size"], device)
            alpha, alb, _, _, _ = eval_nodes(nets, frames, [n], o, d)
            s = v["size"]
            rgba = torch.cat([alb[0], alpha[0, :, None]], -1).reshape(s, s, 4).clamp(0, 1).cpu().numpy()
            name = "ref_%02d_%04d.png" % (n, v["view"]["index"])
            cv2.imwrite(os.path.join(out_dir, name), (rgba[..., [2, 1, 0, 3]] * 255 + 0.5).astype(np.uint8),
                        [cv2.IMWRITE_PNG_COMPRESSION, 9])
            refs.append({"file": name, "center": v["center"], "radius": v["radius"], "d": v["view"]["d"],
                         "right": v["view"]["right"], "up": v["view"]["up"], "size": s})
        node["row"] = rows[n]
        node["val"] = node_val[n]
        node["ref_views"] = refs

    def describe(arch):
        width, layers, freqs, dir_freqs = arch
        lay, rows_per_node = layouts[arch]
        return {
            "width": width,
            "layers": layers,
            "freqs": freqs,
            "dir_freqs": dir_freqs,
            "activation": "relu",
            "input_size": imp.input_size(freqs, dir_freqs),
            "rows_per_node": int(rows_per_node),
            "layout": lay,
            "params_per_node": int(sum(l["in"] * l["out"] + l["out"] for l in lay)),
            "macs_per_pixel": int(sum(l["in"] * l["out"] for l in lay)),
        }

    level_arch = {}
    for n in tree["nodes"]:
        level_arch.setdefault(n["level"], nets.arch(n["id"]))
    # `net` is level 0's, as it was when every node had the same network; `net_levels`
    # gives each level's (splat_tree.node_net reads a node's).
    net = describe(level_arch[0])
    net.update({
        "encoding": "train.py's: d.xyz, p.xyz, then for k < freqs: sin(2^k pi p.xyz), cos(2^k pi p.xyz), "
                    "then for k < dir_freqs: sin(2^k pi d.xyz), cos(2^k pi d.xyz), zero-padded to input_size; "
                    "in the node's whitened frame x' = diag(1 / (k s)) R^T (x - mu): d = the direction to the eye, "
                    "whitened and renormalised, p = the whitened ray's point closest to the origin",
        "outputs": "0 alpha logit (covered if > 0), 1-3 albedo (sigmoid, sRGB), 4-6 mesh-space normal (normalise), "
                   "7 depth (tanh; surface x' = p + depth * d, x = mu + R diag(k s) x')",
        "tex_width": imp.TEX_WIDTH,
        "tex_height": int(tex.shape[0]),
        "layout_note": "texel offsets relative to the first texel of the node's row; "
                       "net_levels gives each level's architecture and layout, this is level 0's",
        "steps": args.steps,
        "batch_per_node": args.batch,
        "train_seconds": round(train_s, 1),
    })
    raw_tree["net"] = net
    raw_tree["net_levels"] = [describe(level_arch[lv]) for lv in range(tree["levels"])]
    raw_tree["levels_val"] = levels_val
    with open(os.path.join(out_dir, "tree.json"), "w") as f:
        json.dump(raw_tree, f, indent="\t")


# --- main ----------------------------------------------------------------------------

def fmt(m):
    return "IoU %.3f  albedo %5.2f dB  normal %5.2f deg  depth %.4f" % (
        m["iou"], m["albedo_psnr"], m["normal_deg"], m["depth_err"])


def train_mesh(tree_path, args, device):
    out_dir = os.path.dirname(tree_path)
    tree = st.load_tree(tree_path)
    raw_tree = json.load(open(tree_path))
    name = tree["mesh_name"]
    count = len(tree["nodes"])
    t0 = time.time()
    data = MeshData(tree, device, args.threads)
    load_s = time.time() - t0

    torch.manual_seed(0)
    default = (args.width, args.layers, args.freqs, args.dir_freqs)
    archs = level_archs(args.level_arch, tree["levels"], default)
    nets = LevelNets([archs[n["level"]] for n in tree["nodes"]]).to(device)
    opt = torch.optim.Adam(nets.parameters(), lr=args.lr)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.steps, eta_min=args.lr * 0.02)
    t0 = time.time()
    for step in range(args.steps):
        d, p, tgt = data.sample(args.batch)
        loss = imp.loss_fn(nets(d, p).reshape(-1, 8), tgt.reshape(-1, 8))
        opt.zero_grad(set_to_none=True)
        loss.backward()
        opt.step()
        sched.step()
        if args.verbose and step % 2000 == 0:
            print("    step %5d  loss %.4f" % (step, loss.item()))
            sys.stdout.flush()
    torch.cuda.synchronize()
    train_s = time.time() - t0

    frames = Frames(tree, device)
    node_val = [eval_node(nets, frames, tree, data, n, device) for n in range(count)]
    impostor = Impostor(name, device)
    levels_val, shots = eval_levels(nets, frames, tree, data, impostor, device)
    levels_sheet(shots, os.path.join(st.SPLAT_DATA, "_preview", name, "levels.png"))
    export(nets, frames, tree, raw_tree, data, args, out_dir, train_s, levels_val, node_val, device)

    print("%s: %d nodes, %.1fM rays, load %.0fs, train %.0fs" % (name, count, data.rays / 1e6, load_s, train_s))
    for lv, a in enumerate(raw_tree["net_levels"]):
        print("    net L%d  %d x %d, freqs %d/%d, %d inputs, %d multiply-adds a pixel" % (
            lv, a["width"], a["layers"], a["freqs"], a["dir_freqs"], a["input_size"], a["macs_per_pixel"]))
    for lv in range(tree["levels"]):
        ms = [node_val[n["id"]] for n in tree["nodes"] if n["level"] == lv]
        mean = {k: sum(m[k] for m in ms) / len(ms) for k in ms[0]}
        print("    nodes L%d (mean of %2d)  %s" % (lv, len(ms), fmt(mean)))
    for key in ("far", "near"):
        for lname, m in levels_val[key].items():
            print("    mesh %-4s %-8s       %s" % (key, lname, fmt(m)))
    sys.stdout.flush()
    del data
    torch.cuda.empty_cache()
    return levels_val


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("weights", nargs="?", default=st.SPLAT_WEIGHTS)
    ap.add_argument("--only", default="")
    ap.add_argument("--width", type=int, default=64)
    ap.add_argument("--layers", type=int, default=3)
    ap.add_argument("--freqs", type=int, default=6)
    ap.add_argument("--dir-freqs", type=int, default=2)
    ap.add_argument("--level-arch", default="",
                    help="per level WxL[/freqs[/dir_freqs]], comma-separated, the last repeated for deeper "
                         "levels (e.g. 64x3,64x3,32x2/4); empty: --width x --layers everywhere")
    ap.add_argument("--steps", type=int, default=15000)
    ap.add_argument("--batch", type=int, default=4096, help="rays per node and step")
    ap.add_argument("--lr", type=float, default=3e-3)
    ap.add_argument("--threads", type=int, default=12, help="threads reading the views")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    if os.path.isfile(os.path.join(args.weights, "tree.json")):
        trees = [os.path.join(args.weights, "tree.json")]
    else:
        trees = [os.path.join(args.weights, n, "tree.json") for n in sorted(os.listdir(args.weights))
                 if os.path.isfile(os.path.join(args.weights, n, "tree.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        trees = [t for t in trees if os.path.basename(os.path.dirname(t)) in only]
    if not trees:
        print("train_splats: no trees found")
        return 1
    print("train_splats: %d meshes, width %d x %d layers, freqs %d/%d%s, %d steps of %d rays a node, on %s" % (
        len(trees), args.width, args.layers, args.freqs, args.dir_freqs,
        ", levels " + args.level_arch if args.level_arch else "", args.steps, args.batch, device))
    sys.stdout.flush()
    for t in trees:
        train_mesh(t, args, device)
    return 0


if __name__ == "__main__":
    sys.exit(main())
