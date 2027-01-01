"""Copies FractalObject and all it needs into another Godot project, as an addon.

    python Experiments/RayMarch/tools/export_addon.py <project> [--stock]

It writes <project>/addons/fractal_object/, with every path pointed there: the node, the
shaders, the presets, the baker of fields, a README and an example scene. Files of an earlier
export are overwritten; others, such as fields baked there, are left alone.

--stock leaves out the two render modes that only our fork of Godot has, which stock Godot
would not compile. Without them each pixel is marched twice, once for the depth prepass.
"""
import argparse
import re
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent
OURS = "res://Experiments/RayMarch/"
THEIRS = "res://addons/fractal_object/"
# The lines that name them, and what is left of each for stock Godot.
FORK_MODES = {
    "render_mode depth_prepass_disabled, depth_behind;\n": "",
    "render_mode depth_prepass_disabled, cull_front, shadows_disabled;\n": "render_mode cull_front, shadows_disabled;\n",
}
FILES = [
    "fractal_object.gd", "raymarch_solid.gd", "raymarch_preset.gd", "raymarch_field.gd",
    "raymarch_body.gdshaderinc", "raymarch_look.gdshaderinc", "sdf_solids.gdshaderinc",
    "sdf_mappings.gdshaderinc", "sdf_folds.gdshaderinc", "sdf_drift.gdshaderinc",
    "sdf_sets.gdshaderinc", "sdf_free.gdshaderinc",
    "raymarch_tree_preset.gd", "raymarch_tree.gdshaderinc", "sdf_tree.gdshaderinc", "sdf_detail.gdshaderinc",
    "raymarch_life_preset.gd", "raymarch_life.gdshaderinc", "sdf_life.gdshaderinc",
    "life_pose.gdshaderinc", "life_wrap.gdshaderinc", "raymarch_wrap.gd", "raymarch_first.gd", "raymarch_first_atlas.gd",
    "raymarch_granule.gd", "raymarch_shadow.gd", "granule_buds.gdshaderinc", "granule_buds_draw.gdshader", "granule_head.gdshaderinc", "granule_head_draw.gdshader", "granule_first.gdshaderinc", "life_first.gdshaderinc",
    "life_surface.gdshaderinc", "life_relief.gdshaderinc", "impostor_view.gdshaderinc", "life_capture.gdshaderinc", "life_impostor.gdshaderinc", "life_impostor.gdshader", "life_impostor_fur.gdshader", "raymarch_impostors.gd", "auto_resolution.gd",
    "raymarch_fur.gdshaderinc", "fur_gather.gdshaderinc", "fur_light.gdshaderinc", "sdf_fur.gdshaderinc", "sdf_chain.gdshaderinc", "sdf_head.gdshaderinc",
    "tools/bake_fields.gd", "tools/bake_field.glsl",
    "tools/bake_trees.gd", "tools/bake_tree.gdshaderinc", "tools/bake_tree_broad.gdshader", "tools/bake_tree_fir.gdshader",
]
BUILDS = {
    False: "This copy is for the fork's `local-development` build: its shaders use two render modes that\n"
           "stock Godot does not have. Export with `--stock` for that.",
    True: "This copy is for stock Godot, 4.5 or later as far as the engine's history tells. It was made\n"
          "without the fork's two render modes, so it marches each pixel twice.",
}


def once(pattern, by, text):
    text, n = re.subn(pattern, by, text, flags=re.S | re.M)
    if n != 1:
        sys.exit(f"export_addon: expected one match of {pattern!r}, found {n}")
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("project", type=Path)
    parser.add_argument("--stock", action="store_true")
    args = parser.parse_args()
    if not (args.project / "project.godot").is_file():
        sys.exit(f"export_addon: no project.godot in {args.project}")
    if args.project.resolve() in SOURCE.parents:
        sys.exit("export_addon: this is the project it comes from")

    files = [SOURCE / f for f in FILES]
    files += sorted(f for f in (SOURCE / "shaders").glob("*.gdshader") if not f.stem.endswith("_vertex"))
    files += sorted((SOURCE / "presets").glob("*.tres"))
    # The presets of a path need its field, and those of a tree theirs. The textures are binary,
    # and name no paths.
    files += sorted((SOURCE / "fields").glob("path_*.tres"))
    textures = sorted(f for kind in ("path", "tree") for f in (SOURCE / "fields").glob(kind + "_*.res"))
    textures += sorted((SOURCE / "reliefs").glob("*.res"))
    files += sorted(f for f in (SOURCE / "example").iterdir() if f.suffix in (".gd", ".tscn"))
    # A script's or shader's uid goes with it.
    files += [u for u in (f.with_name(f.name + ".uid") for f in files) if u.is_file()]

    texts = {}
    for f in files:
        name = f.relative_to(SOURCE).as_posix()
        text = f.read_text(encoding="utf-8")
        if name == "tools/bake_fields.gd":
            # Its table is of this project's models.
            text = once(r'^const SCENE := "[^"]*"$', 'const SCENE := ""', text)
            text = once(r"^const MESHES := \{.*?^\}$", "const MESHES := {}", text)
        if args.stock and f.suffix == ".gdshader" and "shader_type spatial" in text:
            modes = [line for line in FORK_MODES if line in text]
            if len(modes) != 1:
                sys.exit(f"export_addon: {name} does not have the render modes to leave out")
            text = text.replace(modes[0], FORK_MODES[modes[0]])
        texts[name] = text.replace(OURS, THEIRS)
    texts["README.md"] = (SOURCE / "addon_README.md").read_text(encoding="utf-8").replace("{{BUILD}}", BUILDS[args.stock])

    # Whatever it names of the project has to be in the addon.
    missing = {(name, path) for name, text in texts.items() if name != "README.md"
               for path in re.findall(r'"(res://[^"%]+\.\w+)"', text) if path.removeprefix(THEIRS) not in texts
               and path.removeprefix(THEIRS) not in {t.relative_to(SOURCE).as_posix() for t in textures}}
    if missing:
        sys.exit("export_addon: not exported, but used: " + ", ".join(f"{p} by {n}" for n, p in sorted(missing)))

    out = args.project / "addons/fractal_object"
    for name, text in texts.items():
        file = out / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8", newline="\n")
    for t in textures:
        file = out / t.relative_to(SOURCE)
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(t.read_bytes())
    print(f"export_addon: wrote {len(texts) + len(textures)} files to {out}" + (", for stock Godot" if args.stock else ""))


if __name__ == "__main__":
    main()
