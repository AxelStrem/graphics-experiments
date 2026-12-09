"""Writes the neural impostor's network evaluation as straight-line shader code.

    python gen_net_shader.py [--width 64] [--layers 3] [--freqs 6] [--dir-freqs 2]
                             [--source texture|uniform] [--row-base] [--out <file>]
                             [--outputs 8] [--func eval_net] [--sampler weights]

The output, net_eval.gdshaderinc beside neural_impostor.gdshader by default, declares
the weights uniform and `void eval_net(vec3 d, vec3 p, out vec4 o0, out vec4 o1)`, the
network of train.py (its header gives the encoding and the weight layout) with every loop
unrolled, so every activation is a register and every weight is read at a constant
place. Its NET_ARCH line records the architecture; neural_impostor.gd checks each
net.json against it.

--source texture (the default) reads the weights from train.py's RGBA float texture with
texelFetch; --source uniform from a vec4 array in the material's uniform buffer. On the
RTX 3090 under D3D12 the texture was the faster of the two: 13 PropShowcase impostors
took 22-87 ms of GPU time, against 40-150 ms from the uniform buffer (with or without
unrolling) and 20-137 ms from the texture in loops. NeuralImpostor passes a texture, so
--source uniform needs neural_impostor.gd changed to match.

--row-base gives the function one more argument, `int row_base`, which every texelFetch
adds to its row: for a texture holding several networks of the same architecture, each
starting on a new row, as Experiments/NeuralSplat/train/train_splats.py packs one per
splat node. It needs --source texture. Without it the output is as before.

--outputs, --func and --sampler generate another network beside the first in the same
shader: Experiments/NeuralSplat's early-out nets (train/train_earlyout.py) have 4 outputs,
and are evaluated by `eval_early(vec3 d, vec3 p, int row_base, out vec4 o0)` from their
own texture, `early_weights`. With the same encoding as the first network, its sines and
cosines are the same expressions, which the shader compiler computes once. The defaults
give the output as before.

--variant <name> writes a network variant of train/variants.py instead (README, "Network
variants"): its activation, encoding and extra input, to variants/<name>/net_eval.gdshaderinc,
and beside it variants/<name>/neural_impostor.gdshader, which includes it and the shared
body. A variant with an extra input (and the render-only warp) also defines NET_EXTRA and
the uniforms that feed it, and its eval_net takes `float extra`. The architecture options
are then the variant's. --all-variants writes every variant of the table.

--vnet <config> writes the vertex/pixel split of train/vnet.py instead (README,
"Vertex/pixel split") for a configuration such as n16_k8: vnet/<shader>/net_eval.gdshaderinc,
<shader> being vnet.shader_name() (the grid's size n does not change the code), and beside
it vnet/<shader>/neural_impostor.gdshader. It defines NET_VNET, and declares
`eval_vnet(vec3 d, vec3 p, out vec4 f0, out vec4 f1, out vec4 f2)`, the vertex net, whose
K outputs fill f0..f2 in order (the rest zero), and `eval_pnet(vec4 f0, vec4 f1, vec4 f2,
vec3 d, vec3 p, out vec4 o0, out vec4 o1)`, the pixel net on the interpolated values and
the pixel's own ray. Both read the one `weights` texture of train/train_vnet.py, the pixel
net from its pixel_base. Its NET_ARCH line lists both layouts, which NeuralImpostor checks
against net.json. A config with offsets (o1) also defines NET_VNET_OFFSET, its NET_ARCH
line says o=1 and offset_max, and eval_vnet takes a last `out vec2 off`: the vertex's
offset in quad half-sizes, OFFSET_MAX * tanh of the vertex net's last two outputs.

Without --variant or --vnet, only ReLU, as train.py's default, and the output is as before.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(EXPERIMENT, "train"))
import variants  # noqa: E402
import vnet  # noqa: E402

TEX_WIDTH = 256
PI = 3.141592653589793

# A hidden layer's activation of the vec4 {a}, which is then set to it.
ACT_GLSL = {
    "silu": "{a} / (1.0 + exp(-{a}))",
    "abs": "abs({a})",
    "tri": "2.0 * abs(0.5 * {a} - floor(0.5 * {a} + 0.5))",
    "quant": "floor(max({a}, vec4(0.0)) * %.9f) * %.9f" % (1.0 / variants.QUANT_STEP, variants.QUANT_STEP),
    "sine": "sin({a})",
    # rquant: the base net's relu, rounded down to steps at render time only.
    "rquant": "floor(max({a}, vec4(0.0)) / quant_step) * quant_step",
}


def input_size(freqs, dir_freqs):
    n = 6 + 6 * freqs + 6 * dir_freqs
    return (n + 3) // 4 * 4


def layout(sizes):
    """[(w_offset, b_offset)] in texels, as train.py's pack() lays them out."""
    out, at = [], 0
    for a, b in zip(sizes[:-1], sizes[1:]):
        w = at
        at += a * b // 4
        bo = at
        at += (b + 3) // 4
        out.append((w, bo))
    return out, at


def generate(width, layers, freqs, dir_freqs, source="texture", row_base=False, outputs=8,
             func="eval_net", sampler="weights", variant=""):
    assert outputs % 4 == 0
    cfg = variant_config(variant) if variant else None
    if cfg:
        width, layers, freqs, dir_freqs = cfg["width"], cfg["layers"], cfg["freqs"], cfg["dir_freqs"]
        assert source == "texture" and not row_base and outputs == 8
    n_in = variants.input_size(cfg) if cfg else input_size(freqs, dir_freqs)
    sizes = [n_in] + [width] * layers + [outputs]
    lay, texels = layout(sizes)
    texels = (texels + 15) // 16 * 16
    L = []
    w = L.append
    w("// Generated by tools/gen_net_shader.py - do not edit; run it again instead.")
    extra = "" if (outputs, func, sampler) == (8, "eval_net", "weights") else         " outputs=%d func=%s sampler=%s" % (outputs, func, sampler)
    if cfg:
        extra = " variant=%s encoding=%s extra=%d" % (variant, cfg["encoding"], cfg["extra"])
        if cfg.get("render"):
            extra += " render=%s" % cfg["render"]
    w("// NET_ARCH width=%d layers=%d freqs=%d dir_freqs=%d activation=%s input_size=%d texels=%d source=%s%s%s"
      % (width, layers, freqs, dir_freqs, cfg["act"] if cfg else "relu", n_in, texels, source,
         " row_base=1" if row_base else "", extra))
    w("// Layer offsets (weights, biases) in texels: %s" % ", ".join("(%d, %d)" % t for t in lay))
    w("")
    if source == "texture":
        # train.py's texels, TEX_WIDTH a row, fetched at constant coordinates.
        w("uniform sampler2D %s : filter_nearest, repeat_disable;" % sampler)
    else:
        w("uniform vec4 %s[%d];" % (sampler, texels))
    w("")
    has_extra = bool(cfg and cfg["extra"])
    if has_extra:
        w("// The extra input (train/variants.py). neural_impostor_body.gdshaderinc computes it")
        w("// from extra_source - 0 time, 1 the instance's extra_seed, 2 the world position -")
        w("// as a value in [-1, 1], and passes it to eval_net times extra_gain.")
        w("#define NET_EXTRA")
        w("uniform int extra_source = 0;")
        w("uniform float extra_gain = %s;" % ("0.3" if cfg.get("render") == "warp" else "2.0"))
        w("// Radians a second of the time source, and bands a unit of the world source.")
        w("uniform float extra_speed = 0.7;")
        w("uniform float extra_freq = 3.0;")
        w("instance uniform float extra_seed = 0.0;")
        w("")
    if cfg and cfg.get("render") == "rquant":
        w("// The step the hidden activations are rounded down to.")
        w("uniform float quant_step = 0.5;")
        w("")

    def wt(t):
        if source == "texture":
            if row_base:
                return "texelFetch(%s, ivec2(%d, %d + row_base), 0)" % (sampler, t % TEX_WIDTH, t // TEX_WIDTH)
            return "texelFetch(%s, ivec2(%d, %d), 0)" % (sampler, t % TEX_WIDTH, t // TEX_WIDTH)
        return "%s[%d]" % (sampler, t)

    outs = ", ".join("out vec4 o%d" % g for g in range(outputs // 4))
    if row_base:
        w("void %s(vec3 d, vec3 p, int row_base, %s) {" % (func, outs))
    elif has_extra:
        w("void %s(vec3 d, vec3 p, float extra, %s) {" % (func, outs))
    else:
        w("void %s(vec3 d, vec3 p, %s) {" % (func, outs))
    feats = encoding(w, cfg, freqs, dir_freqs)
    feats += ["0.0"] * (n_in - len(feats))
    for k in range(n_in // 4):
        w("\tvec4 a0_%d = vec4(%s);" % (k, ", ".join(feats[4 * k:4 * k + 4])))

    for l in range(len(sizes) - 1):
        n_i4 = sizes[l] // 4
        n_o = sizes[l + 1]
        w_off, b_off = lay[l]
        last = l == len(sizes) - 2
        w("\t// layer %d: %d -> %d" % (l, sizes[l], n_o))
        for g in range((n_o + 3) // 4):
            comps = []
            for c in range(4):
                o = 4 * g + c
                row = w_off + o * n_i4
                comps.append(" + ".join("dot(%s, a%d_%d)" % (wt(row + k), l, k) for k in range(n_i4)))
            expr = "%s + vec4(\n\t\t\t%s)" % (wt(b_off + g), ",\n\t\t\t".join(comps))
            if last:
                w("\to%d = %s;" % (g, expr))
            elif not cfg or cfg["act"] == "relu" and cfg.get("render") != "rquant":
                w("\tvec4 a%d_%d = max(%s, vec4(0.0));" % (l + 1, g, expr))
            else:
                act = ACT_GLSL[cfg.get("render") or cfg["act"]]
                w("\tvec4 a%d_%d = %s;" % (l + 1, g, expr))
                w("\ta%d_%d = %s;" % (l + 1, g, act.replace("{a}", "a%d_%d" % (l + 1, g))))
    w("}")
    return "\n".join(L) + "\n"


def variant_config(name):
    """A trained variant's settings, or a render-only one's on top of the base net's."""
    if name in variants.RENDER:
        c = dict(variants.DEFAULTS)
        c.update(variants.RENDER[name])
        return c
    return variants.config(name)


def encoding(w, cfg, freqs, dir_freqs):
    """Writes the input encoding's temporaries; returns the input features in order."""
    def sincos(name, arg, n, comps, scale=""):
        out = []
        for k in range(n):
            f = "%.9f%s" % ((2.0 ** k) * PI, scale)
            w("\t%s s%s%d = sin(%s * %s);" % (vec(comps), name, k, f, arg))
            w("\t%s c%s%d = cos(%s * %s);" % (vec(comps), name, k, f, arg))
            out += ["s%s%d.%s" % (name, k, c) for c in comps] + ["c%s%d.%s" % (name, k, c) for c in comps]
        return out

    def vec(comps):
        return "vec%d" % len(comps)

    kind = cfg["encoding"] if cfg else "ray"
    if kind == "ray":
        # d, p, then sin/cos of 2^k pi p, then of 2^k pi d. warp scales every frequency.
        scale = " * (1.0 + extra)" if cfg and cfg.get("render") == "warp" else ""
        feats = ["d.x", "d.y", "d.z", "p.x", "p.y", "p.z"]
        feats += sincos("p", "p", freqs, "xyz", scale)
        feats += sincos("d", "d", dir_freqs, "xyz", scale)
    elif kind == "twoplane":
        # The ray's hits on the planes z = -1 and z = +1, clamped, then d.z.
        w("\tfloat dzs = d.z >= 0.0 ? max(d.z, 0.05) : min(d.z, -0.05);")
        w("\tvec4 h = clamp(vec4(p.xy + ((-1.0 - p.z) / dzs) * d.xy, p.xy + ((1.0 - p.z) / dzs) * d.xy), "
          "vec4(%.1f), vec4(%.1f));" % (-variants.TWOPLANE_CLAMP, variants.TWOPLANE_CLAMP))
        feats = ["h.x", "h.y", "h.z", "h.w", "d.z"]
        feats += sincos("h", "h", freqs, "xyzw")
    elif kind == "spherical":
        # d as (theta, phi) in [-1, 1]; p in the frame cross(y, d), cross(d, that).
        w("\tvec2 tp = vec2(acos(clamp(d.y, -1.0, 1.0)) * %.9f - 1.0, atan(d.z, d.x) * %.9f);" % (2.0 / PI, 1.0 / PI))
        w("\tvec3 rt = vec3(d.z, 0.0, -d.x);")
        w("\trt /= max(length(rt), 1e-4);")
        w("\tvec2 ab = vec2(dot(p, rt), dot(p, cross(d, rt)));")
        feats = ["tp.x", "tp.y", "ab.x", "ab.y"]
        feats += sincos("ab", "ab", freqs, "xy")
        feats += sincos("tp", "tp", dir_freqs, "xy")
    else:
        raise ValueError("unknown encoding " + kind)
    if cfg and cfg["extra"] and not cfg.get("render"):
        feats.append("extra")
    return feats


SHADER = """// The neural impostor for the %s network variant (train/variants.py, README "Network
// variants"): neural_impostor.gdshader with the variant's network evaluation, which
// tools/gen_net_shader.py --variant %s writes beside this file. Generated by the same run.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/variants/%s/net_eval.gdshaderinc"
#include "res://Experiments/NeuralImpostor/neural_impostor_body.gdshaderinc"
"""


def write_variant(name):
    folder = os.path.join(EXPERIMENT, "variants", name)
    os.makedirs(folder, exist_ok=True)
    for fname, text in [("net_eval.gdshaderinc", generate(0, 0, 0, 0, variant=name)),
                        ("neural_impostor.gdshader", SHADER % (name, name, name))]:
        with open(os.path.join(folder, fname), "w", newline="\n") as f:
            f.write(text)
    print("wrote " + folder)


def emit_mlp(w, sizes, lay, inputs, outs, act_prefix):
    """Writes a ReLU MLP's layers as straight-line code: `inputs`, its first layer's vec4
    expressions, fixed texels per `lay` (absolute), the last layer into the `outs` names."""
    def wt(t):
        return "texelFetch(weights, ivec2(%d, %d), 0)" % (t % TEX_WIDTH, t // TEX_WIDTH)

    names = list(inputs)
    for l in range(len(sizes) - 1):
        n_o = sizes[l + 1]
        w_off, b_off = lay[l]
        last = l == len(sizes) - 2
        n_i4 = sizes[l] // 4
        w("\t// layer %d: %d -> %d" % (l, sizes[l], n_o))
        nxt = []
        for g in range((n_o + 3) // 4):
            comps = []
            for c in range(4):
                row = w_off + (4 * g + c) * n_i4
                comps.append(" + ".join("dot(%s, %s)" % (wt(row + k), names[k]) for k in range(n_i4)))
            expr = "%s + vec4(\n\t\t\t%s)" % (wt(b_off + g), ",\n\t\t\t".join(comps))
            if last:
                w("\t%s = %s;" % (outs[g], expr))
            else:
                name = "%s%d_%d" % (act_prefix, l + 1, g)
                w("\tvec4 %s = max(%s, vec4(0.0));" % (name, expr))
                nxt.append(name)
        names = nxt


def generate_vnet(c):
    vsz, psz = vnet.vertex_sizes(c), vnet.pixel_sizes(c)
    vl, pl, base, end = vnet.full_layout(c, TEX_WIDTH)
    L = []
    w = L.append
    w("// Generated by tools/gen_net_shader.py --vnet - do not edit; run it again instead.")
    w("// NET_ARCH vnet=%s k=%d p=%d l=%d f=%d vertex_width=%d vertex_layers=%d freqs=%d dir_freqs=%d "
      "pixel_base=%d texels=%d vlayout=%s playout=%s" % (
          vnet.shader_name(c), c["k"], c["p"], c["l"], c["f"], vnet.VERTEX_WIDTH, vnet.VERTEX_LAYERS,
          vnet.FREQS, vnet.DIR_FREQS, base, end,
          ";".join("%d,%d" % t for t in vl), ";".join("%d,%d" % t for t in pl))
      + (" o=1 offset_max=%s" % repr(vnet.OFFSET_MAX) if c["o"] else ""))
    w("// Vertex net %s, pixel net %s (train/vnet.py)." % (vsz, psz))
    w("")
    w("#define NET_VNET")
    if c["o"]:
        w("#define NET_VNET_OFFSET")
    w("uniform sampler2D weights : filter_nearest, repeat_disable;")
    w("")
    if c["o"]:
        w("// The vertex net on a grid vertex's ray: its %d values in f0..f2, the rest zero, and" % c["k"])
        w("// the vertex's offset in quad half-sizes in off.")
        w("void eval_vnet(vec3 d, vec3 p, out vec4 f0, out vec4 f1, out vec4 f2, out vec2 off) {")
    else:
        w("// The vertex net on a grid vertex's ray: its %d outputs in f0..f2, the rest zero." % c["k"])
        w("void eval_vnet(vec3 d, vec3 p, out vec4 f0, out vec4 f1, out vec4 f2) {")
    feats = encoding(w, None, vnet.FREQS, vnet.DIR_FREQS)
    feats += ["0.0"] * (vsz[0] - len(feats))
    for k in range(vsz[0] // 4):
        w("\tvec4 a0_%d = vec4(%s);" % (k, ", ".join(feats[4 * k:4 * k + 4])))
    groups = c["k"] // 4
    outs = ["f%d" % g for g in range(groups)]
    if c["o"]:
        # The offset's two outputs start the vec4 after the K values; its zw are unused.
        w("\tvec4 raw_off;")
        outs.append("raw_off")
    emit_mlp(w, vsz, vl, ["a0_%d" % k for k in range(vsz[0] // 4)], outs, "a")
    for g in range(groups, 3):
        w("\tf%d = vec4(0.0);" % g)
    if c["o"]:
        w("\toff = %r * tanh(raw_off.xy);" % float(vnet.OFFSET_MAX))
    w("}")
    w("")
    w("// The pixel net on the interpolated vertex outputs and the pixel's own ray.")
    w("void eval_pnet(vec4 f0, vec4 f1, vec4 f2, vec3 d, vec3 p, out vec4 o0, out vec4 o1) {")
    pf = []
    for g in range(groups):
        pf += ["f%d.%s" % (g, ch) for ch in "xyzw"]
    pf += ["d.x", "d.y", "d.z", "p.x", "p.y", "p.z"]
    for j in range(c["f"]):
        fr = "%.9f" % ((2.0 ** j) * PI)
        w("\tvec3 sq%d = sin(%s * p);" % (j, fr))
        w("\tvec3 cq%d = cos(%s * p);" % (j, fr))
        pf += ["sq%d.%s" % (j, ch) for ch in "xyz"] + ["cq%d.%s" % (j, ch) for ch in "xyz"]
    pf += ["0.0"] * (psz[0] - len(pf))
    for k in range(psz[0] // 4):
        w("\tvec4 b0_%d = vec4(%s);" % (k, ", ".join(pf[4 * k:4 * k + 4])))
    emit_mlp(w, psz, pl, ["b0_%d" % k for k in range(psz[0] // 4)], ["o0", "o1"], "b")
    w("}")
    return "\n".join(L) + "\n"


VNET_SHADER = """// The neural impostor's vertex/pixel split, configuration %s (train/vnet.py, README
// "Vertex/pixel split"): the vertex net runs per vertex of the subdivided quad, and the
// pixel net on its interpolated outputs. tools/gen_net_shader.py --vnet writes this file
// and the net_eval beside it.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/vnet/%s/net_eval.gdshaderinc"
#include "res://Experiments/NeuralImpostor/neural_impostor_body.gdshaderinc"
"""


def write_vnet(config_name):
    c = vnet.config(config_name)
    name = vnet.shader_name(c)
    folder = os.path.join(EXPERIMENT, "vnet", name)
    os.makedirs(folder, exist_ok=True)
    for fname, text in [("net_eval.gdshaderinc", generate_vnet(c)),
                        ("neural_impostor.gdshader", VNET_SHADER % (name, name))]:
        with open(os.path.join(folder, fname), "w", newline="\n") as f:
            f.write(text)
    print("wrote " + folder)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--width", type=int, default=64)
    ap.add_argument("--layers", type=int, default=3)
    ap.add_argument("--freqs", type=int, default=6)
    ap.add_argument("--dir-freqs", type=int, default=2)
    ap.add_argument("--source", choices=["texture", "uniform"], default="texture")
    ap.add_argument("--row-base", action="store_true", help="add an int row_base argument to every texelFetch's row")
    ap.add_argument("--out", default=os.path.join(os.path.dirname(HERE), "net_eval.gdshaderinc"))
    ap.add_argument("--outputs", type=int, default=8, help="network outputs, a multiple of 4")
    ap.add_argument("--func", default="eval_net", help="the generated function's name")
    ap.add_argument("--sampler", default="weights", help="the weights uniform's name")
    ap.add_argument("--variant", default="", help="a network variant of train/variants.py, written to variants/<name>/")
    ap.add_argument("--all-variants", action="store_true", help="write every variant of train/variants.py")
    ap.add_argument("--vnet", default="", help="vertex/pixel split configurations of train/vnet.py, comma-separated, written to vnet/<shader>/")
    a = ap.parse_args()
    if a.vnet:
        for name in a.vnet.split(","):
            write_vnet(name)
        return
    if a.all_variants or a.variant:
        for name in (sorted(variants.VARIANTS) + sorted(variants.RENDER)) if a.all_variants else [a.variant]:
            write_variant(name)
        return
    assert a.width % 4 == 0
    assert not (a.row_base and a.source != "texture"), "--row-base needs --source texture"
    with open(a.out, "w", newline="\n") as f:
        f.write(generate(a.width, a.layers, a.freqs, a.dir_freqs, a.source, a.row_base, a.outputs, a.func, a.sampler))
    print("wrote " + a.out)


if __name__ == "__main__":
    main()
