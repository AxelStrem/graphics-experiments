extends SceneTree
## Sets a splat look (a SplatStyle preset) on a saved splat copy, in place.
##
##   godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_look.gd -- <scene.tscn> <look.tres | none>
##
## The look becomes the `style` of the GaussianCompositorEffect in the scene's
## WorldEnvironment (add_splat_effect.gd or apply_splats.gd put it there); `none` clears it.
## Work on a copy, never on a baseline scene. To capture the looks, use capture_looks.tscn,
## which switches them on a loaded scene instead.

const EffectScript := preload("res://addons/gdgs/runtime/compositor/gaussian_compositor_effect.gd")
const StyleScript := preload("res://Experiments/GaussianSplat/splat_style.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("usage: ... apply_look.gd -- <scene.tscn> <look.tres | none>")
		quit(2)
		return
	quit(0 if _apply(args[0], args[1]) == OK else 1)


func _apply(scene_path: String, look_path: String) -> Error:
	if scene_path.begins_with("res://Scenes/Baseline/"):
		printerr("apply_look: %s is a baseline scene; work on a copy" % scene_path)
		return ERR_INVALID_PARAMETER
	var style: Resource = null
	if look_path != "none":
		style = load(look_path)
		if style == null or style.get_script() != StyleScript:
			printerr("apply_look: %s is not a SplatStyle" % look_path)
			return ERR_INVALID_DATA
	var packed := load(scene_path) as PackedScene
	if packed == null:
		printerr("apply_look: cannot load %s" % scene_path)
		return ERR_FILE_NOT_FOUND
	var root := packed.instantiate()
	var set_count := 0
	for env in root.find_children("*", "WorldEnvironment", true, false):
		var compositor: Compositor = env.compositor
		if compositor == null:
			continue
		for effect in compositor.compositor_effects:
			if effect != null and effect.get_script() == EffectScript:
				effect.style = style
				set_count += 1
	if set_count == 0:
		printerr("apply_look: %s has no GaussianCompositorEffect - run add_splat_effect.gd first" % scene_path)
		root.free()
		return ERR_DOES_NOT_EXIST
	var out := PackedScene.new()
	var err := out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_look: cannot save %s (%s)" % [scene_path, error_string(err)])
		return err
	print("apply_look: %s <- %s" % [scene_path, look_path])
	return OK
