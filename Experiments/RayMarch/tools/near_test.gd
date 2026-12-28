extends SceneTree
## A trial of an impostor for a living thing right up close: one picture as large as the screen, with depth, normal and
## colour, shown from another place than it was taken from. Nothing else uses its shaders (near_*.gdshaderinc). Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/near_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--margin <n>] [--steps <n,n>] [--degrees <n,n>] [--turn <n>] [--fsr <n>] [--param <name>=<value>,...]
##
## It did not pay, so it went no further: README.md, "An impostor right up close".
##
## Modes (default --out res://Screenshots/raymarch_near):
##   stills   the picture taken from so many degrees round the place looked at, and turned on the spot: how many pixels are off
##            against the marched one, next to FSR 1 and to the marched one half a pixel aside, and how many rays have no answer
##   cost     GPU ms of marching it, natively and with FSR 1, of drawing the picture with and without the wrap, and of
##            showing it, in turns
##
## --degrees are those of `cost`, and --turn looks at the thing from so many degrees round it. --fsr is the scale that FSR 1 is timed and compared at.
## --margin 1.1 has the picture a tenth larger than the screen each way. --param changes the shaders that draw and show it.

const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
const FOV := 60.0
## Of the pictures, every so manieth pixel each way is compared.
const EVERY := 2
const CHANGED := 0.12

var _out := "res://Screenshots/raymarch_near"
var _presets: PackedStringArray = ["life_fern", "life_anemone"]
var _away: PackedFloat64Array = [0.4, 1.0]
var _rounds := 5
var _margin := 1.0
var _steps: PackedFloat64Array = [16, 32, 64]
var _degrees: PackedFloat64Array = [1.0, 3.0]
var _turn := 0.0
var _fsr := 0.67
var _param := {}

var _vp: SubViewport
var _cam: Camera3D
var _shapes: SubViewport
var _colors: SubViewport
# Draw the shapes and the colours, and show them.
var _draws: Array[ShaderMaterial] = []
var _shows: ShaderMaterial
var _thing: FractalObject
var _shown: MeshInstance3D


func _initialize() -> void:
	var mode := "stills"
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1].trim_suffix("/"); i += 1
			"--preset":
				_presets = args[i + 1].split(",", false); i += 1
			"--away":
				_away = args[i + 1].split_floats(",", false); i += 1
			"--rounds":
				_rounds = int(args[i + 1]); i += 1
			"--margin":
				_margin = float(args[i + 1]); i += 1
			"--steps":
				_steps = args[i + 1].split_floats(",", false); i += 1
			"--degrees":
				_degrees = args[i + 1].split_floats(",", false); i += 1
			"--turn":
				_turn = float(args[i + 1]); i += 1
			"--fsr":
				_fsr = float(args[i + 1]); i += 1
			"--param":
				for pair in args[i + 1].split(",", false):
					_param[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	if not mode in ["stills", "cost"]:
		printerr("near_test: no mode %s" % mode)
		quit(1)
		return
	_out = ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_stage()
	for title in _presets:
		_put(title)
		for away in _away:
			var aim := await _aim(away)
			if aim.is_empty():
				printerr("near_test: nothing to look at on ", title)
				quit(1)
				return
			await call("_" + mode, title, away, aim)
		_thing.free()
		_shown.free()
	quit()


## Empty ground under a plain sky, the sun from the side, as close_test.gd has it, and the two pictures.
func _stage() -> void:
	_vp = SubViewport.new()
	_vp.size = FULL
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	var scene := (load(BLOCKOUT) as PackedScene).instantiate()
	_vp.add_child(scene)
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
	_cam = Camera3D.new()
	_cam.near = 0.02
	_cam.fov = FOV
	scene.add_child(_cam)
	_cam.make_current()
	# The colours need the shapes, and of two viewports, one inside the other, the inner is drawn first.
	_colors = _target()
	_shapes = _target()
	_colors.add_child(_shapes)
	root.add_child(_colors)
	for vp: SubViewport in [_vp, _shapes, _colors]:
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)


func _target() -> SubViewport:
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.use_hdr_2d = true
	vp.transparent_bg = true
	vp.size = Vector2i(Vector2(FULL) * _margin)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.size = vp.size
	vp.add_child(rect)
	return vp


func _shader(type: String, modes: String, kind: String, file: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = "shader_type %s;\n%s\n#define LIFE_%s\n#include \"res://Experiments/RayMarch/tools/%s.gdshaderinc\"\n" % [type, modes, kind, file]
	return mat


## A preset wide open and still, and beside it the mesh that shows its picture.
func _put(title: String) -> void:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	p.life_rate = 0.0
	assert(p.can_wrap() and p.skin == null)
	_thing = FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	_thing.mesh = box
	_thing.preset = p
	_thing.position.y = box.size.y * 0.5
	_vp.add_child(_thing)
	_thing._set_all("open_near", 0.0)
	_thing._set_all("open_far", 0.0)
	RenderingServer.viewport_set_measure_render_time(_thing._wrap.get_viewport_rid(), true)
	var kind: String = RayMarchLifePreset.Kind.keys()[p.kind]
	_draws = [_shader("canvas_item", "", kind, "near_capture"), _shader("canvas_item", "", kind, "near_capture")]
	_shows = _shader("spatial", "render_mode depth_prepass_disabled, cull_front, shadows_disabled;", kind, "near_show")
	_shown = MeshInstance3D.new()
	_shown.mesh = box
	_shown.position = _thing.position
	_shown.material_override = _shows
	_shown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shown.visible = false
	_vp.add_child(_shown)
	for vp: SubViewport in [_shapes, _colors]:
		(vp.find_children("*", "ColorRect", false, false)[0] as ColorRect).material = _draws[int(vp == _colors)]
	_draws[1].set_shader_parameter("coloring", true)
	_draws[1].set_shader_parameter("shapes", _shapes.get_texture())
	_shows.set_shader_parameter("shapes", _shapes.get_texture())
	_shows.set_shader_parameter("colors", _colors.get_texture())
	_tell_same()


## All that the marched one is told, the wrap's grid too, which goes by the distance.
func _tell_same() -> void:
	var carved := _thing.get_carved_material()
	for mat: ShaderMaterial in _draws + [_shows]:
		for u: Dictionary in mat.shader.get_shader_uniform_list():
			var value: Variant = carved.get_shader_parameter(u.name)
			if value != null:
				mat.set_shader_parameter(u.name, value)
		for key: String in _param:
			mat.set_shader_parameter(key, _param[key])


func _frames(count: int) -> void:
	for f in count:
		await RenderingServer.frame_post_draw


## Has the picture drawn in each frame from where the camera is now.
func _draw_here() -> void:
	var view := _cam.global_basis
	var high := tan(deg_to_rad(0.5 * FOV)) * _margin
	var told := {
		"near_eye": _cam.global_position - _thing.global_position,
		"near_axes": Basis(view.x, -view.y, -view.z),
		"near_wide": Vector2(high * FULL.x / FULL.y, high),
		"seen_camera": _cam.global_position,
		"seen_place": _thing.global_position,
		"seen_pixel": 2.0 * tan(deg_to_rad(0.5 * FOV)) / FULL.y,
	}
	await _frames(2)
	_tell_same()
	for mat: ShaderMaterial in _draws + [_shows]:
		for key: String in told:
			mat.set_shader_parameter(key, told[key])
	for vp: SubViewport in [_shapes, _colors]:
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS


## Draws one picture from there, and leaves it.
func _take(from: Transform3D) -> void:
	_cam.global_transform = from
	await _draw_here()
	await _frames(3)
	_stop_drawing()
	_shows.set_shader_parameter("near_least", _least_depth())


## Of the picture, and a little less, as not all of it is looked at.
func _least_depth() -> float:
	var img := _shapes.get_texture().get_image()
	var least := 100.0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			least = minf(least, img.get_pixel(x, y).b)
	return maxf(0.8 * least, 0.02)


func _stop_drawing() -> void:
	for vp: SubViewport in [_shapes, _colors]:
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


## "ground" alone, "marched", "shadow" that it casts alone, or "shown".
func _show(what: String) -> void:
	_thing.layers = 0 if what == "ground" else 1
	_thing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if what == "marched" else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_shown.visible = what == "shown"


## Looks at some place of it from `away`: [the camera's place, the place it looks at]. Found in the depths of a picture.
func _aim(away: float) -> Array:
	var size := (_thing.mesh as BoxMesh).size
	var round_it := Basis(Vector3.UP, deg_to_rad(_turn))
	var way := round_it * Vector3(0.35, 0.45, 0.85).normalized()
	var to := round_it * Vector3(0, size.y * 0.5, size.z * 0.25)
	_show("marched")
	for from: float in [1.5, away]:
		await _take(Transform3D(Basis(), to + way * from).looking_at(to))
		var img := _shapes.get_texture().get_image()
		var best := INF
		var found := Vector2i.ZERO
		for y in range(0, img.get_height(), 4):
			for x in range(0, img.get_width(), 4):
				var off := Vector2(x, y).distance_to(Vector2(img.get_size()) * 0.5)
				if off < best and img.get_pixel(x, y).b < 500.0:
					best = off
					found = Vector2i(x, y)
		if best == INF:
			return []
		var on := ((Vector2(found) + Vector2(0.5, 0.5)) / Vector2(img.get_size()) * 2.0 - Vector2.ONE) * tan(deg_to_rad(0.5 * FOV)) * _margin
		to = _cam.global_transform * (Vector3(on.x * FULL.x / FULL.y, -on.y, -1.0) * img.get_pixelv(found).b)
	return [to + way * away, to]


## Round the place that it looks at by so many degrees; or on the spot.
func _from(aim: Array, turned: float, on_the_spot := false) -> Transform3D:
	var here := Transform3D(Basis(), aim[0]).looking_at(aim[1])
	if on_the_spot:
		return Transform3D(Basis(Vector3.UP, deg_to_rad(turned)) * here.basis, here.origin)
	return Transform3D(Basis(), aim[1] + Basis(Vector3.UP, deg_to_rad(turned)) * (aim[0] - aim[1])).looking_at(aim[1])


func _picture(frames := 4) -> Image:
	await _frames(frames)
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


## In percent of those pixels that the thing covers: how many differ by more than CHANGED.
func _changed(a: Image, b: Image, empty: Image) -> float:
	var p := a.get_data()
	var q := b.get_data()
	var e := empty.get_data()
	var most := int(CHANGED * 255.0)
	var off := 0
	var covered := 0
	for y in range(0, FULL.y, EVERY):
		for x in range(0, FULL.x, EVERY):
			var i := (y * FULL.x + x) * 3
			if absi(p[i] - e[i]) > most or absi(p[i + 1] - e[i + 1]) > most or absi(p[i + 2] - e[i + 2]) > most:
				covered += 1
			if absi(p[i] - q[i]) > most or absi(p[i + 1] - q[i + 1]) > most or absi(p[i + 2] - q[i + 2]) > most:
				off += 1
	return 100.0 * off / maxi(covered, 1)


## Of all pixels, in percent: how many rays have no answer, and how many are in doubt.
func _answers(img: Image) -> Vector2:
	var p := img.get_data()
	var got := Vector2.ZERO
	for y in range(0, FULL.y, EVERY):
		for x in range(0, FULL.x, EVERY):
			var i := (y * FULL.x + x) * 3
			if p[i] > 250 and p[i + 1] < 5 and p[i + 2] < 5:
				got.x += 1
			elif p[i + 2] > 250 and p[i] < 5 and p[i + 1] < 5:
				got.y += 1
	return got * 100.0 * EVERY * EVERY / (FULL.x * FULL.y)


func _save(img: Image, title: String) -> void:
	img.save_png(_out.path_join(title + ".png"))


func _stills(title: String, away: float, aim: Array) -> void:
	var name_of := "%s_%d_%d" % [title, roundi(away * 100), _turn]
	_cam.global_transform = _from(aim, 0.0)
	_show("ground")
	var empty := await _picture()
	_show("marched")
	var ours := await _picture()
	_save(ours, name_of + "_marched")
	_cam.rotate_object_local(Vector3.UP, 0.5 * deg_to_rad(FOV) / FULL.y)
	var beside := await _picture()
	_cam.global_transform = _from(aim, 0.0)
	ViewScaling.apply(_vp, "fsr1", _fsr)
	var fsr := await _picture(8)
	_save(fsr, name_of + "_fsr")
	ViewScaling.apply(_vp, "off")
	print("near_test: stills %-14s from %.1f m, camera %s: %% off half a pixel aside %.1f, FSR 1 at %.2f %.1f" % [title, away, "in the box" if _thing.get_aabb().has_point(aim[0] - _thing.position) else "outside",
			_changed(ours, beside, empty), _fsr, _changed(ours, fsr, empty)])
	for case: Array in [["0", 0.0, false], ["1", 1.0, false], ["3", 3.0, false], ["7", 7.0, false], ["14", 14.0, false], ["25", 25.0, false], ["5 on the spot", 5.0, true]]:
		_show("marched")
		await _take(_from(aim, case[1], case[2]))
		_cam.global_transform = _from(aim, 0.0)
		_show("shown")
		await _frames(2)
		_tell_same()
		var report := "  %-14s nearest %.2f m" % [case[0], _shows.get_shader_parameter("near_least")]
		for steps in _steps:
			_shows.set_shader_parameter("search_steps", int(steps))
			_shows.set_shader_parameter("show_answers", true)
			_shows.set_shader_parameter("fill", 0)
			var told := await _picture()
			var answers := _answers(told)
			if steps == _steps[-1]:
				_save(told, "%s_%s_answers" % [name_of, (case[0] as String).get_slice(" ", 0) + ("turn" if case[2] else "")])
			_shows.set_shader_parameter("show_answers", false)
			report += "  | %d steps: no answer %.1f, doubt %.1f; off" % [steps, answers.x, answers.y]
			for fill in 3:
				_shows.set_shader_parameter("fill", fill)
				var img := await _picture()
				report += " %.1f" % _changed(ours, img, empty)
				if steps == _steps[-1]:
					_save(img, "%s_%s_fill%d" % [name_of, (case[0] as String).get_slice(" ", 0) + ("turn" if case[2] else ""), fill])
		print(report)


func _ms(vps: Array) -> float:
	return vps.reduce(func(sum: float, vp: SubViewport) -> float: return sum + RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()), 0.0)


func _median(values: Array) -> float:
	values.sort()
	return values[values.size() / 2]


## The middle of some frames, once those before are over, whose times are read a few frames late.
func _time(vps: Array) -> float:
	await _frames(7)
	var got := []
	for f in 5:
		await RenderingServer.frame_post_draw
		got.append(_ms(vps))
	return _median(got)


func _cost(title: String, away: float, aim: Array) -> void:
	var results := {}
	var add := func(key: String, value: float) -> void:
		if not results.has(key):
			results[key] = []
		results[key].append(value)
	var here := _from(aim, 0.0)
	# The first round compiles.
	for round in _rounds + 1:
		var got := {}
		_cam.global_transform = here
		for what: String in ["ground", "marched", "shadow"]:
			_show(what)
			got[what] = await _time([_vp])
			if what == "marched":
				got["wrap"] = _ms([_thing._wrap])
		_show("marched")
		ViewScaling.apply(_vp, "fsr1", _fsr)
		got["fsr1 at %.2f" % _fsr] = await _time([_vp])
		ViewScaling.apply(_vp, "off")
		_show("shadow")
		for use: bool in [false, true]:
			for turned in _degrees:
				if not use and turned != _degrees[0]:
					continue
				_cam.global_transform = _from(aim, turned)
				await _draw_here()
				for mat in _draws:
					mat.set_shader_parameter("use_wrap", use)
				got["draw from %d deg%s" % [turned, "" if use else ", no wrap"]] = await _time([_shapes, _colors])
				_stop_drawing()
				if not use:
					continue
				_shows.set_shader_parameter("near_least", _least_depth())
				_cam.global_transform = here
				_show("shown")
				await _frames(2)
				_tell_same()
				for steps in _steps:
					for fill in 2:
						_shows.set_shader_parameter("search_steps", int(steps))
						_shows.set_shader_parameter("fill", fill)
						got["show %d deg, %d steps, fill %d" % [turned, steps, fill]] = await _time([_vp])
				_show("shadow")
		if round > 0:
			for key: String in got:
				add.call(key, got[key])
	print("near_test: cost %s from %.1f m, turned %d, GPU ms, middle of %d rounds, the ground included but in draw and wrap" % [title, away, _turn, _rounds])
	for key: String in results:
		var all: Array = results[key]
		print("  %-32s %6.2f   (%.2f to %.2f)" % [key, _median(all), all.min(), all.max()])
