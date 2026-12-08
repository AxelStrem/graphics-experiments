"""The neural impostor's network variants, shared by train.py and tools/gen_net_shader.py.

A variant changes how the network reads its ray, what it computes with, or what else it
is given, for the look it makes rather than for fidelity (README, "Network variants").
Each entry overrides the defaults below; train.py --variant <name> trains it into
weights_variants/<name>/, and gen_net_shader.py --variant <name> writes the matching
variants/<name>/net_eval.gdshaderinc and its shader. The table is plain Python, so the
generator needs no PyTorch.

Keys:
    act        hidden activation: relu, silu, sine (SIREN: sin(w0 x) on the first layer,
               sin(x) after, w0 folded into the exported first layer), abs, tri (a
               triangle wave of period 2 between 0 and 1), quant (relu rounded down to
               steps of 1/4; trained with a straight-through gradient).
    encoding   how the ray (d, p) becomes inputs:
               ray        d, p, then sin/cos of 2^k pi p (k < freqs), of 2^k pi d (k < dir_freqs);
               twoplane   the ray's hits on the planes z = -1 and z = +1 of the object
                          frame, (u1, v1, u2, v2), each clamped to [-3, 3], and d.z; then
                          sin/cos of 2^k pi of the four hits (k < freqs). Rays parallel to
                          the planes stretch towards the clamp;
               spherical  d as (theta, phi) scaled to [-1, 1], p as (a, b) in a frame
                          turned by d about the y axis; then sin/cos of 2^k pi (a, b)
                          (k < freqs) and of 2^k pi (theta, phi) (k < dir_freqs). phi
                          jumps from 1 to -1 behind the object, a seam on purpose.
    freqs, dir_freqs, width, layers   as train.py's options.
    extra      1: one more input e, drawn uniformly in [-1, 1] in training, where the ray
               the net is given is the target's ray turned by e * EXTRA_TWIST about the
               object's y axis: the net learns the mesh turned by e. (An input that meant
               nothing was tried first: the net learned to zero its weights, and even
               e = 100 changed 1-2% of the output.) The shader feeds e from time (the mesh
               sways), a per-instance seed (each instance turned its own way) or the world
               position (bands of the mesh turned differently, a twist), times
               extra_gain; past 1 the net extrapolates.
    lr         learning rate.

Render-only variants (RENDER) reuse the base nets of weights/ and change only the shader:
    warp       every encoding frequency scaled by 1 + extra, extra = extra_gain * sin(t).
    rquant     the hidden activations rounded down to steps of quant_step at render time.
"""

DEFAULTS = {
    "act": "relu",
    "encoding": "ray",
    "freqs": 6,
    "dir_freqs": 2,
    "width": 64,
    "layers": 3,
    "extra": 0,
    "lr": 3e-3,
}

# SIREN's frequency on the first layer.
SINE_W0 = 30.0
# quant's step.
QUANT_STEP = 0.25
# The extra input's turn at e = 1, in radians.
EXTRA_TWIST = 0.5
# Hits on the planes are clamped to this.
TWOPLANE_CLAMP = 3.0

VARIANTS = {
    "silu": {"act": "silu"},
    "abs": {"act": "abs"},
    "tri": {"act": "tri"},
    "quant": {"act": "quant"},
    "sine": {"act": "sine", "freqs": 0, "dir_freqs": 0, "lr": 5e-4},
    "hifreq": {"freqs": 10},
    "lofreq": {"freqs": 1, "dir_freqs": 0},
    "viewfreq": {"dir_freqs": 6},
    "twoplane": {"encoding": "twoplane"},
    "spherical": {"encoding": "spherical"},
    "tiny": {"width": 16, "layers": 6},
    "extra": {"extra": 1},
}

# Shader-only variants of the base nets: name -> what the shader does differently.
RENDER = {
    "warp": {"render": "warp", "extra": 1},
    "rquant": {"render": "rquant"},
}


def config(name):
    """The full settings of a trained variant, or of the base net for "" / "base"."""
    c = dict(DEFAULTS)
    if name and name != "base":
        if name not in VARIANTS:
            raise KeyError("unknown variant %s; known: %s" % (name, ", ".join(sorted(VARIANTS))))
        c.update(VARIANTS[name])
    if c["encoding"] == "twoplane":
        # The four hits carry both position and direction.
        c["dir_freqs"] = 0
    return c


def raw_size(c):
    """Inputs before padding."""
    if c["encoding"] == "ray":
        n = 6 + 6 * c["freqs"] + 6 * c["dir_freqs"]
    elif c["encoding"] == "twoplane":
        n = 5 + 8 * c["freqs"]
    elif c["encoding"] == "spherical":
        n = 4 + 4 * c["freqs"] + 4 * c["dir_freqs"]
    else:
        raise ValueError("unknown encoding " + c["encoding"])
    return n + c["extra"]


def input_size(c):
    return (raw_size(c) + 3) // 4 * 4
