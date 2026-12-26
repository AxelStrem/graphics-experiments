extends SceneTree
## Looks at the marched trees (raymarch_tree.gdshaderinc), checks and times them. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/tree_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--seconds <n>] [--set <property>=<value>,...]
##
## Modes (default --out res://Screenshots/raymarch_trees):
##   check     what FractalObject promises of a tree; fails if any does not hold
##   sheet     each preset from four sides, and an EZ-Tree tree beside them: sheet.png
##   near      each preset from 0.6, 3, 10, 25 and 50 m: near.png
##   overstep  how many pixels change when the steps are a quarter as long
##   seeds     each preset with other seeds, to choose from: seeds_<preset>.png
##   fit       how close each tree comes to the sides of its box; fails if it is cut off
##   motion    a still camera in the wind, and a walk in under the crown and out:
##             frames in <out>/motion/. Needs --fixed-fps 60 before the "--"
##   dolly     a slow move at 10, 25 and 50 m, 1 cm a frame, against a reference drawn 4x4
##             as large: frames for shimmer.py, in <out>/dolly/
##   bench     GPU ms of one tree filling the view, and of the grove,
##             beside EZ-Tree trees: trees_bench.json
##
## --set changes the presets, and --param the shader's parameters, for trying things out.

const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const GROVE := "res://Scenes/Experiments/RayMarchTrees/Grove/Grove.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
## A pixel counts as changed from here on.
const CHANGED := 0.12

var _out := "res://Screenshots/raymarch_trees"
var _presets: PackedStringArray = []
var _seconds := 45.0
var _set := {}
var _param := {}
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
			"--set", "--param":
				var into := _set if args[i] == "--set" else _param
				for pair in args[i + 1].split(",", false):
					into[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	if mode != "check":
		DirAccess.make_dir_recursive_absolute(_out)
	if _presets.is_empty():
		for f in DirAccess.get_files_at(PRESETS):
			if load(PRESETS.path_join(f)) is RayMarchTreePreset:
				_presets.append(f.get_basename())
	await process_frame
	if not mode in ["check", "sheet", "near", "overstep", "fit", "motion", "dolly", "bench", "seeds"]:
		printerr("tree_test: no mode %s" % mode)
		quit(1)
		return
	await call("_" + mode)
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
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


## Empty ground in Blockout's light, the sun from the side: [viewport, camera].
func _stage(size: Vector2i, view := "off", scale := 1.0) -> Array:
	var vp := _viewport(size, view, scale)
	var scene := (load(BLOCKOUT) as PackedScene).instantiate()
	vp.add_child(scene)
	scene.get_node("Blocks").free()
	scene.get_node("Props").free()
	(scene.get_node("Sun") as Node3D).rotation_degrees = Vector3(-42, 50, 0)
	var cam := Camera3D.new()
	cam.near = 0.02
	scene.add_child(cam)
	cam.make_current()
	return [vp, cam]


func _preset(title: String, still := false) -> RayMarchTreePreset:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchTreePreset).duplicate() as RayMarchTreePreset
	for key: String in _set:
		p.set(key, _set[key])
	if still:
		p.wind_rate = 0.0
	return p


func _put(under: Node, preset: RayMarchTreePreset, seed_of := 0.0) -> FractalObject:
	var o := FractalObject.new()
	var box := BoxMesh.new()
	box.size = preset.hull_size
	o.mesh = box
	o.preset = preset
	o.pattern_seed = seed_of
	o.position.y = box.size.y * 0.5
	under.add_child(o)
	for key: String in _param:
		o._set_all(key, _param[key])
	return o


func _look(cam: Camera3D, from: Vector3, to: Vector3, fov: float) -> void:
	cam.fov = fov
	cam.look_at_from_position(from, to)


func _label(vp: SubViewport) -> Label:
	var label := Label.new()
	label.position = Vector2(8, 4)
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	vp.add_child(label)
	return label


func _sheet() -> void:
	const SIDES := 4
	var size := Vector2i(480, 540)
	var stage := _stage(size)
	var label := _label(stage[0])
	var rows := _presets.duplicate()
	rows.append("EZ-Tree")
	var sheet := Image.create_empty(size.x * SIDES, size.y * rows.size(), false, Image.FORMAT_RGB8)
	for i in rows.size():
		label.text = rows[i]
		var tree: Node3D
		var high := 9.0
		if rows[i] == "EZ-Tree":
			tree = EZTree.new()
			stage[0].add_child(tree)
			high = 15.0
		else:
			var p := _preset(rows[i], true)
			tree = _put(stage[0], p)
			high = maxf(p.hull_size.y, p.hull_size.x)
		for k in SIDES:
			var from := Vector3(0, 0.25, 1.9).rotated(Vector3.UP, TAU * k / SIDES + 0.3) * high
			_look(stage[1], from, Vector3(0, high * 0.48, 0), 36)
			sheet.blit_rect(await _picture(stage[0]), Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
		tree.free()
	sheet.save_png(_out.path_join("sheet.png"))
	print("tree_test: sheet.png: ", ", ".join(rows))


func _near() -> void:
	const AWAY: PackedFloat32Array = [0.6, 3.0, 10.0, 25.0, 50.0]
	var size := Vector2i(720, 540)
	var stage := _stage(size)
	var label := _label(stage[0])
	var sheet := Image.create_empty(size.x * AWAY.size(), size.y * _presets.size(), false, Image.FORMAT_RGB8)
	for i in _presets.size():
		var p := _preset(_presets[i], true)
		var o := _put(stage[0], p)
		for k in AWAY.size():
			label.text = "%s, %.1f m" % [_presets[i], AWAY[k]]
			var outer := p.crown_half.z * 0.9
			var to := Vector3(0, p.crown_middle.y - (0.35 * p.crown_half.y if k < 2 else 0.0), outer if k < 2 else 0.0)
			_look(stage[1], Vector3(0.25 * AWAY[k], maxf(to.y - 0.1 * AWAY[k], 1.7), outer + AWAY[k]), to, 60 if k < 3 else 40)
			sheet.blit_rect(await _picture(stage[0]), Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
		o.free()
	sheet.save_png(_out.path_join("near.png"))
	print("tree_test: near.png")


func _fit() -> void:
	const PIXELS := 512
	# Nothing but the tree: Blockout's clouds move.
	var vp := _viewport(Vector2i.ONE * PIXELS)
	var cam := Camera3D.new()
	vp.add_child(cam)
	cam.near = 0.01
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	for title in _presets:
		var p := _preset(title)
		var span := maxf(p.hull_size.x, p.hull_size.y) * 1.6
		cam.size = span
		var most := Vector3.ZERO
		# Several trees, and with the wind, in a box with room to spare.
		for k in 6:
			var empty := {}
			var o: FractalObject
			for seen in [false, true]:
				if seen:
					o = _put(vp, p, k / 7.0)
					var box := BoxMesh.new()
					box.size = Vector3(span, p.hull_size.y, span)
					o.mesh = box
					o.build()
				for view: Vector3 in [Vector3.BACK, Vector3.RIGHT]:
					# Close to the box, for all the twigs to be there.
					cam.look_at_from_position(Vector3.UP * span * 0.5 + view * (span * 0.5 + 0.5), Vector3.UP * span * 0.5)
					var img := await _picture(vp, 4)
					if not seen:
						empty[view] = img
						continue
					for y in PIXELS:
						for x in PIXELS:
							if img.get_pixel(x, y).is_equal_approx(empty[view].get_pixel(x, y)):
								continue
							var off := absf((x + 0.5) / PIXELS - 0.5) * span
							most.y = maxf(most.y, (1.0 - (y + 0.5) / PIXELS) * span)
							if view == Vector3.BACK:
								most.x = maxf(most.x, off)
							else:
								most.z = maxf(most.z, off)
			o.free()
		var needs := Vector3(2.0 * most.x, most.y, 2.0 * most.z)
		var fits := needs.x <= p.hull_size.x and needs.z <= p.hull_size.z and needs.y <= p.hull_size.y
		_failed += int(not fits)
		print("tree_test: fit %-12s needs %.1v, has %.1v%s" % [title, needs, p.hull_size, "" if fits else "  CUT OFF"])


func _overstep() -> void:
	var size := Vector2i(640, 480)
	var stage := _stage(size)
	# The clouds move between two pictures.
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color(0.5, 0.65, 0.85)
	plain.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	plain.ambient_light_color = Color(0.6, 0.65, 0.75)
	((stage[0] as Node).find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment).environment = plain
	for title in _presets:
		var report := ""
		var got := {}
		for short in [false, true]:
			var p := _preset(title, true)
			if short:
				p.relaxation *= 0.25
				p.max_steps = 1500
				_param.field_margin = 100.0
				_param.creep = 0.0
				# And with nothing left out for being far from its branch's ball.
				_param.crown_balls = PackedVector2Array(range(12).map(func(_i: int) -> Vector2: return Vector2(2.0, 5.0)))
			var o := _put(stage[0], p)
			# Not to compare the shadows' own cap on steps.
			o.shadows = FractalObject.Shadows.FULL
			var middle := p.crown_middle
			var wide := p.crown_half.x
			var views := {
				"whole": [Vector3(0.6, 0.3, 1.9) * p.hull_size.y, Vector3(0, p.hull_size.y * 0.48, 0), 36.0],
				"close": [middle + Vector3(0.3, -0.3, wide + 1.0), middle, 60.0],
				"trunk": [Vector3(1.6, 1.5, 2.2), Vector3(0, 2.2, 0), 50.0],
				"under": [Vector3(0.9, 1.6, 1.4), middle + Vector3(0, 0, -1.0), 75.0],
			}
			for v: String in views:
				_look(stage[1], views[v][0], views[v][1], views[v][2])
				var img: Image = await _picture(stage[0], 4)
				if not short:
					got[v] = img
					continue
				var off := 0
				for y in range(0, size.y, 2):
					for x in range(0, size.x, 2):
						var a: Color = got[v].get_pixel(x, y)
						var b := img.get_pixel(x, y)
						off += int(maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > CHANGED)
				report += "  %s %.2f%%" % [v, 400.0 * off / (size.x * size.y)]
				got[v].save_png(_out.path_join("overstep_%s_%s.png" % [title, v]))
				img.save_png(_out.path_join("overstep_%s_%s_short.png" % [title, v]))
			o.free()
			_param.erase("crown_balls")
			_param.erase("creep")
			_param.erase("field_margin")
		print("tree_test: overstep %-12s pixels off," % title, report)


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
	var stage := _stage(FULL)
	var vp: SubViewport = stage[0]
	var all: Array[Node3D] = []
	for title in _presets:
		all.append(_put(vp, _preset(title)))
	var polygons := EZTree.new()
	vp.add_child(polygons)
	# It is 15 m tall.
	polygons.scale = Vector3.ONE * 0.6
	all.append(polygons)
	var show_one := func(which: Node3D, from: Vector3, to: Vector3) -> void:
		for o in all:
			o.visible = o == which
		_look(stage[1], from, to, 60)
	var views := {
		"filling the view": [Vector3(2.0, 1.7, 8.0), Vector3(0, 4.6, 0)],
		"under the crown": [Vector3(0.9, 1.6, 1.4), Vector3(0, 5.0, -1.0)],
		"from 30 m": [Vector3(4.0, 1.7, 30.0), Vector3(0, 4.6, 0)],
	}
	for v: String in views:
		cases.append([v, "nothing", vp, show_one.bind(null, views[v][0], views[v][1])])
		for i in all.size():
			cases.append([v, _presets[i] if i < _presets.size() else "EZ-Tree", vp, show_one.bind(all[i], views[v][0], views[v][1])])
	if ResourceLoader.exists(GROVE):
		for way: Array in [["1080p", FULL, "off", 1.0], ["4k", FULL * 2, "off", 1.0], ["4k_fsr1_50", FULL * 2, "fsr1", 0.5]]:
			var of_grove := _viewport(way[1], way[2], way[3])
			var scene := (load(GROVE) as PackedScene).instantiate()
			of_grove.add_child(scene)
			for cam: Camera3D in scene.find_children("Shot_*", "Camera3D", false, false):
				cases.append(["grove " + way[0], String(cam.name).trim_prefix("Shot_"), of_grove, cam.make_current])
		# The same grove with a tree of polygons in place of each.
		var of_polygons := _viewport(FULL)
		var planted := (load(GROVE) as PackedScene).instantiate()
		for o: FractalObject in planted.find_children("*", "FractalObject", true, false):
			var tree := EZTree.new()
			o.get_parent().add_child(tree)
			tree.transform = o.transform
			tree.scale *= 0.6
			tree.position.y = 0.0
			o.free()
		of_polygons.add_child(planted)
		for cam: Camera3D in planted.find_children("Shot_*", "Camera3D", false, false):
			cases.append(["EZ-Tree grove 1080p", String(cam.name).trim_prefix("Shot_"), of_polygons, cam.make_current])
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
		print("tree_test: %-18s " % g, least[g])
	print("tree_test: %d rounds" % (rounds - 1))
	var f := FileAccess.open(_out.path_join("trees_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(),
			"measured": "the fastest frame of %d bursts of 5, on a busy GPU" % (rounds - 1), "gpu_ms": least}, "\t") + "\n")

func _seeds() -> void:
	var size := Vector2i(360, 400)
	var stage := _stage(size)
	var label := _label(stage[0])
	for title in _presets:
		var sheet := Image.create_empty(size.x * 6, size.y * 4, false, Image.FORMAT_RGB8)
		for i in 12:
			var p := _preset(title, true)
			p.field = null
			p.max_steps = 200
			p.tree_seed = i + 1
			label.text = "%s, seed %d" % [title, i + 1]
			var o := _put(stage[0], p)
			for k in 2:
				_look(stage[1], Vector3(0, 0.25, 1.9).rotated(Vector3.UP, 1.8 * k + 0.3) * p.hull_size.y, Vector3(0, p.hull_size.y * 0.48, 0), 34)
				sheet.blit_rect(await _picture(stage[0], 4), Rect2i(Vector2i.ZERO, size), Vector2i(i % 6, i / 6 * 2 + k) * size)
			o.free()
		sheet.save_png(_out.path_join("seeds_%s.png" % title))
	print("tree_test: seeds")


func _frames(vp: SubViewport, title: String, count: int, each: Callable) -> void:
	var dir := _out.path_join(title)
	DirAccess.make_dir_recursive_absolute(dir)
	for f in range(-10, count):
		each.call(maxi(f, 0))
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	print("tree_test: ", title)


func _motion() -> void:
	var stage := _stage(Vector2i(640, 480))
	for title in _presets:
		var p := _preset(title)
		var o := _put(stage[0], p)
		_look(stage[1], Vector3(1.0, 2.0, 11.0), Vector3(0, 4.6, 0), 50)
		await _frames(stage[0], "motion/wind_" + title, 240, func(_f: int) -> void: pass)
		o.free()
	# At 4.5 m/s, a walk past the box's side, in under the crown and out behind.
	var walked := _put(stage[0], _preset("tree_broad"))
	await _frames(stage[0], "motion/walk_under", 240, func(f: int) -> void:
		var z := 9.0 - f * 4.5 / 60.0
		_look(stage[1], Vector3(1.4, 1.7, z), Vector3(1.2, 3.0, z - 4.0), 70))
	walked.free()


## The names are what shimmer.py goes by: <where>_<setting>, and the reference.
func _dolly() -> void:
	const AWAY: PackedFloat32Array = [10.0, 25.0, 50.0]
	var size := Vector2i(480, 360)
	for way: Array in [["plain", 1, "off"], ["taa", 1, "taa"], ["fsr2", 1, "fsr2"], ["reference", 4, "off"]]:
		var stage := _stage(size * way[1], way[2])
		for title in _presets:
			var o := _put(stage[0], _preset(title, true))
			for away in AWAY:
				await _frames_small(stage[0], size, "dolly/%s_%d_%s" % [title.trim_prefix("tree_"), int(away), way[0]], 24, func(f: int) -> void:
					_look(stage[1], Vector3(f * 0.01, 1.8, away), Vector3(f * 0.01, 4.4, 0), rad_to_deg(2.0 * atan(5.0 / away))))
			o.free()
		(stage[0] as Node).free()


func _frames_small(vp: SubViewport, size: Vector2i, title: String, count: int, each: Callable) -> void:
	var dir := _out.path_join(title)
	DirAccess.make_dir_recursive_absolute(dir)
	for f in range(-10, count):
		each.call(maxi(f, 0))
		await RenderingServer.frame_post_draw
		if f >= 0:
			var img := vp.get_texture().get_image()
			if img.get_size() != size:
				img.convert(Image.FORMAT_RGBF)
				img.resize(size.x * 2, size.y * 2, Image.INTERPOLATE_BILINEAR)
				img.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
				img.convert(Image.FORMAT_RGB8)
			img.save_png(dir.path_join("%03d.png" % f))


func _holds(what: String, yes: bool) -> void:
	print("tree_test: %s  %s" % ["ok    " if yes else "FAILED", what])
	_failed += int(not yes)


## How much two pictures differ: the mean over the pixels, of 255.
func _off(a: Image, b: Image) -> float:
	return a.compute_image_metrics(b, false).mean


func _check() -> void:
	var vp := _viewport(Vector2i(480, 480))
	var cam := Camera3D.new()
	cam.near = 0.05
	vp.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 50, 0)
	vp.add_child(sun)
	var from := Vector3(3.0, 2.5, 16.0)
	var to := Vector3(0, 4.4, 0)
	_look(cam, from, to, 40)
	var empty := await _picture(vp)
	for title in _presets:
		var p := _preset(title, true)
		_holds("%s has a field for its shape" % title, p.field != null and Vector3i((p.hull_size / p.field_texel).ceil()) * Vector3i(1, p.field_trees, 1) == Vector3i(p.field.get_width(), p.field.get_height(), p.field.get_depth()))
		var o := _put(vp, p, 0.5 / p.field_trees)
		_holds("%s has a material, and one for the inside" % title, o.get_carved_material() != null and o.get_carved_material().next_pass is ShaderMaterial)
		var full := await _picture(vp)
		_holds("%s is seen" % title, _off(full, empty) > 1.0)
		o.free()
	var o := _put(vp, _preset("tree_broad", true))
	var full := await _picture(vp)
	_holds("still without wind", _off(await _picture(vp), full) < 0.01)
	o.pattern_seed = 0.5
	_holds("the seed picks another tree", _off(await _picture(vp), full) > 1.0)
	o.pattern_seed = 0.0
	o.intensity = 0.0
	_holds("intensity 0 draws nothing", _off(await _picture(vp), empty) < 0.01)
	o.intensity = 0.5
	var half := await _picture(vp)
	_holds("intensity 0.5 draws it smaller", _off(half, empty) > 0.2 and _off(half, empty) < 0.7 * _off(full, empty))
	o.intensity = 1.0
	_holds("and back", _off(await _picture(vp), full) < 0.01)
	# One picture from just outside the box, where its front is drawn, and one from just inside.
	var side: float = o.mesh.size.z * 0.5
	_look(cam, Vector3(0.5, 2.0, side + 0.35), Vector3(0.5, 4.0, 0), 70)
	var outside := await _picture(vp)
	_look(cam, Vector3(0.5, 2.0, side - 0.01), Vector3(0.5, 4.0, 0), 70)
	var inside := await _picture(vp)
	_look(cam, Vector3(0.5, 2.0, side + 0.01), Vector3(0.5, 4.0, 0), 70)
	var edge := await _picture(vp)
	_holds("a camera in the box sees the tree", _off(inside, empty) > 0.5 * _off(outside, empty))
	_holds("and the same as from just outside", _off(inside, edge) < 6.0)
	_look(cam, from, to, 40)
	o.shadows = FractalObject.Shadows.PLAIN
	_holds("the plain shadow is not the box's", _off(await _picture(vp), full) < 0.05)
	o.shadows = FractalObject.Shadows.CHEAP
	# Scaled by the node or by its box, a tree of the same size is the same.
	var size: Vector3 = o.mesh.size
	var small := BoxMesh.new()
	small.size = size * 0.5
	o.mesh = small
	o.build()
	o.scale = Vector3.ONE * 2.0
	_holds("scaling the node is scaling the box", _off(await _picture(vp), full) < 1.5)
	o.scale = Vector3.ONE
	o.mesh = SphereMesh.new()
	o.build()
	_holds("a sphere is no box: a warning, and the plain mesh", o.get_carved_material() == null and not o._get_configuration_warnings().is_empty())
	var box := BoxMesh.new()
	box.size = size
	o.mesh = box
	o.collider = true
	o.build()
	await physics_frame
	await physics_frame
	var space := vp.find_world_3d().direct_space_state
	var at := PhysicsRayQueryParameters3D.create(Vector3(0, 1, 6), Vector3(0, 1, -6))
	_holds("the trunk stops one", not space.intersect_ray(at).is_empty())
	at = PhysicsRayQueryParameters3D.create(Vector3(1.5, 1, 6), Vector3(1.5, 1, -6))
	_holds("and the crown does not", space.intersect_ray(at).is_empty())
	o.free()
