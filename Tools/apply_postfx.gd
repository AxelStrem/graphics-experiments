extends SceneTree
## Copies baseline scenes and attaches a post-process effect to each copy.
##
##   godot --headless --path . -s res://Tools/apply_postfx.gd -- <effect> <new root> [--only A,B] [--set name=value ...] [--env name=value ...] [--force]
##
## For example:
##   ... -- res://Experiments/Cel/cel_effect.gd res://Scenes/Experiments/Cel
##
## <effect> is a CompositorEffect script (a PostFXEffect subclass) or a saved effect
## resource (.tres). Every scene of Scenes/Baseline (or those named by --only) is copied
## with Tools/copy_scene.gd into <new root>/<Name>/, and the copy's WorldEnvironment gets a
## Compositor holding a new instance of the effect, saved inside the scene, where its
## parameters can be tuned per scene in the editor. --set sets an exported parameter of
## the effect (a number or true/false) in every copy. --env sets a property of the copy's
## Environment the same way, for an effect that needs the environment changed (its own copy
## of the Environment, so the baseline keeps its own). --force replaces copies that exist.
## The copies then capture like the baseline:
##   godot --path . res://Tools/capture/capture.tscn -- --scenes <new root> --out res://Screenshots/<experiment>

const CopyScene := preload("res://Tools/copy_scene.gd")
const BASELINE := "res://Scenes/Baseline"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var positional: PackedStringArray = []
	var only: PackedStringArray = []
	var sets := {}
	var env_sets := {}
	var force := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--set":
				var kv := args[i + 1].split("=", true, 1); i += 1
				sets[kv[0]] = str_to_var(kv[1])
			"--env":
				var kv := args[i + 1].split("=", true, 1); i += 1
				env_sets[kv[0]] = str_to_var(kv[1])
			"--force":
				force = true
			_:
				positional.append(args[i])
		i += 1
	if positional.size() != 2:
		printerr("usage: godot --headless --path . -s res://Tools/apply_postfx.gd -- <effect> <new root> [--only A,B] [--set name=value] [--env name=value] [--force]")
		quit(2)
		return
	var errors := 0
	for scene_name in _baseline_scenes(only):
		if _apply(positional[0], positional[1].trim_suffix("/"), scene_name, sets, env_sets, force) != OK:
			errors += 1
	quit(1 if errors > 0 else 0)


func _baseline_scenes(only: PackedStringArray) -> PackedStringArray:
	var names: PackedStringArray = []
	for dir in DirAccess.get_directories_at(BASELINE):
		if only.is_empty() or dir in only:
			names.append(dir)
	return names


func _make_effect(effect_path: String, sets: Dictionary) -> CompositorEffect:
	var effect: CompositorEffect
	var res := load(effect_path)
	if res is Script:
		effect = (res as Script).new()
	elif res is CompositorEffect:
		effect = (res as CompositorEffect).duplicate()
	if effect == null:
		printerr("apply_postfx: %s is neither a CompositorEffect script nor resource" % effect_path)
		return null
	for key in sets:
		if not key in effect:
			printerr("apply_postfx: the effect has no parameter %s" % key)
			return null
		effect.set(key, sets[key])
	return effect


func _apply(effect_path: String, root_dir: String, scene_name: String, sets: Dictionary, env_sets: Dictionary, force: bool) -> Error:
	var src := BASELINE.path_join(scene_name)
	var dst := root_dir.path_join(scene_name)
	if force and DirAccess.dir_exists_absolute(dst):
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err

	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_postfx: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate()
	var envs := root.find_children("*", "WorldEnvironment", true, false)
	if envs.size() != 1:
		printerr("apply_postfx: %s has %d WorldEnvironments, expected 1" % [scene_name, envs.size()])
		root.free()
		return ERR_INVALID_DATA
	var effect := _make_effect(effect_path, sets)
	if effect == null:
		root.free()
		return ERR_INVALID_PARAMETER
	var compositor := Compositor.new()
	compositor.compositor_effects = [effect]
	var world_env := envs[0] as WorldEnvironment
	world_env.compositor = compositor
	if not env_sets.is_empty():
		if world_env.environment == null:
			printerr("apply_postfx: %s has no Environment to set" % scene_name)
			root.free()
			return ERR_INVALID_DATA
		var env := world_env.environment.duplicate() as Environment
		for key in env_sets:
			if not key in env:
				printerr("apply_postfx: Environment has no property %s" % key)
				root.free()
				return ERR_INVALID_PARAMETER
			env.set(key, env_sets[key])
		world_env.environment = env

	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_postfx: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_postfx: %s -> %s" % [src, dst])
	return OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
