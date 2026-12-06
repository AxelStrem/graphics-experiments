extends SceneTree
## Copies a baseline scene and draws all of it as the splats train_splats.py trained from
## its renders: every mesh is hidden, and one GaussianSplat at the identity stands in for
## them. The sky (the WorldEnvironment's background) stays, as it did in training.
##
##   godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_trained.gd -- <Scene> [--ply <file>] [--out <root>] [--force]
##
## <Scene> is a baseline scene's folder name (PropShowcase). --ply is the trained file
## (default res://Experiments/GaussianSplat/data/trained/<Scene>/splats.ply), in the
## scene's world space. The copy goes to <root>/<Scene>/ (default
## res://Scenes/Experiments/GaussianSplatTrained), made with Tools/copy_scene.gd. In it,
## every top-level node holding a mesh is hidden (lights inside such nodes go with it;
## nothing lit is left to light), a GaussianSplat named TrainedSplats reads the .ply, and
## GDGS's compositor effect is added to the WorldEnvironment. --force replaces a copy
## that exists.
##
## The .ply is not committed (it is large): train it before opening the copy. The copy
## then captures like the baseline:
##   godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/GaussianSplatTrained --out res://Screenshots/gaussian_splat_trained --bench

const CopyScene := preload("res://Tools/copy_scene.gd")
const BASELINE := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Scenes/Experiments/GaussianSplatTrained"
const DEFAULT_PLY := "res://Experiments/GaussianSplat/data/trained/%s/splats.ply"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var scene_name := ""
	var ply := ""
	var out := DEFAULT_OUT
	var force := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--ply":
				ply = args[i + 1]; i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--force":
				force = true
			_:
				scene_name = args[i]
		i += 1
	if scene_name == "":
		printerr("usage: godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_trained.gd -- <Scene> [--ply <file>] [--out <root>] [--force]")
		quit(2)
		return
	if ply == "":
		ply = DEFAULT_PLY % scene_name
	quit(0 if _apply(scene_name, ply, out, force) == OK else 1)


func _apply(scene_name: String, ply: String, out_root: String, force: bool) -> Error:
	if not FileAccess.file_exists(ply):
		print("apply_trained: %s does not exist yet - the copy will draw nothing until it is trained" % ply)
	var src := BASELINE.path_join(scene_name)
	var dst := out_root.path_join(scene_name)
	if DirAccess.dir_exists_absolute(dst):
		if not force:
			printerr("apply_trained: %s exists; --force replaces it" % dst)
			return ERR_ALREADY_EXISTS
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err
	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_trained: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate() as Node3D

	var envs := root.find_children("*", "WorldEnvironment", true, false)
	if envs.size() != 1:
		printerr("apply_trained: %s has %d WorldEnvironments, expected 1" % [scene_path, envs.size()])
		root.free()
		return ERR_INVALID_DATA
	var env := envs[0] as WorldEnvironment
	if env.compositor != null:
		env.compositor = env.compositor.duplicate()
	GaussianSplat.add_effect(env)

	var hidden: PackedStringArray = []
	for child in root.get_children():
		var holds_mesh: bool = child is GeometryInstance3D or not child.find_children("*", "GeometryInstance3D", true, false).is_empty()
		if holds_mesh and child is Node3D:
			(child as Node3D).visible = false
			hidden.append(String(child.name))

	var splat := GaussianSplat.new()
	splat.name = "TrainedSplats"
	splat.source_path = ply
	root.add_child(splat)
	splat.owner = root

	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_trained: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_trained: %s -> %s, hid %s, splats from %s" % [src, dst, ", ".join(hidden), ply])
	return OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
