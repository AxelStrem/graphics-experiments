extends SceneTree
## Looks at the marched trees and living things from a few centimetres, where the levels of
## sdf_detail.gdshaderinc come in, and times them there. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/close_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--seconds <n>] [--away <m,m>] [--high <pixels>] [--part <leaf|arm|body|wood>] [--set <property>=<value>,...]
##
## It looks for a leaf, needle or the like in the middle of a view from 1.5 m, and goes up to that
## one; with --part, for an arm or the body of a creature, or for the trunk of a tree or the stem of a vine. Modes (default --out res://Screenshots/raymarch_detail):
##   sheet     each preset without the new levels, above, and with them: close_<preset>.png;
##             the pictures are --high pixels high, 480 if not given: more pixels show more levels
##   overstep  how many pixels change when the steps are a quarter as long, without and with them
##   approach  a slow way up to it, and a reference drawn 4x4 as large: frames for shimmer.py and
##             motion.py, in <out>/approach/
##   motion    a still camera 15 cm away while it sways: frames for motion.py, in <out>/motion/.
##             Needs --fixed-fps 60 before the "--"
##   bench     GPU ms without and with them: close_bench.json
##
## --set changes the presets, and --param the shader's parameters, for trying things out.

const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
## A pixel counts as changed from here on.
const CHANGED := 0.12
const FOV := 60.0
## The kinds of surface there are, as both shaders number them: a leaf is a needle or a petal too.
const PARTS := {"leaf": 1.0, "arm": 2.0, "body": 3.0, "wood": 0.0}

var _out := "res://Screenshots/raymarch_detail"
var _presets: PackedStringArray = []
var _seconds := 30.0
var _away: PackedFloat64Array = [2.0, 0.5, 0.2, 0.1, 0.05]
var _high := 480
var _part := "leaf"
var _set := {}
var _param := {}


func _initialize() -> void:
	var mode := "sheet"
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1].trim_suffix("/"); i += 1
			"--preset":
				_presets = args[i + 1].split(",", false); i += 1
			"--seconds":
				_seconds = float(args[i + 1]); i += 1
			"--away":
				_away = args[i + 1].split_floats(",", false); i += 1
			"--high":
				_high = int(args[i + 1]); i += 1
			"--part":
				_part = args[i + 1]; i += 1
			"--set", "--param":
				var into := _set if args[i] == "--set" else _param
				for pair in args[i + 1].split(",", false):
					into[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	if _presets.is_empty():
		for f in DirAccess.get_files_at(PRESETS):
			var p := load(PRESETS.path_join(f))
			if p is RayMarchTreePreset or p is RayMarchLifePreset:
				_presets.append(f.get_basename())
	await process_frame
	if not mode in ["sheet", "overstep", "approach", "motion", "bench"]:
		printerr("close_test: no mode %s" % mode)
		quit(1)
		return
	await call("_" + mode)
	quit()


func _picture(vp: SubViewport, frames := 5) -> Image:
	for f in frames:
		await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()


## Empty ground in Blockout's light, the sun from the side, and a sky that stands still:
## [viewport, camera].
func _stage(size: Vector2i, view := "off", scale := 1.0) -> Array:
	var vp := SubViewport.new()
	ViewScaling.apply(vp, view, scale)
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var scene := (load(BLOCKOUT) as PackedScene).instantiate()
	vp.add_child(scene)
	scene.get_node("Blocks").free()
	scene.get_node("Props").free()
	var sun := scene.get_node("Sun") as DirectionalLight3D
	sun.rotation_degrees = Vector3(-42, 50, 0)
	sun.light_angular_distance = 0.0
	sun.directional_shadow_max_distance = 40.0
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color(0.5, 0.65, 0.85)
	plain.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	plain.ambient_light_color = Color(0.6, 0.65, 0.75)
	(scene.find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment).environment = plain
	var cam := Camera3D.new()
	cam.near = 0.02
	cam.fov = FOV
	scene.add_child(cam)
	cam.make_current()
	return [vp, cam]


## A preset in a box of its size, wide open, and still but for `moves`.
func _put(under: Node, title: String, changes := {}, moves := false) -> FractalObject:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchPreset).duplicate() as RayMarchPreset
	for of: Dictionary in [_set, changes]:
		for key: String in of:
			p.set(key, of[key])
	if not moves:
		p.set("wind_rate", 0.0)
		p.set("life_rate", 0.0)
	var o := FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	o.mesh = box
	o.preset = p
	o.position.y = box.size.y * 0.5
	under.add_child(o)
	if p is RayMarchLifePreset:
		o._set_all("open_near", 0.0)
		o._set_all("open_far", 0.0)
	for key: String in _param:
		o._set_all(key, _param[key])
	return o


## The leaf to go up to: [its place, the direction to the camera], or [] if there is nothing.
func _aim(title: String) -> Array:
	const SIZE := Vector2i(320, 320)
	var stage := _stage(SIZE)
	var vp: SubViewport = stage[0]
	var cam: Camera3D = stage[1]
	vp.use_hdr_2d = true
	var o := _put(vp, title, {"detail_levels": 0.0})
	o._set_all("debug_view", 2)
	var p := o.preset
	var to := Vector3(0, p.hull_size.y * 0.6, p.hull_size.z * 0.25)
	if p is RayMarchTreePreset:
		to = Vector3(0, p.crown_middle.y - 0.35 * p.crown_half.y, p.crown_half.z * 0.9)
	var found := [to, Vector3(0.35, 0.35, 0.87).normalized()]
	if _part == "body":
		# Below the arms, or on the bell's side.
		found = [Vector3(0, p.body_height, p.body_half.x), Vector3(0.3, 0.12, 0.95).normalized()]
	elif _part == "wood" and p is RayMarchTreePreset:
		found = [Vector3(0, 1.3, 0), Vector3(0.3, 0.1, 0.95).normalized()]
	# Again on the way there: the shape is not quite the same from closer by.
	for away: float in [1.5, 0.4, 0.12]:
		_go(cam, found, away)
		var img := await _picture(vp)
		var best := INF
		for y in range(4, SIZE.y - 4):
			for x in range(4, SIZE.x - 4):
				var c := img.get_pixel(x, y)
				# Neither the sky nor the ground is as blue as that.
				if absf(c.b - 1.0) > 0.01 or c.r < 0.02:
					continue
				var off := Vector2(x + 0.5, y + 0.5).distance_to(Vector2(SIZE) * 0.5) + (0.0 if absf(c.g - PARTS[_part]) < 0.1 else 1000.0)
				if off >= best:
					continue
				# With some surface round it, not past an edge.
				for by: Vector2i in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
					if absf(img.get_pixel(x + by.x, y + by.y).r - c.r) > 0.06 * c.r:
						off += 100.0
				if off < best:
					best = off
					var way := cam.project_ray_normal(Vector2(x + 0.5, y + 0.5))
					found = [cam.global_position + way * c.r, -way]
		if best == INF:
			found = []
			break
	vp.free()
	if found.is_empty():
		printerr("close_test: nothing to go up to on ", title)
	return found


func _go(cam: Camera3D, aim: Array, away: float) -> void:
	cam.look_at_from_position(aim[0] + aim[1] * away, aim[0])


func _sheet() -> void:
	var size := Vector2i(_high * 4 / 3, _high)
	var stage := _stage(size)
	for title in _presets:
		var aim := await _aim(title)
		if aim.is_empty():
			continue
		var sheet := Image.create_empty(size.x * _away.size(), size.y * 2, false, Image.FORMAT_RGB8)
		for row in 2:
			var o := _put(stage[0], title, {"detail_levels": 0.0} if row == 0 else {})
			for k in _away.size():
				_go(stage[1], aim, _away[k])
				var img := await _picture(stage[0])
				img.convert(Image.FORMAT_RGB8)
				sheet.blit_rect(img, Rect2i(Vector2i.ZERO, size), Vector2i(k, row) * size)
			o.free()
		sheet.save_png(_out.path_join("close_%s.png" % title))
		print("close_test: close_%s.png, from %s m" % [title, _away])


func _overstep() -> void:
	var size := Vector2i(640, 480)
	var stage := _stage(size)
	for title in _presets:
		var aim := await _aim(title)
		if aim.is_empty():
			continue
		for changes: Dictionary in [{"detail_levels": 0.0}, {}]:
			var got: Array[Image] = []
			var report := ""
			for short in [false, true]:
				var o := _put(stage[0], title, changes)
				if short:
					o._set_all("relaxation", o.preset.relaxation * 0.25)
					o._set_all("max_steps", 1500)
					o._set_all("creep", 0.0)
					o._set_all("field_margin", 100.0)
				# Not to compare the shadows' own cap on steps.
				o.shadows = FractalObject.Shadows.FULL
				for k in _away.size():
					_go(stage[1], aim, _away[k])
					var img := await _picture(stage[0])
					var which := "without" if changes else "with"
					img.save_png(_out.path_join("overstep_%s_%s_%d%s.png" % [title, which, roundi(_away[k] * 100), "_short" if short else ""]))
					if not short:
						got.append(img)
						continue
					var off := 0
					for y in range(0, size.y, 2):
						for x in range(0, size.x, 2):
							var a := got[k].get_pixel(x, y)
							var b := img.get_pixel(x, y)
							off += int(maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > CHANGED)
					report += "  %.2f m %.2f%%" % [_away[k], 400.0 * off / (size.x * size.y)]
				o.free()
			print("close_test: overstep %-16s %-8s" % [title, "without" if changes else "with"], report)


## The names are what shimmer.py goes by: <what>_<setting>, and the reference.
func _approach() -> void:
	const FRAMES := 120
	var size := Vector2i(480, 360)
	for title in _presets:
		var aim := await _aim(title)
		if aim.is_empty():
			continue
		for way: Array in [["plain", 1, {}], ["without", 1, {"detail_levels": 0.0}], ["reference", 4, {}]]:
			var stage := _stage(size * way[1])
			_put(stage[0], title, way[2])
			var dir := _out.path_join("approach/%s_%s" % [title, way[0]])
			DirAccess.make_dir_recursive_absolute(dir)
			for f in range(-8, FRAMES):
				# From 1 m to 7 cm, each frame as much nearer in proportion.
				_go(stage[1], aim, pow(0.07, maxi(f, 0) / float(FRAMES - 1)))
				await RenderingServer.frame_post_draw
				if f < 0:
					continue
				var img := (stage[0] as SubViewport).get_texture().get_image()
				if img.get_size() != size:
					img.convert(Image.FORMAT_RGBF)
					img.resize(size.x * 2, size.y * 2, Image.INTERPOLATE_BILINEAR)
					img.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
					img.convert(Image.FORMAT_RGB8)
				img.save_png(dir.path_join("%03d.png" % f))
			(stage[0] as Node).free()
		print("close_test: approach ", title)


func _motion() -> void:
	const FRAMES := 90
	for title in _presets:
		var aim := await _aim(title)
		if aim.is_empty():
			continue
		var stage := _stage(Vector2i(480, 360))
		_put(stage[0], title, {}, true)
		_go(stage[1], aim, 0.15)
		var dir := _out.path_join("motion/%s" % title)
		DirAccess.make_dir_recursive_absolute(dir)
		for f in range(-8, FRAMES):
			await RenderingServer.frame_post_draw
			if f >= 0:
				(stage[0] as SubViewport).get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
		(stage[0] as Node).free()
		print("close_test: motion ", title)


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var stage := _stage(FULL)
	var vp: SubViewport = stage[0]
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	# [title, setting, node, aim]
	var cases := []
	for title in _presets:
		var aim := await _aim(title)
		if not aim.is_empty():
			cases.append([title, "without", _put(vp, title, {"detail_levels": 0.0}), aim])
			cases.append([title, "with", _put(vp, title), aim])
	var least := {}
	var rounds := 0
	var start := 0
	# The first round only compiles.
	while rounds == 0 or Time.get_ticks_msec() - start < _seconds * 1000.0:
		for c: Array in cases:
			for other: Array in cases:
				other[2].visible = other == c
			for away in _away:
				_go(stage[1], c[3], away)
				for f in 8:
					await RenderingServer.frame_post_draw
					if rounds > 0 and f >= 3:
						var key := "%s %s" % [c[0], c[1]]
						if not least.has(key):
							least[key] = {}
						var at := "%.2f m" % away
						least[key][at] = snappedf(minf(least[key].get(at, INF), RenderingServer.viewport_get_measured_render_time_gpu(rid)), 0.01)
		rounds += 1
		if rounds == 1:
			start = Time.get_ticks_msec()
	for key: String in least:
		print("close_test: %-26s " % key, least[key])
	print("close_test: %d rounds" % (rounds - 1))
	var f := FileAccess.open(_out.path_join("close_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"measured": "the fastest frame of %d bursts of 5 at 1080p, on a busy GPU" % (rounds - 1), "gpu_ms": least}, "\t") + "\n")
