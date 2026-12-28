extends Node
## Captures still screenshots of test scenes and, with --bench, measures frame times
## along each scene's benchmark path.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . res://Tools/capture/capture.tscn -- [options]
##
## Options (all optional):
##   --scenes <dir>     folder holding one sub-folder per scene, each with <Name>/<Name>.tscn
##                      (default res://Scenes/Baseline)
##   --out <dir>        where PNGs and bench.json go (default res://Screenshots/baseline)
##   --only <A,B>       only these scenes, by folder name
##   --size <WxH>       render size of the captures (default 1920x1080)
##   --settle <n>       frames to wait after switching camera before a capture (default 60)
##   --bench            also run the benchmark flythrough of each scene
##   --no-stills        skip the stills (with --bench: benchmark only)
##   --animate          leave wind and other TIME-driven shader motion running
##   --video            record the benchmark flythrough of each scene as <out>/<Scene>/bench.mp4
##                      (needs ffmpeg on PATH; not combined with --bench, which times frames)
##   --fps <n>          frame rate of the video (default 30)
##   --seconds <n>      length of the video (default: the path's "bench_seconds")
##   --crf <n>          H.264 quality of the video, lower is better (default 20)
##   --upscale <kind>   off, bilinear, fsr1 or fsr2: how the 3D view is brought to the full
##                      size, instead of the project's own setting
##   --scale <x>        the part of the full size the 3D view is drawn at, with --upscale
##                      (default 1.0)
##   --taa              temporal antialiasing at full size, instead of --upscale
## With fsr2 or --taa, pass Godot's --fixed-fps <fps> before the "--" for a clip.
##
## A video renders every frame of the flythrough in order, the camera placed by frame index
## rather than by the clock, so a clip is the same on any machine. For TIME-driven motion
## in a clip (--animate), also pass Godot's own --fixed-fps <fps> before the "--", so that
## shader time advances by one video frame a step.
##
## A scene is captured from every Camera3D whose name starts with "Shot_", into
## <out>/<Scene>/<Shot>.png. Its benchmark is a Path3D named "BenchPath" holding a
## PathFollow3D with a Camera3D; the path's metadata gives "bench_seconds" (the length of
## the flythrough, default 20) and optionally "look_target" (a world-space Vector3 the
## camera keeps facing - otherwise it faces along the path).
##
## The scene is rendered in a SubViewport of a fixed size, so captures do not depend on the
## size of the window or the screen.

const ViewScaling := preload("res://Tools/view_scaling.gd")
const DEFAULT_SCENES := "res://Scenes/Baseline"
const DEFAULT_OUT := "res://Screenshots/baseline"
const BENCH_WARMUP_SECONDS := 2.0
const VIDEO_FRAMES_DIR := "user://capture_video"
const VIDEO_FRAMES_KEEP_SECONDS := 24 * 60 * 60

var _scenes_dir := DEFAULT_SCENES
var _out_dir := DEFAULT_OUT
var _only: PackedStringArray = []
var _size := Vector2i(1920, 1080)
var _settle := 60
var _bench := false
var _stills := true
var _animate := false
var _video := false
var _fps := 30
var _seconds := 0.0
var _crf := 20
# One of ViewScaling.KINDS, or empty to follow the project settings.
var _upscale := ""
var _scale := 1.0

var _viewport: SubViewport
var _errors := 0


func _ready() -> void:
	_parse_args(OS.get_cmdline_user_args())
	_viewport = SubViewport.new()
	_viewport.size = _size
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# Match the project's own anti-aliasing and scaling, so a capture looks like the game.
	_viewport.msaa_3d = ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0)
	_viewport.screen_space_aa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/screen_space_aa", 0)
	_viewport.use_taa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa", false)
	_viewport.use_debanding = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_debanding", false)
	_viewport.scaling_3d_mode = ProjectSettings.get_setting("rendering/scaling_3d/mode", 0)
	_viewport.scaling_3d_scale = ProjectSettings.get_setting("rendering/scaling_3d/scale", 1.0)
	if _upscale != "":
		ViewScaling.apply(_viewport, _upscale, _scale)
	add_child(_viewport)

	var preview := TextureRect.new()
	preview.texture = _viewport.get_texture()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(preview)

	_run.call_deferred()


func _parse_args(args: PackedStringArray) -> void:
	var i := 0
	while i < args.size():
		var a := args[i]
		var value := args[i + 1] if i + 1 < args.size() else ""
		match a:
			"--scenes":
				_scenes_dir = value; i += 1
			"--out":
				_out_dir = value; i += 1
			"--only":
				_only = value.split(",", false); i += 1
			"--size":
				var parts := value.split("x")
				_size = Vector2i(int(parts[0]), int(parts[1])); i += 1
			"--settle":
				_settle = int(value); i += 1
			"--bench":
				_bench = true
			"--no-stills":
				_stills = false
			"--animate":
				_animate = true
			"--video":
				_video = true
			"--fps":
				_fps = maxi(1, int(value)); i += 1
			"--seconds":
				_seconds = float(value); i += 1
			"--crf":
				_crf = clampi(int(value), 0, 51); i += 1
			"--upscale":
				if value in ViewScaling.KINDS:
					_upscale = value
				else:
					_fail("--upscale takes one of %s" % ", ".join(ViewScaling.KINDS))
				i += 1
			"--scale":
				_scale = clampf(float(value), 0.1, 1.0); i += 1
			"--taa":
				_upscale = "taa"
			_:
				push_warning("capture: unknown argument %s" % a)
		i += 1


func _run() -> void:
	var scenes := _find_scenes()
	if scenes.is_empty():
		_fail("no scenes found under %s" % _scenes_dir)
	var out_abs := ProjectSettings.globalize_path(_out_dir)
	DirAccess.make_dir_recursive_absolute(out_abs)

	var bench_results := {}
	for scene_path in scenes:
		var name := scene_path.get_file().get_basename()
		print("capture: %s" % name)
		var packed := load(scene_path) as PackedScene
		if packed == null:
			_fail("cannot load %s" % scene_path)
			continue
		var root := packed.instantiate()
		_viewport.add_child(root)
		if _upscale != "":
			ViewScaling.tell_shaders(root, _upscale, _scale)
		if not _animate:
			_freeze_shader_time(root)
		if _stills:
			await _capture_stills(root, name, out_abs.path_join(name))
		if _video:
			await _record_video(root, name, out_abs.path_join(name))
		if _bench:
			var result := await _run_bench(root, name)
			if not result.is_empty():
				bench_results[name] = result
		root.queue_free()
		await get_tree().process_frame

	if _bench:
		_write_bench(out_abs.path_join("bench.json"), bench_results)
	print("capture: done, %d error(s)" % _errors)
	get_tree().quit(1 if _errors > 0 else 0)


## Each scene is <dir>/<Name>/<Name>.tscn; other .tscn files in its folder are its parts.
func _find_scenes() -> PackedStringArray:
	var found: PackedStringArray = []
	var dir := DirAccess.open(_scenes_dir)
	if dir == null:
		return found
	var folders := dir.get_directories()
	folders.sort()
	for folder in folders:
		if not _only.is_empty() and not _only.has(folder):
			continue
		var path := _scenes_dir.path_join(folder).path_join(folder + ".tscn")
		if ResourceLoader.exists(path):
			found.append(path)
		else:
			push_warning("capture: %s has no %s.tscn, skipped" % [folder, folder])
	return found


func _capture_stills(root: Node, scene_name: String, out_dir: String) -> void:
	var shots: Array[Camera3D] = []
	for node in root.find_children("Shot_*", "Camera3D", true, false):
		shots.append(node as Camera3D)
	shots.sort_custom(func(a: Camera3D, b: Camera3D) -> bool: return a.name < b.name)
	if shots.is_empty():
		_fail("%s has no Shot_* cameras" % scene_name)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	for cam in shots:
		cam.make_current()
		for i in _settle:
			await RenderingServer.frame_post_draw
		var image := _viewport.get_texture().get_image()
		if not _has_pixels(image):
			_fail("%s/%s: no image to save (rendering device lost?)" % [scene_name, cam.name])
			continue
		var file := out_dir.path_join(String(cam.name) + ".png")
		var err := image.save_png(file)
		if err != OK:
			_fail("cannot write %s (error %d)" % [file, err])
		else:
			print("capture:   %s" % file)


## Finds a scene's BenchPath. Returns {} when there is none or it is incomplete, otherwise
## "seconds" (the length of the flythrough), "camera" and "place", a Callable that moves the
## camera to a progress ratio along the path.
func _find_bench_path(root: Node, scene_name: String, purpose: String) -> Dictionary:
	var path := root.find_child("BenchPath", true, false) as Path3D
	if path == null:
		push_warning("capture: %s has no BenchPath, %s" % [scene_name, purpose])
		return {}
	var follow: PathFollow3D = null
	for c in path.get_children():
		if c is PathFollow3D:
			follow = c
	var cam: Camera3D = null
	if follow:
		for c in follow.get_children():
			if c is Camera3D:
				cam = c
	if cam == null:
		_fail("%s: BenchPath needs a PathFollow3D with a Camera3D" % scene_name)
		return {}
	var has_target := path.has_meta("look_target")
	var target: Vector3 = path.get_meta("look_target", Vector3.ZERO)
	var place := func(ratio: float) -> void:
		follow.progress_ratio = ratio
		if has_target:
			cam.look_at(target, Vector3.UP)
	return {
		"seconds": float(path.get_meta("bench_seconds", 20.0)),
		"camera": cam,
		"place": place,
	}


## Flies the BenchPath camera one step a frame and encodes the frames as bench.mp4. Every
## step renders exactly one frame, so effects that keep state from frame to frame see the
## whole sequence.
func _record_video(root: Node, scene_name: String, out_dir: String) -> void:
	var found := _find_bench_path(root, scene_name, "no video")
	if found.is_empty():
		return
	var cam: Camera3D = found.camera
	var place: Callable = found.place
	var seconds := _seconds if _seconds > 0.0 else float(found.seconds)
	var frames := maxi(2, int(round(seconds * _fps)))

	# The process id keeps apart the frames of clips of one scene recorded at the same time.
	# The system reuses ids, so the folder may still hold the frames of an older run.
	var frames_root := ProjectSettings.globalize_path(VIDEO_FRAMES_DIR)
	_remove_old_frames(frames_root)
	var tmp := frames_root.path_join("%s_%d" % [scene_name, OS.get_process_id()])
	_remove_frames(tmp)
	DirAccess.make_dir_recursive_absolute(tmp)
	DirAccess.make_dir_recursive_absolute(out_dir)

	cam.make_current()
	place.call(0.0)
	for i in _settle:
		await RenderingServer.frame_post_draw
	for i in frames:
		place.call(float(i) / (frames - 1))
		await RenderingServer.frame_post_draw
		var file := tmp.path_join("frame_%05d.png" % i)
		var image := _viewport.get_texture().get_image()
		if not _has_pixels(image):
			_fail("%s: no image for frame %d (rendering device lost?)" % [scene_name, i])
			_remove_frames(tmp)
			return
		var err := image.save_png(file)
		if err != OK:
			_fail("cannot write %s (error %d)" % [file, err])
			_remove_frames(tmp)
			return

	var video := out_dir.path_join("bench.mp4")
	var output := []
	var code := OS.execute("ffmpeg", [
		"-y", "-loglevel", "error", "-framerate", str(_fps),
		"-i", tmp.path_join("frame_%05d.png"),
		"-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", str(_crf), "-movflags", "+faststart",
		video,
	], output, true)
	if code != OK:
		_fail("%s: ffmpeg failed (exit %d), frames left in %s: %s" % [scene_name, code, tmp, "".join(output)])
		return
	_remove_frames(tmp)
	print("capture:   %s (%d frames, %.1f s at %d fps)" % [video, frames, float(frames) / _fps, _fps])


## Removes a folder of video frames, if it is there.
func _remove_frames(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


## Removes the frames left by runs that were killed or whose ffmpeg failed, as no later run
## uses their folder. Only their age tells them from the frames of a run in progress.
func _remove_old_frames(frames_root: String) -> void:
	if not DirAccess.dir_exists_absolute(frames_root):
		return
	var now := Time.get_unix_time_from_system()
	for folder in DirAccess.get_directories_at(frames_root):
		var dir := frames_root.path_join(folder)
		var first := dir.path_join("frame_00000.png")
		if not FileAccess.file_exists(first):
			continue
		if now - FileAccess.get_modified_time(first) > VIDEO_FRAMES_KEEP_SECONDS:
			_remove_frames(dir)


func _run_bench(root: Node, scene_name: String) -> Dictionary:
	var found := _find_bench_path(root, scene_name, "not benchmarked")
	if found.is_empty():
		return {}
	var cam: Camera3D = found.camera
	var place: Callable = found.place
	var seconds: float = found.seconds

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var rid := _viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	cam.make_current()

	# Warm up at the start of the path: shader compilation and streaming happen here and
	# would otherwise show up as stutter in the first frames measured.
	place.call(0.0)
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < int(BENCH_WARMUP_SECONDS * 1e6):
		await RenderingServer.frame_post_draw

	var frame_ms: PackedFloat32Array = []
	var gpu_ms: PackedFloat32Array = []
	var draw_calls := 0
	var primitives := 0
	var samples := 0
	start = Time.get_ticks_usec()
	var last := start
	while true:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frame_ms.append((now - last) / 1000.0)
		gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		draw_calls += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
		primitives += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		samples += 1
		last = now
		var t := (now - start) / 1e6
		if t >= seconds:
			break
		place.call(t / seconds)
	RenderingServer.viewport_set_measure_render_time(rid, false)

	var sorted := frame_ms.duplicate()
	sorted.sort()
	var total := 0.0
	for v in frame_ms:
		total += v
	var gpu_total := 0.0
	for v in gpu_ms:
		gpu_total += v
	var avg := total / frame_ms.size()
	# The 1% low is the average frame rate over the slowest 1% of frames.
	var worst := maxi(1, frame_ms.size() / 100)
	var worst_total := 0.0
	for i in worst:
		worst_total += sorted[sorted.size() - 1 - i]
	var result := {
		"seconds": seconds,
		"frames": frame_ms.size(),
		"avg_fps": 1000.0 / avg,
		"avg_ms": avg,
		"p50_ms": _percentile(sorted, 0.50),
		"p95_ms": _percentile(sorted, 0.95),
		"p99_ms": _percentile(sorted, 0.99),
		"max_ms": sorted[sorted.size() - 1],
		"low_1pct_fps": 1000.0 / (worst_total / worst),
		"avg_gpu_ms": gpu_total / gpu_ms.size(),
		"avg_draw_calls": draw_calls / samples,
		"avg_primitives": primitives / samples,
	}
	print("capture:   bench %.1f fps avg, %.2f ms p95, gpu %.2f ms" % [result.avg_fps, result.p95_ms, result.avg_gpu_ms])
	return result


func _percentile(sorted: PackedFloat32Array, p: float) -> float:
	return sorted[clampi(int(round(p * (sorted.size() - 1))), 0, sorted.size() - 1)]


func _write_bench(file: String, scenes: Dictionary) -> void:
	var report := {
		"captured": Time.get_datetime_string_from_system(true) + "Z",
		"godot": Engine.get_version_info().string,
		"adapter": RenderingServer.get_video_adapter_name(),
		"adapter_vendor": RenderingServer.get_video_adapter_vendor(),
		"api": RenderingServer.get_video_adapter_api_version(),
		"driver": ProjectSettings.get_setting("rendering/rendering_device/driver.windows", ""),
		"size": [_size.x, _size.y],
		"upscale": _upscale if _upscale != "" else "project",
		"scale": _viewport.scaling_3d_scale,
		"scenes": scenes,
	}
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		_fail("cannot write %s" % file)
		return
	f.store_string(JSON.stringify(report, "  ", false) + "\n")
	print("capture:   %s" % file)


## Wind, cloud drift and animated tints are driven by TIME, which keeps running however the
## engine's time scale is set. For repeatable stills (and comparable experiment captures)
## every shader uniform that scales that motion is set to zero - in memory only, nothing is
## saved.
func _freeze_shader_time(root: Node) -> void:
	var materials := {}
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		_collect(materials, gi.material_override)
		_collect(materials, gi.material_overlay)
		var mesh: Mesh = null
		if gi is MeshInstance3D:
			mesh = (gi as MeshInstance3D).mesh
			if gi is FractalObject and mesh:
				# Its materials are not in its properties.
				for s in mesh.get_surface_count():
					_collect(materials, (gi as FractalObject).get_carved_material(s))
			for s in (gi as MeshInstance3D).get_surface_override_material_count():
				_collect(materials, (gi as MeshInstance3D).get_surface_override_material(s))
		elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh:
			mesh = (gi as MultiMeshInstance3D).multimesh.mesh
		if mesh:
			for s in mesh.get_surface_count():
				_collect(materials, mesh.surface_get_material(s))
	for node in root.find_children("*", "WorldEnvironment", true, false):
		var env := (node as WorldEnvironment).environment
		if env and env.sky:
			_collect(materials, env.sky.sky_material)
	# A FractalObject's first pass and wrap have materials of their own, in viewports inside it. If
	# they went on moving, its rays would start where the thing no longer is, so the object is told,
	# which passes it on to all that draws it. Its own materials are still set below: at an intensity
	# between 0 and 1 what the object is told may be blended with something else.
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		var object := node as FractalObject
		if object == null or object.mesh == null:
			continue
		for s in object.mesh.get_surface_count():
			var stopped := _stopped_values(object.get_carved_material(s))
			for uname: String in stopped:
				object.set_carved_parameter(s, uname, stopped[uname])
	for mat: ShaderMaterial in materials:
		var stopped := _stopped_values(mat)
		for uname: String in stopped:
			mat.set_shader_parameter(uname, stopped[uname])


## The uniforms that make a material move, each with the value at which it stands still.
func _stopped_values(mat: ShaderMaterial) -> Dictionary:
	var stopped := {}
	if mat == null or mat.shader == null:
		return stopped
	for u in mat.shader.get_shader_uniform_list():
		var uname: String = u.name
		if uname.contains("speed") or uname == "wind_strength" or uname == "gust_strength":
			match u.type:
				TYPE_FLOAT: stopped[uname] = 0.0
				TYPE_VECTOR2: stopped[uname] = Vector2.ZERO
				TYPE_VECTOR3: stopped[uname] = Vector3.ZERO
	return stopped


func _collect(into: Dictionary, mat: Material) -> void:
	while mat:
		if mat is ShaderMaterial and (mat as ShaderMaterial).shader:
			into[mat] = true
		mat = mat.next_pass


## Reading the viewport back gives null when the GPU readback fails - after the rendering
## device was lost, every one does - and save_png on it would end the scene's coroutine with
## a script error the error count never sees.
func _has_pixels(image: Image) -> bool:
	return image != null and not image.is_empty()


func _fail(message: String) -> void:
	_errors += 1
	push_error("capture: " + message)
