"""The vertex/pixel split of the neural impostor, shared by train_vnet.py and
tools/gen_net_shader.py (README, "Vertex/pixel split").

The impostor's quad is drawn as an N x N grid of cells. A vertex network runs once per
grid vertex on that vertex's ray and gives K values; the GPU interpolates them across
each triangle of the grid, and a much smaller pixel network turns them, with a cheap
encoding of the pixel's own ray, into the usual 8 outputs. The table is plain Python, so
the generator needs no PyTorch.

A configuration is named by tokens joined with "_", each a letter and a number, the rest
keeping DEFAULTS:
    n   cells along each side of the grid (the QuadMesh is subdivided n - 1 times);
    k   values the vertex net hands the pixel net, a multiple of 4, at most 12 (three
        vec4 varyings);
    p   the pixel net's width;
    l   the pixel net's hidden layers;
    f   octaves of sin/cos of the pixel's own p it also sees (0: only d and p).
For example n16_k8 is the default, n8_k4_p32 a coarse grid with a wider pixel net.

The grid, as the shader lays it out: the quad spans [-m, m]^2 of the object frame's
(right, up), m = MARGIN (NeuralImpostor's quad_margin), where right = normalize(cross(up0,
d)) and up = cross(d, right), up0 = +y unless |d.y| >= 0.99, then +z: the frame
render_dataset.gd's cameras use, so a dataset view's pixels lie on the grid exactly. Each
cell is split along the diagonal from its (-right, -up) corner to its (+right, +up)
corner, as Godot's PlaneMesh orders its indices.

Only n does not change the shader: the generated code depends on k, p, l and f (and the
vertex net's fixed shape below), named by shader_name().
"""

DEFAULTS = {
    "n": 16,
    "k": 8,
    "p": 16,
    "l": 2,
    "f": 1,
}

# The vertex net: train.py's encoding and default frequencies, VERTEX_LAYERS hidden ReLU
# layers of VERTEX_WIDTH, then K linear outputs.
VERTEX_WIDTH = 64
VERTEX_LAYERS = 2
FREQS = 6
DIR_FREQS = 2
MARGIN = 1.02
MAX_K = 12
LR = 3e-3


def config(name):
    c = dict(DEFAULTS)
    for tok in name.split("_"):
        if not tok or tok[0] not in c or not tok[1:].isdigit():
            raise ValueError("bad vnet config token %r in %r" % (tok, name))
        c[tok[0]] = int(tok[1:])
    if c["k"] % 4 or not 4 <= c["k"] <= MAX_K:
        raise ValueError("k must be 4, 8 or 12")
    if c["p"] % 4 or c["p"] < 4 or c["l"] < 1 or c["n"] < 1 or c["f"] < 0:
        raise ValueError("bad vnet config " + name)
    c["name"] = canonical(c)
    return c


def canonical(c):
    return "n%d_k%d" % (c["n"], c["k"]) + "".join(
        "_%s%d" % (t, c[t]) for t in "plf" if c[t] != DEFAULTS[t])


def shader_name(c):
    """The folder vnet/<name>/ of the shader that draws a config: everything but n."""
    return "k%d_p%d_l%d_f%d" % (c["k"], c["p"], c["l"], c["f"])


def vertex_input_size():
    n = 6 + 6 * FREQS + 6 * DIR_FREQS
    return (n + 3) // 4 * 4


def pixel_input_size(c):
    n = c["k"] + 6 + 6 * c["f"]
    return (n + 3) // 4 * 4


def vertex_sizes(c):
    return [vertex_input_size()] + [VERTEX_WIDTH] * VERTEX_LAYERS + [c["k"]]


def pixel_sizes(c):
    return [pixel_input_size(c)] + [c["p"]] * c["l"] + [8]


def layout(sizes, base=0):
    """[(w_offset, b_offset)] in texels from `base`, as train.py's pack() lays them out;
    and the texel after the last."""
    out, at = [], base
    for a, b in zip(sizes[:-1], sizes[1:]):
        w = at
        at += a * b // 4
        bo = at
        at += (b + 3) // 4
        out.append((w, bo))
    return out, at


def full_layout(c, tex_width):
    """Both nets in one texture: the vertex net from texel 0, the pixel net from the start
    of the row after it ends. Returns (vertex layout, pixel layout, pixel base, texels)."""
    vl, end = layout(vertex_sizes(c))
    base = (end + tex_width - 1) // tex_width * tex_width
    pl, end = layout(pixel_sizes(c), base)
    return vl, pl, base, end
