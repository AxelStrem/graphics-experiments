"""Writes shaders/<solid>_<family>.gdshader, one small wrapper for each pair, and
the same again as <solid>_<family>_mapped.gdshader, with every mapping to choose from, and as
<solid>_<family>_drift.gdshader, whose pattern also changes from ray to ray. For
a mesh with a baked field there is also mesh_<family>_vertex.gdshader, the cheap version that
moves the vertices of a finely cut mesh instead of marching.

    python Experiments/RayMarch/tools/gen_shaders.py

A wrapper only names its solid and its folds; the code is in the .gdshaderinc files.
"""
from pathlib import Path

SOLIDS = ["box", "sphere", "cone", "torus", "capsule", "prism", "mesh"]
FAMILIES = ["menger", "kaleido", "boxsphere"]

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
    for family in FAMILIES:
        write(f"{solid}_{family}", solid, family)
        write(f"{solid}_{family}_mapped", solid, family, "#define MAPPED\n")
        write(f"{solid}_{family}_drift", solid, family, "#define MAPPED\n#define DRIFT\n")
for family in FAMILIES:
    write(f"mesh_{family}_vertex", "mesh", family, "#define VERTEX_FOLD\n", "")
print(f"wrote {written} shaders to {out}")
