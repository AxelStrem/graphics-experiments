extends SceneTree
## Compares granules with marching: a fractal is made of parts that look like the whole, so one of them is drawn once, as height,
## slope, occlusion and what its colours are made of, and that picture is used for all of them (raymarch_granule.gd). Also a first
## pass at a third of the screen's size, which finds where the full rays may start. The tiles for walls (granule_wall*) are a trial
## that only the comparison scene uses. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/granule_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--turn <n>] [--at <x,y>] [--only <a,b>] [--param <name>=<value>,...]
##
## What came of it: README.md, "Granules".
##
## Modes (default --out res://Screenshots/raymarch_granules):
##   stills   pictures of each way, and how many pixels are off against the marched one, next to FSR 1 and to the marched one half a pixel aside
##   cost     GPU ms of each way, in turns (--rounds)
##   check    what FractalObject promises of its granules; fails if any does not hold
##   bake     a wall's patch for --away, saved for the comparison scene (tools/build_granules.gd)
##   motion   --count frames of a slow move past it, for shimmer.py, with --sway of the plant
##
## A living thing that is a cone of buds or a head of parts gets one bud's or part's picture, any other preset a wall's: `tiles`, of one patch of it, and for a
## kaleidoscope `granules`, of the whole in all three directions. --only takes some of these ways: marched, granules, tiles, each also with
## " + first pass" after it. --at is the place on a wall that is looked at, --turn looks at a living thing from so many degrees round it.
## --size is the side in texels of a wall's picture. --patch, --part and --deep are the wall's patch, --whole and --whole-levels
## the kaleidoscope's picture, --levels how many levels a wall has. --param changes the shaders: granule_blur=0.35 gives buds within buds
## sooner than marching does.

const PRESETS := "res://Experiments/RayMarch/presets"
const TOOLS := "res://Experiments/RayMarch/tools"
const Walls := preload("res://Experiments/RayMarch/granule_walls.gd")
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
const FOV := 60.0
const PATCHES := "res://Scenes/Experiments/RayMarchGranules/Comparison"
const EVERY := 2
const CHANGED := 0.12

var _out := "res://Screenshots/raymarch_granules"
var _presets: PackedStringArray = ["life_romanesco", "life_buds_ember", "life_cauliflower", "life_broccoli", "life_sunflower", "life_allium", "life_pine_cone"]
var _away: PackedFloat64Array = [0.1, 0.4, 1.0]
var _rounds := 5
var _turn := 0.0
var _count := 24
## The place on a wall that is looked at.
var _at := Vector2(0.45, 1.6)
var _size := 512
var _sway := 0.0
var _param := {}
var _only: PackedStringArray = []

var _vp: SubViewport
var _cam: Camera3D
var _first: SubViewport
var _finds: SubViewport
var _thing: FractalObject
var _draws: Array[ShaderMaterial] = []
## A living thing's: with the formula, and with the granule.
var _first_shaders: Array[Shader] = []
var _shaders := {}
var _title := ""
## Of a wall's granule: its shape and its traps; how wide it is, for each of its texels, in pixels; what part of it is the least that
## is left to the coarse march; and how deep it goes, against its width.
var _patches: Array[SubViewport] = []
var _patch := 0.5
var _part := 0.3
var _deep := 0.3
## Of a kaleidoscope's granule in all three directions: its side in texels, and its levels.
var _whole := 128
var _whole_levels := 4
## How many levels a wall is drawn with, if that is more than it has.
var _levels := 0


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
			"--turn":
				_turn = float(args[i + 1]); i += 1
			"--at":
				_at = Vector2(args[i + 1].split_floats(",")[0], args[i + 1].split_floats(",")[1]); i += 1
			"--count":
				_count = int(args[i + 1]); i += 1
			"--size":
				_size = int(args[i + 1]); i += 1
			"--sway":
				_sway = float(args[i + 1]); i += 1
			"--patch":
				_patch = float(args[i + 1]); i += 1
			"--part":
				_part = float(args[i + 1]); i += 1
			"--deep":
				_deep = float(args[i + 1]); i += 1
			"--whole":
				_whole = int(args[i + 1]); i += 1
			"--whole-levels":
				_whole_levels = int(args[i + 1]); i += 1
			"--levels":
				_levels = int(args[i + 1]); i += 1
			"--only":
				_only = args[i + 1].split(",", false); i += 1
			"--param":
				for pair in args[i + 1].split(",", false):
					_param[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	if not mode in ["stills", "cost", "motion", "bake", "check"]:
		printerr("granule_test: no mode %s" % mode)
		quit(1)
		return
	_out = ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_stage()
	if mode == "check":
		quit(await _check())
		return
	for title in _presets:
		_title = title
		var wall := not title.begins_with("life_")
		if wall:
			await _put_wall(title)
		else:
			await _put(title)
		for away in _away:
			await _aim(away)
			if wall:
				await _draw_patch(away)
			await call("_" + mode, title, away)
		_thing.free()
	quit()


## Empty ground under a plain sky, the sun from the side, as near_test.gd has it.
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
	# A viewport in another is drawn before it, in the same frame.
	_first = RayMarchGranule.target(FULL / 3)
	_vp.add_child(_first)
	_finds = RayMarchGranule.target(FULL / 4)
	_vp.add_child(_finds)
	for vp: SubViewport in [_vp, _first]:
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)


func _material_of(vp: SubViewport, code: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = code
	(vp.get_child(0) as ColorRect).material = mat
	return mat


## The living things' shader with a first pass alone, which no preset has.
func _life_shader(kind: String, inside: bool) -> Shader:
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode depth_prepass_disabled, %s;\n#define LIFE_%s\n#define FIRST_PASS\n%s#include \"res://Experiments/RayMarch/raymarch_life.gdshaderinc\"\n" % [
			"cull_front, shadows_disabled" if inside else "depth_behind", kind, "#define INSIDE\n" if inside else ""]
	return shader


## A block with a wall's preset, and the shaders that draw its granule.
func _put_wall(title: String) -> void:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchPreset).duplicate() as RayMarchPreset
	p.spin_speed = 0.0
	p.breathe_rate = 0.0
	p.iterations = maxi(p.iterations, _levels)
	_thing = FractalObject.new()
	var box := BoxMesh.new()
	box.size = Vector3(4, 3, 4)
	_thing.mesh = box
	_thing.preset = p
	_thing.position.y = 1.5
	_vp.add_child(_thing)
	var family: String = RayMarchPreset.Family.keys()[p.family]
	_shaders = {"marched": [_thing.get_carved_material().shader]}
	for kind: String in ["marched", "tiles", "granules"] if family == "KALEIDO" else ["marched", "tiles"]:
		if kind != "marched":
			_shaders[kind] = [Walls.wall_shader(family, kind, false)]
		_shaders[kind + " + first pass"] = [Walls.wall_shader(family, kind, true)]
	_thing._set_all("first_pass", _first.get_texture())
	for key: String in _param:
		_thing._set_all(key, _param[key])
	var head := "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define SOLID_BOX\n#define FOLD_%s\n%s" % [family, Walls.body().get_slice("#ifdef VERTEX_FOLD", 0)]
	# At rest they are the uniforms. As flat varyings of a canvas shader the matrix does not come through.
	var folds := FileAccess.get_file_as_string("res://Experiments/RayMarch/sdf_folds.gdshaderinc")
	for name_of: String in ["mat3 now_rotation;", "vec3 now_offset;"]:
		assert("varying flat " + name_of in folds)
		folds = folds.replace("varying flat " + name_of, "")
	folds = folds.replace("now_rotation", "fold_rotation").replace("now_offset", "fold_offset")
	head = head.replace("#include \"res://Experiments/RayMarch/sdf_folds.gdshaderinc\"", folds)
	_draws = []
	if family == "KALEIDO":
		await _draw_whole(head)
	for tiles: bool in [false, true]:
		var code := head + "uniform float detail_pixels = 2.0;\nuniform float coarse_levels = 4.0;\n"
		code += "#define FIRST_HULL solid.xyz\n#define FIRST_DISTANCE(p, t) carved(p, %s)\n#define FIRST_STEP 0.85\n#include \"res://Experiments/RayMarch/granule_first.gdshaderinc\"\n" % ("min(levels_for(seen_pixel * t * detail_pixels), coarse_levels)" if tiles else "levels_for(seen_pixel * t * detail_pixels)")
		var mat := ShaderMaterial.new()
		mat.shader = Shader.new()
		mat.shader.code = code
		_draws.append(mat)
	(_finds.get_child(0) as ColorRect).material = _draws[0].duplicate()
	for mat: ShaderMaterial in _draws + [(_finds.get_child(0) as ColorRect).material]:
		_tell_same(mat)
	_patches = []
	for coloring: bool in [false, true]:
		var vp := RayMarchGranule.target(Vector2i.ONE * _size)
		root.add_child(vp)
		var mat := _material_of(vp, head + "#include \"%s/granule_wall_draw.gdshaderinc\"\n" % TOOLS)
		mat.set_shader_parameter("coloring", coloring)
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		_patches.append(vp)


## The whole fractal of a cell, as granule_fold.gdshaderinc reads it, slice by slice.
func _draw_whole(head: String) -> void:
	const COLUMNS := 16
	var rows := ceili(float(_whole) / COLUMNS)
	var vp := RayMarchGranule.target(Vector2i(COLUMNS, rows) * _whole)
	root.add_child(vp)
	var mat := _material_of(vp, head + """uniform float whole_size;
uniform float whole_levels;
void fragment() {
	vec2 texel = floor(FRAGCOORD.xy);
	vec2 slice = floor(texel / whole_size);
	vec3 p = vec3(texel - slice * whole_size, slice.x + slice.y * %d.0) / (whole_size - 1.0);
	vec4 trap;
	float d = fold_distance(p, whole_levels, trap);
	COLOR = vec4(d, trap.w, trap.y, trap.z);
}
""" % COLUMNS)
	_tell_same(mat)
	mat.set_shader_parameter("whole_size", float(_whole))
	mat.set_shader_parameter("whole_levels", float(_whole_levels))
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await _frames(6)
	print("granule_test: a cell's %d levels in %d^3 texels drawn in %.2f ms" % [_whole_levels, _whole, _ms([vp])])
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBAH)
	vp.queue_free()
	var slices: Array[Image] = []
	for i in _whole:
		slices.append(img.get_region(Rect2i(i % COLUMNS * _whole, i / COLUMNS * _whole, _whole, _whole)))
	var texture := ImageTexture3D.new()
	texture.create(Image.FORMAT_RGBAH, _whole, _whole, _whole, false, slices)
	_thing._set_all("granule_whole", texture)
	_thing._set_all("granule_levels", float(_whole_levels))


## Draws a wall's granule at the place in the middle of the view, for a pixel as wide as it is there.
func _draw_patch(from: float) -> void:
	var away := from
	var high := tan(deg_to_rad(0.5 * FOV))
	var wide := _patch * _size * 2.0 * high / FULL.y * away * 1.25
	var p := _thing.preset
	# As many coarse levels as have parts of more than a third of the patch.
	var coarse := clampf(log(2.0 * p.cell / (_part * wide)) / log(p.fold_scale), 1.0, p.iterations)
	var told := {"patch_wide": wide, "granule_depth": _deep * wide, "coarse_levels": coarse}
	for key: String in told:
		if not _param.has(key):
			_thing._set_all(key, told[key])
	for mat: ShaderMaterial in _draws:
		_tell_same(mat)
	for vp in _patches:
		var mat := (vp.get_child(0) as ColorRect).material as ShaderMaterial
		_tell_same(mat)
		mat.set_shader_parameter("patch_axes", Basis(Vector3.RIGHT, Vector3.UP, Vector3.BACK))
		mat.set_shader_parameter("fine_levels", float(p.iterations))
		for key: String in told:
			mat.set_shader_parameter(key, _param.get(key, told[key]))
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# Of places in view, the one where most of the patch is relief, neither bare nor a gap.
	var img_of := _finds.get_texture().get_image()
	var middle := Vector3.ZERO
	var best := -1.0
	for i in 66:
		var on := Vector2((i % 11 + 0.5) / 11.0, (i / 11 + 0.5) / 6.0) * 2.0 - Vector2.ONE
		var texel := Vector2i((on * 0.5 + Vector2(0.5, 0.5)) * Vector2(img_of.get_size()))
		var there := _cam.global_transform * (Vector3(on.x * high * FULL.x / FULL.y, -on.y * high, -1.0).normalized() * img_of.get_pixelv(texel).r) - _thing.global_position
		if there.z < 2.0 - 0.8 * p.shell_depth or absf(there.x) > 2.0 - 0.5 * wide:
			continue
		(_patches[0].get_child(0) as ColorRect).material.set_shader_parameter("patch_middle", there)
		await _frames(2)
		var tried := _patches[0].get_texture().get_image()
		var relief := 0.0
		for y in range(8, _size, 16):
			for x in range(8, _size, 16):
				var c := tried.get_pixel(x, y)
				var beside := tried.get_pixel(x + 6, y + 6)
				relief += float(absf(c.r) < 0.7 * _deep * wide and c.g * c.g + c.b * c.b < 0.8) * minf(absf(c.g - beside.g) + absf(c.b - beside.b), 0.3) * (1.0 - c.a)
		if relief > best:
			best = relief
			middle = there
	for vp in _patches:
		((vp.get_child(0) as ColorRect).material as ShaderMaterial).set_shader_parameter("patch_middle", middle)
	await _frames(6)
	print("granule_test: %s" % middle, " a granule %.3f m wide of %d levels over %.1f coarse ones, drawn in %.2f ms" % [wide, p.iterations, coarse, _ms(_patches)])
	for vp in _patches:
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBAH)
		img.generate_mipmaps()
		_thing._set_all("granule" if vp == _patches[0] else "granule_traps", ImageTexture.create_from_image(img))
		if vp == _patches[0]:
			var seen := Image.create_empty(_size, _size, false, Image.FORMAT_RGB8)
			for y in range(0, _size):
				for x in range(0, _size):
					var c := img.get_pixel(x, y)
					seen.set_pixel(x, y, Color(0.5 - 0.5 * c.r / (_deep * wide), 0.5 + 0.5 * c.g, 1.0 - c.a))
			seen.save_png(_out.path_join("granule_%s_%d.png" % [_title, roundi(from * 100)]))


## A preset wide open and still.
func _put(title: String) -> void:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	p.life_rate = 0.0
	p.life_sway = _sway
	p.wrap_texels = 0
	p.first_pass = false
	_thing = FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	_thing.mesh = box
	_thing.preset = p
	_thing.position.y = box.size.y * 0.5
	_thing.granules = true
	_vp.add_child(_thing)
	_thing._set_all("open_near", 0.0)
	_thing._set_all("open_far", 0.0)
	for key: String in _param:
		_thing._set_all(key, _param[key])
	var kind: String = RayMarchLifePreset.Kind.keys()[p.kind]
	var mat := _thing.get_carved_material()
	_shaders = {"marched": [mat.shader, (mat.next_pass as ShaderMaterial).shader]}
	var granule := [p.granule_shader(false), p.granule_shader(true)]
	_shaders["granules"] = granule
	_shaders["marched + first pass"] = [_life_shader(kind, false), _life_shader(kind, true)]
	_shaders["granules + first pass"] = granule
	var asked := Time.get_ticks_usec()
	var longest := 0
	while not _thing.get_granule().is_ready():
		var before := Time.get_ticks_usec()
		await process_frame
		longest = maxi(longest, Time.get_ticks_usec() - before)
	print("granule_test: %s, the granule is there %d ms after it was asked for, the longest frame took %d ms" % [title, (Time.get_ticks_usec() - asked) / 1000, longest / 1000])
	_save_granule(_thing.get_granule()._picture.shape.get_image(), _thing.get_granule()._picture.most, title)
	RenderingServer.viewport_set_measure_render_time(_thing.get_granule().get_atlas().get_viewport_rid(), true)
	# The first pass, with the formula and with the granule.
	var formula := Shader.new()
	formula.code = "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define LIFE_%s\n#include \"res://Experiments/RayMarch/life_first.gdshaderinc\"\n" % kind
	_first_shaders = [formula, _thing.get_granule()._first.shader]
	_draws = []
	var finds := ShaderMaterial.new()
	finds.shader = formula
	_tell_same(finds)
	(_finds.get_child(0) as ColorRect).material = finds


## All that the marched one is told.
func _tell_same(mat: ShaderMaterial) -> void:
	var carved := _thing.get_carved_material()
	for u: Dictionary in mat.shader.get_shader_uniform_list():
		var value: Variant = carved.get_shader_parameter(u.name)
		if value != null:
			mat.set_shader_parameter(u.name, value)


## The height of a granule, and its slopes, four times over to see its seams. A part's is how far it stays inside its ball.
func _save_granule(img: Image, most: float, title: String) -> void:
	var seen := Image.create_empty(_size, _size, false, Image.FORMAT_RGB8)
	for y in _size:
		for x in _size:
			var c := img.get_pixel((x * 2) % _size, (y * 2) % _size)
			var high := clampf(0.3 + 0.7 * c.r / most if most > 0.0 else 1.0 + 1.5 * c.r, 0, 1)
			seen.set_pixel(x, y, Color(high * (0.75 + 0.35 * c.g - 0.35 * c.b), high * 0.8, c.a))
	seen.save_png(_out.path_join("granule_%s.png" % title))


func _frames(count: int) -> void:
	for f in count:
		await RenderingServer.frame_post_draw


## "ground" alone, "shadow" that it casts alone, or a variant of _shaders.
func _show(what: String) -> void:
	_thing.visible = what != "ground"
	_first.render_target_update_mode = SubViewport.UPDATE_ALWAYS if "first pass" in what else SubViewport.UPDATE_DISABLED
	if what == "ground":
		return
	var pair: Array = _shaders[what]
	var mat := _thing.get_carved_material()
	if mat.shader != pair[0]:
		mat.shader = pair[0]
		if pair.size() > 1:
			(mat.next_pass as ShaderMaterial).shader = pair[1]
	if _title.begins_with("life_"):
		_first.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_thing.get_granule().first_pass = "first pass" in what
		_thing.get_granule()._first.shader = _first_shaders[int("granules" in what)]
		return
	(_first.get_child(0) as ColorRect).material = _draws[int("tiles" in what)]


## Tells the first pass where the camera is.
func _see(from: Transform3D) -> void:
	_cam.global_transform = from
	var high := tan(deg_to_rad(0.5 * FOV))
	var view := from.basis
	for mat: ShaderMaterial in _draws + [(_finds.get_child(0) as ColorRect).material]:
		mat.set_shader_parameter("seen_eye", _thing.global_position * -1.0 + from.origin)
		mat.set_shader_parameter("seen_axes", Basis(view.x, -view.y, -view.z))
		mat.set_shader_parameter("seen_wide", Vector2(high * FULL.x / FULL.y, high))
		mat.set_shader_parameter("seen_pixel", 2.0 * high / FULL.y)
		mat.set_shader_parameter("seen_camera", from.origin)
		mat.set_shader_parameter("seen_place", _thing.global_position)


## Looks at a place of it from `away`, found by a first pass of its own.
func _aim(away: float) -> void:
	var size := (_thing.mesh as BoxMesh).size
	var round_it := Basis(Vector3.UP, deg_to_rad(_turn))
	var way := round_it * Vector3(0.35, 0.45, 0.85).normalized()
	var to := round_it * Vector3(0, size.y * 0.5, size.z * 0.25)
	if not _title.begins_with("life_"):
		way = Vector3(0.35, 0.2, 0.9).normalized()
		# From the block's face, which most of the surface lies behind.
		to = Vector3(_at.x, _at.y, 2.0)
		_see(Transform3D(Basis(), to + way * away).looking_at(to))
		_finds.render_target_update_mode = SubViewport.UPDATE_ONCE
		await _frames(3)
		return
	for from: float in [1.5, away, away]:
		_see(Transform3D(Basis(), to + way * from).looking_at(to))
		_finds.render_target_update_mode = SubViewport.UPDATE_ONCE
		await _frames(3)
		to = _cam.global_position - way * _finds.get_texture().get_image().get_pixelv(_finds.size / 2).r
	_see(Transform3D(Basis(), to + way * away).looking_at(to))
	print("granule_test: %s from %.1f m: at %s, looking to %s" % [_title, away, _cam.global_position, to])


func _picture(frames := 5) -> Image:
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


## How many blocks of 4x4 pixels differ in all of them.
func _blocks_changed(a: Image, b: Image) -> int:
	var p := a.get_data()
	var q := b.get_data()
	var most := int(CHANGED * 255.0)
	var blocks := 0
	for y in range(0, FULL.y - 3, 4):
		for x in range(0, FULL.x - 3, 4):
			var all := true
			for k in 16:
				var i := ((y + k / 4) * FULL.x + x + k % 4) * 3
				if absi(p[i] - q[i]) <= most and absi(p[i + 1] - q[i + 1]) <= most and absi(p[i + 2] - q[i + 2]) <= most:
					all = false
					break
			blocks += int(all)
	return blocks


func _save(img: Image, title: String) -> void:
	img.save_png(_out.path_join(title + ".png"))


func _stills(title: String, away: float) -> void:
	var name_of := "%s_%d_%d" % [title, roundi(away * 100), _turn]
	_show("ground")
	var empty := await _picture()
	_show("marched")
	var ours := await _picture()
	_save(ours, name_of + "_marched")
	var report := "granule_test: stills %s from %.1f m, %% off:" % [title, away]
	var here := _cam.global_transform
	if not _only:
		_cam.rotate_object_local(Vector3.UP, 0.5 * deg_to_rad(FOV) / FULL.y)
		report += " half a pixel aside %.1f" % _changed(ours, await _picture(), empty)
		_cam.global_transform = here
	for scale: float in [] if _only else [0.67, 0.5]:
		ViewScaling.apply(_vp, "fsr1", scale)
		var fsr := await _picture(8)
		_save(fsr, name_of + "_fsr%d" % roundi(scale * 100))
		report += ", FSR 1 at %.2f %.1f" % [scale, _changed(ours, fsr, empty)]
	ViewScaling.apply(_vp, "off")
	for what: String in _shaders:
		if what == "marched" or _only and not what in _only:
			continue
		_show(what)
		var img := await _picture()
		_save(img, name_of + "_" + what.replace(" + ", "_").replace(" ", "_"))
		report += ", %s %.1f" % [what, _changed(ours, img, empty)]
	print(report, ", %d ms since the start" % Time.get_ticks_msec())


## A slow creep to the side while it breathes, each frame of it at a set moment: the middle of the picture, for shimmer.py and
## motion.py, and a reference drawn twice as large each way.
func _motion(title: String, away: float) -> void:
	var start := _cam.global_transform
	var plan: Array[Array] = [["reference", "marched", 1.0], ["marched", "marched", 1.0], ["fsr67", "marched", 0.67]]
	for what: String in _shaders:
		if "first pass" in what and what != "marched + first pass":
			# Against its own shape drawn larger: beside the marched one, what is other in it and moves along would count as flicker.
			plan.append(["own_reference", what, 1.0])
			plan.append(["own_" + what.get_slice(" ", 0), what, 1.0])
	for case in plan:
		var folder := _out.path_join("motion").path_join("%s_%d_%s" % [title, roundi(away * 100), case[0]])
		DirAccess.make_dir_recursive_absolute(folder)
		_show(case[1])
		_vp.size = FULL * 2 if "reference" in case[0] else FULL
		ViewScaling.apply(_vp, "off" if case[2] == 1.0 else "fsr1", case[2])
		for f in _count:
			_thing._set_all("life_moment", f / 60.0)
			_see(start.translated_local(Vector3(0.2 * f / 60.0, 0, 0)))
			var img := await _picture(6 if f == 0 else 2)
			img = img.get_region(Rect2i(_vp.size / 4, _vp.size / 2))
			if "reference" in case[0]:
				img.resize(FULL.x / 2, FULL.y / 2, Image.INTERPOLATE_BILINEAR)
			img.save_png(folder.path_join("%03d.png" % f))
	_vp.size = FULL
	ViewScaling.apply(_vp, "off")
	_cam.global_transform = start


func _ms(vps: Array) -> float:
	return vps.reduce(func(sum: float, vp: SubViewport) -> float: return sum + RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()), 0.0)


## A thing of a preset with granules, standing at `x`.
func _grown(title: String, x: float, granules := true) -> FractalObject:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	p.life_rate = 0.0
	var o := FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	o.mesh = box
	o.preset = p
	o.granules = granules
	o.position = Vector3(x, 0.5 * box.size.y, 0.0)
	_vp.add_child(o)
	return o


func _until_ready(o: FractalObject) -> bool:
	for f in 200:
		if o.get_granule().is_ready():
			return true
		await process_frame
	return false


func _check() -> int:
	# A lambda has a copy of a plain number.
	var failed_of := [0]
	var hold := func(what: String, holds: bool, more := "") -> void:
		print("granule_test: %s  %s%s" % ["ok    " if holds else "FAILED", what, "  (%s)" % more if more else ""])
		failed_of[0] += int(not holds)
	_cam.global_transform = Transform3D(Basis(), Vector3(0.5, 1.0, 1.3)).looking_at(Vector3(0, 0.35, 0))
	var one := _grown("life_romanesco", 0.0)
	hold.call("it has its shader once the picture is there", await _until_ready(one) and one.get_carved_material().shader == one.preset.granule_shader(false)
			and (one.get_carved_material().next_pass as ShaderMaterial).shader == one.preset.granule_shader(true))
	var picture: WeakRef = weakref(one.get_granule()._picture)
	var two := _grown("life_romanesco", 40.0)
	var other := _grown("life_buds_ember", 44.0)
	hold.call("another of its shape shares it at once", two.get_granule().is_ready() and two.get_granule()._picture == picture.get_ref())
	var head := _grown("life_cauliflower", 48.0)
	hold.call("a head has its own kind of picture and shader", await _until_ready(head) and head.get_carved_material().shader == head.preset.granule_shader(false)
			and head.get_granule()._picture != picture.get_ref() and head.get_granule()._picture.shape.get_image().get_pixel(256, 256).r < 0.0)
	var its: WeakRef = weakref(head.get_granule()._picture)
	head.set_carved_parameter(0, "disc_lean", 0.1)
	await _frames(2)
	hold.call("what is not of a part's shape leaves its picture", head.get_granule()._picture == its.get_ref())
	head.set_carved_parameter(0, "part_size", 1.2)
	await _frames(2)
	hold.call("what is gets it another", await _until_ready(head) and head.get_granule()._picture != its.get_ref())
	head.free()
	hold.call("one of another shape has another", await _until_ready(other) and other.get_granule()._picture != picture.get_ref())
	two.free()
	other.free()

	# Turned, scaled and moved, from outside and from within its box: the first pass changes next to nothing.
	for way: String in ["as it stands", "turned and scaled", "from within its box", "at half the size with FSR 1", "with a sway"]:
		if way == "turned and scaled":
			one.transform = Transform3D(Basis(Vector3(1, 0.3, 0.2).normalized(), 0.7).scaled(Vector3.ONE * 1.7), Vector3(0.1, 0.8, -0.3))
		elif way == "from within its box":
			one.transform = Transform3D(Basis(), Vector3(0, 0.425, 0))
			_cam.global_transform = Transform3D(Basis(), Vector3(0.45, 0.65, 0.6)).looking_at(Vector3(0, 0.4, 0))
		elif way == "with a sway":
			one.set_carved_parameter(0, "life_sway", 0.2)
			one.set_carved_parameter(0, "life_moment", 2.3)
		ViewScaling.apply(_vp, "fsr1" if "FSR" in way else "off", 0.5 if "FSR" in way else 1.0)
		var with := await _picture(12)
		var drawn: bool = one.get_carved_material().get_shader_parameter("first_drawn")
		one.get_granule().first_pass = false
		var without := await _picture(8)
		one.get_granule().first_pass = true
		one.visible = false
		var empty := await _picture(8)
		one.visible = true
		var off := _changed(without, with, empty)
		# Its own grain differs by where a ray starts. A ray that started too far would miss something for all the pixels it stands for.
		var blocks := _blocks_changed(without, with)
		hold.call("the first pass misses nothing " + way, drawn and off < 8.0 and blocks < 10, "%.1f%% of its pixels changed, %d whole blocks of 4x4" % [off, blocks])
	# The other camera's rays do not start where this one's may.
	ViewScaling.apply(_vp, "off")
	var beside := SubViewport.new()
	beside.size = Vector2i(960, 540)
	beside.world_3d = _vp.world_3d
	beside.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(beside)
	var second := Camera3D.new()
	second.near = 0.02
	beside.add_child(second)
	second.global_transform = Transform3D(Basis(), Vector3(-0.9, 0.9, 1.0)).looking_at(Vector3(0, 0.35, 0))
	await _frames(8)
	var there := beside.get_texture().get_image()
	one.get_granule().first_pass = false
	await _frames(8)
	hold.call("a second camera sees it as without a first pass", there.get_data() == beside.get_texture().get_image().get_data())
	one.get_granule().first_pass = true
	beside.free()

	# Many at once share one picture. The camera is in the box of the third, above its slope, and others are partly beside the view or behind it.
	var crowd: Array[FractalObject] = []
	_cam.global_transform = Transform3D(Basis(), Vector3(0.45, 0.72, 1.9)).looking_at(Vector3(0, 0.25, -0.6))
	for i in 14:
		var title: String = ["life_cauliflower", "life_sunflower", "life_romanesco", "life_pine_cone"][i % 4]
		var o := _grown(title, 0.0)
		o.position += Vector3((i % 5 - 2) * 1.2, 0.0, 1.3 - 1.2 * (i / 5))
		o.rotation.y = 0.0 if i == 2 else float(i)
		crowd.append(o)
	for o in crowd:
		await _until_ready(o)
	one.visible = false
	var atlas := crowd[0].get_granule().get_atlas()
	hold.call("there is one picture for all of a view", crowd.all(func(o: FractalObject) -> bool: return o.get_granule().get_atlas() == atlas)
			and _vp.get_children(true).filter(func(n: Node) -> bool: return n is RayMarchFirstAtlas).size() == 1)
	var passes := func(on: bool) -> void:
		for o in crowd:
			o.get_granule().first_pass = on
	passes.call(false)
	var bare_crowd := await _picture(8)
	for o in crowd:
		o.visible = false
	var no_crowd := await _picture(8)
	for o in crowd:
		o.visible = true
	hold.call("a crowd is in sight, one of it all round the camera", crowd[2].get_aabb().has_point(crowd[2].to_local(_cam.global_position))
			and _blocks_changed(bare_crowd, no_crowd) > FULL.x * FULL.y / 16 / 4, "%d blocks" % _blocks_changed(bare_crowd, no_crowd))
	passes.call(true)
	for views: int in [RayMarchFirstAtlas.VIEWS, 1]:
		atlas.views = views
		var crowded := await _picture(12)
		var overlaps := 0
		var drawn := crowd.filter(func(o: FractalObject) -> bool: return o.get_granule().is_drawn())
		for i in drawn.size():
			for k in i:
				var pair: Array = [drawn[i], drawn[k]].map(func(o: FractalObject) -> Rect2i: return Rect2i(o.get_granule().corner, o.get_granule().rect.size))
				overlaps += int((pair[0] as Rect2i).intersects(pair[1]))
		var gone_blocks := _blocks_changed(bare_crowd, crowded)
		var all_in := atlas.left_out == 0 if views > 1 else atlas.left_out > 0
		hold.call("a crowd's first passes miss nothing" + ("" if views > 1 else ", nor with too little room for all"), drawn.size() > 1 and overlaps == 0 and all_in and gone_blocks < 20,
				"%d drawn, %d left out, %d overlap, %.1f%% of the pixels changed, %d whole blocks" % [drawn.size(), atlas.left_out, overlaps, _changed(bare_crowd, crowded, no_crowd), gone_blocks])
	atlas.views = RayMarchFirstAtlas.VIEWS
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	await _frames(2)
	hold.call("an orthogonal camera has none", atlas.drawn_forms == 0 and not crowd.any(func(o: FractalObject) -> bool: return o.get_granule().is_drawn()))
	_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_vp.size = FULL / 2
	await _frames(4)
	hold.call("it goes by the view's size", atlas.size == FULL / 6 * RayMarchFirstAtlas.VIEWS and atlas.drawn_forms > 1, "%s" % atlas.size)
	_vp.size = FULL
	for o in crowd:
		o.free()
	await _frames(2)
	hold.call("with none left nothing is drawn", atlas.drawn_forms == 0 and atlas.render_target_update_mode == SubViewport.UPDATE_DISABLED)
	one.visible = true

	one.set_carved_parameter(0, "bud_size", 0.24)
	# It asks at the end of a frame, for all that has changed in it.
	await _frames(2)
	hold.call("another shape by a parameter gets another picture", await _until_ready(one) and one.get_granule()._picture != picture.get_ref())
	await _frames(4)
	hold.call("a picture nothing uses is let go", picture.get_ref() == null)
	one.granules = false
	await _frames(3)
	var plain := _grown("life_romanesco", 0.0, false)
	hold.call("switched off, it is marched as any", one.get_granule() == null and one.get_carved_material().shader == plain.get_carved_material().shader)
	plain.free()
	one.free()

	var gone := _grown("life_romanesco", 0.0)
	await process_frame
	gone.free()
	await _frames(8)
	hold.call("one that leaves before its picture is drawn leaves nothing behind", root.find_children("*", "SubViewport", false, false).size() == 1,
			"%d viewports" % root.find_children("*", "SubViewport", false, false).size())
	var fern := _grown("life_fern", 0.0)
	await _frames(3)
	hold.call("a form without like parts is marched as without", fern.get_granule() == null and fern.get_carved_material() != null)
	fern.free()

	# What casts a simple shadow is a child with a mesh of its own.
	var caster := func(o: FractalObject) -> MeshInstance3D:
		for child in o.get_children(true):
			if child is MeshInstance3D:
				return child
		return null
	# From where the shadow falls, under a low sun: a flat cone has hardly any from a high one.
	(_vp.find_children("Sun", "DirectionalLight3D", true, false)[0] as Node3D).rotation_degrees.x = -24.0
	_cam.global_transform = Transform3D(Basis(), Vector3(-2.4, 2.6, -2.2)).looking_at(Vector3(-0.4, 0.2, -0.35))
	for title: String in ["life_broccoli", "life_sunflower", "life_pine_cone", "life_romanesco"]:
		var o := _grown(title, 0.0)
		await _until_ready(o)
		await _frames(4)
		var bare := await _picture(8)
		o.shadows = FractalObject.Shadows.SIMPLE
		var simple := await _picture(8)
		o.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		o.build()
		await _until_ready(o)
		var dark := await _picture(12)
		o.visible = false
		var ground := await _picture(8)
		# Off by its own shadow, against off without any. The bumps' own small shadows are missing, so not nothing.
		var off := _changed(bare, simple, ground)
		var none := _changed(bare, dark, ground)
		o.visible = true
		o.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		o.build()
		var by: MeshInstance3D = caster.call(o)
		hold.call("%s: a simple shadow is nearly its own" % title, by != null and off < 0.5 * none, "%.1f%% of the pixels changed, %.1f%% without any" % [off, none])
		o.shadows = FractalObject.Shadows.CHEAP
		hold.call("  and it goes when switched off", caster.call(o) == null)
		o.free()
	fern = _grown("life_fern", 0.0)
	fern.shadows = FractalObject.Shadows.SIMPLE
	hold.call("a form without a simple shape casts its own", caster.call(fern) == null and fern.get_carved_material().get_shader_parameter("shadow_mode") == FractalObject.Shadows.CHEAP)
	fern.free()
	print("granule_test: %d failed" % failed_of[0])
	return mini(failed_of[0], 1)


## What the tiles are told: their two textures and their sizes, as one file.
func _bake(title: String, away: float) -> void:
	if title.begins_with("life_"):
		return
	var kept := Resource.new()
	for key: String in ["granule", "granule_traps", "patch_wide", "granule_depth", "coarse_levels"]:
		var value: Variant = _thing.get_carved_material().get_shader_parameter(key)
		kept.set_meta(key, value)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PATCHES))
	var path := "%s/%s_patch.res" % [PATCHES, title]
	print("granule_test: %s for %.1f m, error %d" % [path, away, ResourceSaver.save(kept, path, ResourceSaver.FLAG_COMPRESS)])


func _median(values: Array) -> float:
	values.sort()
	return values[values.size() / 2]


## The middle of some frames, once those before are over, whose times are read a few frames late.
func _time(vps: Array) -> float:
	await _frames(7)
	var got := []
	for f in 7:
		await RenderingServer.frame_post_draw
		got.append(_ms(vps))
	return _median(got)


func _cost(title: String, away: float) -> void:
	var results := {}
	var plan: Array[Array] = [["ground", 1.0], ["marched", 1.0], ["marched", 0.67], ["marched", 0.5]]
	for what: String in _shaders:
		if what != "marched" and (not _only or what in _only):
			plan.append([what, 1.0])
	# The first round compiles.
	for round in _rounds + 1:
		for case in plan:
			_show(case[0])
			ViewScaling.apply(_vp, "off" if case[1] == 1.0 else "fsr1", case[1])
			var key: String = case[0] + ("" if case[1] == 1.0 else ", FSR 1 at %.2f" % case[1])
			var pass_of: SubViewport = _thing.get_granule().get_atlas() if _title.begins_with("life_") else _first
			var ms := await _time([_vp, pass_of] if "first pass" in case[0] else [_vp])
			var alone := _ms([pass_of]) if "first pass" in case[0] else 0.0
			if round > 0:
				results.get_or_add(key, []).append(ms)
				if alone > 0.0:
					results.get_or_add(key + ": that pass alone", []).append(alone)
	ViewScaling.apply(_vp, "off")
	print("granule_test: cost %s from %.1f m, GPU ms, middle of %d rounds, ground and shadow included" % [title, away, _rounds])
	var whole := _median(results["marched"])
	for key: String in results:
		var all: Array = results[key]
		print("  %-40s %6.2f  %4d%%   (%.2f to %.2f)" % [key, _median(all), roundi(100.0 * _median(all) / whole), all.min(), all.max()])
