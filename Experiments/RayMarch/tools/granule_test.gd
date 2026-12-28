extends SceneTree
## A trial of granules: a fractal is made of parts that look like the whole, so one of them is drawn once, as height, slope,
## occlusion and what its colours are made of, and that picture is used for all of them. Also of a first pass at a third of the
## screen's size, which finds where the full rays may start. Nothing else uses its shaders (granule_*). Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/granule_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--turn <n>] [--at <x,y>] [--only <a,b>] [--param <name>=<value>,...]
##
## What came of it: README.md, "Granules".
##
## Modes (default --out res://Screenshots/raymarch_granules):
##   stills   pictures of each way, and how many pixels are off against the marched one, next to FSR 1 and to the marched one half a pixel aside
##   cost     GPU ms of each way, in turns (--rounds)
##   motion   --count frames of a slow move past it, for shimmer.py, with --sway of the plant
##
## A living thing that is a cone of buds gets one bud's picture, any other preset a wall's: `tiles`, of one patch of it, and for a
## kaleidoscope `granules`, of the whole in all three directions. --only takes some of these ways: marched, granules, tiles, each also with
## " + first pass" after it. --at is the place on a wall that is looked at, --turn looks at a living thing from so many degrees round it.
## --size is the picture's side in texels. --patch, --part and --deep are the wall's patch, --whole and --whole-levels
## the kaleidoscope's picture, --levels how many levels a wall has. --param changes the shaders: granule_blur=0.35 gives buds within buds
## sooner than marching does.

const PRESETS := "res://Experiments/RayMarch/presets"
const TOOLS := "res://Experiments/RayMarch/tools"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const FULL := Vector2i(1920, 1080)
const FOV := 60.0
const EVERY := 2
const CHANGED := 0.12

var _out := "res://Screenshots/raymarch_granules"
var _presets: PackedStringArray = ["life_romanesco", "life_buds_ember"]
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
	if not mode in ["stills", "cost", "motion"]:
		printerr("granule_test: no mode %s" % mode)
		quit(1)
		return
	_out = ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_stage()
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
	_first = _target(FULL / 3)
	_vp.add_child(_first)
	_finds = _target(FULL / 4)
	_vp.add_child(_finds)
	for vp: SubViewport in [_vp, _first]:
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)


func _target(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.use_hdr_2d = true
	# Or what is in alpha is lost.
	vp.transparent_bg = true
	vp.size = size
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.size = size
	vp.add_child(rect)
	return vp


func _material_of(vp: SubViewport, code: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = code
	(vp.get_child(0) as ColorRect).material = mat
	return mat


## The living things' shader with the granule's distance in place of its own, and with a start from the first pass,
## as its text with some lines changed: so the trial goes by the shader as it is.
func _life_shader(kind: String, granule: bool, first: bool, inside: bool) -> Shader:
	var text := FileAccess.get_file_as_string("res://Experiments/RayMarch/raymarch_life.gdshaderinc")
	if granule:
		var pose := "#include \"res://Experiments/RayMarch/life_pose.gdshaderinc\"\n"
		var surface := "#include \"res://Experiments/RayMarch/life_surface.gdshaderinc\"\n"
		var normal := "vec3 n = life_normal(hit, max(eps, detail_levels > 0.0 ? least * s : 3e-4 * s), detail, near);"
		var occlusion := "float occ = life_occlusion(hit, n, s, eps, detail);"
		assert(pose in text and surface in text and normal in text and occlusion in text)
		text = text.replace(normal, "float occ;\n		vec3 n = granule_look(hit, eps, detail, near, occ);").replace(occlusion, "")
		text = text.replace(pose, pose + "#include \"%s/granule_buds.gdshaderinc\"\n" % TOOLS).replace(surface, _granule_surface())
	if first:
		var loop := "	bool missed = false;\n	for (int i"
		assert(loop in text)
		text = text.replace(loop, "	if (!IN_SHADOW_PASS) {\n		t = max(texelFetch(first_pass, ivec2(FRAGCOORD.xy * vec2(textureSize(first_pass, 0)) / VIEWPORT_SIZE), 0).r - along, 0.0);\n	}\n" + loop)
		text = text.replace("uniform int max_steps", "uniform sampler2D first_pass : filter_nearest;\nuniform int max_steps")
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode depth_prepass_disabled, %s;\n#define LIFE_%s\n%s%s" % ["cull_front, shadows_disabled" if inside else "depth_behind", kind, "#define INSIDE\n" if inside else "", text]
	return shader


## life_surface.gdshaderinc, asking the granule how far it is.
func _granule_surface() -> String:
	var text := FileAccess.get_file_as_string("res://Experiments/RayMarch/life_surface.gdshaderinc")
	assert("= life_distance(" in text)
	return text.replace("= life_distance(", "= granule_distance(") + "\n"


func _body() -> String:
	return FileAccess.get_file_as_string("res://Experiments/RayMarch/raymarch_body.gdshaderinc")


## The solids' shader, marched at coarse_levels only and filled with the granule, or with a start from the first pass.
func _wall_shader(family: String, kind: String, first: bool) -> Shader:
	var text := _body()
	var swaps := {}
	if kind == "granules":
		var look := "#include \"res://Experiments/RayMarch/raymarch_look.gdshaderinc\""
		swaps[look] = look + "\n#include \"%s/granule_fold.gdshaderinc\"" % TOOLS
		swaps["float df = fold_distance(q"] = "float df = granule_fold(q"
	if kind == "tiles":
		swaps["uniform int max_steps = 96;"] = "#include \"%s/granule_wall.gdshaderinc\"\nuniform int max_steps = 96;" % TOOLS
		swaps["		eps = max(pixel * along * hit_pixels, 1e-4);\n	}"] = "		eps = max(pixel * along * hit_pixels, 1e-4);\n		SHOWN = min(SHOWN, coarse_levels);\n	}"
		swaps["	vec3 hit = v_pos + rd * t;\n"] = """	vec3 hit = v_pos + rd * t;
	Granule got;
	if (!IN_SHADOW_PASS) {
		vec2 k = vec2(1.0, -1.0);
		float e = max(4.0 * eps, 2e-3);
		vec3 rough = on_hull ? normalize((vec4(normalize(NORMAL), 0.0) * (VIEW_MATRIX * MODEL_MATRIX)).xyz)
				: normalize(k.xyy * carved(hit + k.xyy * e, levels) + k.yyx * carved(hit + k.yyx * e, levels)
				+ k.yxy * carved(hit + k.yxy * e, levels) + k.xxx * carved(hit + k.xxx * e, levels) + 1e-12);
		got = granule_fill(hit, rd, rough, pixel * (along + t), smoothstep(-0.98, -0.9, ds / whole_shell()));
		t += got.t;
		hit += rd * got.t;
		trap = mix(trap, got.trap, granule_color * got.share);
	}
"""
		swaps["		vec3 n;\n		if (on_hull) {"] = "		vec3 n = got.n;\n		if (false) {"
		swaps["		} else {\n			vec2 k = vec2(1.0, -1.0);\n			float e = max(eps, 2e-4);"] = "		} else if (false) {\n			vec2 k = vec2(1.0, -1.0);\n			float e = max(eps, 2e-4);"
		swaps["		occ = clamp(occ / 2.73, 0.0, 1.0);\n"] = "		occ = max(clamp(occ / 2.73, 0.0, 1.0), got.occ);\n"
		swaps["		ALBEDO = col;\n"] = "		ALBEDO = col * (1.0 + granule_tint * (2.0 * got.tint - 1.0));\n"
	if first:
		swaps["uniform float relaxation"] = "uniform sampler2D first_pass : filter_nearest;\nuniform float relaxation"
		swaps["	float t = 0.0;\n	float ds = 0.0;"] = "	float t = IN_SHADOW_PASS ? 0.0 : max(texelFetch(first_pass, ivec2(FRAGCOORD.xy * vec2(textureSize(first_pass, 0)) / VIEWPORT_SIZE), 0).r - along, 0.0);\n	float ds = 0.0;"
		swaps["on_hull = i == 0;"] = "on_hull = i == 0 && t == 0.0;"
	for old: String in swaps:
		assert(text.count(old) == 1, old)
		text = text.replace(old, swaps[old])
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode depth_prepass_disabled, depth_behind;\n#define SOLID_BOX\n#define FOLD_%s\n%s" % [family, text]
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
			_shaders[kind] = [_wall_shader(family, kind, false)]
		_shaders[kind + " + first pass"] = [_wall_shader(family, kind, true)]
	_thing._set_all("first_pass", _first.get_texture())
	for key: String in _param:
		_thing._set_all(key, _param[key])
	var head := "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define SOLID_BOX\n#define FOLD_%s\n%s" % [family, _body().get_slice("#ifdef VERTEX_FOLD", 0)]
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
		code += "#define FIRST_HULL solid.xyz\n#define FIRST_DISTANCE(p, t) carved(p, %s)\n#define FIRST_STEP 0.85\n#include \"%s/granule_first.gdshaderinc\"\n" % ["min(levels_for(seen_pixel * t * detail_pixels), coarse_levels)" if tiles else "levels_for(seen_pixel * t * detail_pixels)", TOOLS]
		var mat := ShaderMaterial.new()
		mat.shader = Shader.new()
		mat.shader.code = code
		_draws.append(mat)
	(_finds.get_child(0) as ColorRect).material = _draws[0].duplicate()
	for mat: ShaderMaterial in _draws + [(_finds.get_child(0) as ColorRect).material]:
		_tell_same(mat)
	_patches = []
	for coloring: bool in [false, true]:
		var vp := _target(Vector2i.ONE * _size)
		root.add_child(vp)
		var mat := _material_of(vp, head + "#include \"%s/granule_wall_draw.gdshaderinc\"\n" % TOOLS)
		mat.set_shader_parameter("coloring", coloring)
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		_patches.append(vp)


## The whole fractal of a cell, as granule_fold.gdshaderinc reads it, slice by slice.
func _draw_whole(head: String) -> void:
	const COLUMNS := 16
	var rows := ceili(float(_whole) / COLUMNS)
	var vp := _target(Vector2i(COLUMNS, rows) * _whole)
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
	_thing = FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	_thing.mesh = box
	_thing.preset = p
	_thing.position.y = box.size.y * 0.5
	_vp.add_child(_thing)
	_thing._set_all("open_near", 0.0)
	_thing._set_all("open_far", 0.0)
	var kind: String = RayMarchLifePreset.Kind.keys()[p.kind]
	var mat := _thing.get_carved_material()
	_shaders = {"marched": [mat.shader, (mat.next_pass as ShaderMaterial).shader]}
	for variant: Array in [["granules", true, false], ["marched + first pass", false, true], ["granules + first pass", true, true]]:
		_shaders[variant[0]] = [_life_shader(kind, variant[1], variant[2], false), _life_shader(kind, variant[1], variant[2], true)]
	var img := await _draw_granule(title, false)
	_thing._set_all("granule_shade", ImageTexture.create_from_image(await _draw_granule(title, true)))
	_thing._set_all("granule", ImageTexture.create_from_image(img))
	_thing._set_all("granule_most", 1.02 * _highest(img))
	_thing._set_all("first_pass", _first.get_texture())
	# The first pass, with the formula and with the granule.
	_draws = []
	for granule: bool in [false, true]:
		var code := "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define LIFE_%s\n#include \"res://Experiments/RayMarch/sdf_life.gdshaderinc\"\n#include \"res://Experiments/RayMarch/life_pose.gdshaderinc\"\n" % kind
		if granule:
			code += "#include \"%s/granule_buds.gdshaderinc\"\n" % TOOLS + _granule_surface()
		else:
			code += "#include \"res://Experiments/RayMarch/life_surface.gdshaderinc\"\n"
		code += "uniform vec3 seen_camera;\nuniform vec3 seen_place;\nvoid vertex() {\n	now_life = life_now(seen_camera, seen_place, vec3(0.0), 0.0);\n}\n"
		code += "float first_room(vec3 p, float t, float pixel) {\n	vec4 a;\n	vec4 b;\n	float s = life_scale * max(grown, 1e-3);\n	return carved(p, pixel * t / s, pixel * t / s, a, b);\n}\n"
		code += "#define FIRST_HULL hull_half\n#define FIRST_DISTANCE(p, t) first_room(p, t, seen_pixel)\n#define FIRST_STEP 0.85\n#include \"%s/granule_first.gdshaderinc\"\n" % TOOLS
		var first := ShaderMaterial.new()
		first.shader = Shader.new()
		first.shader.code = code
		_draws.append(first)
	(_finds.get_child(0) as ColorRect).material = _draws[0].duplicate()
	for key: String in _param:
		_thing._set_all(key, _param[key])
	for mat_of: ShaderMaterial in _draws + [(_finds.get_child(0) as ColorRect).material]:
		_tell_same(mat_of)


## The granule and each of its mipmaps, drawn once.
func _draw_granule(title: String, shading: bool) -> Image:
	var targets: Array[SubViewport] = []
	var size := _size
	while size > 0:
		var vp := _target(Vector2i.ONE * size)
		root.add_child(vp)
		var draw := ShaderMaterial.new()
		draw.shader = load(TOOLS + "/granule_buds_draw.gdshader")
		(vp.get_child(0) as ColorRect).material = draw
		_tell_same(draw)
		draw.set_shader_parameter("life_sway", 0.0)
		draw.set_shader_parameter("shading", shading)
		draw.set_shader_parameter("granule_size", float(size))
		for key: String in _param:
			draw.set_shader_parameter(key, _param[key])
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		targets.append(vp)
		size /= 2
	await _frames(6)
	print("granule_test: %s, a granule's %s, %d wide, with its mipmaps drawn in %.2f ms" % [title, "occlusion" if shading else "shape", _size, _ms(targets)])
	var data := PackedByteArray()
	for vp in targets:
		var part := vp.get_texture().get_image()
		# A viewport is 2 wide at least.
		part.crop(mini(part.get_width(), int(_size / 2.0 ** targets.find(vp))), mini(part.get_height(), int(_size / 2.0 ** targets.find(vp))))
		part.convert(Image.FORMAT_R8 if shading else Image.FORMAT_RGBAH)
		if vp == targets[0] and not shading:
			_save_granule(part, _highest(part), title)
		data.append_array(part.get_data())
		vp.queue_free()
	return Image.create_from_data(_size, _size, true, Image.FORMAT_R8 if shading else Image.FORMAT_RGBAH, data)


func _highest(img: Image) -> float:
	var heights := img.duplicate() as Image
	heights.clear_mipmaps()
	heights.convert(Image.FORMAT_RF)
	var most := 0.0
	for high in heights.get_data().to_float32_array():
		most = maxf(most, high)
	return most


## All that the marched one is told.
func _tell_same(mat: ShaderMaterial) -> void:
	var carved := _thing.get_carved_material()
	for u: Dictionary in mat.shader.get_shader_uniform_list():
		var value: Variant = carved.get_shader_parameter(u.name)
		if value != null:
			mat.set_shader_parameter(u.name, value)


## The height of a granule, and its slopes, four times over to see its seams.
func _save_granule(img: Image, most: float, title: String) -> void:
	var seen := Image.create_empty(_size, _size, false, Image.FORMAT_RGB8)
	for y in _size:
		for x in _size:
			var c := img.get_pixel((x * 2) % _size, (y * 2) % _size)
			seen.set_pixel(x, y, Color(clampf(0.3 + 0.7 * c.r / most, 0, 1) * (0.75 + 0.35 * c.g - 0.35 * c.b), clampf(0.3 + 0.7 * c.r / most, 0, 1) * 0.8, c.a))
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
	(_first.get_child(0) as ColorRect).material = _draws[int("granules" in what if _title.begins_with("life_") else "tiles" in what)]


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
			for mat in _draws:
				if _title.begins_with("life_"):
					mat.set_shader_parameter("life_moment", f / 60.0)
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
			var ms := await _time([_vp, _first] if "first pass" in case[0] else [_vp])
			var alone := _ms([_first]) if "first pass" in case[0] else 0.0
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
