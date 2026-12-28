extends SceneTree
## Looks at the impostors of living things (raymarch_impostors.gd), checks and times them. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/impostor_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--seconds <n>] [--pixels <n,n>] [--set <property>=<value>,...]
##
## Modes (default --out res://Screenshots/raymarch_impostors):
##   check     what FractalObject and RayMarchImpostors promise; fails if any does not hold
##   stills    each preset marched, as an impostor just taken, and as one taken 3 and 8 degrees off, at each of
##             --pixels: stills.png, and how many pixels are off, against a marched one seen half a pixel to the side
##   light     each marched and as an impostor, with the sun behind the camera, from the side, and behind the thing: light.png,
##             how light the one is against the other, and how many pixels are off
##   motion    each swaying and turned round, marched and as an impostor: frames in <out>/motion/. Needs --fixed-fps 60 before the "--"
##   change    a walk up to each and back, by which it changes over: frames in <out>/change/, the same way
##   cost      GPU and CPU ms of the meadow from each of its shots, without its things, marched, and with impostors
##   walk      the same along its path: the middle, the 95th percentile and the slowest frame
##   crowd     120 of each preset at once, swaying, at the first of --pixels: GPU ms marched and with impostors. Needs --fixed-fps 60 too, or
##             few pictures fall in each frame
##
## A vine has a column to climb. --set changes RayMarchImpostors.

const LifeTest := preload("res://Experiments/RayMarch/tools/life_test.gd")
const PRESETS := "res://Experiments/RayMarch/presets"
const MEADOW := "res://Scenes/Experiments/RayMarchMeadow/Meadow/Meadow.tscn"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const FULL := Vector2i(1920, 1080)

var _out := "res://Screenshots/raymarch_impostors"
var _presets: PackedStringArray = []
var _pixels: PackedStringArray = ["140", "80", "40"]
var _seconds := 40.0
var _set := {}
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
			"--pixels":
				_pixels = args[i + 1].split(",", false); i += 1
			"--set":
				for pair in args[i + 1].split(",", false):
					_set[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	if mode != "check":
		DirAccess.make_dir_recursive_absolute(_out)
	if _presets.is_empty():
		for f in DirAccess.get_files_at(PRESETS):
			var p := load(PRESETS.path_join(f)) as RayMarchLifePreset
			if p != null:
				_presets.append(f.get_basename())
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if not mode in ["check", "stills", "motion", "change", "cost", "walk", "light", "crowd"]:
		printerr("impostor_test: no mode %s" % mode)
		quit(1)
		return
	await call("_" + mode)
	quit(1 if _failed else 0)


## Empty ground under a plain sky, the sun from the side: [viewport, camera].
func _stage(size: Vector2i) -> Array:
	var vp := SubViewport.new()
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
	sun.directional_shadow_max_distance = 60.0
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color(0.5, 0.65, 0.85)
	plain.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	plain.ambient_light_color = Color(0.6, 0.65, 0.75)
	(scene.find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment).environment = plain
	var cam := Camera3D.new()
	cam.near = 0.05
	scene.add_child(cam)
	cam.make_current()
	return [vp, cam]


func _impostors(under: Node) -> RayMarchImpostors:
	var made := RayMarchImpostors.new()
	made.name = "Impostors"
	for key: String in _set:
		made.set(key, _set[key])
	under.add_child(made)
	return made


func _put(under: Node, title: String, still: bool, impostor: bool) -> FractalObject:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	if still:
		p.life_rate = 0.0
	var o := FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	o.mesh = box
	o.preset = p
	o.impostor = impostor
	o.position.y = box.size.y * 0.5
	under.add_child(o)
	if p.kind == RayMarchLifePreset.Kind.VINE:
		var column := MeshInstance3D.new()
		var round_one := CylinderMesh.new()
		round_one.top_radius = p.column.z
		round_one.bottom_radius = p.column.z
		round_one.height = box.size.y
		column.mesh = round_one
		o.add_child(column)
	return o


func _picture(vp: SubViewport, frames := 8) -> Image:
	for f in frames:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


## How many of the pixels differ by more than 0.12, in percent of those that the thing covers.
func _changed(a: Image, b: Image, empty: Image) -> float:
	var off := 0
	var covered := 0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			if _far(p, empty.get_pixel(x, y)):
				covered += 1
			if _far(p, b.get_pixel(x, y)):
				off += 1
	return 100.0 * off / maxi(covered, 1)


func _far(a: Color, b: Color) -> bool:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > 0.12


## From so many degrees round it, so that its longest side is `pixels` long.
func _look(cam: Camera3D, p: RayMarchLifePreset, pixels: float, turned: float, high: int, up := 14.0) -> void:
	cam.fov = 30.0
	var long: float = p.hull_size[p.hull_size.max_axis_index()]
	var away := long / (pixels * 2.0 * tan(deg_to_rad(15.0)) / high)
	var way := Basis(Vector3.UP, deg_to_rad(25.0 + turned)) * Basis(Vector3.RIGHT, deg_to_rad(-up)) * Vector3.BACK
	var middle := Vector3(0, p.hull_size.y * 0.5, 0)
	cam.look_at_from_position(middle + way * away, middle)


func _stills() -> void:
	const ZOOM := 3
	var size := Vector2i(192, 144)
	var stage := _stage(size)
	var vp: SubViewport = stage[0]
	var cam: Camera3D = stage[1]
	var them := _impostors(vp)
	them.below_pixels = 1000.0
	them.fade_time = 0.0
	var wide := size.x * ZOOM
	var high := size.y * ZOOM
	for title in _presets:
		var sheet := Image.create_empty(wide * 4, high * _pixels.size(), false, Image.FORMAT_RGB8)
		var report := ""
		for k in _pixels.size():
			var pixels := float(_pixels[k])
			var marched := _put(vp, title, true, false)
			# Not `visible`: a vine's column stays.
			marched.layers = 0
			_look(cam, marched.preset, pixels, 0.0, size.y)
			var empty := await _picture(vp)
			marched.layers = 1
			var ours := await _picture(vp)
			var shots: Array[Image] = [ours]
			cam.rotate_object_local(Vector3.UP, 0.5 * deg_to_rad(30.0) / size.y)
			var beside := await _picture(vp)
			marched.free()
			report += "  %d px: %.1f" % [int(pixels), _changed(ours, beside, empty)]
			for turned: float in [0.0, 3.0, 8.0]:
				var o := _put(vp, title, true, true)
				them.most_wrong = 1.0
				_look(cam, o.preset, pixels, turned, size.y)
				await _picture(vp, 12)
				# From now on it is as it is.
				them.most_wrong = 1e9
				_look(cam, o.preset, pixels, 0.0, size.y)
				shots.append(await _picture(vp, 8))
				report += " %.1f" % _changed(ours, shots[-1], empty)
				if not o.is_only_impostor():
					report += "(marched!)"
				o.free()
			for j in shots.size():
				var one := shots[j]
				one.resize(wide, high, Image.INTERPOLATE_NEAREST)
				sheet.blit_rect(one, Rect2i(0, 0, wide, high), Vector2i(j * wide, k * high))
		sheet.save_png(_out.path_join("stills_%s.png" % title))
		print("impostor_test: stills %-18s %% off, half a pixel aside, then taken 0, 3 and 8 degrees off:%s" % [title, report])


## How light the pixels are that the thing covers, in the mean.
func _lightness(a: Image, full: Image, empty: Image) -> float:
	var sum := 0.0
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			if _far(full.get_pixel(x, y), empty.get_pixel(x, y)):
				sum += a.get_pixel(x, y).srgb_to_linear().get_luminance()
				count += 1
	return sum / maxi(count, 1)


func _light() -> void:
	const ZOOM := 3
	const SUNS := {"front": Vector3(-35, 25, 0), "side": Vector3(-30, 115, 0), "back": Vector3(-30, 205, 0), "above": Vector3(-80, 60, 0)}
	var size := Vector2i(192, 144)
	var stage := _stage(size)
	var vp: SubViewport = stage[0]
	var sun := vp.find_children("Sun", "DirectionalLight3D", true, false)[0] as DirectionalLight3D
	var them := _impostors(vp)
	them.below_pixels = 1000.0
	them.fade_time = 0.0
	for title in _presets:
		var sheet := Image.create_empty(size.x * ZOOM * SUNS.size(), size.y * ZOOM * 2, false, Image.FORMAT_RGB8)
		var report := ""
		for k in SUNS.size():
			sun.rotation_degrees = SUNS.values()[k]
			var shots: Array[Image] = []
			var empty: Image
			for way in 2:
				var o := _put(vp, title, true, way == 1)
				_look(stage[1], o.preset, float(_pixels[0]), 0.0, size.y)
				if way == 0:
					o.layers = 0
					empty = await _picture(vp)
					o.layers = 1
				shots.append(await _picture(vp, 12))
				o.free()
			report += "  %s %.2f, %.1f%%" % [SUNS.keys()[k], _lightness(shots[1], shots[0], empty) / _lightness(shots[0], shots[0], empty), _changed(shots[0], shots[1], empty)]
			for way in 2:
				shots[way].resize(size.x * ZOOM, size.y * ZOOM, Image.INTERPOLATE_NEAREST)
				sheet.blit_rect(shots[way], Rect2i(Vector2i.ZERO, size * ZOOM), Vector2i(k, way) * size * ZOOM)
		sheet.save_png(_out.path_join("light_%s.png" % title))
		print("impostor_test: light %-18s" % title, report)


func _crowd() -> void:
	const COUNT := Vector2i(15, 8)
	Engine.max_fps = 0
	var stage := _stage(FULL)
	var vp: SubViewport = stage[0]
	var them := _impostors(vp)
	them.fade_time = 0.0
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	for atlas: SubViewport in [them._shapes, them._colors]:
		RenderingServer.viewport_set_measure_render_time(atlas.get_viewport_rid(), true)
	for title in _presets:
		var things := []
		for i in COUNT.x * COUNT.y:
			var o := _put(vp, title, false, true)
			var room := maxf(o.preset.hull_size.x, o.preset.hull_size.z) * 1.05
			o.position += Vector3((i % COUNT.x - (COUNT.x - 1) * 0.5) * room, 0.0, (i / COUNT.x - (COUNT.y - 1) * 0.5) * room)
			o.pattern_seed = fmod(i * 0.618, 1.0)
			if o._wrap != null:
				RenderingServer.viewport_set_measure_render_time(o._wrap.get_viewport_rid(), true)
			things.append(o)
		_look(stage[1], things[0].preset, float(_pixels[0]), 0.0, FULL.y, 35.0)
		var results := {"ground": [], "marched": [], "impostors": []}
		for round in 7:
			for way: String in results:
				for o: FractalObject in things:
					o.layers = 0 if way == "ground" else 1
				them.below_pixels = 1000.0 if way == "impostors" else 0.0
				them._mesh.visible = way == "impostors"
				for f in 90:
					await RenderingServer.frame_post_draw
					if f >= 60 and round > 0:
						results[way].append(_frame_ms(vp, them, things))
				if round == 0 and way != "ground":
					vp.get_texture().get_image().save_png(_out.path_join("crowd_%s_%s.png" % [title, way]))
		# Pictures come in some frames only, so of those the mean.
		var mean := func(column: int) -> float:
			return results.impostors.reduce(func(sum: float, r: PackedFloat64Array) -> float: return sum + r[column], 0.0) / results.impostors.size()
		print("impostor_test: crowd %-18s ground %.2f, marched %.2f, impostors %.2f ms, of that pictures %.2f, %.1f a frame" % [title, _middle_of(results.ground, 0),
				_middle_of(results.marched, 0), mean.call(0), mean.call(1), mean.call(4)])
		for o: FractalObject in things:
			o.free()


## The meadow in a viewport of its own: [viewport, scene, its impostors, its things].
func _meadow() -> Array:
	var vp := SubViewport.new()
	vp.size = FULL
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var them := _impostors(vp)
	var scene := (load(MEADOW) as PackedScene).instantiate()
	vp.add_child(scene)
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	for atlas: SubViewport in [them._shapes, them._colors]:
		RenderingServer.viewport_set_measure_render_time(atlas.get_viewport_rid(), true)
	var things := scene.find_children("*", "FractalObject", false, false)
	for o: FractalObject in things:
		if o._wrap != null:
			RenderingServer.viewport_set_measure_render_time(o._wrap.get_viewport_rid(), true)
	return [vp, scene, them, things]


## What the last frame took: all of the GPU, the pictures of the impostors, the wraps, and RayMarchImpostors on the CPU.
func _frame_ms(vp: SubViewport, them: RayMarchImpostors, things: Array) -> PackedFloat64Array:
	var pictures := 0.0
	if them.drawn_pictures > 0:
		for atlas: SubViewport in [them._shapes, them._colors]:
			pictures += RenderingServer.viewport_get_measured_render_time_gpu(atlas.get_viewport_rid())
	var wraps := 0.0
	for o: FractalObject in things:
		if o.visible and o._wrap != null and o._wrap.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			wraps += RenderingServer.viewport_get_measured_render_time_gpu(o._wrap.get_viewport_rid())
	return [RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()) + pictures + wraps, pictures, wraps, them.cpu_ms, them.drawn_pictures]


func _middle_of(all: Array, column: int) -> float:
	var values := all.map(func(r: PackedFloat64Array) -> float: return r[column])
	values.sort()
	return values[values.size() / 2]


func _cost() -> void:
	Engine.max_fps = 0
	var made := _meadow()
	var vp: SubViewport = made[0]
	var them: RayMarchImpostors = made[2]
	var things: Array = made[3]
	var below := them.below_pixels
	var cams := (made[1] as Node).find_children("Shot_*", "Camera3D", false, false)
	var results := {}
	var start := Time.get_ticks_msec()
	var rounds := 0
	# In turns, for whatever else uses the GPU, and its heat, to meet all alike. The first round compiles.
	while rounds < 3 or Time.get_ticks_msec() - start < _seconds * 1000.0:
		for cam: Camera3D in cams:
			cam.make_current()
			# The last is those near alone, without the impostors.
			for way: String in ["ground", "marched", "impostors", "near"]:
				for o: FractalObject in things:
					o.visible = way != "ground"
				them.below_pixels = below if way == "impostors" or way == "near" else 0.0
				them._mesh.visible = way != "near"
				# Until all have changed over.
				for f in 400:
					await RenderingServer.frame_post_draw
					if f > 3 and them._forms.all(func(form: RayMarchImpostors.Form) -> bool: return form.shown == (1.0 if form.wanted else 0.0)):
						break
				var got: Array[PackedFloat64Array] = []
				for f in 27 if way == "impostors" else 8:
					await RenderingServer.frame_post_draw
					if f >= 3:
						got.append(_frame_ms(vp, them, things))
				var key := [String(cam.name), way]
				if rounds == 0:
					results[key] = []
					if way != "ground":
						var img := vp.get_texture().get_image()
						img.save_png(_out.path_join("%s_%s.png" % [cam.name, way]))
				else:
					results[key].append(PackedFloat64Array([_middle_of(got, 0), _middle_of(got, 1), _middle_of(got, 2), _middle_of(got, 3), _middle_of(got, 4)]))
				if way == "impostors" and rounds == 1:
					var shown := them._forms.filter(func(form: RayMarchImpostors.Form) -> bool: return form.shown >= 1.0).size()
					print("impostor_test: %s has %d impostors of %d, %.1f of %.1f million texels" % [cam.name, shown, things.size(), them.taken_texels * 1e-6, them.atlas_size * them.atlas_size * 1e-6])
		rounds += 1
	for key: Array in results:
		print("impostor_test: cost %-14s %-9s GPU %6.2f ms, of that pictures %.2f, wraps %.2f; CPU %.2f ms; %d pictures a frame" % [key[0], key[1],
				_middle_of(results[key], 0), _middle_of(results[key], 1), _middle_of(results[key], 2), _middle_of(results[key], 3), int(_middle_of(results[key], 4))])
	print("impostor_test: %d rounds" % (rounds - 1))


func _frames(vp: SubViewport, title: String, count: int, each: Callable) -> void:
	var dir := _out.path_join(title)
	DirAccess.make_dir_recursive_absolute(dir)
	for f in range(-20, count):
		each.call(maxi(f, 0))
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	print("impostor_test: ", title)


## Two side by side at the same moment, the left one marched: still at first, then with the view turning round them.
func _motion() -> void:
	var size := Vector2i(480, 200)
	var stage := _stage(size)
	var vp: SubViewport = stage[0]
	var cam: Camera3D = stage[1]
	var them := _impostors(vp)
	them.fade_time = 0.0
	them.below_pixels = 1000.0
	for title in _presets:
		var pair: Array[FractalObject] = [_put(vp, title, false, false), _put(vp, title, false, true)]
		var p := pair[0].preset as RayMarchLifePreset
		var wide := p.hull_size[p.hull_size.max_axis_index()]
		# In step in spite of where they are: a thing's phase goes by its place and its seed.
		for i in 2:
			pair[i].position.x = (i - 0.5) * wide * 1.15
			pair[i]._set_all("life_moment", -0.9 * pair[i].position.x)
		await _frames(vp, "motion/" + title, 180, func(f: int) -> void:
			_look(cam, p, float(_pixels[0]), 25.0 + 30.0 * maxf(f - 60, 0.0) / 60.0 - 50.0, size.y))
		for o in pair:
			o.free()


## At 3 m/s up to where it is marched, and back.
func _change() -> void:
	var size := Vector2i(480, 360)
	var stage := _stage(size)
	var vp: SubViewport = stage[0]
	var them := _impostors(vp)
	for title in _presets:
		var o := _put(vp, title, false, true)
		var p := o.preset as RayMarchLifePreset
		var shown := PackedFloat32Array()
		await _frames(vp, "change/" + title, 200, func(f: int) -> void:
			var pixels := them.below_pixels * lerpf(0.75, 1.5, 1.0 - absf(f / 100.0 - 1.0))
			_look(stage[1], p, pixels, 0.0, size.y)
			if f > 0 and them._by_object.has(o):
				shown.append(them._by_object[o].shown))
		print("  in the middle of the change in %d of %d frames" % [Array(shown).filter(func(s: float) -> bool: return s > 0.0 and s < 1.0).size(), shown.size()])
		o.free()


## Along the path of the meadow at 1080p.
func _walk() -> void:
	Engine.max_fps = 0
	var made := _meadow()
	var vp: SubViewport = made[0]
	var them: RayMarchImpostors = made[2]
	var things: Array = made[3]
	var below := them.below_pixels
	var follow := (made[1] as Node).get_node("BenchPath/Follow") as PathFollow3D
	(follow.get_node("BenchCamera") as Camera3D).make_current()
	var seconds := _seconds / 4.0
	# Twice each, in turns; the first time round only compiles.
	for turn in 6:
		var way: String = ["marched", "impostors"][turn % 2]
		them.below_pixels = below if way == "impostors" else 0.0
		follow.progress_ratio = 0.0
		for f in 100:
			await RenderingServer.frame_post_draw
		var all: Array[PackedFloat64Array] = []
		var whole: Array[float] = []
		var start := Time.get_ticks_usec()
		var last := start
		while last - start < seconds * 1e6 * (0.5 if turn < 2 else 1.0):
			# The meadow's 80 m faster than one walks.
			follow.progress_ratio = (last - start) * 1e-6 / seconds
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			whole.append((now - last) * 1e-3)
			last = now
			all.append(_frame_ms(vp, them, things))
		if turn < 2:
			continue
		var line := "impostor_test: walk %-9s" % way
		for column: Array in [["GPU", all.map(func(r: PackedFloat64Array) -> float: return r[0])], ["CPU of the impostors", all.map(func(r: PackedFloat64Array) -> float: return r[3])], ["frame", whole]]:
			var values: Array = column[1]
			values.sort()
			line += "  %s %.2f, %.2f, %.2f ms" % [column[0], values[values.size() / 2], values[int(values.size() * 0.95)], values[-1]]
		print(line, "  (middle, 95th percentile, slowest of %d; most in the atlas %.1f million)" % [all.size(), them.taken_texels * 1e-6])


func _holds(what: String, yes: bool) -> void:
	print("impostor_test: %s  %s" % ["ok    " if yes else "FAILED", what])
	_failed += int(not yes)


## No texel belongs to two pictures, or to one and to what is free, and all of them are there.
func _tiles_hold(them: RayMarchImpostors) -> bool:
	const PART := 32
	var wide := them.atlas_size / PART
	var taken := PackedByteArray()
	taken.resize(wide * wide)
	var all := []
	for form in them._forms:
		for picture in form.pictures:
			if picture.kind >= 0:
				all.append([picture.corner, picture.kind])
			elif picture.cell > 0.0:
				return false
	for kind in them._free.size():
		for corner: Vector2i in them._free[kind]:
			all.append([corner, kind])
	for one: Array in all:
		var size: Vector2i = RayMarchImpostors.TILES[one[1]] / PART
		for y in size.y:
			for x in size.x:
				var at: Vector2i = one[0] / PART + Vector2i(x, y)
				taken[at.y * wide + at.x] += 1
	return taken.count(1) == taken.size()


func _check() -> void:
	# So that a number of frames is a time.
	Engine.max_fps = 60
	var size := Vector2i(192, 144)
	var stage := _stage(size)
	var vp: SubViewport = stage[0]
	var cam: Camera3D = stage[1]
	# Not given a node, it makes one.
	# One that looks another from afar with another seed, as a ball of flowers does not.
	var o := _put(vp, "life_ammonite" if "life_ammonite" in _presets else _presets[0], true, true)
	var p := o.preset as RayMarchLifePreset
	_look(cam, p, 60.0, 0.0, size.y)
	var alone := await _picture(vp, 80)
	var them := o._impostors
	_holds("a node is made for it", them != null and them.get_viewport() == vp)
	them.fade_time = 0.0
	alone = await _picture(vp, 20)
	_holds("far away it is only an impostor", o.is_only_impostor())
	o.visible = false
	var empty := await _picture(vp, 12)
	_holds("hidden, it is not seen", _changed(alone, empty, empty) > 50.0 and not o.is_only_impostor())
	o.visible = true
	_holds("and back", _changed(await _picture(vp, 20), alone, empty) < 8.0)
	o.impostor = false
	var marched := await _picture(vp, 12)
	_holds("switched off, it is marched", o._impostors == null and them._forms.is_empty() and _changed(marched, alone, empty) < 60.0)
	_holds("  and has its layers", o.layers == 1 and _changed(marched, empty, empty) > 50.0)
	o.impostor = true
	await _picture(vp, 20)
	_holds("and on again", o.is_only_impostor())
	o.intensity = 0.4
	_holds("intensity makes it smaller", _changed(await _picture(vp, 20), alone, empty) > 30.0)
	o.intensity = 0.0
	_holds("  and 0 nothing", _changed(await _picture(vp, 20), empty, alone) < 1.0)
	o.intensity = 1.0
	o.pattern_seed = 0.5
	_holds("the seed makes another", _changed(await _picture(vp, 20), alone, empty) > 15.0)
	o.pattern_seed = 0.0
	o.position.x += 0.4
	_holds("it moves", _changed(await _picture(vp, 20), alone, empty) > 30.0)
	o.position.x -= 0.4
	_holds("  and back", _changed(await _picture(vp, 60), alone, empty) < 12.0)
	_look(cam, p, 400.0, 0.0, size.y)
	await _picture(vp, 20)
	_holds("near, nothing of it is an impostor, and its tiles are free", them._forms[0].shown == 0.0 and them.taken_texels == 0)
	# With a fade, there and back, in about its time.
	them.fade_time = 0.3
	for there: bool in [true, false]:
		_look(cam, p, 60.0 if there else 400.0, 0.0, size.y)
		await _picture(vp, 9)
		var half := them._forms[0].shown
		await _picture(vp, 25)
		_holds("it fades %s (%.2f, then %.2f)" % ["in" if there else "out again", half, them._forms[0].shown], half > 0.0 and half < 1.0 and them._forms[0].shown == float(there))
	them.fade_time = 0.0
	_look(cam, p, 60.0, 0.0, size.y)
	await _picture(vp, 10)
	them.free()
	_holds("without the node it is marched", o._impostors == null and _changed(await _picture(vp, 5), marched, empty) < 1.0)
	o.impostor = false
	o.impostor = true
	await _picture(vp, 20)
	them = o._impostors
	_holds("  and it gets another", o.is_only_impostor() or them != null)
	them.fade_time = 0.0
	# Many come and go, more than there is room for.
	var crowd: Array[FractalObject] = []
	for i in 220:
		var one := _put(vp, _presets[i % _presets.size()], false, true)
		one.position += Vector3((i % 20 - 10) * 3.0, 0, -(i / 20) * 3.0)
		crowd.append(one)
	them.below_pixels = 1000.0
	them.texels_a_frame = 1000000
	_look(cam, p, 100.0, 0.0, size.y)
	var whole := true
	for step in 12:
		_look(cam, p, 60.0 + 900.0 * (step % 4), 10.0 * step, size.y * 8 if step % 2 == 0 else size.y)
		await _picture(vp, 10)
		whole = whole and _tiles_hold(them)
		for i in 10:
			crowd.pop_back().free()
	_holds("tiles are never shared nor lost", whole)
	for one in crowd:
		one.free()
	o.free()
	await _picture(vp, 3)
	_holds("all gone, all is free", them.taken_texels == 0 and them._forms.is_empty() and _tiles_hold(them) and them._free[0].size() == pow(them.atlas_size / 256.0, 2.0))
	# Things that stand still, too many for a full atlas: they give room to each other all the same.
	crowd.clear()
	for i in 120:
		crowd.append(_put(vp, "life_furball", true, true))
		crowd[-1].position += Vector3((i % 15 - 7) * 0.9, 0, (i / 15 - 4) * 0.9)
	_look(cam, crowd[0].preset, 100.0, 0.0, size.y, 35.0)
	var until := Time.get_ticks_msec() + 15000
	var all_have := func() -> bool:
		return them._forms.size() == 120 and them._forms.all(func(form: RayMarchImpostors.Form) -> bool: return form.shown >= 1.0 and form.pictures[2].cell > 0.0)
	while Time.get_ticks_msec() < until and not all_have.call():
		await process_frame
	_holds("in a full atlas each has its picture and its shadow", all_have.call() and _tiles_hold(them))
	for one in crowd:
		one.free()
	var last := await _picture(vp, 4)
	_look(cam, p, 60.0, 0.0, size.y)
	last = await _picture(vp, 4)
	_holds("  and nothing is left in the picture", _changed(last, empty, alone) < 1.0)
