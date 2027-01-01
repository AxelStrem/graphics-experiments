extends SceneTree
## Looks at the living things (raymarch_life.gdshaderinc), checks and times them. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/life_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--seconds <n>] [--set <property>=<value>,...]
##
## Modes (default --out res://Screenshots/raymarch_life):
##   check     what FractalObject promises of them; fails if any does not hold
##   sheet     each preset shut, half open and open, and from above: sheet.png
##   near      each preset from 0.3, 1, 3, 8 and 20 m: near.png
##   overstep  how many pixels change when the steps are a quarter as long; --open <0 to 1>
##   seeds     each preset with other seeds, to choose from: seeds_<preset>.png
##   fit       how close each comes to the sides of its box, at fixed moments over its whole sway;
##             fails if it is cut off. Runs with other presets can go side by side
##   motion    a still camera, and a walk up to it, by which it opens or shuts: frames in
##             <out>/motion/. Needs --fixed-fps 60 before the "--"
##   dolly     a slow move at 3, 8 and 20 m, 5 mm a frame, against a reference drawn 4x4
##             as large: frames for shimmer.py, in <out>/dolly/
##   wrap      each preset without a wrap and with, against a reference with steps a quarter as long, still:
##             how many pixels are off, shut, half open and open, from far, near and inside, for 3 seeds
##             and moments; fails if a wrap is further off than none. Then a walk up to it as it moves,
##             drawn without, with, and with such steps, in the same frames
##   still, walk   only the one or the other of the above
##   holes     in how many places something is missing, from 12 places close by and between its parts, each way
##             against an exact march of its own, so that a change of the shape itself can be tried too
##   count     how many steps, and reads of the wrap, the rays take, with each size of wrap
##   cost      GPU ms of each with each size of wrap and without, from each view, and of 30 at once
##   bench     GPU ms of each filling the view, and of the garden: life_bench.json
##
## --wrap <n,n> is the sizes of wrap for the last four but bench, which takes the first for all that can have one.
##
## With cost, --cells <n,n> compares pixels to a cell of the wrap instead, and --views <far,close> times only those.
##
## --vary <change,change> has still, walk, holes, count and cost compare the presets as they are with each of these changes
## instead of the sizes of wrap: a preset's property, a shader's parameter, or in capitals a #define for its
## shaders, more than one joined by +, as in relaxation=1.0,creep=0.1+max_steps=48. One that changes nothing, x=1,
## shows how far two timings of the same are apart. first_pass=false takes the first pass away (raymarch_first.gd).
##
## --set changes the presets, and --param the shader's parameters, for trying things out.

const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const GARDEN := "res://Scenes/Experiments/RayMarchLife/Garden/Garden.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
const SHADERS := "res://Experiments/RayMarch/shaders"
## A pixel counts as changed from here on.
const CHANGED := 0.12
## The fewest varyings of all drivers that these have to run on, those that the engine itself takes included: Metal's.
const VARYINGS := 31

var _out := "res://Screenshots/raymarch_life"
var _presets: PackedStringArray = []
var _seconds := 45.0
var _set := {}
var _param := {}
var _wraps: PackedStringArray = []
var _vary: PackedStringArray = []
## What the exact march of holes has besides, as a way of --vary.
var _against := {}
## Shaders with a define added, by their code.
var _defined := {}
## Pixels to a cell of the wrap, and views, for cost.
var _cells: PackedStringArray = []
var _only: PackedStringArray = []
## How open they are, for overstep and seeds.
var _opened := 1.0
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
			"--open":
				_opened = float(args[i + 1]); i += 1
			"--wrap":
				_wraps = args[i + 1].split(",", false); i += 1
			"--vary":
				_vary = args[i + 1].split(",", false); i += 1
			"--against":
				for pair in args[i + 1].split("+"):
					_against[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			"--cells":
				_cells = args[i + 1].split(",", false); i += 1
			"--views":
				_only = args[i + 1].split(",", false); i += 1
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
			if load(PRESETS.path_join(f)) is RayMarchLifePreset:
				_presets.append(f.get_basename())
	await process_frame
	if not mode in ["check", "sheet", "near", "overstep", "fit", "motion", "dolly", "bench", "seeds", "wrap", "still", "walk", "holes", "count", "cost"]:
		printerr("life_test: no mode %s" % mode)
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
	var sun := scene.get_node("Sun") as DirectionalLight3D
	sun.rotation_degrees = Vector3(-42, 50, 0)
	# The blur of a wide sun leaves dots of light in the shadows of things this small, of meshes too.
	sun.light_angular_distance = 0.0
	sun.directional_shadow_max_distance = 40.0
	var cam := Camera3D.new()
	cam.near = 0.02
	scene.add_child(cam)
	cam.make_current()
	return [vp, cam]


func _preset(title: String, still := false) -> RayMarchLifePreset:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	for key: String in _set:
		p.set(key, _set[key])
	if still:
		p.life_rate = 0.0
	return p


## A preset in a box of its size, on the ground; a vine with the column it climbs.
func _put(under: Node, preset: RayMarchLifePreset, seed_of := 0.0) -> FractalObject:
	var o := FractalObject.new()
	var box := BoxMesh.new()
	box.size = preset.hull_size
	o.mesh = box
	o.preset = preset
	o.pattern_seed = seed_of
	o.position.y = box.size.y * 0.5
	if preset.kind == RayMarchLifePreset.Kind.VINE:
		var round_one := CylinderMesh.new()
		round_one.top_radius = preset.column.z
		round_one.bottom_radius = preset.column.z
		round_one.height = preset.hull_size.y
		var column := MeshInstance3D.new()
		column.mesh = round_one
		var stone := StandardMaterial3D.new()
		stone.albedo_color = Color(0.55, 0.52, 0.47)
		column.material_override = stone
		o.add_child(column)
	under.add_child(o)
	for key: String in _param:
		o._set_all(key, _param[key])
	return o


## As open as `open`, however far the camera is.
func _open(o: FractalObject, open: float) -> void:
	o._set_all("open_near", 0.0)
	o._set_all("open_far", 0.0)
	o._set_all("open_most", open)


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
	const OPEN: PackedFloat32Array = [0.0, 0.45, 1.0, 1.0]
	var size := Vector2i(480, 420)
	var stage := _stage(size)
	var label := _label(stage[0])
	var sheet := Image.create_empty(size.x * OPEN.size(), size.y * _presets.size(), false, Image.FORMAT_RGB8)
	for i in _presets.size():
		var p := _preset(_presets[i], true)
		var o := _put(stage[0], p)
		var far := maxf(p.hull_size.x, p.hull_size.y * 1.2)
		for k in OPEN.size():
			label.text = "%s, %d%% open" % [_presets[i], roundi(OPEN[k] * 100)]
			_open(o, OPEN[k])
			var from := Vector3(0.35, 1.25, 0.9) if k == 3 else Vector3(0.5, 0.42, 1.55)
			_look(stage[1], from * far + Vector3(0, 0.3 * p.hull_size.y, 0), Vector3(0, p.hull_size.y * 0.42, 0), 34)
			sheet.blit_rect(await _picture(stage[0]), Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
		o.free()
	sheet.save_png(_out.path_join("sheet.png"))
	print("life_test: sheet.png: ", ", ".join(_presets))


func _near() -> void:
	const AWAY: PackedFloat32Array = [0.3, 1.0, 3.0, 8.0, 20.0]
	var size := Vector2i(720, 540)
	var stage := _stage(size)
	var label := _label(stage[0])
	var sheet := Image.create_empty(size.x * AWAY.size(), size.y * _presets.size(), false, Image.FORMAT_RGB8)
	for i in _presets.size():
		var p := _preset(_presets[i], true)
		var o := _put(stage[0], p)
		_open(o, 1.0)
		for k in AWAY.size():
			label.text = "%s, %.1f m" % [_presets[i], AWAY[k]]
			var to := Vector3(0, p.hull_size.y * (0.6 if k < 2 else 0.4), p.hull_size.z * (0.3 if k < 2 else 0.0))
			var from := to + Vector3(0.25, 0.45, 0.86) * AWAY[k]
			_look(stage[1], from, to, [60, 60, 60, 25, 12][k])
			sheet.blit_rect(await _picture(stage[0]), Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
		o.free()
	sheet.save_png(_out.path_join("near.png"))
	print("life_test: near.png")


func _fit() -> void:
	const PIXELS := 768
	const SEEDS := 7
	const MOMENTS := 16
	# The waves of an arm, sin(phase) and sin(1.7 * phase), are both back where they began.
	const SWAY := TAU * 10.0
	# Under the ground's height, for the feet to be in the picture.
	const UNDER := 0.2
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# Nothing but the thing itself, from the front and from the side at once.
	var vps: Array[SubViewport] = []
	var cams: Array[Camera3D] = []
	for i in 2:
		var vp: SubViewport
		if i == 0:
			vp = _viewport(Vector2i.ONE * PIXELS)
		else:
			# Inside the first, it looks at the same world.
			vp = SubViewport.new()
			ViewScaling.apply(vp, "off", 1.0)
			vp.size = Vector2i.ONE * PIXELS
			vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			vps[0].add_child(vp)
		vp.transparent_bg = true
		var cam := Camera3D.new()
		cam.near = 0.01
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		vp.add_child(cam)
		cam.make_current()
		vps.append(vp)
		cams.append(cam)
	for title in _presets:
		var p := _preset(title, true)
		var span := maxf(p.hull_size.x, p.hull_size.y) * 1.6
		var middle := Vector3.UP * (span * 0.5 - UNDER)
		for i in 2:
			# Close to the box, for all the twigs to be there.
			var view: Vector3 = [Vector3.BACK, Vector3.RIGHT][i]
			cams[i].size = span
			cams[i].look_at_from_position(middle + view * (span * 0.5 + 0.5), middle)
		var needs := Vector3.ZERO
		for k in SEEDS:
			var o := _put(vps[0], p, float(k) / SEEDS)
			# Room to spare on every side but the ground. Its height would scale what is in it.
			var box := BoxMesh.new()
			box.size = Vector3(span, p.hull_size.y * 1.3, span)
			o.mesh = box
			o.position.y = box.size.y * 0.5
			o.build()
			o._set_all("life_scale", 1.0)
			# The column is not the vine's.
			if o.get_child_count() > 0:
				o.get_child(0).free()
			for open: float in [0.0, 0.5, 1.0]:
				_open(o, open)
				for m in MOMENTS:
					o._set_all("life_moment", SWAY * m / MOMENTS)
					for f in 2:
						await RenderingServer.frame_post_draw
					for i in 2:
						var seen := Rect2(vps[i].get_texture().get_image().get_used_rect())
						if not seen.has_area():
							continue
						var axis := 0 if i == 0 else 2
						var off := maxf(PIXELS * 0.5 - seen.position.x, seen.end.x - PIXELS * 0.5)
						needs[axis] = maxf(needs[axis], 2.0 * off * span / PIXELS)
						needs.y = maxf(needs.y, span - UNDER - seen.position.y * span / PIXELS)
			o.free()
		# Nothing seen is a check that did not look, and not a thing that fits.
		var fits := needs != Vector3.ZERO and needs.x <= p.hull_size.x and needs.z <= p.hull_size.z and needs.y <= p.hull_size.y
		_failed += int(not fits)
		print("life_test: fit %-17s needs %.2v, has %.2v%s" % [title, needs, p.hull_size, "" if fits else "  NOTHING SEEN" if needs == Vector3.ZERO else "  CUT OFF"])


func _overstep() -> void:
	var size := Vector2i(640, 480)
	var stage := _plain(size)
	var given := _param.duplicate()
	for title in _presets:
		var report := ""
		var got := {}
		for short in [false, true]:
			var p := _preset(title, true)
			if short:
				p.relaxation *= 0.25
				p.max_steps = 1500
				_param.creep = 0.0
			var o := _put(stage[0], p)
			# Not to compare the shadows' own cap on steps.
			o.shadows = FractalObject.Shadows.FULL
			_open(o, _opened)
			var high := p.hull_size.y
			var far := maxf(p.hull_size.x, high * 1.2)
			var middle := Vector3(0, high * 0.42, 0)
			var views := {
				"whole": [Vector3(0.5, 0.7, 1.55) * far, middle, 34.0],
				"above": [Vector3(0.35, 1.45, 0.9) * far, middle, 34.0],
				"close": [middle + Vector3(0.2, 0.25, 0.3 * p.hull_size.z + 0.5), middle + Vector3(0, 0, 0.3 * p.hull_size.z), 60.0],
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
			_param = given.duplicate()
		print("life_test: overstep %-12s pixels off," % title, report)


## The sizes of wrap to look at, and those of the presets that can have one.
func _with_wraps() -> Array[int]:
	var sizes: Array[int] = []
	for n in (_wraps if not _wraps.is_empty() else PackedStringArray(["32", "64"])):
		sizes.append(int(n))
	var can: PackedStringArray = []
	for title in _presets:
		var p := _preset(title)
		p.wrap_texels = sizes[0]
		if p.can_wrap():
			can.append(title)
	_presets = can
	return sizes


## What still, walk, holes and cost compare, the first with each of the others: no wrap with each size of it, or with
## --vary the presets as they are with each of its changes.
func _ways() -> Array[Dictionary]:
	var ways: Array[Dictionary] = []
	if not _vary.is_empty():
		ways.append({"name": "as it is"})
		for way in _vary:
			var of := {"name": way}
			for pair in way.split("+"):
				of[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
			ways.append(of)
		return ways
	ways.append({"name": "none", "wrap_texels": 0})
	var sizes := _with_wraps()
	for c in _cells:
		ways.append({"name": "cell " + c, "wrap_texels": sizes[0], "pixels_a_cell": float(c)})
	if _cells.is_empty():
		for n in sizes:
			ways.append({"name": "wrap %d" % n, "wrap_texels": n})
	return ways


## A preset changed in one of those ways: a property of its own, a parameter of its shaders, or in capitals
## something they are compiled with. In the tree, as only there does it have its wrap.
func _put_way(under: Node, title: String, way: Dictionary, still := false, seed_of := 0.0) -> FractalObject:
	var p := _preset(title, still)
	for key: String in way:
		if key in p:
			p.set(key, way[key])
	var o := _put(under, p, seed_of)
	var defines := ""
	for key: String in way:
		if key == "name" or key in p:
			continue
		if key == "pixels_a_cell":
			if o._wrap != null:
				o._wrap.pixels_a_cell = way[key]
		elif key == key.to_upper():
			defines += "#define %s %s\n" % [key, var_to_str(way[key])]
		else:
			o._set_all(key, way[key])
	if defines != "":
		var carved: ShaderMaterial = o.get_carved_material()
		for mat: ShaderMaterial in [carved, carved.next_pass]:
			mat.shader = _shader_of(mat.shader.code.replace("#define LIFE_", defines + "#define LIFE_"))
	return o


func _shader_of(code: String) -> Shader:
	if not _defined.has(code):
		_defined[code] = Shader.new()
		_defined[code].code = code
	return _defined[code]


## One with steps a quarter as long as the preset's own, and no wrap, to compare the others with.
func _put_reference(under: Node, title: String, still := false, seed_of := 0.0) -> FractalObject:
	var p := _preset(title, still)
	return _put_way(under, title, {"wrap_texels": 0, "first_pass": false, "relaxation": p.relaxation * 0.25, "max_steps": 1500, "creep": 0.0}, still, seed_of)


## As _stage(), but with a plain sky: the clouds move between two pictures.
func _plain(size: Vector2i) -> Array:
	var stage := _stage(size)
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color(0.5, 0.65, 0.85)
	plain.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	plain.ambient_light_color = Color(0.6, 0.65, 0.75)
	((stage[0] as Node).find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment).environment = plain
	return stage


## Where to look at a preset from, and to, and how wide: as in bench, and from inside its box.
func _views_of(p: RayMarchLifePreset) -> Dictionary:
	var size := p.hull_size
	var far := maxf(size.x, size.y * 1.2)
	var middle := Vector3(0, size.y * 0.42, 0)
	return {
		"filling": [Vector3(0.35, 0.55, 0.95) * far, middle, 55.0],
		"far": [Vector3(1.5, 1.2, 6.0) * far, middle, 55.0],
		"close": [Vector3(0.15, size.y * 0.5 + 0.2, 0.3 * size.z + 0.4), Vector3(0, size.y * 0.5, 0.3 * size.z), 65.0],
		"inside": [Vector3(0.1 * size.x, size.y * 0.9, 0.3 * size.z), Vector3(0, size.y * 0.3, 0), 65.0],
	}


func _wrap() -> void:
	await _still()
	await _walk()


func _still() -> void:
	var ways := _ways()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var size := Vector2i(960, 720)
	var stage := _plain(size)
	for title in _presets:
		# [the reference, each way]
		var all: Array[FractalObject] = []
		for n in ways.size() + 1:
			var o := _put_reference(stage[0], title, true) if n == 0 else _put_way(stage[0], title, ways[n - 1], true)
			# Not to compare the shadows' own cap on steps.
			o.shadows = FractalObject.Shadows.FULL
			o.visible = false
			all.append(o)
		var views := _views_of(_preset(title))
		var worst := {}
		var sum := {}
		for v: String in views:
			_look(stage[1], views[v][0], views[v][1], views[v][2])
			for k in 9:
				var own_seed := [0.0, 0.35, 0.7][k % 3] as float
				var pictures: Array[PackedByteArray] = []
				for o in all:
					o.visible = true
					o.pattern_seed = own_seed
					_open(o, [0.0, 0.5, 1.0][k / 3])
					o._set_all("life_moment", 7.3 * k)
					var img := await _picture(stage[0], 3)
					o.visible = false
					pictures.append(img.get_data())
					var which := pictures.size() - 1
					if which == 0:
						continue
					var off := _changed(pictures[0], pictures[which])
					var at := "%s %s" % [v, ways[which - 1].name]
					sum[at] = sum.get(at, 0.0) + off / 9.0
					# The worst is where it is off the most and the march without is not.
					if which > 1:
						off -= _changed(pictures[0], pictures[1])
					if off > worst.get(at, -INF):
						worst[at] = off
						var path := _out.path_join("wrap_%s_%s" % [title, at.replace(" ", "_")])
						img.save_png(path + ".png")
						Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, pictures[0]).save_png(path + "_reference.png")
						Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, pictures[1]).save_png(path + "_none.png")
			var none: float = sum["%s %s" % [v, ways[0].name]]
			for way in ways.slice(1):
				var off: float = sum["%s %s" % [v, way.name]]
				_holds("%s %s %s: %.3f%% of the pixels are off, without %.3f%%; at worst %.3f%% more" % [title, way.name, v, off, none, worst["%s %s" % [v, way.name]]],
						off < 1.1 * none + 0.01)
		for o in all:
			o.free()
	stage[0].free()


func _walk() -> void:
	await _walk_ways(_ways())


## All that a wrap has to follow at once: the camera, by which the thing opens, and its waves. One
## that is of another moment would cut off what is not where it was. Without a wrap a frame is off too, so
## it is against a reference with steps a quarter as long that a wrap must not be further off.
func _walk_ways(ways: Array[Dictionary]) -> void:
	const FRAMES := 60
	var size := Vector2i(640, 480)
	# [the reference, each way]
	var stages := []
	for n in ways.size() + 1:
		stages.append(_plain(size))
	for walk in _presets.size() * 3:
		var title := _presets[walk / 3]
		var own_seed: float = [0.2, 0.55, 0.85][walk % 3]
		var things: Array[FractalObject] = []
		for i in stages.size():
			var o := _put_reference(stages[0][0], title, false, own_seed) if i == 0 else _put_way(stages[i][0], title, ways[i - 1], false, own_seed)
			o._set_all("life_speed", 3.0)
			# Not to compare the shadows' own cap on steps.
			o.shadows = FractalObject.Shadows.FULL
			things.append(o)
		var far := maxf(maxf(things[0].preset.open_near, things[0].preset.open_far), 5.0)
		# Of each size: how many pixels are not as without, and how many are off, and without, by the reference.
		var changed := []
		changed.resize(stages.size())
		changed.fill(0.0)
		var off := changed.duplicate()
		var most := changed.duplicate()
		# What is cut off is small in all of the picture, so also in how many places of 16 x 16 pixels, of all
		# frames, a quarter more of them are off than without. And the other way round, in how many without.
		var cut := changed.duplicate()
		var mended := changed.duplicate()
		var hole := changed.duplicate()
		for f in FRAMES + 4:
			var way := lerpf(far, 0.3, float(f) / (FRAMES + 3))
			for s in stages:
				_look(s[1], Vector3(0.3 * way, 0.8 + 0.2 * way, way), Vector3(0, 0.5, 0), 55.0)
			await RenderingServer.frame_post_draw
			if f < 4:
				continue
			var pictures: Array[Image] = []
			for s in stages:
				var img: Image = s[0].get_texture().get_image()
				img.convert(Image.FORMAT_RGBA8)
				pictures.append(img)
			var numbers := pictures.map(func(img: Image) -> PackedInt32Array: return img.get_data().to_int32_array())
			for i in range(2, stages.size()):
				var got := _compare(numbers[0], numbers[1], numbers[i], size.x)
				if i == 2:
					off[1] += got[0] / FRAMES
				off[i] += got[1] / FRAMES
				changed[i] += got[2] / FRAMES
				most[i] = maxf(most[i], got[2])
				cut[i] += got[3]
				mended[i] += got[4]
				if got[5] > hole[i]:
					hole[i] = got[5]
					for k in [0, 1, i]:
						pictures[k].save_png(_out.path_join("walk_%s_%d_%s%s.png" % [title, walk % 3, ways[i - 1].name.replace(" ", "_"), "_reference" if k == 0 else "_none" if k == 1 else ""]))
		for i in range(2, stages.size()):
			_holds("%s seed %.2f %s on a walk: %.3f%% of the pixels are off, without %.3f%%; %d places cut that are not without, %d the other way; %.3f%% are not as without, %.3f%% at worst"
					% [title, own_seed, ways[i - 1].name, off[i], off[1], cut[i], mended[i], changed[i], most[i]], off[i] < 1.2 * off[1] + 0.02 and cut[i] < 1.5 * mended[i] + 5)
		for o in things:
			o.free()


## Each way against its own exact march, as walk only says what is cut in one way and not in another. A place
## is 16 x 16 pixels, and counts where a quarter of them are off: single pixels along edges are no holes.
func _holes() -> void:
	const FRAMES := 12
	var ways := _ways()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var size := Vector2i(640, 480)
	var stage := _plain(size)
	for title in _presets:
		var p := _preset(title, true)
		var h := p.hull_size
		for way in ways:
			var exact := way.duplicate()
			exact.merge(_against, true)
			exact.merge({"wrap_texels": 0, "first_pass": false, "relaxation": p.relaxation * 0.2, "max_steps": 1500, "creep": 0.0}, true)
			var pair: Array[FractalObject] = [_put_way(stage[0], title, exact, true), _put_way(stage[0], title, way, true)]
			for o in pair:
				o.shadows = FractalObject.Shadows.FULL
				# Its shaders are not ready in the first few frames.
				await _picture(stage[0], 20)
				o.visible = false
			var places := 0
			var frames := 0
			var worst := 0
			var off := 0.0
			var blocks := 0
			for f in FRAMES:
				var angle := f * 2.4
				var out := lerpf(0.25, 0.6, fmod(f * 0.618, 1.0))
				var high := h.y * lerpf(0.25, 0.8, fmod(f * 0.31, 1.0))
				_look(stage[1], Vector3(cos(angle) * out * h.x, high, sin(angle) * out * h.z), Vector3(0, h.y * 0.4, 0), 55.0)
				var pictures: Array[Image] = []
				for o in pair:
					o.visible = true
					o.pattern_seed = fmod(f * 0.37, 1.0)
					_open(o, [1.0, 0.8, 0.6][f % 3])
					o._set_all("life_moment", 7.3 * f)
					var img := await _picture(stage[0], 3)
					o.visible = false
					img.convert(Image.FORMAT_RGBA8)
					pictures.append(img)
				var numbers := pictures.map(func(img: Image) -> PackedInt32Array: return img.get_data().to_int32_array())
				var got := _compare(numbers[0], numbers[0], numbers[1], size.x)
				places += int(got[3])
				frames += int(got[3] > 0.0)
				off += got[1] / FRAMES
				blocks += _blocks_off(numbers[0], numbers[1], size.x)
				if got[3] > worst:
					worst = int(got[3])
					for k in 2:
						pictures[k].save_png(_out.path_join("holes_%s_%s%s.png" % [title, way.name.replace(" ", "_"), "_exact" if k == 0 else ""]))
			print("life_test: holes %-16s %-32s %4d places, in %2d of %d pictures, %3d at worst; %.3f%% of the pixels are off, %d whole blocks of 4 x 4" % [title, way.name, places, frames, FRAMES, worst, off, blocks])
			for o in pair:
				o.free()
	stage[0].free()


## Of three RGBA8 pictures, each pixel one number: how many pixels are off by the reference without a wrap
## and with, and how many are not alike in the two, in percent; in how many places of 16 x 16 pixels a quarter more
## are off with than without, in how many it is the other way round, and how many more it is at worst.
func _compare(reference: PackedInt32Array, none: PackedInt32Array, with: PackedInt32Array, wide: int) -> Array[float]:
	var got: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	var places := {}
	for i in with.size():
		var b := none[i]
		var c := with[i]
		if b == c and b == reference[i]:
			continue
		var off_none := _far_off(b, reference[i])
		var off_with := _far_off(c, reference[i])
		got[0] += off_none
		got[1] += off_with
		if b != c:
			got[2] += _far_off(b, c)
			if off_none != off_with:
				var at := (i / wide / 16) * wide + i % wide / 16
				places[at] = places.get(at, 0) + off_with - off_none
	for k in 3:
		got[k] *= 100.0 / with.size()
	for more: int in places.values():
		got[3] += int(more >= 64)
		got[4] += int(more <= -64)
		got[5] = maxf(got[5], more)
	return got


## How many blocks of 4 x 4 pixels are off in all of them: a ray of a first pass that went too far would miss something for as many.
func _blocks_off(a: PackedInt32Array, b: PackedInt32Array, wide: int) -> int:
	var blocks := 0
	for y in range(0, a.size() / wide - 3, 4):
		for x in range(0, wide - 3, 4):
			var all := 1
			for k in 16:
				var i := (y + k / 4) * wide + x + k % 4
				if a[i] == b[i] or _far_off(a[i], b[i]) == 0:
					all = 0
					break
			blocks += all
	return blocks


func _far_off(a: int, b: int) -> int:
	const MOST := int(CHANGED * 255.0)
	return int(absi((a & 255) - (b & 255)) > MOST or absi((a >> 8 & 255) - (b >> 8 & 255)) > MOST or absi((a >> 16 & 255) - (b >> 16 & 255)) > MOST)


## How many of the pixels of two RGB8 pictures differ by more than CHANGED, in percent.
func _changed(a: PackedByteArray, b: PackedByteArray) -> float:
	if a == b:
		return 0.0
	var off := 0
	var most := int(CHANGED * 255.0)
	for i in range(0, a.size(), 3):
		if absi(a[i] - b[i]) > most or absi(a[i + 1] - b[i + 1]) > most or absi(a[i + 2] - b[i + 2]) > most:
			off += 1
	return 300.0 * off / a.size()


func _count() -> void:
	var ways := _ways()
	var vp := _viewport(Vector2i(960, 540))
	vp.use_hdr_2d = true
	var cam := Camera3D.new()
	cam.near = 0.02
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color.BLACK
	cam.environment = plain
	vp.add_child(cam)
	for title in _presets:
		var views := _views_of(_preset(title))
		for v: String in views:
			_look(cam, views[v][0], views[v][1], views[v][2])
			var report := ""
			var without := 0.0
			for way in ways:
				# It moves: a wrap that lagged behind would not be used, and have no reads.
				var o := _put_way(vp, title, way)
				_open(o, 1.0)
				for mat: ShaderMaterial in [o.get_carved_material(), o.get_carved_material().next_pass]:
					var counting := Shader.new()
					counting.code = mat.shader.code.replace("#define LIFE_", "#define COUNTING\n#define LIFE_")
					mat.shader = counting
				for f in 6:
					await RenderingServer.frame_post_draw
				var img := vp.get_texture().get_image()
				img.convert(Image.FORMAT_RGBAF)
				var data := img.get_data().to_float32_array()
				var steps := 0.0
				var reads := 0.0
				var rays := 0
				var hits := 0
				for i in range(0, data.size(), 4):
					if data[i + 2] > 0.0:
						rays += 1
						steps += data[i] * 256.0
						reads += data[i + 1] * 256.0
						# Its normal and occlusion ask 7 times more.
						if data[i + 2] * 256.0 > 1.5:
							hits += 1
				steps += 7.0 * hits
				if way == ways[0]:
					without = steps
					report += "%.0f%% of the rays hit" % (100.0 * hits / maxi(rays, 1))
				report += ";  %s: %.1f a ray and %.1f reads" % [way.name, steps / maxi(rays, 1), reads / maxi(rays, 1)]
				if way != ways[0]:
					report += ", %.2f times fewer" % (without / maxf(steps, 1.0))
				o.free()
			print("life_test: count %-14s %-8s " % [title, v], report)


func _cost() -> void:
	var ways := _ways()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var stage := _stage(FULL)
	var vp: SubViewport = stage[0]
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	for title in _presets:
		# By the way, and first of all nothing at all.
		var groups: Array[Node3D] = [Node3D.new()]
		for way in ways:
			var group := Node3D.new()
			group.visible = false
			vp.add_child(group)
			for i in 30:
				var o := _put_way(group, title, way, false, i / 30.0)
				_open(o, 1.0)
				# One in the middle, and rows of it for the crowd.
				if i > 0:
					o.position += Vector3((i % 6 - 2.5) * 3.0, 0, -(i / 6) * 3.0)
			_measure_wraps(group.get_children())
			groups.append(group)
		vp.add_child(groups[0])
		var views := _views_of(_preset(title))
		views["30 of it"] = [Vector3(0, 6, 9), Vector3(0, 0, -5), 55.0]
		for v: String in views.keys():
			if not _only.is_empty() and not v in _only:
				views.erase(v)
		for v: String in views:
			_look(stage[1], views[v][0], views[v][1], views[v][2])
			for group in groups:
				for i in group.get_child_count():
					(group.get_child(i) as Node3D).visible = i == 0 or v == "30 of it"
			# Each round has all of them one after the other, for whatever else uses the GPU, and its heat, to
			# meet them all alike. Those count in which the ground took no longer than it can.
			var rounds: Array[Array] = []
			var start := Time.get_ticks_msec()
			while rounds.size() < 4 or Time.get_ticks_msec() - start < _seconds * 1000.0 / (views.size() * _presets.size()):
				var round_of := []
				round_of.resize(groups.size())
				# Another first each time: what is drawn first takes a little longer.
				for turn in groups.size():
					var g := (turn + rounds.size()) % groups.size()
					var group := groups[g]
					group.visible = true
					var got: Array[Vector2] = []
					for f in 6:
						await RenderingServer.frame_post_draw
						if f >= 3:
							var of_wraps := _wraps_ms(group.get_children())
							got.append(Vector2(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()) + of_wraps, of_wraps))
					got.sort()
					round_of[g] = got[1]
					group.visible = false
				rounds.append(round_of)
			rounds.remove_at(0)
			var quiet: float = rounds.map(func(r: Array) -> float: return r[0].x).min()
			var good := rounds.filter(func(r: Array) -> bool: return r[0].x < 1.4 * quiet)
			var report := ""
			for g in groups.size():
				var all := good.map(func(r: Array) -> Vector2: return r[g])
				all.sort()
				var middle: Vector2 = all[all.size() / 2]
				report += "  %s %.2f" % ["ground" if g == 0 else ways[g - 1].name, middle.x]
				if middle.y > 0.0:
					report += " (%.2f)" % middle.y
			print("life_test: cost %-14s %-8s ms, and of that the wraps and first passes: %s, %d of %d rounds" % [title, v, report, good.size(), rounds.size()])
		for group in groups:
			group.free()


func _measure_wraps(all: Array) -> void:
	for of in _passes_of(all):
		RenderingServer.viewport_set_measure_render_time(of.get_viewport_rid(), true)


## The viewports that draw the wraps and the first passes of these: all first passes in a view share one.
func _passes_of(all: Array) -> Array[SubViewport]:
	var found: Array[SubViewport] = []
	for o: Node in all:
		if not o is FractalObject:
			continue
		for of: SubViewport in [o._wrap, o._first.get_atlas() if o._first != null else null]:
			if of != null and not of in found:
				found.append(of)
	return found


## What the wraps and the first passes that were drawn took, in GPU ms.
func _wraps_ms(all: Array) -> float:
	var ms := 0.0
	for of in _passes_of(all):
		if of.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			ms += RenderingServer.viewport_get_measured_render_time_gpu(of.get_viewport_rid())
	return ms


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
	var show_one := func(which: Node3D, from: Vector3, look: float, fov: float) -> void:
		for o in all:
			o.visible = o == which
		var size: Vector3 = (which.mesh as BoxMesh).size if which != null else Vector3(2, 2, 2)
		var far := maxf(size.x, size.y * 1.2)
		var middle := Vector3(0, size.y * look, 0)
		if from.z < 0.0:
			middle.z = 0.3 * size.z
			_look(stage[1], middle + Vector3(0.15, 0.2, 0.4), middle, fov)
		else:
			_look(stage[1], from * far, middle, fov)
	# The first as large in the picture whatever its size; the second 0.5 m from its middle.
	var views := {
		"filling the view": [Vector3(0.35, 0.55, 0.95), 0.42, 55.0],
		"close up": [Vector3(0, 0, -1), 0.5, 65.0],
		"far": [Vector3(1.5, 1.2, 6.0), 0.42, 55.0],
	}
	for v: String in views:
		cases.append([v, "nothing", vp, show_one.bind(null, views[v][0], views[v][1], views[v][2])])
		for i in all.size():
			cases.append([v, _presets[i], vp, show_one.bind(all[i], views[v][0], views[v][1], views[v][2])])
	if ResourceLoader.exists(GARDEN):
		for way: Array in [["1080p", FULL, "off", 1.0], ["4k", FULL * 2, "off", 1.0], ["4k_fsr1_50", FULL * 2, "fsr1", 0.5]]:
			var of_garden := _viewport(way[1], way[2], way[3])
			var scene := (load(GARDEN) as PackedScene).instantiate()
			of_garden.add_child(scene)
			for cam: Camera3D in scene.find_children("Shot_*", "Camera3D", false, false):
				cases.append(["garden " + way[0], String(cam.name).trim_prefix("Shot_"), of_garden, cam.make_current])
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
		print("life_test: %-18s " % g, least[g])
	print("life_test: %d rounds" % (rounds - 1))
	var f := FileAccess.open(_out.path_join("life_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(),
			"measured": "the fastest frame of %d bursts of 5, on a busy GPU" % (rounds - 1), "gpu_ms": least}, "\t") + "\n")

func _seeds() -> void:
	var size := Vector2i(360, 320)
	var stage := _stage(size)
	var label := _label(stage[0])
	for title in _presets:
		var sheet := Image.create_empty(size.x * 6, size.y * 2, false, Image.FORMAT_RGB8)
		for i in 12:
			var p := _preset(title, true)
			p.life_seed = i + 1
			label.text = "%s, seed %d" % [title, i + 1]
			var o := _put(stage[0], p)
			_open(o, _opened)
			_look(stage[1], Vector3(0.5, 0.75, 1.55) * maxf(p.hull_size.x, p.hull_size.y * 1.2), Vector3(0, p.hull_size.y * 0.42, 0), 34)
			sheet.blit_rect(await _picture(stage[0], 4), Rect2i(Vector2i.ZERO, size), Vector2i(i % 6, i / 6) * size)
			o.free()
		sheet.save_png(_out.path_join("seeds_%s.png" % title))
	print("life_test: seeds")


func _frames(vp: SubViewport, title: String, count: int, each: Callable) -> void:
	var dir := _out.path_join(title)
	DirAccess.make_dir_recursive_absolute(dir)
	for f in range(-10, count):
		each.call(maxi(f, 0))
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	print("life_test: ", title)


func _motion() -> void:
	var stage := _stage(Vector2i(640, 480))
	for title in _presets:
		var p := _preset(title)
		var o := _put(stage[0], p)
		var far := maxf(p.hull_size.x, p.hull_size.y * 1.2)
		_look(stage[1], Vector3(0.4, 0.7, 1.5) * far, Vector3(0, p.hull_size.y * 0.42, 0), 36)
		_open(o, 1.0)
		await _frames(stage[0], "motion/still_" + title, 180, func(_f: int) -> void: pass)
		o.free()
		if p.open_near == p.open_far:
			continue
		# At 3 m/s, up to it.
		_put(stage[0], p).name = "Walked"
		var from := maxf(p.open_far, p.open_near) + 1.0
		await _frames(stage[0], "motion/walk_" + title, 240, func(f: int) -> void:
			var z := maxf(from - f * 3.0 / 60.0, 1.3 * p.hull_size.z)
			_look(stage[1], Vector3(0.3, 1.7, z), Vector3(0, p.hull_size.y * 0.42, 0), clampf(rad_to_deg(2.4 * atan(0.6 * far / z)), 5, 70)))
		stage[0].get_node("Walked").free()


## The names are what shimmer.py goes by: <where>_<setting>, and the reference.
func _dolly() -> void:
	const AWAY: PackedFloat32Array = [3.0, 8.0, 20.0]
	var size := Vector2i(480, 360)
	for way: Array in [["plain", 1, "off"], ["taa", 1, "taa"], ["fsr2", 1, "fsr2"], ["reference", 4, "off"]]:
		var stage := _stage(size * way[1], way[2])
		for title in _presets:
			var p := _preset(title, true)
			var o := _put(stage[0], p)
			_open(o, 1.0)
			var middle := p.hull_size.y * 0.42
			var far := maxf(p.hull_size.x, p.hull_size.y * 1.2)
			for away in AWAY:
				await _frames_small(stage[0], size, "dolly/%s_%d_%s" % [title.trim_prefix("life_"), int(away), way[0]], 24, func(f: int) -> void:
					_look(stage[1], Vector3(f * 0.005, 1.6, away), Vector3(f * 0.005, middle, 0), rad_to_deg(2.0 * atan(far * 0.6 / away))))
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
	print("life_test: %s  %s" % ["ok    " if yes else "FAILED", what])
	_failed += int(not yes)


## How much two pictures differ: the mean over the pixels, of 255.
func _off(a: Image, b: Image) -> float:
	return a.compute_image_metrics(b, false).mean


## What the engine says of shaders it refuses: it is only printed, and from any thread.
class ShaderErrors extends Logger:
	var _lock := Mutex.new()
	var _said := ""

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _notify: bool, _type: int, _traces: Array[ScriptBacktrace]) -> void:
		_lock.lock()
		_said += code + " " + rationale + "\n"
		_lock.unlock()

	## All since it was last asked.
	func take() -> String:
		_lock.lock()
		var said := _said
		_said = ""
		_lock.unlock()
		return said


## A shader with more varyings than the driver allows is refused, and leaves a white box. Metal allows fewer than
## others, so each is given as many more here as this driver has beyond Metal's.
func _check_varyings() -> void:
	const TOO_MANY := "Too many varyings"
	var errors := ShaderErrors.new()
	OS.add_logger(errors)
	# How many it allows is only said to one that has too many.
	print("life_test: the next shader error is meant to be")
	var greedy := Shader.new()
	greedy.code = "shader_type spatial;\nvarying flat vec4 many[200];\nvoid vertex() {\n\tmany[0] = vec4(1.0);\n}\nvoid fragment() {\n\tALBEDO = many[0].rgb;\n}\n"
	# It is compiled only once someone asks for it.
	greedy.get_rid()
	await RenderingServer.frame_post_draw
	var number := RegEx.create_from_string("maximum supported is (\\d+)").search(errors.take())
	_holds("the driver says how many varyings it allows", number != null)
	if number != null:
		var allowed := int(number.get_string(1))
		var more := ""
		for i in allowed - VARYINGS:
			more += "varying flat float one_more_%d;\n" % i
		var tried := 0
		var refused: PackedStringArray = []
		for f in DirAccess.get_files_at(SHADERS):
			if not f.begins_with("life_") or f.get_extension() != "gdshader":
				continue
			var shader := Shader.new()
			shader.code = (load(SHADERS.path_join(f)) as Shader).code.replace("#define LIFE_", more + "#define LIFE_")
			shader.get_rid()
			await RenderingServer.frame_post_draw
			tried += 1
			if errors.take().contains(TOO_MANY):
				refused.append(f.get_basename())
		_holds("each of %d shaders does with the %d varyings of Metal, where this driver allows %d%s" % [tried, VARYINGS, allowed, "" if refused.is_empty() else ", but not " + ", ".join(refused)],
				tried > 0 and refused.is_empty())
	OS.remove_logger(errors)


## What FractalObject promises of a first pass: one with leaves, one with arms and a wrap.
func _check_first_pass() -> void:
	var size := Vector2i(960, 540)
	var stage := _plain(size)
	var vp: SubViewport = stage[0]
	for title: String in ["life_lotus", "life_tendril"]:
		var p := _preset(title, true)
		p.first_pass = true
		var o := _put(vp, p)
		_open(o, 1.0)
		var h := p.hull_size
		_look(stage[1], Vector3(0.6, 1.2, 0.8) * h, Vector3(0, 0.42, 0) * h, 75.0)
		await _picture(vp)
		_holds("%s has a first pass, which is not drawn for one that is not close" % title, o._first != null and not o._first.is_drawn())
		for way: String in ["", " with FSR 1", " turned and scaled", " from within its box"]:
			ViewScaling.apply(vp, "fsr1" if "FSR" in way else "off", 0.5 if "FSR" in way else 1.0)
			o.transform = Transform3D(Basis(), Vector3(0, h.y * 0.5, 0))
			_look(stage[1], Vector3(0.05, 0.8, 0.7) * h, Vector3(0, 0.4, 0) * h, 60.0)
			if "scaled" in way:
				o.transform = Transform3D(Basis(Vector3(1, 0.3, 0.2).normalized(), 0.3).scaled(Vector3.ONE * 1.3), Vector3(0.05, h.y * 0.6, -0.1))
			elif "within" in way:
				_look(stage[1], Vector3(0.1, 0.9, 0.3) * h, Vector3(0, 0.3, 0) * h, 60.0)
			o._first.first_pass = true
			var with := await _picture(vp, 12)
			var drawn: bool = o.get_carved_material().get_shader_parameter("first_drawn")
			o._first.first_pass = false
			var without := await _picture(vp, 8)
			with.convert(Image.FORMAT_RGBA8)
			without.convert(Image.FORMAT_RGBA8)
			var numbers := [with.get_data().to_int32_array(), without.get_data().to_int32_array()]
			# What it changes is mostly what was missing without it.
			var blocks := _blocks_off(numbers[0], numbers[1], size.x)
			_holds("  it is drawn, and changes little%s (%d of %d blocks)" % [way, blocks, size.x * size.y / 16], drawn and blocks < 0.005 * size.x * size.y / 16)
		# The other camera's rays do not start where this one's may.
		var beside := SubViewport.new()
		beside.size = Vector2i(480, 270)
		beside.world_3d = vp.find_world_3d()
		beside.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(beside)
		var second := Camera3D.new()
		second.near = 0.02
		beside.add_child(second)
		_look(second, Vector3(-0.5, 0.9, 0.7) * h, Vector3(0, 0.4, 0) * h, 60.0)
		var there := await _picture(beside, 8)
		o._first.first_pass = true
		_holds("  a second camera sees it as without", there.get_data() == (await _picture(beside, 8)).get_data())
		beside.free()
		p.first_pass = false
		o.build()
		_holds("  switched off, it has none", o._first == null and not "FIRST_PASS" in o.get_carved_material().shader.code)
		o.free()
	vp.free()


## And of a relief on the skin: a petal's, a creature's, and none on fur.
func _check_relief() -> void:
	var stage := _plain(Vector2i(960, 540))
	var vp: SubViewport = stage[0]
	# Places on their skin.
	var skins := {"life_lotus": Vector3(-0.008, 0.665, 0.344), "life_anemone": Vector3(-0.189, 0.582, 0.24)}
	for title: String in skins:
		var pictures: Array[Image] = []
		var h := _preset(title, true).hull_size
		for way: String in ["without", "with", "scaled", "without, far", "with, far"]:
			var p := _preset(title, true)
			# Where it is in its sway and its pulses of light goes by its place, and that by its size.
			p.life_sway = 0.0
			p.body_pulse = 0.0
			p.body_bob = 0.0
			p.glow_energy = 0.0
			p.relief = RayMarchLifePreset.Relief.NONE if "without" in way else RayMarchLifePreset.Relief.BUDS
			var by := 2.0 if way == "scaled" else 1.0
			var o := _put(vp, p)
			_open(o, 1.0)
			o.scale = Vector3.ONE * by
			o.position = Vector3(0, h.y * 0.5 * by, 0)
			var to: Vector3 = skins[title]
			_look(stage[1], (to + Vector3(0.35, 0.45, 0.85).normalized() * (3.0 if "far" in way else 0.2)) * by, to * by, 60.0)
			pictures.append(await _picture(vp, 8))
			o.free()
		var changed := _off(pictures[0], pictures[1])
		_holds("%s has a relief up close (%.2f)" % [title, changed], changed > 0.3)
		_holds("  which grows with it (%.2f)" % _off(pictures[1], pictures[2]), _off(pictures[1], pictures[2]) < 0.6 * changed)
		_holds("  and is gone far away (%.3f)" % _off(pictures[3], pictures[4]), _off(pictures[3], pictures[4]) < 0.05 * changed)
	var furry := _preset("life_furball", true)
	furry.relief = RayMarchLifePreset.Relief.BUDS
	var ball := _put(vp, furry)
	_holds("fur has no relief", ball.get_carved_material() != null and ball.get_carved_material().get_shader_parameter("relief_levels") == null)
	vp.free()


func _check() -> void:
	await _check_varyings()
	await _check_first_pass()
	await _check_relief()
	var vp := _viewport(Vector2i(480, 480))
	var cam := Camera3D.new()
	cam.near = 0.05
	vp.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 50, 0)
	vp.add_child(sun)
	for title in _presets:
		var p := _preset(title, true)
		var far := maxf(p.hull_size.x, p.hull_size.y * 1.2)
		var from := Vector3(0.5, 0.7, 1.55) * far
		var to := Vector3(0, p.hull_size.y * 0.42, 0)
		_look(cam, from, to, 40)
		var empty := await _picture(vp)
		var o := _put(vp, p)
		# The column of a vine is seen without the vine.
		if o.get_child_count() > 0:
			o.get_child(0).free()
		_holds("%s has a material, and one for the inside" % title, o.get_carved_material() != null and o.get_carved_material().next_pass is ShaderMaterial)
		_open(o, 1.0)
		var full := await _picture(vp)
		var seen := _off(full, empty)
		# A thin one covers few pixels. With nothing there, the pictures are the same.
		_holds("  is seen (%.2f)" % seen, seen > 0.1)
		_holds("  is still at rate 0", _off(await _picture(vp), full) < 0.01)
		_open(o, 0.0)
		_holds("  looks different shut", p.open_near == p.open_far or _off(await _picture(vp), full) > 0.5)
		_open(o, 1.0)
		o.pattern_seed = 0.5
		_holds("  the seed makes another", _off(await _picture(vp), full) > 0.2)
		o.pattern_seed = 0.0
		o.intensity = 0.0
		_holds("  intensity 0 draws nothing", _off(await _picture(vp), empty) < 0.01)
		o.intensity = 0.5
		var half := _off(await _picture(vp), empty)
		_holds("  intensity 0.5 draws it smaller", half > 0.05 * seen and half < 0.8 * seen)
		o.intensity = 1.0
		_holds("  and back", _off(await _picture(vp), full) < 0.01)
		# One picture from just outside the box and two from inside, each a step of 4 mm further. The
		# step over its side may change no more than the one within, where only the view changes.
		var side: float = p.hull_size.z * 0.5
		var pictures: Array[Image] = []
		for off: float in [0.002, -0.002, -0.006]:
			var eye := Vector3(0.05, p.hull_size.y * 0.8, side + off)
			_look(cam, eye, Vector3(0, p.hull_size.y * 0.4, 0), 70)
			pictures.append(await _picture(vp))
		var over := _off(pictures[0], pictures[1])
		var within := _off(pictures[1], pictures[2])
		_holds("  a camera in the box sees it as one just outside does (%.2f, %.2f)" % [over, within],
				_off(pictures[1], empty) > 0.5 and over < 1.5 * within + 0.5)
		_look(cam, from, to, 40)
		o.shadows = FractalObject.Shadows.PLAIN
		_holds("  the plain shadow is not the box's", _off(await _picture(vp), full) < 0.05)
		o.shadows = FractalObject.Shadows.CHEAP
		# Scaled by the node or by its box, one of the same size is the same.
		var small := BoxMesh.new()
		small.size = p.hull_size * 0.5
		o.mesh = small
		o.build()
		_open(o, 1.0)
		o.scale = Vector3.ONE * 2.0
		_holds("  scaling the node is scaling the box", _off(await _picture(vp), full) < 1.5)
		o.scale = Vector3.ONE
		o.mesh = SphereMesh.new()
		o.build()
		_holds("  a sphere is no box: a warning, and the plain mesh", o.get_carved_material() == null and not o._get_configuration_warnings().is_empty())
		var box := BoxMesh.new()
		box.size = p.hull_size
		o.mesh = box
		o.collider = true
		o.build()
		await physics_frame
		await physics_frame
		var space := vp.find_world_3d().direct_space_state
		var high := maxf(p.solid_part.y * 0.5, 0.1)
		var through := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0, high, 9), Vector3(0, high, -9)))
		_holds("  its solid part stops one, if it has any", through.is_empty() == (p.solid_part == Vector2.ZERO))
		var past := p.hull_size.x * 0.47
		_holds("  and its leaves and arms do not", space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(past, high, 9), Vector3(past, high, -9))).is_empty())
		o.free()
	# It opens by the camera's distance alone.
	var p := _preset("life_lotus", true)
	var o := _put(vp, p)
	var pictures: Array[Image] = []
	for far: float in [p.open_far + 1.0, p.open_near]:
		var way := Vector3(0.3, 0.4, 0.86).normalized()
		_look(cam, o.position + way * far, o.position, rad_to_deg(2.0 * atan(1.2 / far)))
		pictures.append(await _picture(vp))
	_holds("the lotus opens as the camera comes near", _off(pictures[0], pictures[1]) > 3.0)
	o.free()
