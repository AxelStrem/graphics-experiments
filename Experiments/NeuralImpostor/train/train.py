"""Trains one small MLP per mesh on the neural impostor dataset and exports its weights.

    python train.py <dataset dir | mesh dir> [--out weights dir] [--preview dir]
                    [--width 64] [--layers 3] [--freqs 6] [--dir-freqs 2] [--act relu]
                    [--steps 15000] [--batch 65536] [--only a,b] [--variant name]

The dataset is the one tools/render_dataset.gd writes (its header gives the format). A
dataset dir holds one folder per mesh; each is trained in turn. Defaults write to
Experiments/NeuralImpostor/weights/<mesh>/ and the previews (contact sheet, orbit strip)
to Experiments/NeuralImpostor/data/_preview/<mesh>/, which git ignores.

The network sees a ray, never a view angle: (d, p), d the unit direction from the object
towards the eye and p the ray's point closest to the centre, both in the object frame
(centre c, units of the radius r), so |p| <= 1 inside the bounding sphere and p . d = 0.
All six numbers vary continuously over every direction, so the impostor has no seam.

Input encoding, in this order (net.json repeats it for the shader):
    d.xyz, p.xyz,
    for k in 0..freqs-1:     sin(2^k pi p.xyz), cos(2^k pi p.xyz)
    for k in 0..dir_freqs-1: sin(2^k pi d.xyz), cos(2^k pi d.xyz)
    zeros up to a multiple of 4.
Then `layers` hidden layers of `width` with the activation, and a linear layer of 8 raw
outputs: alpha logit, albedo rgb (sigmoid -> sRGB), object-space normal xyz (normalise),
depth (tanh -> dot(pos - c, d) / r). Coverage is alpha logit > 0.

Exported per mesh:
    weights.bin  float32 little-endian RGBA texels, `tex_width` texels a row. Layer l's
                 weight row for output o starts at texel w_offset + o * in / 4 and holds
                 its `in` inputs, 4 a texel; its biases start at texel b_offset, 4 a
                 texel. `in` and `out` are multiples of 4, except the last layer's out (8).
    net.json     the architecture, the layer layout, the object frame, the source mesh,
                 the validation metrics and the reference views.
    ref_NNNN.png the network's albedo (sRGB) and sigmoid(alpha) for 4 held-out views,
                 whose d/right/up net.json gives: what the Godot shader must reproduce.

--variant trains one of variants.py's network variants (other activations, encodings,
an extra input; README, "Network variants") in place of the options above, by default
into Experiments/NeuralImpostor/weights_variants/<variant>/<mesh>/, and net.json records
it as "variant" with its settings. Without it nothing changes.

Reading the EXRs needs OpenCV with OPENCV_IO_ENABLE_OPENEXR, set below before import.
"""
import argparse
import json
import math
import os
import struct
import sys
import time

os.environ["OPENCV_IO_ENABLE_OPENEXR"] = "1"
import cv2  # noqa: E402
import numpy as np  # noqa: E402
import torch  # noqa: E402
import torch.nn as nn  # noqa: E402
import torch.nn.functional as F  # noqa: E402

import variants  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
TEX_WIDTH = 256
REF_VIEWS = 4


# --- dataset -------------------------------------------------------------------------

def _read(path, exr):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise IOError("cannot read " + os.path.basename(path))
    img = img.astype(np.float32)
    if not exr:
        img /= 255.0
    # OpenCV gives BGR(A).
    return img[..., [2, 1, 0, 3]] if img.shape[2] == 4 else img[..., [2, 1, 0]]


class Dataset:
    """All views of one mesh on the GPU: targets [V, S, S, 8] and the camera of each view.

    Target channels: alpha, albedo rgb (sRGB), normal xyz, depth.
    """

    def __init__(self, folder, device):
        self.meta = json.load(open(os.path.join(folder, "views.json")))
        views = self.meta["views"]
        self.size = self.meta["size"]
        tgt = np.zeros((len(views), self.size, self.size, 8), np.float16)
        for k, v in enumerate(views):
            tag = "%04d" % v["index"]
            alb = _read(os.path.join(folder, "albedo_%s.png" % tag), False)
            nrm = _read(os.path.join(folder, "normal_%s.exr" % tag), True)
            dep = _read(os.path.join(folder, "depth_%s.exr" % tag), True)
            tgt[k, ..., 0] = alb[..., 3] > 0.5
            tgt[k, ..., 1:4] = alb[..., :3]
            tgt[k, ..., 4:7] = nrm[..., :3]
            tgt[k, ..., 7] = dep[..., 0]
        self.tgt = torch.from_numpy(tgt).to(device)
        self.d = torch.tensor([v["d"] for v in views], dtype=torch.float32, device=device)
        self.right = torch.tensor([v["right"] for v in views], dtype=torch.float32, device=device)
        self.up = torch.tensor([v["up"] for v in views], dtype=torch.float32, device=device)
        self.train_ids = [k for k, v in enumerate(views) if v["split"] == "train"]
        self.val_ids = [k for k, v in enumerate(views) if v["split"] == "val"]
        n_train = len(self.train_ids)
        assert self.train_ids == list(range(n_train)), "train views must come first"
        self.n_train_px = n_train * self.size * self.size
        cov = self.tgt[:n_train, ..., 0].reshape(-1) > 0.5
        self.covered = torch.nonzero(cov).squeeze(1)

    def sample(self, n):
        """n training rays: half from covered pixels, half from anywhere."""
        dev = self.tgt.device
        half = n // 2
        a = self.covered[torch.randint(len(self.covered), (half,), device=dev)]
        b = torch.randint(self.n_train_px, (n - half,), device=dev)
        flat = torch.cat([a, b])
        s = self.size
        v, rest = flat // (s * s), flat % (s * s)
        j, i = rest // s, rest % s
        d, p = pixel_rays(self.d[v], self.right[v], self.up[v], i, j, s)
        return d, p, self.tgt.reshape(-1, 8)[flat].float()


def pixel_rays(d, right, up, i, j, size):
    """The ray (d, p) of pixel column i, row j (from the top) of a view."""
    u = (2.0 * (i.float() + 0.5) / size - 1.0).unsqueeze(1)
    v = (1.0 - 2.0 * (j.float() + 0.5) / size).unsqueeze(1)
    return d, u * right + v * up


def view_rays(d, right, up, size, device):
    """All rays of one size x size view, row by row from the top."""
    jj, ii = torch.meshgrid(torch.arange(size, device=device), torch.arange(size, device=device), indexing="ij")
    i, j = ii.reshape(-1), jj.reshape(-1)
    n = i.numel()
    return pixel_rays(d.expand(n, 3), right.expand(n, 3), up.expand(n, 3), i, j, size)


# --- network -------------------------------------------------------------------------

def input_size(freqs, dir_freqs):
    n = 6 + 6 * freqs + 6 * dir_freqs
    return (n + 3) // 4 * 4


def _sincos(x, n):
    feats = []
    for k in range(n):
        w = (2.0 ** k) * math.pi
        feats += [torch.sin(w * x), torch.cos(w * x)]
    return feats


def encode(d, p, freqs, dir_freqs):
    x = torch.cat([d, p] + _sincos(p, freqs) + _sincos(d, dir_freqs), 1)
    pad = input_size(freqs, dir_freqs) - x.shape[1]
    return F.pad(x, (0, pad)) if pad else x


def encode_variant(d, p, c, extra=None):
    """The inputs of a variant's network (variants.py gives each encoding); the base
    settings give exactly encode()'s."""
    if c["encoding"] == "ray":
        feats = [d, p] + _sincos(p, c["freqs"]) + _sincos(d, c["dir_freqs"])
    elif c["encoding"] == "twoplane":
        dz = d[:, 2:3]
        # Rays nearly parallel to the planes would hit them at infinity.
        dzs = torch.where(dz >= 0, dz.clamp(min=0.05), dz.clamp(max=-0.05))
        hits = []
        for k in (-1.0, 1.0):
            t = (k - p[:, 2:3]) / dzs
            hits.append((p[:, :2] + t * d[:, :2]).clamp(-variants.TWOPLANE_CLAMP, variants.TWOPLANE_CLAMP))
        h = torch.cat(hits, 1)
        feats = [h, dz] + _sincos(h, c["freqs"])
    elif c["encoding"] == "spherical":
        theta = torch.acos(d[:, 1:2].clamp(-1.0, 1.0)) * (2.0 / math.pi) - 1.0
        phi = torch.atan2(d[:, 2:3], d[:, 0:1]) * (1.0 / math.pi)
        # right = cross(y, d), up = cross(d, right): the frame turns with d about y.
        right = torch.cat([d[:, 2:3], torch.zeros_like(theta), -d[:, 0:1]], 1)
        right = right / right.norm(dim=1, keepdim=True).clamp(min=1e-4)
        up = torch.linalg.cross(d, right)
        ab = torch.cat([(p * right).sum(1, keepdim=True), (p * up).sum(1, keepdim=True)], 1)
        tp = torch.cat([theta, phi], 1)
        feats = [tp, ab] + _sincos(ab, c["freqs"]) + _sincos(tp, c["dir_freqs"])
    else:
        raise ValueError("unknown encoding " + c["encoding"])
    if c["extra"]:
        feats.append(extra if extra is not None else torch.zeros_like(d[:, :1]))
    x = torch.cat(feats, 1)
    pad = variants.input_size(c) - x.shape[1]
    return F.pad(x, (0, pad)) if pad else x


def turn_y(v, angle):
    """v turned by angle (radians, [N, 1]) about the y axis."""
    c, s = torch.cos(angle), torch.sin(angle)
    return torch.cat([c * v[:, 0:1] + s * v[:, 2:3], v[:, 1:2], c * v[:, 2:3] - s * v[:, 0:1]], 1)


def _tri(x):
    # A triangle wave of period 2: 0 at even x, 1 at odd x.
    return 2.0 * torch.abs(0.5 * x - torch.floor(0.5 * x + 0.5))


def _quant(x):
    # relu rounded down to steps; the gradient passes straight through the rounding.
    r = F.relu(x)
    q = torch.floor(r / variants.QUANT_STEP) * variants.QUANT_STEP
    return r + (q - r).detach()


ACTS = {"relu": F.relu, "silu": F.silu, "abs": torch.abs, "tri": _tri, "quant": _quant, "sine": torch.sin}


class ImpostorNet(nn.Module):
    def __init__(self, width, layers, freqs, dir_freqs, act, variant=None):
        super().__init__()
        assert width % 4 == 0
        if variant is None:
            variant = dict(variants.DEFAULTS, width=width, layers=layers, freqs=freqs, dir_freqs=dir_freqs, act=act)
        self.cfg = variant
        self.freqs, self.dir_freqs = freqs, dir_freqs
        self.extra = variant["extra"]
        sizes = [variants.input_size(variant)] + [width] * layers + [8]
        self.linears = nn.ModuleList(nn.Linear(a, b) for a, b in zip(sizes[:-1], sizes[1:]))
        self.act = ACTS[act]
        # SIREN: sin(w0 x) on the first layer, its weights scaled so that every layer's
        # pre-activations start spread over a few periods.
        self.w0 = variants.SINE_W0 if act == "sine" else 1.0
        if act == "sine":
            with torch.no_grad():
                for k, lin in enumerate(self.linears[:-1]):
                    bound = 1.0 / lin.in_features if k == 0 else math.sqrt(6.0 / lin.in_features)
                    lin.weight.uniform_(-bound, bound)

    def forward(self, d, p, extra=None):
        x = encode_variant(d, p, self.cfg, extra)
        for k, lin in enumerate(self.linears):
            x = lin(x)
            if k == 0 and self.w0 != 1.0:
                x = x * self.w0
            if k < len(self.linears) - 1:
                x = self.act(x)
        return x

    def export_layers(self):
        """(weight, bias) per layer as the shader reads them: w0 folded into the first."""
        out = []
        for k, lin in enumerate(self.linears):
            s = self.w0 if k == 0 else 1.0
            out.append((lin.weight.detach() * s, lin.bias.detach() * s))
        return out


def decode(raw):
    """Raw outputs -> alpha, albedo, normal, depth, as the shader computes them."""
    alpha = torch.sigmoid(raw[:, 0])
    albedo = torch.sigmoid(raw[:, 1:4])
    normal = F.normalize(raw[:, 4:7], dim=1)
    depth = torch.tanh(raw[:, 7])
    return alpha, albedo, normal, depth


def loss_fn(raw, tgt):
    alpha, albedo, normal, depth = decode(raw)
    cov = tgt[:, 0]
    bce = F.binary_cross_entropy_with_logits(raw[:, 0], cov)
    w = cov / cov.sum().clamp(min=1.0)
    l_alb = ((albedo - tgt[:, 1:4]).abs().sum(1) * w).sum()
    l_nrm = ((normal - tgt[:, 4:7]).abs().sum(1) * w).sum()
    l_dep = ((depth - tgt[:, 7]).abs() * w).sum()
    return bce + l_alb + 0.5 * l_nrm + 0.5 * l_dep


@torch.no_grad()
def render_view(net, d, right, up, size):
    # A net whose pixels cannot be asked for one by one (train_vnet.py's bent grid, where a
    # pixel does not know its cell) renders the view itself.
    if hasattr(net, "render_view"):
        return net.render_view(d, right, up, size)
    rd, rp = view_rays(d, right, up, size, d.device)
    raw = torch.cat([net(rd[k:k + 65536], rp[k:k + 65536]) for k in range(0, len(rd), 65536)])
    alpha, albedo, normal, depth = decode(raw)
    s = (size, size)
    return alpha.reshape(s), albedo.reshape(s + (3,)), normal.reshape(s + (3,)), depth.reshape(s)


# --- evaluation and previews ---------------------------------------------------------

@torch.no_grad()
def evaluate(net, ds):
    inter = union = 0.0
    se = n_alb = 0.0
    ang = n_ang = 0.0
    dep = 0.0
    for k in ds.val_ids:
        alpha, albedo, normal, depth = render_view(net, ds.d[k], ds.right[k], ds.up[k], ds.size)
        t = ds.tgt[k].float()
        gt = t[..., 0] > 0.5
        pr = alpha > 0.5
        inter += (gt & pr).sum().item()
        union += (gt | pr).sum().item()
        se += ((albedo - t[..., 1:4]) ** 2)[gt].sum().item()
        n_alb += gt.sum().item() * 3
        both = gt & pr
        cos = (normal * t[..., 4:7]).sum(-1).clamp(-1, 1)[both]
        ang += torch.rad2deg(torch.acos(cos)).sum().item()
        dep += (depth - t[..., 7]).abs()[both].sum().item()
        n_ang += both.sum().item()
    mse = se / max(n_alb, 1)
    return {
        "alpha_iou": inter / max(union, 1),
        "albedo_psnr": 10 * math.log10(1.0 / max(mse, 1e-10)),
        "normal_deg": ang / max(n_ang, 1),
        "depth_mae": dep / max(n_ang, 1),
    }


def _over_grey(rgb, alpha):
    return rgb * alpha[..., None] + 0.25 * (1 - alpha[..., None])


def _vis(alpha, albedo, normal, depth):
    a = alpha[..., None]
    return [_over_grey(albedo, alpha), normal * 0.5 * a + 0.5 * a + 0.25 * (1 - a),
            (depth * 0.5 + 0.5)[..., None].expand(-1, -1, 3) * a + 0.25 * (1 - a)]


def _save_rgb(path, img):
    arr = (img.clamp(0, 1).cpu().numpy() * 255 + 0.5).astype(np.uint8)
    cv2.imwrite(path, arr[..., ::-1])


@torch.no_grad()
def contact_sheet(net, ds, path):
    """Per held-out view: ground truth and prediction of albedo, normal and depth."""
    rows = []
    for k in ds.val_ids[:REF_VIEWS]:
        t = ds.tgt[k].float()
        gt = _vis(t[..., 0], t[..., 1:4], t[..., 4:7], t[..., 7])
        pr = _vis(*render_view(net, ds.d[k], ds.right[k], ds.up[k], ds.size))
        rows.append(torch.cat([gt[0], pr[0], gt[1], pr[1], gt[2], pr[2]], 1))
    _save_rgb(path, torch.cat(rows, 0))


@torch.no_grad()
def orbit(net, ds, path, frames=64, size=128):
    """A full orbit over both poles, in a frame that turns smoothly with it.

    Returns the largest change between neighbouring frames relative to the median one:
    a seam in the network's view input would show as a single large jump.
    """
    dev = ds.d.device
    axis = F.normalize(torch.tensor([1.0, 0.0, 0.2], device=dev), dim=0)
    e1 = torch.tensor([0.0, 1.0, 0.0], device=dev)
    e2 = torch.linalg.cross(axis, e1)
    imgs = []
    for f in range(frames):
        t = 2 * math.pi * f / frames
        d = math.cos(t) * e1 + math.sin(t) * e2
        up = torch.linalg.cross(d, axis)
        alpha, albedo, _, _ = render_view(net, d, axis, up, size)
        imgs.append(_over_grey(albedo, alpha))
    diffs = [(imgs[f] - imgs[(f + 1) % frames]).abs().mean().item() for f in range(frames)]
    grid = torch.cat([torch.cat(imgs[r * 8:(r + 1) * 8], 1) for r in range(frames // 8)], 0)
    _save_rgb(path, grid)
    return max(diffs) / max(float(np.median(diffs)), 1e-8)


# --- export --------------------------------------------------------------------------

def pack(net):
    """Packs the layers into RGBA texels; returns (texels [H, TEX_WIDTH, 4], layout)."""
    flat, layout = [], []

    def put(values):
        start = len(flat) // 4
        flat.extend(values)
        flat.extend([0.0] * ((-len(flat)) % 4))
        return start

    layers = net.export_layers() if hasattr(net, "export_layers") else \
        [(lin.weight.detach(), lin.bias.detach()) for lin in net.linears]
    for wt, bt in layers:
        w = wt.cpu().numpy().astype(np.float32)
        b = bt.cpu().numpy().astype(np.float32)
        out_n, in_n = w.shape
        assert in_n % 4 == 0
        layout.append({"in": in_n, "out": out_n, "w_offset": put(w.reshape(-1).tolist()),
                       "b_offset": put(b.tolist())})
    n_texels = len(flat) // 4
    rows = (n_texels + TEX_WIDTH - 1) // TEX_WIDTH
    tex = np.zeros((rows * TEX_WIDTH * 4,), np.float32)
    tex[:len(flat)] = flat
    return tex.reshape(rows, TEX_WIDTH, 4), layout


def mlp_from_texels(tex, layout, act, x):
    """Evaluates the packed network in numpy, the way the shader reads it."""
    flat = tex.reshape(-1)
    for k, l in enumerate(layout):
        w = flat[l["w_offset"] * 4:l["w_offset"] * 4 + l["in"] * l["out"]].reshape(l["out"], l["in"])
        b = flat[l["b_offset"] * 4:l["b_offset"] * 4 + l["out"]]
        x = x @ w.T + b
        if k < len(layout) - 1:
            x = _np_act(act, x)
    return x


def _np_act(act, x):
    if act == "relu":
        return np.maximum(x, 0)
    if act == "silu":
        return x * 0.5 * (1 + np.tanh(0.5 * x))
    if act == "abs":
        return np.abs(x)
    if act == "tri":
        return 2.0 * np.abs(0.5 * x - np.floor(0.5 * x + 0.5))
    if act == "quant":
        return np.floor(np.maximum(x, 0) / variants.QUANT_STEP) * variants.QUANT_STEP
    if act == "sine":
        return np.sin(x)
    raise ValueError("unknown activation " + act)


@torch.no_grad()
def export(net, ds, args, metrics, out_dir, train_seconds):
    os.makedirs(out_dir, exist_ok=True)
    tex, layout = pack(net)
    with open(os.path.join(out_dir, "weights.bin"), "wb") as f:
        f.write(tex.astype("<f4").tobytes())

    # The packing must give back exactly what PyTorch computes.
    d, p, _ = ds.sample(4096)
    x = encode_variant(d, p, net.cfg).cpu().numpy()
    ref = net(d, p).cpu().numpy()
    err = np.abs(mlp_from_texels(tex, layout, args.act, x) - ref).max(1)
    if args.act == "quant":
        # A pre-activation within float noise of a step may round either way.
        assert np.mean(err > 1e-3) < 0.01, "packed weights disagree with the model on %.1f%% of rays" % (100 * np.mean(err > 1e-3))
    else:
        assert err.max() < 1e-3, "packed weights disagree with the model by %g" % err.max()

    refs = []
    for k in ds.val_ids[:REF_VIEWS]:
        alpha, albedo, _, _ = render_view(net, ds.d[k], ds.right[k], ds.up[k], ds.size)
        rgba = torch.cat([albedo, alpha[..., None]], -1).clamp(0, 1).cpu().numpy()
        name = "ref_%04d.png" % ds.meta["views"][k]["index"]
        cv2.imwrite(os.path.join(out_dir, name), (rgba[..., [2, 1, 0, 3]] * 255 + 0.5).astype(np.uint8))
        refs.append({"file": name, "d": ds.d[k].tolist(), "right": ds.right[k].tolist(),
                     "up": ds.up[k].tolist(), "size": ds.size})

    meta = ds.meta
    net_json = {
        "mesh_name": meta["mesh_name"],
        "mesh": meta["mesh"],
        "materials": meta["materials"],
        "center": meta["center"],
        "radius": meta["radius"],
        "width": args.width,
        "layers": args.layers,
        "freqs": args.freqs,
        "dir_freqs": args.dir_freqs,
        "activation": args.act,
        "input_size": variants.input_size(net.cfg),
        "encoding": "d.xyz, p.xyz, then for k < freqs: sin(2^k pi p.xyz), cos(2^k pi p.xyz), "
                    "then for k < dir_freqs: sin(2^k pi d.xyz), cos(2^k pi d.xyz), zero-padded to input_size; "
                    "d = unit vector from the object to the eye, p = ray point closest to center, "
                    "both in the object frame divided by radius",
        "outputs": "0 alpha logit (covered if > 0), 1-3 albedo (sigmoid, sRGB), "
                   "4-6 object-space normal (normalise), 7 depth (tanh; surface = center + radius * (p + depth * d))",
        "tex_width": TEX_WIDTH,
        "tex_height": int(tex.shape[0]),
        "layout": layout,
        "params": int(sum(t.numel() for t in net.parameters())),
        "macs_per_pixel": int(sum(l["in"] * l["out"] for l in layout)),
        "steps": args.steps,
        "train_seconds": round(train_seconds, 1),
        "val": {k: round(v, 4) for k, v in metrics.items()},
        "ref_views": refs,
    }
    if args.variant:
        # The encoding text above is the base net's; variants.py describes the rest.
        net_json["variant"] = args.variant
        net_json["encoding_kind"] = net.cfg["encoding"]
        net_json["extra"] = net.cfg["extra"]
        net_json["encoding"] = "variant %s: see train/variants.py" % args.variant
    with open(os.path.join(out_dir, "net.json"), "w") as f:
        json.dump(net_json, f, indent="\t")
    return net_json


# --- main ----------------------------------------------------------------------------

def train_mesh(folder, args, device):
    name = os.path.basename(os.path.normpath(folder))
    t0 = time.time()
    ds = Dataset(folder, device)
    load_s = time.time() - t0

    torch.manual_seed(0)
    net = ImpostorNet(args.width, args.layers, args.freqs, args.dir_freqs, args.act, args.cfg).to(device)
    opt = torch.optim.Adam(net.parameters(), lr=args.lr)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.steps, eta_min=args.lr * 0.02)
    t0 = time.time()
    for step in range(args.steps):
        d, p, tgt = ds.sample(args.batch)
        extra = None
        if net.extra:
            # The extra input e turns the ray by e * EXTRA_TWIST about y (variants.py).
            extra = torch.rand_like(d[:, :1]) * 2.0 - 1.0
            d, p = turn_y(d, extra * variants.EXTRA_TWIST), turn_y(p, extra * variants.EXTRA_TWIST)
        loss = loss_fn(net(d, p, extra), tgt)
        opt.zero_grad(set_to_none=True)
        loss.backward()
        opt.step()
        sched.step()
        if args.verbose and step % 2000 == 0:
            print("    step %5d  loss %.4f" % (step, loss.item()))
    torch.cuda.synchronize()
    train_s = time.time() - t0

    metrics = evaluate(net, ds)
    preview = os.path.join(args.preview, name)
    os.makedirs(preview, exist_ok=True)
    contact_sheet(net, ds, os.path.join(preview, "sheet.png"))
    metrics["orbit_jump"] = orbit(net, ds, os.path.join(preview, "orbit.png"))
    info = export(net, ds, args, metrics, os.path.join(args.out, name), train_s)
    print("%-48s params %6d  load %4.1fs  train %5.1fs  IoU %.3f  albedo %5.2f dB  normal %4.1f deg  "
          "depth %.3f  orbit jump x%.1f" % (
              name, info["params"], load_s, train_s, metrics["alpha_iou"], metrics["albedo_psnr"],
              metrics["normal_deg"], metrics["depth_mae"], metrics["orbit_jump"]))
    sys.stdout.flush()
    del ds
    torch.cuda.empty_cache()
    return metrics


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("dataset")
    ap.add_argument("--out", default="")
    ap.add_argument("--preview", default="")
    ap.add_argument("--width", type=int, default=64)
    ap.add_argument("--layers", type=int, default=3)
    ap.add_argument("--freqs", type=int, default=6)
    ap.add_argument("--dir-freqs", type=int, default=2)
    ap.add_argument("--act", choices=sorted(ACTS), default="relu")
    ap.add_argument("--steps", type=int, default=15000)
    ap.add_argument("--batch", type=int, default=65536)
    ap.add_argument("--lr", type=float, default=None)
    ap.add_argument("--only", default="")
    ap.add_argument("--variant", default="", help="a network variant of variants.py, in place of the architecture options")
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()
    if args.variant:
        # The variant decides the architecture; the options it does not set keep theirs.
        args.cfg = variants.config(args.variant)
        for k in ["width", "layers", "freqs", "dir_freqs", "act"]:
            setattr(args, k, args.cfg[k])
        out_root = os.path.join(EXPERIMENT, "weights_variants", args.variant)
        preview_root = os.path.join(EXPERIMENT, "data", "_preview_variants", args.variant)
    else:
        args.cfg = dict(variants.DEFAULTS, width=args.width, layers=args.layers, freqs=args.freqs,
                        dir_freqs=args.dir_freqs, act=args.act)
        out_root = os.path.join(EXPERIMENT, "weights")
        preview_root = os.path.join(EXPERIMENT, "data", "_preview")
    args.out = args.out or out_root
    args.preview = args.preview or preview_root
    if args.lr is None:
        args.lr = args.cfg["lr"]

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
        print("train: no mesh folders found")
        return 1
    print("train: %d meshes, width %d x %d layers, freqs %d/%d, %s, %d steps of %d, on %s%s" % (
        len(folders), args.width, args.layers, args.freqs, args.dir_freqs, args.act, args.steps,
        args.batch, device, (", variant " + args.variant) if args.variant else ""))
    for folder in folders:
        train_mesh(folder, args, device)
    return 0


if __name__ == "__main__":
    sys.exit(main())
