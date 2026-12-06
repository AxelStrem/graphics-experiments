extends SceneTree
## Looks at the splat renderer in PropShowcase's light and times it.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/GaussianSplat/tools/splat_test.gd -- look [--out <dir>]
##   godot --path . -s res://Experiments/GaussianSplat/tools/splat_test.gd -- bench [--out <dir>]
##
## look: PropShowcase's ground, sky and sun with two props and two splat clouds -
## SplatClouds.nested_spheres (a translucent striped shell round an opaque red ball), half
## sunk into the ground and pushed into the barrel, so depth testing cuts it; and the GDGS
## sample (data/demo.sog, from tools/fetch_sample.py) beside them. Writes orbit.png (24
## frames round the clouds, row by row), orbit_fine.png (12 frames one degree apart, to
## show popping), close.png (one 1920x1080 frame) and occlusion.png (1920x1080, the
## barrel in front of the spheres) to --out (default
## res://Screenshots/gaussian_splat).
##
## bench: GPU time at 1920x1080, vsync off, of SplatClouds.box_volume with 100k, 500k and
## 1M splats filling the screen, against the same frame without them. Writes
## renderer_bench.json.

const SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const SAMPLE := "res://Experiments/GaussianSplat/data/demo.sog"
const FRAME := Vector2i(640, 360)
const FULL := Vector2i(1920, 1080)
const WARMUP_S := 1.5
const MEASURE_S := 3.0
const KEEP := ["EA04_Prop_Barrel_01a", "EA04_Prop_cauldron_01a"]

var _mode := ""
var _out := "res://Screenshots/gaussian_splat"
var _errors := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1]; i += 1
			_:
				_mode = args[i]
		i += 1
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	match _mode:
		"look":
			await _look()
		"bench":
			await _bench()
		_:
			printerr("splat_test: give look or bench")
			_errors += 1
	quit(1 if _errors > 0 else 0)


func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


## PropShowcase with only the props named in `keep`, no cameras, and the splat effect on
## its WorldEnvironment; returns it, inside a viewport of `size`.
func _stage(size: Vector2i, keep: Array) -> Node3D:
	var vp := _viewport(size)
	var scene := (load(SCENE) as PackedScene).instantiate() as Node3D
	vp.add_child(scene)
	for c in scene.get_node("Props").get_children():
		if not String(c.name) in keep:
			c.free()
	for c in scene.get_children():
		if c is Camera3D or c is Path3D:
			c.free()
	var envs := scene.find_children("*", "WorldEnvironment", true, false)
	GaussianSplat.add_effect(envs[0] as WorldEnvironment)
	return scene


func _frames(n: int) -> void:
	for f in n:
		await RenderingServer.frame_post_draw


func _sheet(frames: Array[Image], cols: int) -> Image:
	var sheet := Image.create_empty(FRAME.x * cols, FRAME.y * ceili(frames.size() / float(cols)), false, frames[0].get_format())
	for k in frames.size():
		var f := frames[k]
		if f.get_size() != FRAME:
			f.resize(FRAME.x, FRAME.y, Image.INTERPOLATE_BILINEAR)
		sheet.blit_rect(f, Rect2i(Vector2i.ZERO, FRAME), Vector2i(k % cols * FRAME.x, k / cols * FRAME.y))
	return sheet


# --- look -----------------------------------------------------------------------------

func _look() -> void:
	var scene := _stage(FRAME, KEEP)
	var vp := scene.get_parent() as SubViewport
	var barrel := scene.get_node("Props/" + KEEP[0]) as Node3D
	var cauldron := scene.get_node("Props/" + KEEP[1]) as Node3D
	barrel.position = Vector3(0.0, barrel.position.y, 0.0)
	cauldron.position = Vector3(-2.2, cauldron.position.y, 1.2)

	# The test spheres: centre 0.25 m above the ground, radius 0.8, pushed half into
	# the barrel, so the ground and the barrel both cut them.
	var spheres := GaussianSplat.new()
	spheres.name = "TestSpheres"
	scene.add_child(spheres)
	spheres.position = Vector3(0.75, 0.25, 0.0)
	spheres.set_canonical(SplatClouds.nested_spheres(20000, 0.8))

	if FileAccess.file_exists(SAMPLE):
		var sample := GaussianSplat.new()
		sample.name = "Sample"
		sample.y_down_source = true
		sample.source_path = SAMPLE
		scene.add_child(sample)
		sample.position = Vector3(2.8, 1.0, -2.5)
	else:
		push_warning("splat_test: no %s - run tools/fetch_sample.py" % SAMPLE)
		_errors += 1

	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.make_current()
	var target := Vector3(0.6, 0.6, -0.5)
	await _frames(10)
	for n in scene.find_children("*", "GaussianSplat", true, false):
		print("splat_test: %s draws %d splats" % [n.name, (n as GaussianSplat).get_splat_count()])

	var frames: Array[Image] = []
	for k in 24:
		var az := TAU * k / 24.0
		var el := deg_to_rad(20.0 if k % 2 == 0 else 40.0)
		cam.position = target + 7.0 * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
		cam.look_at(target, Vector3.UP)
		await _frames(3)
		frames.append(vp.get_texture().get_image())
	var base := ProjectSettings.globalize_path(_out)
	_sheet(frames, 6).save_png(base.path_join("orbit.png"))

	# Close to the spheres, one degree a frame: popping shows as stripes or the red
	# ball changing between neighbouring frames.
	frames.clear()
	var st := spheres.position
	for k in 12:
		var az := deg_to_rad(30.0 + k)
		cam.position = st + 2.2 * Vector3(sin(az) * 0.9, 0.42, cos(az) * 0.9)
		cam.look_at(st, Vector3.UP)
		await _frames(3)
		frames.append(vp.get_texture().get_image())
	_sheet(frames, 4).save_png(base.path_join("orbit_fine.png"))

	vp.size = FULL
	cam.position = target + Vector3(3.0, 2.2, 4.5)
	cam.look_at(target, Vector3.UP)
	await _frames(8)
	vp.get_texture().get_image().save_png(base.path_join("close.png"))

	# From the barrel's side, low: the barrel stands in front of the spheres and must
	# hide the part of them behind it.
	cam.position = st + Vector3(-2.6, 0.35, 0.9)
	cam.look_at(st, Vector3.UP)
	await _frames(8)
	vp.get_texture().get_image().save_png(base.path_join("occlusion.png"))
	print("splat_test: wrote orbit.png, orbit_fine.png, close.png and occlusion.png to %s" % base)


# --- bench ----------------------------------------------------------------------------

func _measure(vp: SubViewport) -> float:
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < int(WARMUP_S * 1e6):
		await RenderingServer.frame_post_draw
	var samples: PackedFloat32Array = []
	start = Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < int(MEASURE_S * 1e6):
		await RenderingServer.frame_post_draw
		samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	RenderingServer.viewport_set_measure_render_time(rid, false)
	samples.sort()
	return samples[samples.size() / 2]


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var result := {"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string, "size": "%dx%d" % [FULL.x, FULL.y]}
	var scene := _stage(FULL, [])
	var vp := scene.get_parent() as SubViewport
	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.make_current()
	# A 6 x 3 x 6 m box of splats, seen whole from 6 m: it fills most of the frame.
	cam.position = Vector3(0.0, 2.0, 6.0)
	cam.look_at(Vector3(0.0, 1.5, 0.0), Vector3.UP)
	var t0 := Time.get_ticks_msec()
	var cloud := SplatClouds.box_volume(1000000, Vector3(6.0, 3.0, 6.0), 0.02)
	print("splat_test: generated 1M splats in %d ms" % (Time.get_ticks_msec() - t0))
	var splats := GaussianSplat.new()
	scene.add_child(splats)
	splats.position = Vector3(0.0, 1.5, 0.0)
	splats.visible = false
	result["empty_ms"] = await _measure(vp)
	splats.visible = true
	var runs := {}
	for n in [100000, 500000, 1000000]:
		t0 = Time.get_ticks_msec()
		splats.max_splats = n
		splats.set_canonical(cloud)
		await _frames(2)
		var build_ms := Time.get_ticks_msec() - t0
		var ms := await _measure(vp)
		runs[str(n)] = {"gpu_ms": ms, "minus_empty_ms": ms - result.empty_ms, "splats": splats.get_splat_count(), "build_ms": build_ms}
		vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(_out).path_join("bench_%dk.png" % (n / 1000)))
		print("splat_test: %d splats: gpu %.2f ms (empty %.2f ms), built in %d ms" % [splats.get_splat_count(), ms, result.empty_ms, build_ms])
	result["box_volume"] = runs
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join("renderer_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "\t"))
	f.close()
