"""Writes shaders/<solid>_<family>.gdshader, one small wrapper for each pair, and
the same again as <solid>_<family>_mapped.gdshader, with every mapping to choose from, and as
<solid>_<family>_drift.gdshader, whose pattern also changes from ray to ray. For
a mesh with a baked field there is also mesh_<family>_vertex.gdshader, the cheap version that
moves the vertices of a finely cut mesh instead of marching.

The sets that are not folds have fewer, only what is used: WALL_SETS on every solid, as above,
and free_<hull>_<set>.gdshader for each set standing free in a box or a sphere, with
free_<hull>_<set>_<family>.gdshader for one whose surface is carved by those folds, and
free_<hull>_<set>_warp.gdshader for one in space that is bent unevenly, _flow for one that an
attractor's flow bends, and _path for one with an attractor's path through it.

A tree has tree_<kind>.gdshader (raymarch_tree.gdshaderinc), and tree_<kind>_inside.gdshader for
the pass that a camera inside its box sees. So has each living thing, life_<kind>.gdshader
(raymarch_life.gdshaderinc), life_creature_<family>.gdshader has those folds in its skin,
and life_creature_fur.gdshader has hairs on it, as have life_creature_fur_arm.gdshader, which is long,
and life_creature_fur_flat.gdshader, a cushion. With a wrap (life_wrap.gdshaderinc) there are
life_<kind>_wrap.gdshader, and wrap_<kind>.gdshader (with a skin <kind>_<family>), which draws it.
capture_<kind>.gdshader, named alike, draws the picture that stands for it far away (life_capture.gdshaderinc).
Where one picture of a part can stand for all of them there are life_<kind>_granule.gdshader, and
first_<kind>_granule.gdshader, its first pass (life_first.gdshaderinc). Without fur or folds each has
life_<kind>_first.gdshader (and _wrap_first), which starts by a first pass, and first_<kind>.gdshader, which is that.

    python Experiments/RayMarch/tools/gen_shaders.py

A wrapper only names its solid and its folds; the code is in the .gdshaderinc files.
"""
from pathlib import Path

SOLIDS = ["box", "sphere", "cone", "torus", "capsule", "prism", "mesh"]
FAMILIES = ["menger", "kaleido", "boxsphere"]
WALL_SETS = ["bulb", "julia", "kleinian"]
FREE_HULLS = ["box", "sphere"]
FREE_SETS = ["bulb", "julia", "kleinian", "path", "seahorse", "uneven", "spiral", "chain"]
SKINNED = ["bulb", "julia", "path"]
WARPED = ["bulb", "julia", "seahorse", "uneven", "spiral", "chain"]
FLOWING = ["bulb", "julia"]
WITH_PATH = ["bulb", "julia"]
TREES = ["broad", "fir"]
LIVING = ["fern", "tendril", "vine", "buds", "rosette", "creature", "chain", "head"]
# Those with a wrap, which is drawn by a shader of its own.
WRAPPED = [("fern", ""), ("tendril", ""), ("buds", ""), ("creature", ""), ("chain", "")] + [("creature", family) for family in FAMILIES]
# What wears fur: a ball, a long body along an arm, a cushion.
FUR = {"fur": "", "fur_arm": "#define FUR_ARM\n", "fur_flat": "#define FUR_FLAT\n"}
# Those whose parts are all alike (granule_buds.gdshaderinc, granule_head.gdshaderinc).
GRANULES = ["buds", "head"]
# Those with an impostor.
PICTURED = WRAPPED + [("rosette", ""), ("vine", ""), ("head", "")] + [("creature", fur) for fur in FUR]

out = Path(__file__).resolve().parent.parent / "shaders"
out.mkdir(exist_ok=True)
written = 0


def write(name, solid, family, extra="", modes="depth_prepass_disabled, depth_behind"):
    global written
    (out / f"{name}.gdshader").write_text(
        "// Written by tools/gen_shaders.py; see raymarch_body.gdshaderinc.\n"
        "shader_type spatial;\n"
        + (f"render_mode {modes};\n" if modes else "") + "\n"
        f"#define SOLID_{solid.upper()}\n"
        f"#define FOLD_{family.upper()}\n"
        + extra +
        '#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"\n',
        encoding="utf-8", newline="\n")
    written += 1


for solid in SOLIDS:
    for family in FAMILIES + WALL_SETS:
        write(f"{solid}_{family}", solid, family)
        write(f"{solid}_{family}_mapped", solid, family, "#define MAPPED\n")
        write(f"{solid}_{family}_drift", solid, family, "#define MAPPED\n#define DRIFT\n")
for family in FAMILIES:
    write(f"mesh_{family}_vertex", "mesh", family, "#define VERTEX_FOLD\n", "")
for hull in FREE_HULLS:
    for name in FREE_SETS:
        write(f"free_{hull}_{name}", hull, name, "#define FREE\n")
    for name in SKINNED:
        for family in FAMILIES:
            write(f"free_{hull}_{name}_{family}", hull, name, f"#define FREE\n#define SKIN\n#define SKIN_{family.upper()}\n")
    for name in WARPED:
        write(f"free_{hull}_{name}_warp", hull, name, "#define FREE\n#define WARP\n")
    for name in FLOWING:
        write(f"free_{hull}_{name}_flow", hull, name, "#define FREE\n#define WARP\n#define FLOW\n")
    for name in WITH_PATH:
        write(f"free_{hull}_{name}_path", hull, name, "#define FREE\n#define WITH_PATH\n")
for kind in TREES:
    for inside in (False, True):
        # The inside pass draws the box's back faces, and what it finds is nearer than they are.
        modes = "depth_prepass_disabled, " + ("cull_front, shadows_disabled" if inside else "depth_behind")
        (out / f"tree_{kind}{'_inside' if inside else ''}.gdshader").write_text(
            "// Written by tools/gen_shaders.py; see raymarch_tree.gdshaderinc.\n"
            f"shader_type spatial;\nrender_mode {modes};\n\n#define TREE_{kind.upper()}\n"
            + ("#define INSIDE\n" if inside else "") +
            '#include "res://Experiments/RayMarch/raymarch_tree.gdshaderinc"\n',
            encoding="utf-8", newline="\n")
        written += 1
for kind, skin, wrap, first in ([(kind, "", False, False) for kind in LIVING] + [("creature", family, False, False) for family in FAMILIES + list(FUR)]
                                + [(kind, skin, True, False) for kind, skin in WRAPPED]
                                + [(kind, "", wrap, True) for kind in LIVING for wrap in (False, True) if not wrap or (kind, "") in WRAPPED]):
    for inside in (False, True):
        modes = "depth_prepass_disabled, " + ("cull_front, shadows_disabled" if inside else "depth_behind")
        (out / f"life_{kind}{'_' + skin if skin else ''}{'_wrap' if wrap else ''}{'_first' if first else ''}{'_inside' if inside else ''}.gdshader").write_text(
            "// Written by tools/gen_shaders.py; see raymarch_life.gdshaderinc.\n"
            f"shader_type spatial;\nrender_mode {modes};\n\n#define LIFE_{'FUR' if skin in FUR else kind.upper()}\n"
            + (FUR[skin] if skin in FUR else f"#define SKIN_{skin.upper()}\n" if skin else "")
            + ("#define WRAP\n" if wrap else "")
            + ("#define FIRST_PASS\n" if first else "")
            + ("#define INSIDE\n" if inside else "") +
            '#include "res://Experiments/RayMarch/raymarch_life.gdshaderinc"\n',
            encoding="utf-8", newline="\n")
        written += 1
for what, kind, skin in [("wrap", *of) for of in WRAPPED] + [("capture", *of) for of in PICTURED]:
    (out / f"{what}_{kind}{'_' + skin if skin else ''}.gdshader").write_text(
        f"// Written by tools/gen_shaders.py; see life_{what}.gdshaderinc.\n"
        f"shader_type canvas_item;\n\n#define LIFE_{'FUR' if skin in FUR else kind.upper()}\n"
        + (FUR[skin] if skin in FUR else f"#define SKIN_{skin.upper()}\n" if skin else "") +
        f'#include "res://Experiments/RayMarch/life_{what}.gdshaderinc"\n',
        encoding="utf-8", newline="\n")
    written += 1
for kind in LIVING:
    (out / f"first_{kind}.gdshader").write_text(
        "// Written by tools/gen_shaders.py; see life_first.gdshaderinc.\n"
        f"shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n\n#define LIFE_{kind.upper()}\n"
        '#include "res://Experiments/RayMarch/life_first.gdshaderinc"\n',
        encoding="utf-8", newline="\n")
    written += 1
for kind in GRANULES:
    for inside in (False, True):
        modes = "depth_prepass_disabled, " + ("cull_front, shadows_disabled" if inside else "depth_behind")
        (out / f"life_{kind}_granule{'_inside' if inside else ''}.gdshader").write_text(
            "// Written by tools/gen_shaders.py; see raymarch_life.gdshaderinc.\n"
            f"shader_type spatial;\nrender_mode {modes};\n\n#define LIFE_{kind.upper()}\n#define GRANULE\n"
            + ("#define INSIDE\n" if inside else "") +
            '#include "res://Experiments/RayMarch/raymarch_life.gdshaderinc"\n',
            encoding="utf-8", newline="\n")
        written += 1
    (out / f"first_{kind}_granule.gdshader").write_text(
        "// Written by tools/gen_shaders.py; see life_first.gdshaderinc.\n"
        f"shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n\n#define LIFE_{kind.upper()}\n#define GRANULE\n"
        '#include "res://Experiments/RayMarch/life_first.gdshaderinc"\n',
        encoding="utf-8", newline="\n")
    written += 1
print(f"wrote {written} shaders to {out}")
