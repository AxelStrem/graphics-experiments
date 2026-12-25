"""Writes shaders/<solid>_<family>.gdshader, one small wrapper for each pair, and
the same again as <solid>_<family>_mapped.gdshader, with every mapping to choose from.

    python Experiments/RayMarch/tools/gen_shaders.py

A wrapper only names its solid and its folds; the code is in the .gdshaderinc files.
"""
from pathlib import Path

SOLIDS = ["box", "sphere", "cone", "torus", "capsule", "prism"]
FAMILIES = ["menger", "kaleido", "boxsphere"]

out = Path(__file__).resolve().parent.parent / "shaders"
out.mkdir(exist_ok=True)
for solid in SOLIDS:
    for family in FAMILIES:
        for mapped in (False, True):
            name = f"{solid}_{family}" + ("_mapped" if mapped else "")
            (out / f"{name}.gdshader").write_text(
                "// Written by tools/gen_shaders.py; see raymarch_body.gdshaderinc.\n"
                "shader_type spatial;\n"
                "render_mode depth_prepass_disabled, depth_behind;\n\n"
                f"#define SOLID_{solid.upper()}\n"
                f"#define FOLD_{family.upper()}\n"
                + ("#define MAPPED\n" if mapped else "") +
                '#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"\n',
                encoding="utf-8", newline="\n")
print(f"wrote {len(SOLIDS) * len(FAMILIES) * 2} shaders to {out}")
