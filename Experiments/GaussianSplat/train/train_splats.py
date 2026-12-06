"""Trains 3D Gaussian splats with gsplat on the views tools/render_views.gd rendered, and
exports them as a standard 3DGS .ply that the GaussianSplat node draws.

    python train_splats.py <views dir> [--out dir] [--steps 30000] [--strategy default|mcmc]
                           [--cap 1000000] [--noise-lr 5e4] [--gdgs-cull] [--sh-degree 1] [--seeds 300000]
                           [--far 600] [--downscale 1] [--eval-every 5000] [--seed 0]

<views dir> holds transforms.json and the images render_views.gd writes (its header gives
the format). Defaults write to Experiments/GaussianSplat/data/trained/<Scene>/:
    splats.ply      x y z, nx ny nz (0), f_dc_0..2, f_rest_* (channel-major, as 3DGS),
                    opacity (logit), scale_0..2 (log), rot_0..3 (w x y z), in the scene's
                    world space (Godot, y up): a GaussianSplat at the identity draws it
                    where the scene was.
    metrics.json    the settings, splat count, training and GPU time, and PSNR / SSIM on
                    the held-out views and the scene's shot cameras.
    preview/        per shot and a few held-out views: <name>.png, the reference above
                    the splats, both through the scene's tonemapper.

What the splats are fitted to. GDGS draws them before tonemapping and glow: it blends
their colours (sRGB-encoded values, as 3DGS stores them) into an image, converts it to
linear light, and composites that over the frame - here the sky, since every mesh of the
scene is hidden in its copy. So each step renders the splats with gsplat and composites
them the same way:
    straight = rgb / alpha,  frame = srgb_to_linear(straight) * alpha + (1 - alpha) * sky
over the view's sky-only render, and compares that with the view's linear frame. The
comparison is made after the scene's tonemapper (its ACES curve, exposure and white, as
in Godot's tonemap shader, then sRGB), so errors weigh as much as they show on screen:
loss = 0.8 L1 + 0.2 (1 - SSIM). PSNR and SSIM are measured in that display space too.
Glow is not modelled: in Godot it runs after the composite on the splats' frame.

Seeds: the depth passes back-projected into world space, every 4th pixel, up to --far
metres, with the linear colour of their pixel; each seed starts round, its size the
pixel's footprint, opacity 0.1. Training runs in a normalised frame (the training cameras
centred and within the unit sphere, as gsplat's own trainer does), and the export puts
the splats back in world space.

Densification is gsplat's default strategy (3DGS: clone, split and prune, opacity reset
every 3000 steps, no budget). Its MCMC strategy (relocation, a fixed budget of --cap) is
there too, but does badly on these views at 30k steps: every splat is out of view in most
of them, so its opacity regulariser, which Adam scales up to a full step, fades the
unseen splats; they die and are relocated, each relocation grows them, and the held-out
PSNR falls after about 2000 steps (sizes p99 14 m, mean opacity 0.03 by step 5000).

gsplat must be built for this machine first; see the README ("Trained splats") and
gsplat_env.bat beside this file.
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
import torch.nn.functional as F  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
SH_C0 = 0.28209479177387814
PREVIEW_VAL = 4
# GDGS's compositor skips pixels whose splat alpha is at most this (its alpha_cutoff).
ALPHA_CUTOFF = 0.01


# --- colour --------------------------------------------------------------------------

def srgb_to_linear(c):
    # GDGS's own conversion; the power branch extends past 1 for HDR colours.
    return torch.where(c <= 0.04045, c / 12.92, ((c.clamp_min(0.0) + 0.055) / 1.055) ** 2.4)


def linear_to_srgb_np(x):
    x = np.maximum(x, 0.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


def linear_to_srgb(x):
    x = x.clamp(0.0, 1.0)
    return torch.where(x <= 0.0031308, x * 12.92, 1.055 * x.clamp_min(1e-8) ** (1.0 / 2.4) - 0.055)


class Display:
    """The scene's tonemapper, as Godot's tonemap shader applies it, then sRGB."""

    # Godot's ACES fit (tonemap.glsl, after MJP's BakingLab): exposure bias 1.8 folded
    # into the input matrix. Rows here are the shader's mat3 columns.
    ACES_IN = torch.tensor([
        [0.59719, 0.35458, 0.04823],
        [0.07600, 0.90834, 0.01566],
        [0.02840, 0.13383, 0.83777]]) * 1.8
    ACES_OUT = torch.tensor([
        [1.60475, -0.53108, -0.07367],
        [-0.10208, 1.10813, -0.00605],
        [-0.00327, -0.07276, 1.07602]])

    def __init__(self, tonemap, device):
        self.mode = int(tonemap.get("mode", 0))
        self.exposure = float(tonemap.get("exposure", 1.0))
        self.white = float(tonemap.get("white", 1.0))
        self.aces_in = self.ACES_IN.to(device)
        self.aces_out = self.ACES_OUT.to(device)
        w = self.white * 1.8
        self.aces_white = self._aces_curve(w)
        if self.mode not in (0, 3):
            print("train_splats: tonemapper %d is approximated by Reinhard for the loss" % self.mode)

    @staticmethod
    def _aces_curve(x):
        a, b, c, d, e = 0.0245786, 0.000090537, 0.983729, 0.432951, 0.238081
        return (x * (x + a) - b) / (x * (c * x + d) + e)

    def __call__(self, lin):
        """lin: [..., 3] linear scene colour -> display sRGB in [0, 1]."""
        x = lin.clamp_min(0.0) * self.exposure
        if self.mode == 0:
            y = x
        elif self.mode == 3:
            y = self._aces_curve(x @ self.aces_in.T) @ self.aces_out.T / self.aces_white
        else:
            y = x * (1.0 + x / (self.white * self.white)) / (1.0 + x)
        return linear_to_srgb(y)


# --- dataset -------------------------------------------------------------------------

def read_exr(path):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise FileNotFoundError(path)
    if img.ndim == 2:
        return img
    return img[..., ::-1].copy()  # BGR -> RGB


class Views:
    def __init__(self, root, device, downscale=1):
        with open(os.path.join(root, "transforms.json")) as f:
            self.meta = json.load(f)
        self.root = root
        # The normalised frame training runs in: world = centre + scale * normalised.
        self.centre = np.zeros(3)
        self.scale = 1.0
        self.godot = self.meta.get("godot", {})
        self.frames = self.meta["frames"]
        self.downscale = downscale
        self.device = device
        self.split = {}
        for i, fr in enumerate(self.frames):
            self.split.setdefault(fr["split"], []).append(i)
        self.linear = [None] * len(self.frames)
        self.sky = [None] * len(self.frames)
        t = time.time()
        for i, fr in enumerate(self.frames):
            self.linear[i] = self._load(fr["linear_path"])
            self.sky[i] = self._load(fr["sky_path"])
        print("train_splats: %d views (%s) loaded in %.1f s" % (
            len(self.frames), ", ".join("%s %d" % (k, len(v)) for k, v in self.split.items()), time.time() - t))

    def _load(self, rel):
        img = read_exr(os.path.join(self.root, rel))[..., :3]
        if self.downscale > 1:
            h, w = img.shape[:2]
            img = cv2.resize(img, (w // self.downscale, h // self.downscale), interpolation=cv2.INTER_AREA)
        return torch.from_numpy(img).to(self.device, torch.float16)

    def camera(self, i):
        """World-to-camera (OpenCV axes) and intrinsics of frame i, as gsplat wants them."""
        fr = self.frames[i]
        c2w = np.array(fr["transform_matrix"], dtype=np.float64)
        c2w[:3, 3] = (c2w[:3, 3] - self.centre) / self.scale
        c2w_cv = c2w @ np.diag([1.0, -1.0, -1.0, 1.0])  # OpenGL camera axes -> OpenCV
        viewmat = np.linalg.inv(c2w_cv)
        s = 1.0 / self.downscale
        K = np.array([[fr["fl_x"] * s, 0.0, fr["cx"] * s],
                      [0.0, fr["fl_y"] * s, fr["cy"] * s],
                      [0.0, 0.0, 1.0]])
        w, h = int(fr["w"]) // self.downscale, int(fr["h"]) // self.downscale
        return (torch.tensor(viewmat, dtype=torch.float32, device=self.device),
                torch.tensor(K, dtype=torch.float32, device=self.device), w, h)

    def normalise(self, indices):
        """Centres the training frame on the cameras and scales it so that they fit in
        the unit sphere, as gsplat's own trainer does: its learning rates and its MCMC
        noise (which grows with the cube of the scene's size) assume a scene of about
        that size."""
        cams = np.array([np.array(self.frames[i]["transform_matrix"])[:3, 3] for i in indices])
        self.centre = cams.mean(0)
        self.scale = float(np.linalg.norm(cams - self.centre, axis=1).max())

    def seeds(self, far, stride, count, rng):
        """Back-projects the depth passes of the training views: points, linear colours
        and the world size of their pixel."""
        pts, cols, sizes = [], [], []
        for i in self.split.get("train", []):
            fr = self.frames[i]
            if not fr.get("depth_path"):
                continue
            depth = read_exr(os.path.join(self.root, fr["depth_path"]))
            if depth.ndim == 3:
                depth = depth[..., 0]
            lin = read_exr(os.path.join(self.root, fr["linear_path"]))[..., :3]
            h, w = depth.shape
            jj, ii = np.mgrid[stride // 2:h:stride, stride // 2:w:stride]
            d = depth[jj, ii]
            ok = (d > 0.0) & (d < far)
            jj, ii, d = jj[ok], ii[ok], d[ok]
            x = (ii + 0.5 - fr["cx"]) / fr["fl_x"]
            y = -(jj + 0.5 - fr["cy"]) / fr["fl_y"]
            cam = np.stack([x * d, y * d, -d, np.ones_like(d)], axis=-1)
            c2w = np.array(fr["transform_matrix"])
            pts.append((cam @ c2w.T)[:, :3])
            cols.append(lin[jj, ii])
            sizes.append(d / fr["fl_y"] * stride * 0.5)
        if not pts:
            raise RuntimeError("no depth passes among the training views - run render_views.gd again")
        pts, cols, sizes = np.concatenate(pts), np.concatenate(cols), np.concatenate(sizes)
        if len(pts) > count:
            keep = rng.choice(len(pts), count, replace=False)
            pts, cols, sizes = pts[keep], cols[keep], sizes[keep]
        pts, sizes = (pts - self.centre) / self.scale, sizes / self.scale
        return pts.astype(np.float32), cols.astype(np.float32), sizes.astype(np.float32)


# --- model ---------------------------------------------------------------------------

def make_params(pts, cols, sizes, sh_degree, scene_scale, device):
    n = len(pts)
    srgb = linear_to_srgb_np(cols)  # GDGS's colour space: sRGB-encoded, may exceed 1
    sh0 = (srgb - 0.5) / SH_C0
    k = (sh_degree + 1) ** 2
    params = torch.nn.ParameterDict({
        "means": torch.nn.Parameter(torch.tensor(pts, device=device)),
        "scales": torch.nn.Parameter(torch.log(torch.tensor(sizes, device=device).clamp_min(1e-4)).unsqueeze(-1).repeat(1, 3)),
        "quats": torch.nn.Parameter(torch.tensor([[1.0, 0.0, 0.0, 0.0]], device=device).repeat(n, 1)),
        "opacities": torch.nn.Parameter(torch.logit(torch.full((n,), 0.1, device=device))),
        "sh0": torch.nn.Parameter(torch.tensor(sh0, device=device).unsqueeze(1)),
        "shN": torch.nn.Parameter(torch.zeros((n, k - 1, 3), device=device)),
    })
    # The learning rates of 3DGS / gsplat's simple_trainer; positions scale with the scene.
    lrs = {"means": 1.6e-4 * scene_scale, "scales": 5e-3, "quats": 1e-3, "opacities": 5e-2,
           "sh0": 2.5e-3, "shN": 2.5e-3 / 20}
    optimizers = {name: torch.optim.Adam([{"params": params[name], "lr": lr, "name": name}], eps=1e-15)
                  for name, lr in lrs.items()}
    return params, optimizers


def gdgs_visible(means, viewmat, K, w, h, near, far):
    """The splats GDGS projects for this camera: centre between the near and far planes
    and within 1.2 times the screen's half-extent on each axis (its frustum test).
    gsplat draws the others too: a large splat just beside a low camera, off screen,
    projects (the linearised EWA projection) to a smear over the whole frame, which
    GDGS never draws. Evaluation always culls, so that it scores what GDGS shows.
    Training culls only with --gdgs-cull: without it, the smears penalise large ground
    splats near low cameras, which is what keeps GDGS's low views clear (measured: with
    the cull in training the held-out views lost 0.8 dB in Godot, the low ones up to
    8 dB, though the trainer's own score rose)."""
    pc = means @ viewmat[:3, :3].T + viewmat[:3, 3]  # OpenCV camera axes, z forward
    z = pc[:, 2]
    zs = z.clamp_min(1e-6)
    x = (K[0, 0] * pc[:, 0] / zs + K[0, 2] - 0.5 * w) / (0.5 * w)
    y = (K[1, 1] * pc[:, 1] / zs + K[1, 2] - 0.5 * h) / (0.5 * h)
    return (z > near) & (z < far) & (x.abs() <= 1.2) & (y.abs() <= 1.2)


def render(params, viewmat, K, w, h, sh_degree, scale, cull):
    """Renders the splats (in the normalised frame, whose unit is `scale` metres),
    culled as GDGS culls them if `cull`."""
    from gsplat import rasterization
    near, far = 0.05 / scale, 2000.0 / scale
    colors = torch.cat([params["sh0"], params["shN"]], 1)
    # Culled splats get no opacity: gsplat then gives them no extent and no gradient,
    # and the strategy's per-splat statistics keep their full length.
    opacities = torch.sigmoid(params["opacities"])
    if cull:
        with torch.no_grad():
            opacities = opacities * gdgs_visible(params["means"], viewmat, K, w, h, near, far)
    rgb, alpha, info = rasterization(
        means=params["means"], quats=params["quats"], scales=torch.exp(params["scales"]),
        opacities=opacities, colors=colors,
        viewmats=viewmat[None], Ks=K[None], width=w, height=h, sh_degree=sh_degree,
        near_plane=near, far_plane=far, packed=False, rasterize_mode="classic")
    return rgb[0], alpha[0], info


def composite(rgb, alpha, sky):
    """GDGS's composite of the splat image over the frame (here the sky), in linear light."""
    straight = rgb / alpha.clamp_min(1e-4)
    over = srgb_to_linear(straight) * alpha + sky * (1.0 - alpha)
    return torch.where(alpha > ALPHA_CUTOFF, over, sky)


def ssim(a, b):
    """SSIM of two [H, W, 3] images in [0, 1], 11-tap Gaussian window."""
    x, y = a.permute(2, 0, 1)[None], b.permute(2, 0, 1)[None]
    g = torch.exp(-((torch.arange(11, device=a.device) - 5.0) ** 2) / (2 * 1.5 ** 2))
    g = (g / g.sum())
    win = (g[:, None] * g[None, :]).expand(3, 1, 11, 11).contiguous()
    blur = lambda t: F.conv2d(t, win, padding=5, groups=3)  # noqa: E731
    mx, my = blur(x), blur(y)
    sxx, syy, sxy = blur(x * x) - mx * mx, blur(y * y) - my * my, blur(x * y) - mx * my
    c1, c2 = 0.01 ** 2, 0.03 ** 2
    s = ((2 * mx * my + c1) * (2 * sxy + c2)) / ((mx * mx + my * my + c1) * (sxx + syy + c2))
    return s.mean()


def psnr(a, b):
    mse = torch.mean((a - b) ** 2).item()
    return 10.0 * math.log10(1.0 / max(mse, 1e-12))


# --- export --------------------------------------------------------------------------

def write_ply(path, params, centre, scale):
    """Writes the splats back in world space: positions and sizes out of the normalised
    frame; rotations and colours do not change under a uniform scale."""
    means = params["means"].detach().cpu().numpy() * scale + centre
    n = len(means)
    sh0 = params["sh0"].detach().cpu().numpy().reshape(n, 3)
    shn = params["shN"].detach().cpu().numpy()  # [N, K-1, 3]
    f_rest = shn.transpose(0, 2, 1).reshape(n, -1)  # channel-major, as 3DGS stores it
    opac = params["opacities"].detach().cpu().numpy().reshape(n, 1)
    scales = params["scales"].detach().cpu().numpy() + math.log(scale)
    quats = F.normalize(params["quats"].detach(), dim=-1).cpu().numpy()
    cols = [means, np.zeros((n, 3), np.float32), sh0, f_rest, opac, scales, quats]
    names = ["x", "y", "z", "nx", "ny", "nz", "f_dc_0", "f_dc_1", "f_dc_2"]
    names += ["f_rest_%d" % i for i in range(f_rest.shape[1])]
    names += ["opacity", "scale_0", "scale_1", "scale_2", "rot_0", "rot_1", "rot_2", "rot_3"]
    data = np.concatenate(cols, axis=1).astype("<f4")
    header = "ply\nformat binary_little_endian 1.0\nelement vertex %d\n" % n
    header += "".join("property float %s\n" % name for name in names) + "end_header\n"
    with open(path, "wb") as f:
        f.write(header.encode("ascii"))
        f.write(data.tobytes())


# --- training ------------------------------------------------------------------------

@torch.no_grad()
def evaluate(views, params, display, sh_degree, indices, preview_dir=None, names=None):
    scores = []
    for k, i in enumerate(indices):
        viewmat, K, w, h = views.camera(i)
        rgb, alpha, _ = render(params, viewmat, K, w, h, sh_degree, views.scale, True)
        pred = display(composite(rgb, alpha, views.sky[i].float()))
        gt = display(views.linear[i].float())
        scores.append((psnr(pred, gt), ssim(pred, gt).item()))
        if preview_dir is not None:
            sheet = torch.cat([gt, pred], 0).clamp(0, 1).mul(255).byte().cpu().numpy()[..., ::-1]
            cv2.imwrite(os.path.join(preview_dir, names[k] + ".png"), sheet)
    if not scores:
        return {}
    arr = np.array(scores)
    return {"psnr": float(arr[:, 0].mean()), "ssim": float(arr[:, 1].mean()),
            "per_view_psnr": [round(float(v), 3) for v in arr[:, 0]]}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("views")
    ap.add_argument("--out", default="")
    ap.add_argument("--steps", type=int, default=30000)
    ap.add_argument("--strategy", choices=["default", "mcmc"], default="default")
    ap.add_argument("--cap", type=int, default=1_000_000, help="splat budget of the MCMC strategy")
    ap.add_argument("--noise-lr", type=float, default=5e4, help="MCMC position noise (gsplat's default is 5e5)")
    ap.add_argument("--gdgs-cull", action="store_true", help="cull as GDGS does in training too (worse in Godot; see gdgs_visible)")
    ap.add_argument("--sh-degree", type=int, default=1, choices=[0, 1, 2, 3])
    ap.add_argument("--seeds", type=int, default=300_000)
    ap.add_argument("--far", type=float, default=600.0, help="seed no points farther than this (m)")
    ap.add_argument("--downscale", type=int, default=1)
    ap.add_argument("--eval-every", type=int, default=5000)
    ap.add_argument("--seed", type=int, default=0)
    args = ap.parse_args()

    from gsplat.strategy import DefaultStrategy, MCMCStrategy

    device = torch.device("cuda")
    torch.manual_seed(args.seed)
    rng = np.random.default_rng(args.seed)
    views = Views(args.views, device, args.downscale)
    scene = os.path.splitext(os.path.basename(views.godot.get("scene", "scene")))[0]
    out = args.out or os.path.join(EXPERIMENT, "data", "trained", scene)
    preview = os.path.join(out, "preview")
    os.makedirs(preview, exist_ok=True)
    display = Display(views.godot.get("tonemap", {}), device)

    train = views.split.get("train", [])
    views.normalise(train)
    scene_scale = 1.1  # the cameras' extent in the normalised frame, with gsplat's margin
    pts, cols, sizes = views.seeds(args.far, 4, args.seeds, rng)
    params, optimizers = make_params(pts, cols, sizes, args.sh_degree, scene_scale, device)
    print("train_splats: %s, %d seeds, cameras within %.1f m of %s, %s strategy, %d steps" % (
        scene, len(pts), views.scale, np.round(views.centre, 2).tolist(), args.strategy, args.steps))

    if args.strategy == "mcmc":
        strategy = MCMCStrategy(cap_max=args.cap, noise_lr=args.noise_lr, refine_stop_iter=int(args.steps * 0.85))
    else:
        # Large splats far out on the ground are wanted here, so prune only huge ones.
        strategy = DefaultStrategy(prune_scale3d=0.5, refine_stop_iter=args.steps // 2)
    strategy.check_sanity(params, optimizers)
    state = strategy.initialize_state(scene_scale=scene_scale) if args.strategy == "default" else strategy.initialize_state()
    means_sched = torch.optim.lr_scheduler.ExponentialLR(optimizers["means"], gamma=0.01 ** (1.0 / args.steps))

    history = []
    gpu_ms = 0.0
    start_ev, end_ev = torch.cuda.Event(enable_timing=True), torch.cuda.Event(enable_timing=True)
    started = time.time()
    order = []
    for step in range(args.steps):
        if not order:
            order = list(rng.permutation(train))
        i = int(order.pop())
        start_ev.record()
        sh_degree = min(step // 1000, args.sh_degree)
        viewmat, K, w, h = views.camera(i)
        rgb, alpha, info = render(params, viewmat, K, w, h, sh_degree, views.scale, args.gdgs_cull)
        pred = display(composite(rgb, alpha, views.sky[i].float()))
        gt = display(views.linear[i].float())
        loss = 0.8 * (pred - gt).abs().mean() + 0.2 * (1.0 - ssim(pred, gt))
        if args.strategy == "mcmc":
            # MCMC's regularisers: keep opacities and sizes small unless they earn it.
            loss = loss + 0.01 * torch.sigmoid(params["opacities"]).mean() + 0.01 * torch.exp(params["scales"]).mean()
        strategy.step_pre_backward(params, optimizers, state, step, info)
        loss.backward()
        for opt in optimizers.values():
            opt.step()
            opt.zero_grad(set_to_none=True)
        means_sched.step()
        if args.strategy == "mcmc":
            strategy.step_post_backward(params, optimizers, state, step, info, lr=means_sched.get_last_lr()[0])
        else:
            strategy.step_post_backward(params, optimizers, state, step, info, packed=False)
        end_ev.record()
        end_ev.synchronize()
        gpu_ms += start_ev.elapsed_time(end_ev)
        if step % 500 == 0 or step == args.steps - 1:
            with torch.no_grad():
                size = torch.exp(params["scales"]).amax(-1) * views.scale
                q = torch.quantile(size[torch.randperm(len(size), device=device)[:100000]], torch.tensor([0.5, 0.99], device=device))
                opa = torch.sigmoid(params["opacities"]).mean().item()
                colour = (params["sh0"] * SH_C0 + 0.5).max().item()
            print("  step %6d  loss %.4f  splats %8d  size p50 %.3f p99 %.2f max %.1f m  opacity %.2f  colour max %.1f  %.0f s" % (
                step, loss.item(), len(params["means"]), q[0], q[1], size.max(), opa, colour,
                time.time() - started), flush=True)
        if (step + 1) % args.eval_every == 0 and step + 1 < args.steps:
            ev = evaluate(views, params, display, args.sh_degree if step >= 1000 * args.sh_degree else sh_degree, views.split.get("val", []))
            history.append({"step": step + 1, "splats": len(params["means"]), "val_psnr": ev.get("psnr"), "val_ssim": ev.get("ssim")})
            print("  eval step %d: val PSNR %.2f dB, SSIM %.4f" % (step + 1, ev.get("psnr", 0), ev.get("ssim", 0)), flush=True)
    train_s = time.time() - started

    val = views.split.get("val", [])
    shots = views.split.get("shot", [])
    ev_val = evaluate(views, params, display, args.sh_degree, val, preview,
                      ["val_%s" % os.path.splitext(os.path.basename(views.frames[i]["file_path"]))[0] for i in val])
    for f in os.listdir(preview):
        # Keep only the first few held-out previews; the shots are all kept.
        if f.startswith("val_") and f not in ["val_%s.png" % os.path.splitext(os.path.basename(views.frames[i]["file_path"]))[0] for i in val[:PREVIEW_VAL]]:
            os.remove(os.path.join(preview, f))
    ev_shot = evaluate(views, params, display, args.sh_degree, shots, preview,
                       [views.frames[i]["kind"] for i in shots])
    ev_train = evaluate(views, params, display, args.sh_degree, train[::10])

    ply = os.path.join(out, "splats.ply")
    write_ply(ply, params, views.centre, views.scale)
    metrics = {
        "scene": views.godot.get("scene"),
        "views": args.views,
        "image_size": [int(views.meta["w"]) // args.downscale, int(views.meta["h"]) // args.downscale],
        "frames": {k: len(v) for k, v in views.split.items()},
        "strategy": args.strategy,
        "cap": args.cap if args.strategy == "mcmc" else None,
        "noise_lr": args.noise_lr if args.strategy == "mcmc" else None,
        "gdgs_cull_in_training": args.gdgs_cull,
        "steps": args.steps,
        "sh_degree": args.sh_degree,
        "seeds": len(pts),
        "normalised_frame": {"centre": views.centre.tolist(), "scale_m": views.scale},
        "splats": len(params["means"]),
        "ply_bytes": os.path.getsize(ply),
        "train_seconds": round(train_s, 1),
        "gpu_seconds": round(gpu_ms / 1000.0, 1),
        "gpu": torch.cuda.get_device_name(0),
        "peak_gpu_memory_gb": round(torch.cuda.max_memory_allocated() / 2 ** 30, 2),
        "torch": torch.__version__,
        "gsplat": __import__("gsplat").__version__,
        "space": "PSNR/SSIM after the scene's tonemapper and sRGB, against the linear frames; glow not modelled",
        "val": ev_val,
        "shots": dict(zip([views.frames[i]["kind"] for i in shots], ev_shot.get("per_view_psnr", []))),
        "train_subset": {"psnr": ev_train.get("psnr"), "ssim": ev_train.get("ssim")},
        "history": history,
    }
    with open(os.path.join(out, "metrics.json"), "w") as f:
        json.dump(metrics, f, indent=2)
    print("train_splats: %d splats, %.0f s (%.0f s GPU), val PSNR %.2f dB SSIM %.4f, shots %s -> %s" % (
        metrics["splats"], train_s, gpu_ms / 1000.0, ev_val.get("psnr", 0), ev_val.get("ssim", 0),
        metrics["shots"], ply))


if __name__ == "__main__":
    sys.exit(main())
