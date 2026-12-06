extends "res://Tools/capture/capture.gd"
## Captures every splat look (the SplatStyle presets in Experiments/GaussianSplat/looks/)
## on the splat copies, shot for shot with the baseline. Each scene is loaded once and the
## looks are switched on its compositor effect between shots, so the slow GDScript decode
## of the splat files happens once per scene, not once per look.
##
## Run windowed:
##   godot --path . res://Experiments/GaussianSplat/tools/capture_looks.tscn -- --scenes <dir> [--looks a,b] [--prefix <path>] [--only A,B] [--size WxH] [--settle n]
##
## --scenes is a folder of splat copies (apply_splats.gd), one sub-folder per scene, as for
## the capture tool. Each look <look> writes <prefix><look>/<Scene>/<Shot>.png (default
## prefix res://Screenshots/gaussian_splat_). --looks picks presets by file name (default
## all; "none" is no style). The GPU time of each shot, averaged over the last half of its settle frames, goes
## to <prefix>looks.json.

const EffectScript := preload("res://addons/gdgs/runtime/compositor/gaussian_compositor_effect.gd")
const LOOKS_DIR := "res://Experiments/GaussianSplat/looks"

var _prefix := "res://Screenshots/gaussian_splat_"
var _look_names: PackedStringArray = []


func _parse_args(args: PackedStringArray) -> void:
	var rest: PackedStringArray = []
	var i := 0
	while i < args.size():
		match args[i]:
			"--looks":
				_look_names = args[i + 1].split(",", false); i += 1
			"--prefix":
				_prefix = args[i + 1]; i += 1
			_:
				rest.append(args[i])
		i += 1
	super._parse_args(rest)


func _run() -> void:
	var looks := _find_looks()
	var scenes := _find_scenes()
	if scenes.is_empty() or looks.is_empty():
		_fail("no scenes under %s or no looks in %s" % [_scenes_dir, LOOKS_DIR])
		get_tree().quit(1)
		return
	var timings := {}
	var rid := _viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for scene_path in scenes:
		var scene_name := scene_path.get_file().get_basename()
		print("capture_looks: %s" % scene_name)
		var packed := load(scene_path) as PackedScene
		if packed == null:
			_fail("cannot load %s" % scene_path)
			continue
		var root := packed.instantiate()
		_viewport.add_child(root)
		_freeze_shader_time(root)
		var effects := _effects(root)
		if effects.is_empty():
			_fail("%s has no GaussianCompositorEffect" % scene_name)
		for look in looks:
			# "none" draws the splats unstyled: the check that the patched shaders match
			# upstream.
			var style: Resource = null if look == "none" else load(LOOKS_DIR.path_join(look + ".tres"))
			for e in effects:
				e.style = style
			var out_dir := ProjectSettings.globalize_path(_prefix + look).path_join(scene_name)
			var shots := await _capture_timed(root, out_dir)
			if not timings.has(look):
				timings[look] = {}
			timings[look][scene_name] = shots
		root.queue_free()
		await get_tree().process_frame
	RenderingServer.viewport_set_measure_render_time(rid, false)
	_write_timings(timings)
	print("capture_looks: done, %d error(s)" % _errors)
	get_tree().quit(1 if _errors > 0 else 0)


func _find_looks() -> PackedStringArray:
	if not _look_names.is_empty():
		return _look_names
	var found: PackedStringArray = []
	for f in DirAccess.get_files_at(LOOKS_DIR):
		if f.ends_with(".tres"):
			found.append(f.get_basename())
	found.sort()
	return found


func _effects(root: Node) -> Array:
	var found := []
	for env in root.find_children("*", "WorldEnvironment", true, false):
		var compositor: Compositor = env.compositor
		if compositor == null:
			continue
		for e in compositor.compositor_effects:
			if e != null and e.get_script() == EffectScript:
				found.append(e)
	return found


## Like _capture_stills, but also returns each shot's GPU time in ms.
func _capture_timed(root: Node, out_dir: String) -> Dictionary:
	var result := {}
	var shots := root.find_children("Shot_*", "Camera3D", true, false)
	shots.sort_custom(func(a: Node, b: Node) -> bool: return String(a.name) < String(b.name))
	DirAccess.make_dir_recursive_absolute(out_dir)
	var rid := _viewport.get_viewport_rid()
	for cam: Camera3D in shots:
		cam.make_current()
		var gpu := 0.0
		var samples := 0
		for i in _settle:
			await RenderingServer.frame_post_draw
			if i >= _settle / 2:
				gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
				samples += 1
		var file := out_dir.path_join(String(cam.name) + ".png")
		var err := _viewport.get_texture().get_image().save_png(file)
		if err != OK:
			_fail("cannot write %s (error %d)" % [file, err])
		else:
			print("capture_looks:   %s" % file)
		result[String(cam.name)] = snappedf(gpu / maxi(samples, 1), 0.01)
	return result


func _write_timings(timings: Dictionary) -> void:
	var file := ProjectSettings.globalize_path(_prefix + "looks.json")
	var report := {
		"captured": Time.get_datetime_string_from_system(true) + "Z",
		"adapter": RenderingServer.get_video_adapter_name(),
		"size": [_size.x, _size.y],
		"gpu_ms": timings,
	}
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		_fail("cannot write %s" % file)
		return
	f.store_string(JSON.stringify(report, "  ", false) + "\n")
	print("capture_looks:   %s" % file)
