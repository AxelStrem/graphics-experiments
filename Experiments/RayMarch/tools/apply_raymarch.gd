extends SceneTree
## Copies baseline scenes and gives every primitive mesh a ray marched fractal material.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- [--only A,B] [--out <root>] [--theme <name>] [--preset <name>] [--plain-ground] [--force]
##
## Each scene (default Blockout, the one made of primitives) is copied with
## Tools/copy_scene.gd into <root>/<Name>/ (default res://Scenes/Experiments/RayMarch). In
## the copy, each MeshInstance3D whose mesh RayMarchSolid has a solid for gets a
## ShaderMaterial as its material_override, saved in the scene. The meshes stay, so the
## walker's colliders do too; meshes of other kinds are left alone and listed.
##
## The models of PROPS are carved too, by the fields that tools/bake_fields.gd baked of them,
## with a material for each surface but decals:
##   -- --only PropShowcase --out res://Scenes/Experiments/RayMarchMesh
##
## A theme (THEMES) gives each solid its preset, by its shape and size. Any but the default,
## stone, goes to <root><Theme>/<Name>/. --preset puts one preset on all but the ground.
## --plain-ground leaves flat slabs wider than 100 m as they are.

const CopyScene := preload("res://Tools/copy_scene.gd")
const BASELINE := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Scenes/Experiments/RayMarch"
const PRESETS := "res://Experiments/RayMarch/presets"
const GROUND_SIZE := 100.0
## Each theme's preset for every kind_of() mesh. The buildings take turns, by their height.
const THEMES := {
	"stone": {
		"ground": "paving", "building": ["menger", "kaleido", "mandelbox"], "slab": "menger",
		"column": "kaleido_twist", "trunk": "kaleido_rock", "cone": "mandelbox_coral",
		"sphere": "mandelbox", "torus": "mandelbox", "capsule": "mandelbox_coral", "prism": "menger",
	},
	"kaleidoscope": {
		"ground": "paving", "building": ["rosette", "pinwheel", "reef"], "slab": "pinwheel",
		"column": "pinwheel", "trunk": "kaleido_rock", "cone": "rosette",
		"sphere": "pinwheel", "torus": "rosette", "capsule": "reef", "prism": "rosette",
	},
	"glow": {
		"ground": "lava_paving", "building": ["ember", "circuit", "ember"], "slab": "ember",
		"column": "ember", "trunk": "ember", "cone": "circuit",
		"sphere": "ember", "torus": "circuit", "capsule": "circuit", "prism": "ember",
	},
	# In motion, all but the chrome.
	"clockwork": {
		"ground": "paving", "building": ["clockwork", "breathing", "chrome"], "slab": "clockwork",
		"column": "clockwork", "trunk": "clockwork", "cone": "breathing",
		"sphere": "chrome", "torus": "clockwork", "capsule": "clockwork", "prism": "breathing",
	},
	# The rest drift: they change with the camera's distance, from place to place, and with time.
	"vertigo": {
		"ground": "paving", "building": ["vertigo", "whirlpool", "vertigo"], "slab": "vertigo",
		"column": "whirlpool", "trunk": "vertigo", "cone": "whirlpool",
		"sphere": "whirlpool", "torus": "vertigo", "capsule": "vertigo", "prism": "vertigo",
	},
	"overgrown": {
		"ground": "paving", "building": ["overgrown", "ruins", "overgrown"], "slab": "ruins",
		"column": "ruins", "trunk": "kaleido_rock", "cone": "overgrown",
		"sphere": "overgrown", "torus": "overgrown", "capsule": "ruins", "prism": "overgrown",
	},
	"cathedral": {
		"ground": "lava_paving", "building": ["stained_glass", "lantern", "stained_glass"], "slab": "lantern",
		"column": "lantern", "trunk": "lantern", "cone": "stained_glass",
		"sphere": "stained_glass", "torus": "lantern", "capsule": "lantern", "prism": "stained_glass",
	},
	"frenzy": {
		"ground": "lava_paving", "building": ["frenzy", "pulse", "frenzy"], "slab": "pulse",
		"column": "frenzy", "trunk": "pulse", "cone": "frenzy",
		"sphere": "frenzy", "torus": "pulse", "capsule": "pulse", "prism": "frenzy",
	},
	# Sets of their own carved into the walls: Mandelbulbs, Julia sets and corals.
	"sets": {
		"ground": "paving", "building": ["bulb_wall", "coral_wall", "julia_wall"], "slab": "sponge_wall",
		"column": "sponge_wall", "trunk": "kaleido_rock", "cone": "coral_wall",
		"sphere": "coral_wall", "torus": "julia_wall", "capsule": "bulb_wall", "prism": "sponge_wall",
	},
}

## The preset for each model with a baked field, its cell and how deep it carves, in metres.
const PROPS := {
	"EA04_Prop_Barrel_01a": ["menger", 0.2, 0.05],
	"EA04_Animal_Bird_01a": ["kaleido", 0.1, 0.03],
	"EA04_Prop_Skull_01a": ["mandelbox_coral", 0.15, 0.04],
	"EA04_Prop_Fireplace_01a": ["mandelbox", 0.15, 0.06],
	"EA04_Prop_cauldron_01a": ["ember", 0.12, 0.03],
	"EA04_Env_Plants_Cactus_01c": ["kaleido_twist", 0.4, 0.15],
	"EA04_Env_Rocks_Gray_01b": ["menger", 0.6, 0.35],
	"EA04_Env_Tree_Trunk_01b": ["kaleido_twist", 0.25, 0.08],
	"EA04_Env_Stone_Gray_01a": ["mandelbox", 0.3, 0.1],
	"EA04_Wehicule_Raft_01a": ["menger", 0.25, 0.1],
	"EA04_Bld_Tower_Main_01a": ["mandelbox", 1.4, 0.6],
}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var only: PackedStringArray = ["Blockout"]
	var out := DEFAULT_OUT
	var preset := ""
	var theme := "stone"
	var plain_ground := false
	var force := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--theme":
				theme = args[i + 1]; i += 1
			"--preset":
				preset = args[i + 1]; i += 1
			"--plain-ground":
				plain_ground = true
			"--force":
				force = true
			_:
				printerr("usage: godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- [--only A,B] [--out <root>] [--theme <name>] [--preset <name>] [--plain-ground] [--force]")
				quit(2)
				return
		i += 1
	if not THEMES.has(theme):
		printerr("apply_raymarch: no theme %s, only %s" % [theme, ", ".join(THEMES.keys())])
		quit(2)
		return
	if theme != "stone":
		out += theme.to_pascal_case()
	var errors := 0
	for scene_name in only:
		if _apply(scene_name, out, preset, theme, plain_ground, force) != OK:
			errors += 1
	quit(1 if errors > 0 else 0)


static func is_ground(mesh: Mesh) -> bool:
	return mesh is BoxMesh and minf(mesh.size.x, mesh.size.z) > GROUND_SIZE


## What a theme's table calls a mesh.
static func kind_of(mesh: Mesh) -> String:
	if is_ground(mesh):
		return "ground"
	if mesh is BoxMesh:
		return "slab" if mesh.size.y < 3.0 else "building"
	if mesh is CylinderMesh:
		if mesh.top_radius < mesh.bottom_radius:
			return "cone"
		return "column" if mesh.height > 3.0 else "trunk"
	if mesh is SphereMesh:
		return "sphere"
	if mesh is TorusMesh:
		return "torus"
	if mesh is CapsuleMesh:
		return "capsule"
	return "prism"


## The preset for a mesh, by name.
static func preset_for(mesh: Mesh, theme := "stone") -> String:
	var names = THEMES[theme][kind_of(mesh)]
	return names[int(mesh.size.y) % names.size()] if names is Array else names


## Puts materials on every primitive under `root`; returns the names of the meshes left
## as they are. The bench uses it too.
static func apply_to(root: Node, preset := "", plain_ground := false, theme := "stone") -> PackedStringArray:
	var left: PackedStringArray = []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if carve_model(mi, preset):
			continue
		if plain_ground and is_ground(mi.mesh):
			left.append(mi.name)
			continue
		var name_of := preset if preset != "" and not is_ground(mi.mesh) else preset_for(mi.mesh, theme)
		var albedo := Color(0.7, 0.7, 0.7)
		var old := mi.get_active_material(0) as BaseMaterial3D
		if old != null:
			albedo = old.albedo_color
		var mat := RayMarchSolid.material_for(mi.mesh, albedo, load("%s/%s.tres" % [PRESETS, name_of]))
		if mat == null:
			left.append(mi.name)
		else:
			mi.material_override = mat
	return left


## Carves a model with a baked field: a material for each of its surfaces. False if it has
## none, or no place in PROPS.
static func carve_model(mi: MeshInstance3D, preset := "", field: RayMarchField = null) -> bool:
	if mi.mesh is PrimitiveMesh:
		return false
	var title := RayMarchField.name_of(mi.mesh)
	if field == null:
		field = RayMarchField.of(mi.mesh)
	if field == null or not PROPS.has(title):
		return false
	var p := (load("%s/%s.tres" % [PRESETS, preset if preset != "" else PROPS[title][0]]) as RayMarchPreset).duplicate() as RayMarchPreset
	p.cell = PROPS[title][1]
	p.shell_depth = PROPS[title][2]
	for s in mi.mesh.get_surface_count():
		var source := mi.get_active_material(s)
		if RayMarchField.is_solid(source):
			mi.set_surface_override_material(s, RayMarchSolid.material_for_field(field, source, p))
	return true


func _apply(scene_name: String, out_root: String, preset: String, theme: String, plain_ground: bool, force: bool) -> Error:
	var src := BASELINE.path_join(scene_name)
	var dst := out_root.path_join(scene_name)
	if force and DirAccess.dir_exists_absolute(dst):
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err
	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_raymarch: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate()
	var left := apply_to(root, preset, plain_ground, theme)
	# What changed inside an instanced scene is saved only if it is marked editable.
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if range(mi.get_surface_override_material_count()).any(
				func(s: int) -> bool: return mi.get_surface_override_material(s) is ShaderMaterial):
			var up := mi.owner
			while up != null and up != root:
				root.set_editable_instance(up, true)
				up = up.owner
	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_raymarch: cannot save %s (error %d)" % [scene_path, err])
		return err
	drop_inner_references(scene_path)
	print("apply_raymarch: %s -> %s; left as meshes: %s" % [src, dst, ", ".join(left) if left.size() else "none"])
	return OK


## pack() also writes the meshes and shapes of editable instances, as references into the
## imported glTF files by ids that a new import may change. The instances bring them anyway.
static func drop_inner_references(scene_path: String) -> void:
	var inner := {}
	var lines: PackedStringArray = []
	var id_of := RegEx.create_from_string(" id=\"([^\"]+)\"\\]")
	for line in FileAccess.get_file_as_string(scene_path).split("\n"):
		if line.begins_with("[ext_resource") and line.contains(".glb::"):
			inner["ExtResource(\"%s\")" % id_of.search(line).get_string(1)] = true
		elif not inner.has(line.get_slice(" = ", 1)):
			lines.append(line)
	var f := FileAccess.open(scene_path, FileAccess.WRITE)
	f.store_string("\n".join(lines))


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
