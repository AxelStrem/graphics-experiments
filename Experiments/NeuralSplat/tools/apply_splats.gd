extends SceneTree
## Copies baseline scenes and stands a NeuralSplat in for every mesh that has a trained
## tree of splats.
##
##   godot --headless --path . -s res://Experiments/NeuralSplat/tools/apply_splats.gd -- [--only A,B] [--out <root>] [--debug-level] [--report] [--force]
##
## Every scene of Scenes/Baseline (or those named by --only) is copied with
## Tools/copy_scene.gd into <root>/<Name>/ (default res://Scenes/Experiments/NeuralSplat).
## In the copy, each MeshInstance3D whose mesh has a weights folder
## (NeuralSplat.weights_dir_for) is hidden, and a NeuralSplat named <mesh node>_Splat is
## added beside it with the same transform, so its splats stand exactly where the mesh
## did. The prefab instances stay instances: the hidden flag and the new node are saved in
## the copy as overrides of the instance. Meshes without weights (the ground, the sky,
## untrained props) are left as they are and listed.
##
## --debug-level sets debug_level on every NeuralSplat of the copy, so each splat is tinted
## by its level and outlined; give it its own --out, so the copy does not replace the
## plain one. A scene in which no mesh has weights is not copied. --report only lists,
## for every scene, which meshes have weights and which do not, and writes nothing.
## --force replaces copies that exist.
##
## The copies then capture like the baseline:
##   godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralSplat --out res://Screenshots/neural_splat --bench

const CopyScene := preload("res://Tools/copy_scene.gd")
const NeuralSplatScript := preload("res://Experiments/NeuralSplat/neural_splat.gd")
const BASELINE := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Scenes/Experiments/NeuralSplat"
const USAGE := "usage: godot --headless --path . -s res://Experiments/NeuralSplat/tools/apply_splats.gd -- [--only A,B] [--out <root>] [--debug-level] [--report] [--force]"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var only: PackedStringArray = []
	var out := DEFAULT_OUT
	var report := false
	var force := false
	var debug := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--debug-level":
				debug = true
			"--report":
				report = true
			"--force":
				force = true
			_:
				printerr(USAGE)
				quit(2)
				return
		i += 1
	var errors := 0
	for scene_name in DirAccess.get_directories_at(BASELINE):
		if not only.is_empty() and not scene_name in only:
			continue
		if _apply(scene_name, out, report, force, debug) != OK:
			errors += 1
	quit(1 if errors > 0 else 0)


## The scene's MeshInstance3Ds split into [with weights, without], each an Array of nodes.
## A NeuralSplat's own quads are made when it enters the tree, so a scene loaded here
## holds none of them.
func _split(root: Node) -> Array:
	var with_w := []
	var without := []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if NeuralSplatScript.weights_dir_for(mi.mesh) != "":
			with_w.append(mi)
		else:
			without.append(mi)
	return [with_w, without]


## "<name> (<mesh>) xN" lines for a list of meshes, one per distinct mesh.
func _summary(meshes: Array) -> PackedStringArray:
	var counts := {}
	for mi in meshes:
		var m: Mesh = (mi as MeshInstance3D).mesh
		var key := m.resource_name if m != null and m.resource_name != "" else "%s (%s)" % [mi.name, m.get_class() if m else "no mesh"]
		counts[key] = counts.get(key, 0) + 1
	var lines: PackedStringArray = []
	var keys := counts.keys()
	keys.sort()
	for k in keys:
		lines.append("%s x%d" % [k, counts[k]])
	return lines


func _apply(scene_name: String, out_root: String, report: bool, force: bool, debug: bool) -> Error:
	var src := BASELINE.path_join(scene_name)
	var src_scene := src.path_join(scene_name + ".tscn")
	var probe := (load(src_scene) as PackedScene).instantiate()
	var parts := _split(probe)
	var n_with := (parts[0] as Array).size()
	print("apply_splats: %s: %d meshes with weights, %d without" % [scene_name, n_with, (parts[1] as Array).size()])
	if report:
		for line in _summary(parts[0]):
			print("    with    ", line)
		for line in _summary(parts[1]):
			print("    without ", line)
	probe.free()
	if report:
		return OK
	if n_with == 0:
		print("apply_splats: %s: no mesh has weights - not copied" % scene_name)
		return OK

	var dst := out_root.path_join(scene_name)
	if DirAccess.dir_exists_absolute(dst):
		if not force:
			printerr("apply_splats: %s exists; --force replaces it" % dst)
			return ERR_ALREADY_EXISTS
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err
	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_splats: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate()
	parts = _split(root)
	for node in parts[0]:
		var mi := node as MeshInstance3D
		var splat: Node3D = NeuralSplatScript.new()
		splat.name = String(mi.name) + "_Splat"
		# Set before the node enters a tree, so the setters do not build anything here:
		# the splat builds its quads when the scene is loaded.
		splat.weights_dir = NeuralSplatScript.weights_dir_for(mi.mesh)
		splat.debug_level = debug
		# A sibling with the mesh's own local transform stands where the mesh does.
		splat.transform = mi.transform
		splat.visible = mi.visible
		mi.get_parent().add_child(splat)
		splat.owner = root
		mi.visible = false
		# A property changed on a node inside an instanced scene is only saved when every
		# instance it sits in is marked editable ("Editable Children" in the editor).
		var up := mi.get_parent()
		while up != null and up != root:
			if up.scene_file_path != "":
				root.set_editable_instance(up, true)
			up = up.get_parent()
	for line in _summary(parts[1]):
		print("    left as mesh: ", line)

	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_splats: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_splats: %s -> %s, %d splat trees%s" % [src, dst, (parts[0] as Array).size(), ", debug_level" if debug else ""])
	return OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
