extends SceneTree
## Copies baseline scenes and stands a NeuralImpostor in for every mesh that has trained
## weights.
##
##   godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- [--only A,B] [--out <root>] [--weights <root>] [--report] [--force]
##
## Every scene of Scenes/Baseline (or those named by --only) is copied with
## Tools/copy_scene.gd into <root>/<Name>/ (default res://Scenes/Experiments/NeuralImpostor).
## In the copy, each MeshInstance3D whose mesh has a weights folder
## (NeuralImpostor.weights_dir_for) is hidden, and a NeuralImpostor named
## <mesh node>_Impostor is added beside it with the same transform, so it stands exactly
## where the mesh did. The prefab instances stay instances: the hidden flag and the new
## node are saved in the copy as overrides of the instance. Meshes without weights (the
## ground, the sky, untrained props) are left as they are and listed.
##
## A scene in which no mesh has weights is not copied. --report only lists, for every
## scene, which meshes have weights and which do not, and writes nothing. --force
## replaces copies that exist. --weights takes the networks from another weights root than
## NeuralImpostor.WEIGHTS_ROOT: the 32-wide nets go to their own copies,
##   -- --only PropShowcase --weights res://Experiments/NeuralImpostor/weights_w32 --out res://Scenes/Experiments/NeuralImpostorW32
##
## The copies then capture like the baseline:
##   godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralImpostor --out res://Screenshots/neural_impostor --bench

const CopyScene := preload("res://Tools/copy_scene.gd")
const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
const BASELINE := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Scenes/Experiments/NeuralImpostor"

var _weights_root := NeuralImpostorScript.WEIGHTS_ROOT


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var only: PackedStringArray = []
	var out := DEFAULT_OUT
	var report := false
	var force := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--weights":
				_weights_root = args[i + 1].trim_suffix("/"); i += 1
			"--report":
				report = true
			"--force":
				force = true
			_:
				printerr("usage: godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- [--only A,B] [--out <root>] [--weights <root>] [--report] [--force]")
				quit(2)
				return
		i += 1
	var errors := 0
	for scene_name in DirAccess.get_directories_at(BASELINE):
		if not only.is_empty() and not scene_name in only:
			continue
		if _apply(scene_name, out, report, force) != OK:
			errors += 1
	quit(1 if errors > 0 else 0)


## The scene's MeshInstance3Ds split into [with weights, without], each an Array of nodes.
func _split(root: Node) -> Array:
	var with_w := []
	var without := []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		if node is NeuralImpostorScript:
			continue
		var mi := node as MeshInstance3D
		if NeuralImpostorScript.weights_dir_for(mi.mesh, _weights_root) != "":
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


func _apply(scene_name: String, out_root: String, report: bool, force: bool) -> Error:
	var src := BASELINE.path_join(scene_name)
	var src_scene := src.path_join(scene_name + ".tscn")
	var probe := (load(src_scene) as PackedScene).instantiate()
	var parts := _split(probe)
	var n_with := (parts[0] as Array).size()
	print("apply_impostors: %s: %d meshes with weights, %d without" % [scene_name, n_with, (parts[1] as Array).size()])
	if report:
		for line in _summary(parts[0]):
			print("    with    ", line)
		for line in _summary(parts[1]):
			print("    without ", line)
	probe.free()
	if report:
		return OK
	if n_with == 0:
		print("apply_impostors: %s: no mesh has weights - not copied" % scene_name)
		return OK

	var dst := out_root.path_join(scene_name)
	if force and DirAccess.dir_exists_absolute(dst):
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err
	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_impostors: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate()
	parts = _split(root)
	for node in parts[0]:
		var mi := node as MeshInstance3D
		var imp: MeshInstance3D = NeuralImpostorScript.new()
		imp.name = String(mi.name) + "_Impostor"
		imp.weights_dir = NeuralImpostorScript.weights_dir_for(mi.mesh, _weights_root)
		# A sibling with the mesh's own local transform stands where the mesh does. The
		# scene is not in a tree here, so the impostor builds its quad when it is loaded.
		imp.transform = mi.transform
		imp.visible = mi.visible
		mi.get_parent().add_child(imp)
		imp.owner = root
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
		printerr("apply_impostors: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_impostors: %s -> %s, %d impostors" % [src, dst, (parts[0] as Array).size()])
	return OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
