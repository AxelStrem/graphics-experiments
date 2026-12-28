extends SceneTree
## Tries AutoResolution (auto_resolution.gd) on a walk up to a living thing and back, at 1080p. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/auto_test.gd -- <mode> [--out <dir>] [--scene <Garden|Meadow>] [--preset <name>] [--seconds <n>] [--vsync]
##
## Modes (default --out res://Screenshots/raymarch_auto):
##   check   what the node promises; fails if any does not hold
##   walk    8 m up to 0.4 m from it, a stand there of --seconds (4), and back: native, by the GPU's time and by the
##           frames' time, in turns. Frame times, GPU times, and each change of the scale: <scene>_<preset>.json
##   stand   20 s at 0.4 m, by the GPU's time and by the frames' time: each change of the scale, and the part of the time at each
##   swap    how long the frames take in which the scale changes, against the ones around them
##   look    what a step changes in the picture, against the frames around it, on a slow move: frames for motion.py in
##           <out>/look/. And how far from native FSR 1 and a coarser hit_pixels are: look_<preset>.png. Needs --fixed-fps 60 before the "--"

const SCENES := {
	"Garden": "res://Scenes/Experiments/RayMarchLife/Garden/Garden.tscn",
	"Meadow": "res://Scenes/Experiments/RayMarchMeadow/Meadow/Meadow.tscn",
}
const FULL := Vector2i(1920, 1080)
## A pixel counts as changed from here on.
const CHANGED := 0.12
const FAR := 8.0
const NEAR := 0.4
const SPEED := 3.0

var _out := "res://Screenshots/raymarch_auto"
var _scene := "Meadow"
var _preset := "life_anemone"
var _seconds := 4.0
var _vsync := false
var _view: SubViewport
var _camera: Camera3D
var _thing: FractalObject
var _toward := Vector3.BACK
var _errors := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := "check"
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1].trim_suffix("/"); i += 1
			"--scene":
				_scene = args[i + 1]; i += 1
			"--preset":
				_preset = args[i + 1]; i += 1
			"--seconds":
				_seconds = float(args[i + 1]); i += 1
			"--vsync":
				_vsync = true
			_:
				mode = args[i]
		i += 1
	if not has_method("_" + mode) or not SCENES.has(_scene):
		printerr("auto_test: no such mode or scene")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if _vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_run.call_deferred(mode)


func _run(mode: String) -> void:
	_view = SubViewport.new()
	_view.size = FULL
	_view.own_world_3d = true
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_view)
	var scene := (load(SCENES[_scene]) as PackedScene).instantiate()
	_view.add_child(scene)
	_camera = Camera3D.new()
	_camera.fov = 65.0
	_camera.near = 0.02
	_view.add_child(_camera)
	_camera.make_current()
	for o: FractalObject in scene.find_children("*", "FractalObject", true, false):
		if o.preset != null and o.preset.resource_path.get_file().get_basename() == _preset:
			_thing = o
			break
	if _thing == null:
		printerr("auto_test: no %s in %s" % [_preset, _scene])
		quit(1)
		return
	RenderingServer.viewport_set_measure_render_time(_view.get_viewport_rid(), true)
	await call("_stand_still" if mode == "stand" else "_" + mode)
	quit(1 if _errors > 0 else 0)


## So far from the side of its box, looking at it.
func _stand(away: float) -> void:
	var half := _thing.get_aabb().size * 0.5 * _thing.global_basis.get_scale()
	var at := _thing.global_position
	_camera.position = at + _toward * (half.z + away) + Vector3.UP * lerpf(0.1, 1.2, clampf(away / FAR, 0.0, 1.0))
	_camera.look_at(at)


func _frames(count: int) -> void:
	for f in count:
		await process_frame


func _holds(what: String, yes: bool) -> void:
	print("auto_test: %s: %s" % ["ok" if yes else "FAILED", what])
	if not yes:
		_errors += 1


func _off(a: Image, b: Image) -> float:
	var one := a.get_data()
	var two := b.get_data()
	var size := one.size() / (a.get_width() * a.get_height())
	var count := 0
	for i in range(0, one.size(), size):
		if maxi(maxi(absi(one[i] - two[i]), absi(one[i + 1] - two[i + 1])), absi(one[i + 2] - two[i + 2])) > CHANGED * 255.0:
			count += 1
	return 100.0 * count * size / one.size()


func _check() -> void:
	_view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
	_view.scaling_3d_scale = 0.9
	_stand(NEAR)
	await _frames(60)
	var them := get_first_node_in_group(RayMarchImpostors.GROUP) as RayMarchImpostors
	var auto := AutoResolution.new()
	auto.target_fps = 20.0
	_view.add_child(auto)
	await _frames(60)
	_holds("by the GPU's time, %.1f ms" % auto.took_ms, auto.by_gpu and auto.took_ms > 0.0)
	_holds("fast enough, it stays native", auto.scale == 1.0 and _view.scaling_3d_scale == 1.0)
	_holds("impostors keep to the full size", them == null or them.fixed_scale == 1.0)
	auto.target_fps = 1000.0
	await _frames(60)
	_holds("much too slow, it goes to the lowest (%s)" % auto.scale, auto.scale == 0.5 and _view.scaling_3d_scale == 0.5)
	auto.target_fps = 20.0
	var start := Time.get_ticks_msec()
	while auto.scale < 1.0 and Time.get_ticks_msec() - start < 30000:
		await process_frame
	_holds("with time to spare it is native again, after %.1f s" % ((Time.get_ticks_msec() - start) * 1e-3), auto.scale == 1.0)
	auto.ignore_gpu_time = true
	auto.target_fps = 1000.0
	await _frames(120)
	_holds("by the frames' time it goes down too", not auto.by_gpu and auto.scale == 0.5)
	auto.target_fps = 20.0
	start = Time.get_ticks_msec()
	while auto.scale < 1.0 and Time.get_ticks_msec() - start < 60000:
		await process_frame
	_holds("and up, after %.1f s" % ((Time.get_ticks_msec() - start) * 1e-3), auto.scale == 1.0)
	auto.free()
	_holds("gone, it leaves the viewport as it was", _view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 and is_equal_approx(_view.scaling_3d_scale, 0.9)
			and (them == null or them.fixed_scale == 0.0))


func _walk() -> void:
	var results := {}
	var way_there := (FAR - NEAR) / SPEED
	var whole := 2.0 * way_there + _seconds
	var auto: AutoResolution
	var frames := {}
	var gpu := {}
	var changes := {}
	# In turns, for whatever else uses the GPU to meet all alike. The first turn only compiles, and draws the sizes once.
	for turn in 7:
		var way: String = "warm" if turn == 0 else ["native", "gpu", "frames"][(turn - 1) % 3]
		if way != "native":
			auto = AutoResolution.new()
			auto.ignore_gpu_time = way == "frames"
			_view.add_child(auto)
		_stand(FAR)
		await _frames(90)
		var before := _view.scaling_3d_scale
		var start := Time.get_ticks_usec()
		var last := start
		var changed := []
		while true:
			await process_frame
			var now := Time.get_ticks_usec()
			var at := (now - start) * 1e-6
			if at > whole:
				break
			frames.get_or_add(way, []).append((now - last) * 1e-3)
			last = now
			_stand(clampf(FAR - SPEED * minf(at, whole - at), NEAR, FAR))
			gpu.get_or_add(way, []).append(RenderingServer.viewport_get_measured_render_time_gpu(_view.get_viewport_rid()))
			if _view.scaling_3d_scale != before:
				before = _view.scaling_3d_scale
				changed.append([snappedf(at, 0.01), snappedf(before, 0.01)])
		changes.get_or_add(way, []).append(changed)
		if auto != null:
			auto.free()
			auto = null
	for way: String in ["native", "gpu", "frames"]:
		var late: int = frames[way].filter(func(ms: float) -> bool: return ms > 20.0).size()
		frames[way].sort()
		gpu[way].sort()
		results[way] = {"frames": frames[way].size(), "late": late, "frame_ms": [_part(frames[way], 0.5), _part(frames[way], 0.95), _part(frames[way], 1.0)],
				"gpu_ms": [_part(gpu[way], 0.5), _part(gpu[way], 0.95), _part(gpu[way], 1.0)], "changes": changes[way]}
		print("auto_test: %-6s %s %s: %d frames, %d over 20 ms; frame median, 95%%, most %s; GPU %s; scale %s" % [way, _scene, _preset, frames[way].size(), late,
				results[way].frame_ms, results[way].gpu_ms, changes[way]])
	var f := FileAccess.open(_out.path_join("%s_%s%s.json" % [_scene, _preset, "_vsync" if _vsync else ""]), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "ms": results}, "\t") + "\n")


func _stand_still() -> void:
	_stand(NEAR)
	for by_frames in 2:
		var auto := AutoResolution.new()
		auto.ignore_gpu_time = by_frames == 1
		_view.add_child(auto)
		var start := Time.get_ticks_usec()
		var last := start
		var before := 1.0
		var changes := []
		var spent := {}
		var late := 0
		while Time.get_ticks_usec() - start < 20e6:
			await process_frame
			var now := Time.get_ticks_usec()
			spent[before] = spent.get(before, 0.0) + (now - last) / 20e6
			late += int(now - last > 20000)
			last = now
			if auto.scale != before:
				before = auto.scale
				changes.append([snappedf((now - start) * 1e-6, 0.1), before])
		for scale: float in spent:
			spent[scale] = snappedf(spent[scale], 0.01)
		print("auto_test: stand, by the %s: scale %s, part of the time at each %s, %d frames over 20 ms" % ["frames" if by_frames else "GPU", changes, spent, late])
		auto.free()


func _part(sorted: Array, part: float) -> float:
	return snappedf(sorted[mini(int(sorted.size() * part), sorted.size() - 1)], 0.01)


func _swap() -> void:
	_stand(NEAR)
	_view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	var steps := AutoResolution.STEPS.slice(0, 4)
	var over := {}
	var usual := []
	for round in 9:
		for i in 6:
			var from: int = [0, 1, 2, 3, 2, 1][i]
			var to: int = [1, 2, 3, 2, 1, 0][i]
			_view.scaling_3d_scale = steps[from]
			await _frames(20)
			var times: Array[float] = []
			var last := Time.get_ticks_usec()
			for f in 30:
				if f == 10:
					_view.scaling_3d_scale = steps[to]
				await process_frame
				var now := Time.get_ticks_usec()
				times.append((now - last) * 1e-3)
				last = now
			var calm := times.slice(0, 10) if steps[from] > steps[to] else times.slice(20)
			calm.sort()
			# The slowest of those at the change, over the larger size's usual.
			var key := "%s > %s" % [steps[from], steps[to]]
			if round > 0:
				over.get_or_add(key, []).append(times.slice(10, 16).max() - calm[5])
				usual.append((times.slice(2, 8) if steps[from] > steps[to] else times.slice(22, 28)).max() - calm[5])
	usual.sort()
	print("auto_test: swap, with no change the slowest of 6 frames is %.1f ms over, at most %.1f" % [usual[usual.size() / 2], usual.back()])
	for key: String in over:
		over[key].sort()
		print("auto_test: swap %-12s %.1f ms over the usual frame, at most %.1f" % [key, over[key][over[key].size() / 2], over[key].back()])


func _look() -> void:
	_thing._set_all("life_speed", 0.0)
	_view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	var them := get_first_node_in_group(RayMarchImpostors.GROUP) as RayMarchImpostors
	if them != null:
		them.fixed_scale = 1.0
	_stand(NEAR)
	await _frames(60)
	var native := await _picture()
	var shots := [native]
	for way: Array in [[1.0, 1.0], [1.0, 2.0], [0.77, 0.5], [0.67, 0.5], [0.5, 0.5]]:
		_view.scaling_3d_scale = way[0]
		_thing._set_all("hit_pixels", way[1])
		await _frames(4)
		shots.append(await _picture())
		print("auto_test: look %s scale %s, hit_pixels %s: %.2f%% of the pixels are off from native" % [_preset, way[0], way[1], _off(shots.back(), native)])
	# In turns, against the GPU's heat and whatever else uses it.
	var gpu := {}
	for round in 6:
		for hit: float in [0.5, 1.0, 2.0]:
			_thing._set_all("hit_pixels", hit)
			_view.scaling_3d_scale = 1.0
			for f in 14:
				await process_frame
				if round > 0 and f > 5:
					gpu.get_or_add(hit, []).append(RenderingServer.viewport_get_measured_render_time_gpu(_view.get_viewport_rid()))
	for hit: float in gpu:
		gpu[hit].sort()
		print("auto_test: look, native with hit_pixels %s: GPU %.2f ms" % [hit, gpu[hit][gpu[hit].size() / 2]])
	_view.scaling_3d_scale = 1.0
	_thing._set_all("hit_pixels", 0.5)
	const CUT := Vector2i(640, 400)
	var sheet := Image.create(CUT.x * 3, CUT.y * 2, false, native.get_format())
	for i in shots.size():
		sheet.blit_rect(shots[i], Rect2i((FULL / 2 - CUT) / 2, CUT), Vector2i(i % 3, i / 3) * CUT)
	sheet.save_png(_out.path_join("look_%s.png" % _preset))
	# A slow move, native, and again with a step every 12 frames, down and up.
	var dir := _out.path_join("look")
	DirAccess.make_dir_recursive_absolute(dir)
	var scales := [1.0, 0.77, 0.67, 0.5, 0.67, 0.77, 1.0]
	var usual: Array[float] = []
	for stepped in 2:
		var before: Image
		for f in 84:
			_stand(NEAR + 0.3 - f * 0.003)
			_view.scaling_3d_scale = scales[f / 12] if stepped == 1 else 1.0
			var img := await _picture()
			if before != null:
				var off := _off(img, before)
				if stepped == 0:
					usual.append(off)
				elif f % 12 == 0:
					print("auto_test: look, to %s: %.2f%% change, where native has %.2f%%; lightness x %.4f" % [scales[f / 12], off, usual[f - 1], _lightness(img) / _lightness(before)])
			if stepped == 1:
				img.save_png(dir.path_join("%03d.png" % f))
			before = img
	usual.sort()
	print("auto_test: look, native from frame to frame: %.2f%% change, at most %.2f%%" % [usual[usual.size() / 2], usual.back()])


func _picture() -> Image:
	await RenderingServer.frame_post_draw
	# The middle will do, and is four times as fast.
	var img := _view.get_texture().get_image().get_region(Rect2i(FULL / 4, FULL / 2))
	img.convert(Image.FORMAT_RGB8)
	return img


func _lightness(img: Image) -> float:
	var small := img.duplicate() as Image
	small.resize(64, 36, Image.INTERPOLATE_TRILINEAR)
	var sum := 0.0
	for v in small.get_data():
		sum += v
	return sum
