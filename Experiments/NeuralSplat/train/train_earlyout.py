"""Trains each splat node's early-out network: a small net that says, before the node's
full network runs, where that network will leave the pixel empty, so the shader can
discard it at a fraction of the cost.

    python train_earlyout.py [<weights dir | mesh weights dir>] [--only a,b]
                             [--width 16] [--layers 2] [--freqs 4] [--dir-freqs 1]
                             [--steps 6000] [--batch 8192] [--pool 1000000]
                             [--recall 0.999] [--lr 3e-3]

It runs after train/train_splats.py and tools/build_occupancy.py, and needs neither the
dataset nor a new training of the full networks: it distils. For every node it draws
random rays crossing the splat (uniform over the unit disc perpendicular to a uniform
direction, as build_occupancy.py's random_rays), keeps those the node's occupancy tile
lets through (all of them where the mesh has no occupancy texture), and labels each by
what the shader does with it: covered where the full network's alpha logit exceeds the
shader's threshold (-COVERAGE_BIAS below the root, 0 at the root). The rays that pass
the occupancy test but come out empty are the ones the early-out is for: the occupancy
texture is dilated around thin slivers of the node's part, and about half of its rays
end up empty.

The early-out net is the same kind of MLP as the full one (train.py's encoding, ReLU),
narrower: --layers x --width, and 4 outputs of which only the first, an alpha logit,
is trained (BCE against the label); the other three are zero, so its packed layout is
train.py's and gen_net_shader.py can generate its evaluation. Its encoding is the first
frequencies of the full network's (4 of 6 for p, 1 of 2 for d: 36 inputs, not 56): the
same expressions, so the shader can compute those sines and cosines once for both.

Threshold. A ray the early-out discards that the full network covers is a hole in the
splat, so each node's cut is set on held-out rays for --recall of the covered ones:
the early logit's (1 - recall) quantile among them, lowered by a margin. It is folded
into output 0's bias, so the shader's test is just logit > 0. What it removes is printed
per node: of the occupied rays, the share that are empty, and of those the share the
early-out discards.

Per mesh it writes, into the mesh's weights folder:
    early.bin   float32 little-endian RGBA texels, 256 a row, rows_per_node rows a node
                (node n's first row is n * rows_per_node), train.py's layout.
    tree.json   `early`: the architecture, the layout, the recall asked for, and per node
                (`nodes`) its cut, the share of its occupied rays that are empty, the
                share of those it discards, and the share of covered rays it discards on
                the held-out set.
Running train_splats.py or build_occupancy.py again makes it stale: neural_splat.gd
checks `early.trained_on`, a digest of weights.bin, and falls back to no early-out with
a warning if it does not match.
"""
import argparse
import hashlib
import importlib.util
import json
import math
import os
import sys
import time

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
SPLAT_DIR = os.path.dirname(HERE)
PROJECT_DIR = os.path.dirname(os.path.dirname(SPLAT_DIR))
IMPOSTOR_DIR = os.path.join(PROJECT_DIR, "Experiments", "NeuralImpostor")
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(SPLAT_DIR, "tools"))
sys.path.insert(0, os.path.join(IMPOSTOR_DIR, "train"))
import splat_tree as st  # noqa: E402
import train as imp  # noqa: E402
from train_splats import SplatNets  # noqa: E402

_spec = importlib.util.spec_from_file_location(
    "impostor_occupancy", os.path.join(IMPOSTOR_DIR, "tools", "build_occupancy.py"))
imp_occ = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(imp_occ)

# The shader's coverage threshold below the root (neural_splat.gd's coverage_bias): the
# early-out keeps every ray the full network covers at this threshold, so it holds for
# any coverage_bias up to it, the parity check's 0 included.
COVERAGE_BIAS = 2.0
# Lowers each node's cut below the recall quantile, in logit units: a little slack for
# the rays a held-out set of this size does not sample.
CUT_MARGIN = 0.5
OUTPUTS = 4
CHUNK = 262144


def weights_digest(path):
    # FileAccess.get_sha256's digest, so neural_splat.gd can check it.
    return hashlib.sha256(open(path, "rb").read()).hexdigest()[:16]


def random_rays(n, gen, device):
    """n rays uniform over the unit disc perpendicular to a uniform direction."""
    d = torch.randn(n, 3, generator=gen, device=device)
    d = d / d.norm(dim=1, keepdim=True)
    a = torch.randn(n, 3, generator=gen, device=device)
    a = a - (a * d).sum(1, keepdim=True) * d
    a = a / a.norm(dim=1, keepdim=True)
    return d, a * torch.rand(n, 1, generator=gen, device=device).sqrt()


class EarlyNets(nn.Module):
    """One early-out MLP per node, batched as SplatNets is: [nodes, out, in] weights."""

    def __init__(self, count, width, layers, freqs, dir_freqs):
        super().__init__()
        self.freqs, self.dir_freqs = freqs, dir_freqs
        sizes = [imp.input_size(freqs, dir_freqs)] + [width] * layers + [OUTPUTS]
        self.ws = nn.ParameterList()
        self.bs = nn.ParameterList()
        for a, b in zip(sizes[:-1], sizes[1:]):
            bound = 1.0 / math.sqrt(a)
            self.ws.append(nn.Parameter(torch.empty(count, b, a).uniform_(-bound, bound)))
            self.bs.append(nn.Parameter(torch.empty(count, b).uniform_(-bound, bound)))
        # Outputs 1-3 are unused: zero, and kept so.
        with torch.no_grad():
            self.ws[-1][:, 1:] = 0.0
            self.bs[-1][:, 1:] = 0.0

    def forward(self, d, p):
        """d, p [n, B, 3] -> the alpha logit [n, B]."""
        n, B = d.shape[:2]
        x = imp.encode(d.reshape(-1, 3), p.reshape(-1, 3), self.freqs, self.dir_freqs).reshape(n, B, -1)
        last = len(self.ws) - 1
        for k, (w, b) in enumerate(zip(self.ws, self.bs)):
            x = torch.baddbmm(b.unsqueeze(1), x, w.transpose(1, 2))
            if k < last:
                x = torch.relu(x)
        return x[..., 0]

    def node_linears(self, n):
        out = []
        for w, b in zip(self.ws, self.bs):
            lin = nn.Linear(w.shape[2], w.shape[1])
            lin.weight.data.copy_(w[n].detach())
            lin.bias.data.copy_(b[n].detach())
            out.append(lin)
        return out


class Pools:
    """Per node, rays that pass its occupancy test and the shader's label for each, on
    the GPU: training rays and a held-out set."""

    def __init__(self, tree, raw, mesh_dir, device, pool, held_out, seed=0):
        net = raw["net"]
        nodes = tree["nodes"]
        count = len(nodes)
        tex = np.fromfile(os.path.join(mesh_dir, "weights.bin"), "<f4").reshape(-1, net["tex_width"], 4)
        full = SplatNets(count, net["width"], net["layers"], net["freqs"], net["dir_freqs"]).to(device)
        for n in nodes:
            full.load_texels(n["id"], tex[n["row"]:n["row"] + net["rows_per_node"]], net["layout"])
        full.eval()
        occ = None
        if "occupancy" in raw:
            import cv2
            o = raw["occupancy"]
            atlas = cv2.imread(os.path.join(mesh_dir, "occupancy.png"), cv2.IMREAD_GRAYSCALE)
            side = o["dirs"] * o["disc"]
            occ = (atlas, side, o["cols"], o["dirs"], o["disc"])
        gen = torch.Generator(device=device).manual_seed(seed)
        self.d, self.p, self.y = [], [], []
        self.vd, self.vp, self.vy = [], [], []
        self.empty_share = []
        self.occ_share = []
        thr = torch.tensor([(-COVERAGE_BIAS if n["parent"] >= 0 else 0.0) for n in nodes], device=device)
        for n in nodes:
            i = n["id"]
            want = pool + held_out
            ds, ps, ys = [], [], []
            got = drawn = 0
            while got < want:
                d, p = random_rays(CHUNK, gen, device)
                drawn += CHUNK
                if occ is not None:
                    atlas, side, cols, dirs, disc = occ
                    tile = atlas[(i // cols) * side:(i // cols + 1) * side, (i % cols) * side:(i % cols + 1) * side] > 127
                    keep = imp_occ.lookup(tile, d.cpu().numpy().astype(np.float64), p.cpu().numpy().astype(np.float64), dirs, disc)
                    keep = torch.from_numpy(np.asarray(keep, bool)).to(device)
                    d, p = d[keep], p[keep]
                with torch.no_grad():
                    logit = full(d[None], p[None], torch.tensor([i], device=device))[0, :, 0]
                ds.append(d)
                ps.append(p)
                ys.append((logit > thr[i]).float())
                got += len(d)
            d, p, y = torch.cat(ds)[:want], torch.cat(ps)[:want], torch.cat(ys)[:want]
            self.occ_share.append(got / drawn)
            self.empty_share.append(float(1.0 - y.mean()))
            self.d.append(d[:pool]), self.p.append(p[:pool]), self.y.append(y[:pool])
            self.vd.append(d[pool:]), self.vp.append(p[pool:]), self.vy.append(y[pool:])
        self.d, self.p, self.y = torch.stack(self.d), torch.stack(self.p), torch.stack(self.y)
        self.vd, self.vp, self.vy = torch.stack(self.vd), torch.stack(self.vp), torch.stack(self.vy)
        self.pool = pool
        self.gen = gen

    def sample(self, batch):
        n = self.d.shape[0]
        idx = torch.randint(0, self.pool, (n, batch), generator=self.gen, device=self.d.device)
        g = lambda t: torch.gather(t, 1, idx[..., None].expand(-1, -1, 3))  # noqa: E731
        return g(self.d), g(self.p), torch.gather(self.y, 1, idx)


def train_mesh(mesh_dir, args, device):
    name = os.path.basename(os.path.normpath(mesh_dir))
    tree_path = os.path.join(mesh_dir, "tree.json")
    raw = json.load(open(tree_path))
    if "net" not in raw:
        print("  %s: not trained, skipped" % name)
        return
    tree = st.load_tree(tree_path)
    nodes = tree["nodes"]
    assert all(n["id"] == i for i, n in enumerate(nodes)), "node ids must be their indices"
    count = len(nodes)
    t0 = time.time()
    pools = Pools(tree, raw, mesh_dir, device, args.pool, args.held_out)
    pool_s = time.time() - t0

    torch.manual_seed(0)
    nets = EarlyNets(count, args.width, args.layers, args.freqs, args.dir_freqs).to(device)
    params = list(nets.parameters())
    opt = torch.optim.Adam(params, lr=args.lr)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.steps, eta_min=args.lr * 0.02)
    t0 = time.time()
    for step in range(args.steps):
        d, p, y = pools.sample(args.batch)
        loss = F.binary_cross_entropy_with_logits(nets(d, p), y)
        opt.zero_grad(set_to_none=True)
        loss.backward()
        # Only output 0 is trained.
        nets.ws[-1].grad[:, 1:] = 0.0
        nets.bs[-1].grad[:, 1:] = 0.0
        opt.step()
        sched.step()
    torch.cuda.synchronize()
    train_s = time.time() - t0

    # Each node's cut, on the held-out rays, folded into output 0's bias.
    per_node = []
    with torch.no_grad():
        logits = torch.cat([nets(pools.vd[:, k:k + CHUNK], pools.vp[:, k:k + CHUNK])
                            for k in range(0, pools.vd.shape[1], CHUNK)], 1)
        for n in range(count):
            y = pools.vy[n] > 0.5
            lg = logits[n]
            if y.any():
                cut = float(torch.quantile(lg[y], 1.0 - args.recall)) - CUT_MARGIN
            else:
                cut = float(lg.min()) - CUT_MARGIN
            drop = lg <= cut
            empty = ~y
            removed = float((drop & empty).sum()) / max(1, int(empty.sum()))
            lost = float((drop & y).sum()) / max(1, int(y.sum()))
            nets.bs[-1][n, 0] -= cut
            per_node.append({"id": n, "level": nodes[n]["level"], "cut": round(cut, 4),
                             "occupied": round(pools.occ_share[n], 4),
                             "empty": round(pools.empty_share[n], 4),
                             "removed": round(removed, 4), "covered_lost": round(lost, 6),
                             "rays_removed": round(float(drop.float().mean()), 4)})

    blocks, layout = [], None
    for n in range(count):
        holder = nn.Module()
        holder.linears = nets.node_linears(n)
        tex, lay = imp.pack(holder)
        layout = layout or lay
        blocks.append(tex)
        # The packing must give back what the model computes.
        d, p = pools.vd[n:n + 1, :64], pools.vp[n:n + 1, :64]
        x = imp.encode(d[0], p[0], nets.freqs, nets.dir_freqs).cpu().numpy()
        got = imp.mlp_from_texels(tex, lay, "relu", x)[:, 0]
        with torch.no_grad():
            full = nets(pools.vd[:, :64], pools.vp[:, :64])[n].cpu().numpy()
        err = float(np.abs(got - full).max())
        assert err < 1e-3, "node %d: packed early-out disagrees with the model by %g" % (n, err)
    rows_per_node = blocks[0].shape[0]
    assert all(b.shape[0] == rows_per_node for b in blocks)
    tex = np.concatenate(blocks, 0)
    with open(os.path.join(mesh_dir, "early.bin"), "wb") as f:
        f.write(tex.astype("<f4").tobytes())

    raw["early"] = {
        "width": args.width,
        "layers": args.layers,
        "freqs": args.freqs,
        "dir_freqs": args.dir_freqs,
        "activation": "relu",
        "input_size": imp.input_size(args.freqs, args.dir_freqs),
        "outputs": "0 the early alpha logit, its cut folded into the bias: discard where <= 0; 1-3 unused (0)",
        "tex_width": imp.TEX_WIDTH,
        "tex_height": int(tex.shape[0]),
        "rows_per_node": int(rows_per_node),
        "row": "the node's id times rows_per_node",
        "layout": layout,
        "macs_per_pixel": int(sum(l["in"] * l["out"] for l in layout)),
        "recall": args.recall,
        "coverage_bias": COVERAGE_BIAS,
        "cut_margin": CUT_MARGIN,
        "with_occupancy": "occupancy" in raw,
        "trained_on": weights_digest(os.path.join(mesh_dir, "weights.bin")),
        "steps": args.steps,
        "train_seconds": round(train_s, 1),
        "nodes": per_node,
    }
    with open(tree_path, "w", newline="\n") as f:
        json.dump(raw, f, indent="\t")

    print("  %s: %d nodes, pools %.0fs, train %.0fs" % (name, count, pool_s, train_s))
    for t in per_node:
        print("    node %2d L%d  occupied %5.1f%% of crossing rays, of which empty %5.1f%%; early-out removes "
              "%5.1f%% of those (%5.1f%% of occupied rays), loses %.3f%% of covered" % (
                  t["id"], t["level"], 100 * t["occupied"], 100 * t["empty"], 100 * t["removed"],
                  100 * t["rays_removed"], 100 * t["covered_lost"]))
    for lv in range(tree["levels"]):
        ts = [t for t in per_node if t["level"] == lv]
        print("    L%d mean: empty %5.1f%% of occupied, early-out removes %5.1f%% of those, loses %.3f%% of covered" % (
            lv, 100 * np.mean([t["empty"] for t in ts]), 100 * np.mean([t["removed"] for t in ts]),
            100 * np.mean([t["covered_lost"] for t in ts])))
    sys.stdout.flush()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("weights", nargs="?", default=st.SPLAT_WEIGHTS)
    ap.add_argument("--only", default="")
    ap.add_argument("--width", type=int, default=16)
    ap.add_argument("--layers", type=int, default=2)
    ap.add_argument("--freqs", type=int, default=4)
    ap.add_argument("--dir-freqs", type=int, default=1)
    ap.add_argument("--steps", type=int, default=6000)
    ap.add_argument("--batch", type=int, default=8192, help="rays per node and step")
    ap.add_argument("--pool", type=int, default=1000000, help="training rays per node")
    ap.add_argument("--held-out", type=int, default=200000, help="held-out rays per node, for the cut")
    ap.add_argument("--recall", type=float, default=0.999)
    ap.add_argument("--lr", type=float, default=3e-3)
    args = ap.parse_args()

    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    if os.path.isfile(os.path.join(args.weights, "tree.json")):
        dirs = [args.weights]
    else:
        dirs = [os.path.join(args.weights, n) for n in sorted(os.listdir(args.weights))
                if os.path.isfile(os.path.join(args.weights, n, "tree.json"))]
    only = [s for s in args.only.split(",") if s]
    if only:
        dirs = [d for d in dirs if os.path.basename(os.path.normpath(d)) in only]
    if not dirs:
        print("train_earlyout: no trees found")
        return 1
    print("train_earlyout: %d meshes, %d x %d, freqs %d/%d, recall %.4f, on %s" % (
        len(dirs), args.layers, args.width, args.freqs, args.dir_freqs, args.recall, device))
    sys.stdout.flush()
    for d in dirs:
        train_mesh(d, args, device)
    return 0


if __name__ == "__main__":
    sys.exit(main())
