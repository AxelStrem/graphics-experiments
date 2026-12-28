extends SceneTree
## Checks the fractal sets (sdf_sets.gdshaderinc, sdf_free.gdshaderinc), looks at them and
## times them. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/sets_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--seconds <n>]
##
## Modes (default --out res://Screenshots/raymarch_sets):
##   check     what FractalObject promises of a set that stands free; fails if any does not hold
##   sheet     every preset with a set: sheet.png
##   overstep  how many pixels change when the steps are a quarter as long, or --short <part>:
##             of the whole set, from close by, and along its side; pictures of the worst
##   grow      a few sets at rising intensity: grow.png
##   motion    the presets that move, each for 4 s from a still camera, <out>/motion/<preset>/,
##             and the walk up to the gallery's giant, <out>/motion/walk/: frames for
##             motion.py. Needs --fixed-fps 60 before the "--"
##   bench     GPU ms of each preset filling the view at 1920x1080, with the shadows it casts
##             and without the set; and of the galleries and Blockout's sets at their shots, also
##             at 3840x2160 native and with FSR 1 at 0.5. Each is the fastest frame of many
##             bursts taken in turn, the one least disturbed by other programs: sets_bench.json.
##             --only sets or scenes does one half, for sets_bench_<half>.json

const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const GALLERY := "res://Scenes/Experiments/RayMarchGallery/Gallery/Gallery.tscn"
const UNEVEN := "res://Scenes/Experiments/RayMarchUneven/Gallery/Gallery.tscn"
const WALLS := "res://Scenes/Experiments/RayMarchSets/Blockout/Blockout.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
const ALBEDO := Color(0.72, 0.6, 0.45)
## Half the free sets' hull.
const HALF := 1.5
## A pixel counts as changed from here on.
const CHANGED := 0.12

var _out := "res://Screenshots/raymarch_sets"
var _presets: PackedStringArray = []
var _seconds := 45.0
var _only := ""
var _short := 0.25
var _failed := 0


func _initialize() -> void:
	var mode := "check"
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
			"--only":
				_only = args[i + 1]; i += 1
			"--short":
				_short = float(args[i + 1]); i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	if mode != "check":
		DirAccess.make_dir_recursive_absolute(_out)
	if _presets.is_empty():
		for f in DirAccess.get_files_at(PRESETS):
			if (load(PRESETS.path_join(f)) as RayMarchPreset).family >= RayMarchPreset.Family.BULB:
				_presets.append(f.get_basename())
	await process_frame
	match mode:
		"check":
			await _check()
		"sheet":
			await _sheet()
		"overstep":
			await _overstep()
		"grow":
			await _grow()
		"motion":
			await _motion()
		"bench":
			await _bench()
		_:
			printerr("sets_test: no mode %s" % mode)
			_failed = 1
	quit(1 if _failed else 0)


func _viewport(size: Vector2i, view := "off", scale := 1.0) -> SubViewport:
	var vp := SubViewport.new()
	ViewScaling.apply(vp, view, scale)
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


func _picture(vp: SubViewport, frames := 6) -> Image:
	for f in frames:
		await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()


## Empty ground in Blockout's light, the sun behind the camera: [viewport, camera].
func _stage(size: Vector2i) -> Array:
	var vp := _viewport(size)
	var scene := (load(BLOCKOUT) as PackedScene).instantiate()
	vp.add_child(scene)
	scene.get_node("Blocks").free()
	scene.get_node("Props").free()
	(scene.get_node("Sun") as Node3D).rotation_degrees = Vector3(-38, 32, 0)
	var cam := Camera3D.new()
	cam.near = 0.02
	scene.add_child(cam)
	cam.make_current()
	return [vp, cam]


func _preset(title: String, still := false) -> RayMarchPreset:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchPreset).duplicate() as RayMarchPreset
	if still:
		p.breathe_rate = 0.0
		p.spin_speed = 0.0
		p.run_rate = 0.0
		p.warp_rate = 0.0
		p.drift_speed = 0.0
	return p


## A preset on a hull that suits it, its lowest point on the ground.
func _put(under: Node, preset: RayMarchPreset) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	if preset.free_standing and preset.family != RayMarchPreset.Family.PATH and preset.core_blend == 0.0:
		var ball := SphereMesh.new()
		ball.radius = HALF
		ball.height = 2.0 * HALF
		mi.mesh = ball
	else:
		var box := BoxMesh.new()
		box.size = Vector3.ONE * 2.0 * HALF if preset.free_standing else Vector3(4, 4, 4)
		mi.mesh = box
	mi.position.y = mi.mesh.get_aabb().size.y * 0.5
	mi.material_override = RayMarchSolid.material_for(mi.mesh, ALBEDO, preset)
	under.add_child(mi)
	return mi


func _look(cam: Camera3D, from: Vector3, to: Vector3, fov: float) -> void:
	cam.fov = fov
	cam.look_at_from_position(from, to)


func _label(vp: SubViewport, size: int) -> Label:
	var label := Label.new()
	label.position = Vector2(8, 4)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	vp.add_child(label)
	return label


func _sheet() -> void:
	const COLUMNS := 5
	var size := Vector2i(480, 480)
	var stage := _stage(size)
	var label := _label(stage[0], 20)
	var sheet := Image.create_empty(size.x * COLUMNS, size.y * ceili(_presets.size() / float(COLUMNS)), false, Image.FORMAT_RGB8)
	for i in _presets.size():
		label.text = _presets[i]
		var mi := _put(stage[0], _preset(_presets[i], true))
		var middle := mi.position
		_look(stage[1], middle + Vector3(2.6, 1.4, 6.6) * middle.y / HALF, middle, 30)
		var img: Image = await _picture(stage[0])
		img.convert(Image.FORMAT_RGB8)
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, size), Vector2i(i % COLUMNS, i / COLUMNS) * size)
		mi.free()
	sheet.save_png(_out.path_join("sheet.png"))
	print("sets_test: sheet.png: ", ", ".join(_presets))


func _overstep() -> void:
	var size := Vector2i(640, 480)
	var stage := _stage(size)
	for title in _presets:
		var report := ""
		var got := {}
		for short in [false, true]:
			var p := _preset(title, true)
			if short:
				p.relaxation *= _short
				p.max_steps = roundi(375.0 / _short)
			var mi := _put(stage[0], p)
			# Not to compare the shadows' own cap on steps.
			mi.material_override.set_shader_parameter("shadow_steps", roundi(375.0 / _short))
			var middle := mi.position
			var wide := middle.y
			var views := {
				"whole": [middle + Vector3(2.6, 1.4, 6.6) * wide / HALF, middle, 30.0],
				"close": [middle + Vector3(0.1, 0.1, wide + 0.25), middle, 60.0],
				"grazing": [middle + Vector3(-wide - 0.3, 0.1, wide * 0.95), middle + Vector3(wide, 0, wide * 0.7), 60.0],
			}
			for v: String in views:
				_look(stage[1], views[v][0], views[v][1], views[v][2])
				var img: Image = await _picture(stage[0])
				if not short:
					got[v] = img
					continue
				var off := 0
				for y in range(0, size.y, 2):
					for x in range(0, size.x, 2):
						var a: Color = got[v].get_pixel(x, y)
						var b := img.get_pixel(x, y)
						off += int(maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > CHANGED)
				var part := 400.0 * off / (size.x * size.y)
				report += "  %s %.2f%%" % [v, part]
				if part > 1.5:
					got[v].save_png(_out.path_join("overstep_%s_%s.png" % [title, v]))
					img.save_png(_out.path_join("overstep_%s_%s_short.png" % [title, v]))
			mi.free()
		print("sets_test: overstep %-13s pixels off," % title, report)


func _holds(what: String, yes: bool) -> void:
	print("sets_test: %s  %s" % ["ok    " if yes else "FAILED", what])
	_failed += int(not yes)


func _object(under: Node, preset: String, mesh: Mesh = null) -> FractalObject:
	var o := FractalObject.new()
	if mesh == null:
		mesh = SphereMesh.new()
		mesh.radius = HALF
		mesh.height = 2.0 * HALF
	o.mesh = mesh
	o.preset = _preset(preset, true)
	o.position.y = HALF
	under.add_child(o)
	return o


## How much two pictures differ: the mean over the pixels, of 255.
func _off(a: Image, b: Image) -> float:
	return a.compute_image_metrics(b, false).mean


func _check() -> void:
	var stage := _stage(Vector2i(480, 480))
	var vp: SubViewport = stage[0]
	_look(stage[1], Vector3(2.6, HALF + 1.4, 6.6), Vector3(0, HALF, 0), 30)
	var empty := await _picture(vp)
	var o := _object(vp, "bulb")
	var full := await _picture(vp)
	_holds("a free set is seen", _off(full, empty) > 5.0)
	_holds("its hull's corner shows what is behind", full.get_pixel(110, 110).is_equal_approx(empty.get_pixel(110, 110)))
	o.intensity = 0.0
	var gone := await _picture(vp)
	_holds("intensity 0 draws nothing, not the hull", _off(gone, empty) < 0.01)
	o.intensity = 0.5
	var half := await _picture(vp)
	_holds("intensity 0.5 draws it smaller", _off(half, empty) > 1.0 and _off(half, empty) < 0.7 * _off(full, empty))
	o.intensity = 1.0
	_holds("and back", _off(await _picture(vp), full) < 0.05)
	o.shadows = FractalObject.Shadows.PLAIN
	_holds("the plain shadow is not the hull's", _off(await _picture(vp), full) < 0.05)
	o.shadows = FractalObject.Shadows.FULL
	_holds("cheap shadows are hard to tell from full ones", _off(await _picture(vp), full) < 0.5)
	o.free()
	# Scaled by the node or by its hull, a set of the same size is the same.
	var small := SphereMesh.new()
	small.radius = HALF * 0.5
	small.height = HALF
	o = _object(vp, "bulb", small)
	o.scale = Vector3.ONE * 2.0
	_holds("scaling the node is scaling the hull", _off(await _picture(vp), full) < 1.0)
	o.free()
	var torus := TorusMesh.new()
	o = _object(vp, "bulb", torus)
	_holds("a torus is no hull: a warning, and the plain mesh", o.get_carved_material() == null and not o._get_configuration_warnings().is_empty())
	o.free()
	# The distance to the camera changes the shape, and the seed keeps two apart.
	o = _object(vp, "bulb_near")
	o.preset.drift_seed = 1.0
	o.build()
	var near := await _picture(vp)
	o.pattern_seed = 0.8
	_holds("the seed tells two free sets apart", _off(await _picture(vp), near) > 1.0)
	o.free()
	for title in _presets:
		var p := _preset(title)
		var mi := _put(vp, p)
		_holds("%s has a material" % title, mi.material_override != null)
		mi.free()


func _grow() -> void:
	const TITLES: PackedStringArray = ["bulb", "julia_grown", "coral", "aizawa"]
	const STEPS: PackedFloat32Array = [0.15, 0.4, 0.7, 1.0]
	var size := Vector2i(400, 400)
	var stage := _stage(size)
	var sheet := Image.create_empty(size.x * STEPS.size(), size.y * TITLES.size(), false, Image.FORMAT_RGB8)
	_look(stage[1], Vector3(2.6, HALF + 1.4, 6.6), Vector3(0, HALF, 0), 30)
	for i in TITLES.size():
		var hull: Mesh = null
		if TITLES[i] in ["julia_grown", "aizawa"]:
			hull = BoxMesh.new()
			hull.size = Vector3.ONE * 2.0 * HALF
		var o := _object(stage[0], TITLES[i], hull)
		for k in STEPS.size():
			o.intensity = STEPS[k]
			var img: Image = await _picture(stage[0])
			img.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
		o.free()
	sheet.save_png(_out.path_join("grow.png"))
	print("sets_test: grow.png")


func _frames(vp: SubViewport, title: String, count: int, each: Callable) -> void:
	var dir := _out.path_join("motion/" + title)
	DirAccess.make_dir_recursive_absolute(dir)
	for f in range(-10, count):
		each.call(maxi(f, 0))
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	print("sets_test: motion ", title)


func _motion() -> void:
	var size := Vector2i(640, 480)
	if _only != "walk":
		var stage := _stage(size)
		for title in _presets:
			var p := _preset(title)
			if p.breathe_rate == 0.0 and p.run_rate == 0.0 and p.spin_speed == 0.0 and p.drift_speed == 0.0 and p.warp_rate == 0.0:
				continue
			var mi := _put(stage[0], p)
			_look(stage[1], mi.position + Vector3(2.6, 1.4, 6.6), mi.position, 30)
			await _frames(stage[0], title, 240, func(_f: int) -> void: pass)
			mi.free()
		(stage[0] as Node).free()
	if _only == "still":
		return
	var vp := _viewport(size)
	var scene := (load(GALLERY) as PackedScene).instantiate()
	vp.add_child(scene)
	var giant := scene.get_node("BulbNear") as Node3D
	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.make_current()
	# At 4.5 m/s, a walk.
	await _frames(vp, "walk", 300, func(f: int) -> void:
		_look(cam, Vector3(0, 1.8, giant.position.z + 34.0 - f * 4.5 / 60.0), giant.position, 60))


## The fastest frame of a short burst, in GPU ms.
func _burst(vp: SubViewport) -> float:
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var least := INF
	for f in 9:
		await RenderingServer.frame_post_draw
		if f >= 4:
			least = minf(least, RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return least


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	# [group, name, viewport, what makes it ready]
	var cases := []
	if _only != "scenes":
		var stage := _stage(FULL)
		var vp: SubViewport = stage[0]
		var all: Array[MeshInstance3D] = []
		for title in _presets:
			var mi := _put(vp, _preset(title))
			mi.visible = false
			all.append(mi)
		var show_one := func(which: MeshInstance3D) -> void:
			for mi in all:
				mi.visible = mi == which
			_look(stage[1], Vector3(1.0, 1.9, 3.6) * (which.position.y / HALF if which else 1.0), Vector3(0, which.position.y if which else HALF, 0), 50)
		cases.append(["filling the view", "nothing", vp, show_one.bind(null)])
		for i in _presets.size():
			cases.append(["filling the view", _presets[i], vp, show_one.bind(all[i])])
	if _only != "sets":
		for scene_of: Array in [["gallery", GALLERY], ["uneven gallery", UNEVEN], ["walls", WALLS], ["plain blockout", BLOCKOUT]]:
			for way: Array in [["1080p", FULL, "off", 1.0], ["4k", FULL * 2, "off", 1.0], ["4k_fsr1_50", FULL * 2, "fsr1", 0.5]]:
				var vp := _viewport(way[1], way[2], way[3])
				var scene := (load(scene_of[1]) as PackedScene).instantiate()
				vp.add_child(scene)
				for cam: Camera3D in scene.find_children("Shot_*", "Camera3D", false, false):
					cases.append(["%s %s" % [scene_of[0], way[0]], String(cam.name).trim_prefix("Shot_"), vp, cam.make_current])
	for c in cases:
		RenderingServer.viewport_set_measure_render_time(c[2].get_viewport_rid(), true)
		c[2].render_target_update_mode = SubViewport.UPDATE_DISABLED
	var least := {}
	var rounds := 0
	var start := 0
	# The first round only compiles.
	while rounds == 0 or Time.get_ticks_msec() - start < _seconds * 1000.0:
		for c in cases:
			c[3].call()
			var ms := await _burst(c[2])
			if rounds > 0:
				if not least.has(c[0]):
					least[c[0]] = {}
				least[c[0]][c[1]] = minf(least[c[0]].get(c[1], INF), ms)
		rounds += 1
		if rounds == 1:
			start = Time.get_ticks_msec()
	for g: String in least:
		for n: String in least[g]:
			least[g][n] = snappedf(least[g][n], 0.01)
		print("sets_test: %-20s " % g, least[g])
	print("sets_test: %d rounds" % (rounds - 1))
	var f := FileAccess.open(_out.path_join("sets_bench%s.json" % ("_" + _only if _only else "")), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(),
			"measured": "the fastest frame of %d bursts of 5, on a busy GPU" % (rounds - 1), "gpu_ms": least}, "\t") + "\n")
