extends SceneTree
## Makes a saved scene ready for splats: adds GDGS's GaussianCompositorEffect to the
## Compositor of its WorldEnvironment (once), and optionally a GaussianSplat node.
##
##   godot --headless --path . -s res://Experiments/GaussianSplat/tools/add_splat_effect.gd -- <scene.tscn> [--splat <file> --at x,y,z [--y-down] [--name <node>]]
##
## Work on a copy (Tools/copy_scene.gd), never on a baseline scene. The GaussianSplat is
## added under the scene's root, at --at (default the origin), reading <file> (.ply,
## .splat, .sog); --y-down for files in COLMAP's y-down convention.

const EffectScript := preload("res://addons/gdgs/runtime/compositor/gaussian_compositor_effect.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var scene_path := ""
	var splat := ""
	var at := Vector3.ZERO
	var y_down := false
	var node_name := ""
	var i := 0
	while i < args.size():
		match args[i]:
			"--splat":
				splat = args[i + 1]; i += 1
			"--at":
				var p := args[i + 1].split_floats(",")
				at = Vector3(p[0], p[1], p[2]); i += 1
			"--y-down":
				y_down = true
			"--name":
				node_name = args[i + 1]; i += 1
			_:
				scene_path = args[i]
		i += 1
	if scene_path == "":
		printerr("usage: ... add_splat_effect.gd -- <scene.tscn> [--splat <file> --at x,y,z [--y-down] [--name <node>]]")
		quit(2)
		return
	if scene_path.begins_with("res://Scenes/Baseline/"):
		printerr("add_splat_effect: refusing to change a baseline scene; copy it first")
		quit(2)
		return
	quit(_apply(scene_path, splat, at, y_down, node_name))


func _apply(scene_path: String, splat: String, at: Vector3, y_down: bool, node_name: String) -> int:
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("add_splat_effect: cannot load %s" % scene_path)
		return 1
	var root := packed.instantiate()
	var envs := root.find_children("*", "WorldEnvironment", true, false)
	if envs.size() != 1:
		printerr("add_splat_effect: %s has %d WorldEnvironments, expected 1" % [scene_path, envs.size()])
		root.free()
		return 1
	var env := envs[0] as WorldEnvironment
	var compositor := env.compositor
	if compositor == null:
		compositor = Compositor.new()
	else:
		# Keep the scene's other effects, but on a compositor of its own, so a shared
		# resource of another scene is not changed.
		compositor = compositor.duplicate()
	var has_effect := false
	for e in compositor.compositor_effects:
		if e != null and e.get_script() == EffectScript:
			has_effect = true
	if not has_effect:
		var effects := compositor.compositor_effects
		effects.append(EffectScript.new())
		compositor.compositor_effects = effects
	env.compositor = compositor

	if splat != "":
		var node := GaussianSplat.new()
		node.name = node_name if node_name != "" else splat.get_file().get_basename().to_pascal_case()
		node.y_down_source = y_down
		node.source_path = splat
		root.add_child(node)
		node.owner = root
		node.position = at

	var out := PackedScene.new()
	var err := out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("add_splat_effect: cannot save %s (error %d)" % [scene_path, err])
		return 1
	print("add_splat_effect: %s ready for splats%s" % [scene_path, "" if splat == "" else ", with %s" % splat.get_file()])
	return 0
