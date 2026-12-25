extends SceneTree
## Copies baseline scenes and gives every primitive mesh a ray marched fractal material.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- [--only A,B] [--out <root>] [--preset <name>] [--plain-ground] [--force]
##
## Each scene (default Blockout, the one made of primitives) is copied with
## Tools/copy_scene.gd into <root>/<Name>/ (default res://Scenes/Experiments/RayMarch). In
## the copy, each MeshInstance3D whose mesh RayMarchSolid has a solid for gets a
## ShaderMaterial as its material_override, saved in the scene. The meshes stay, so the
## walker's colliders do too; meshes of other kinds are left alone and listed.
##
## preset_for() picks each solid's preset by its shape and size; --preset puts one on all.
## --plain-ground leaves flat slabs wider than 100 m as they are.

const CopyScene := preload("res://Tools/copy_scene.gd")
const BASELINE := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Scenes/Experiments/RayMarch"
const PRESETS := "res://Experiments/RayMarch/presets"
const GROUND_SIZE := 100.0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var only: PackedStringArray = ["Blockout"]
	var out := DEFAULT_OUT
	var preset := ""
	var plain_ground := false
	var force := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--preset":
				preset = args[i + 1]; i += 1
			"--plain-ground":
				plain_ground = true
			"--force":
				force = true
			_:
				printerr("usage: godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- [--only A,B] [--out <root>] [--preset <name>] [--plain-ground] [--force]")
				quit(2)
				return
		i += 1
	var errors := 0
	for scene_name in only:
		if _apply(scene_name, out, preset, plain_ground, force) != OK:
			errors += 1
	quit(1 if errors > 0 else 0)


static func is_ground(mesh: Mesh) -> bool:
	return mesh is BoxMesh and minf(mesh.size.x, mesh.size.z) > GROUND_SIZE


## The preset for a mesh, by name.
static func preset_for(mesh: Mesh) -> String:
	if is_ground(mesh):
		return "paving"
	if mesh is BoxMesh:
		var s: Vector3 = mesh.size
		if s.y < 3.0:
			return "menger"
		# Three looks for the buildings, by their height.
		return ["menger", "kaleido", "mandelbox"][int(s.y) % 3]
	if mesh is CylinderMesh:
		if mesh.top_radius < mesh.bottom_radius:
			return "mandelbox_coral"
		return "kaleido_twist" if mesh.height > 3.0 else "kaleido_rock"
	if mesh is SphereMesh or mesh is TorusMesh:
		return "mandelbox"
	if mesh is CapsuleMesh:
		return "mandelbox_coral"
	return "menger"


## Puts materials on every primitive under `root`; returns the names of the meshes left
## as they are. The bench uses it too.
static func apply_to(root: Node, preset := "", plain_ground := false) -> PackedStringArray:
	var left: PackedStringArray = []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if plain_ground and is_ground(mi.mesh):
			left.append(mi.name)
			continue
		var name_of := preset if preset != "" and not is_ground(mi.mesh) else preset_for(mi.mesh)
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


func _apply(scene_name: String, out_root: String, preset: String, plain_ground: bool, force: bool) -> Error:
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
	var left := apply_to(root, preset, plain_ground)
	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_raymarch: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_raymarch: %s -> %s; left as meshes: %s" % [src, dst, ", ".join(left) if left.size() else "none"])
	return OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
