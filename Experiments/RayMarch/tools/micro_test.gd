extends "res://Experiments/RayMarch/tools/granule_test.gd"
## The trial of micro-patterns, on the stage of granule_test.gd. One ray for a block of 8 x 8 pixels finds the surface (micro_block.gdshaderinc).
## Where the blocks around a pixel agree, it asks the formula once at the place they say, and is done (micro_fill.gdshaderinc): the
## fill. Also the relief that a RayMarchLifePreset can have on its skin (life_relief.gdshaderinc), beside a form without. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/micro_test.gd -- <mode> [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--turn <n>] [--sides <n,n>] [--only <a,b>] [--sway <n>] [--count <n>] [--param <name>=<value>,...]
##
## What came of it: README.md, "A small relief on smooth skin" and "One ray for a block of pixels".
##
## Modes (default --out res://Screenshots/raymarch_micro):
##   stills        pictures of each way, and how many pixels are off against the marched one
##   cost          GPU ms of each way, in turns
##   motion        --count frames of a slow move, for shimmer.py; with --only, of the relief alone
##   count_blocks  what each pixel sees, for micro_count.py: how many a ray for a block could stand for
##
## The ways, for --only: "first pass", "fill 8", which has the blocks' normal too, "own normal + fill 8", "first pass + relief" and
## "own normal + relief + fill 8". --sides are the blocks' sizes. --param fill_show=true shows in green what is filled.

## What a wall's blocks go by, as micro_block_life.gdshaderinc has it for living things.
const BLOCK_WALL := """
uniform float detail_grazing = 0.5;
#define BLOCK_HULL solid.xyz
// The levels go by where the ray meets the block's face, as in raymarch_body.gdshaderinc.
#define BLOCK_READY(rd, face, t) float levels = levels_for(seen_pixel * t / pow(max(abs(dot(rd, face)), 0.02), detail_grazing) * detail_pixels)
#define BLOCK_DISTANCE(p, t) (relaxation * carved(p, levels))
vec3 block_normal(vec3 p, float levels, float e) {
	vec2 k = vec2(1.0, -1.0);
	return normalize(k.xyy * carved(p + k.xyy * e, levels) + k.yyx * carved(p + k.yyx * e, levels)
			+ k.yxy * carved(p + k.yxy * e, levels) + k.xxx * carved(p + k.xxx * e, levels) + 1e-12);
}
float block_shade(vec3 p, vec3 n, float levels, float eps) {
	float occ = 0.0;
	float w = 1.0;
	for (int i = 1; i <= 4; i++) {
		float h = 0.6 * min(shell_depth, least_cell()) * float(i * i) / 16.0 + eps;
		occ += w * max(h - carved(p + n * h, levels), 0.0) / h;
		w *= 0.75;
	}
	return occ / 2.73;
}
#define BLOCK_NORMAL(p, t) block_normal(p, levels, max(0.5 * seen_pixel * t, 2e-4))
#define BLOCK_SHADE(p, n, t) block_shade(p, n, levels, max(0.5 * seen_pixel * t, 1e-4))
#include "res://Experiments/RayMarch/tools/micro_block.gdshaderinc"
"""

## The presets and their reliefs: which, how steep and how dark. Petals have veins of their own, which are to stay.
const RELIEFS := {
	"life_lotus": [RayMarchLifePreset.Relief.BUDS, 0.35, 0.3],
	"life_succulent": [RayMarchLifePreset.Relief.CRACKS, 0.5, 0.4],
	"life_anemone": [RayMarchLifePreset.Relief.BUDS, 1.0, 0.6],
}

## How many pixels wide a block is.
var _sides: PackedInt32Array = [8, 16]


func _initialize() -> void:
	_out = "res://Screenshots/raymarch_micro"
	_presets = ["life_lotus", "life_succulent", "life_anemone"]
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
			"--sway":
				_sway = float(args[i + 1]); i += 1
			"--count":
				_count = int(args[i + 1]); i += 1
			"--only":
				_only = args[i + 1].split(",", false); i += 1
			"--sides":
				_sides = []
				for side in args[i + 1].split(","):
					_sides.append(int(side))
				i += 1
			"--param":
				for pair in args[i + 1].split(",", false):
					_param[pair.get_slice("=", 0)] = str_to_var(pair.get_slice("=", 1))
				i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_stage()
	for title in _presets:
		_title = title
		if title.begins_with("life_"):
			await _put(title)
		else:
			await _put_wall(title)
		for away in _away:
			await _aim(away)
			await call("_" + mode, title, away)
		_thing.free()
	quit()


## The living things' shader, filled from the blocks: with their normal, or with `own` with one of each pixel's own.
static func fill_shader(kind: String, inside: bool, own: bool) -> Shader:
	return _swapped(kind, inside, {
		"uniform int max_steps = 64;": "#include \"%s/micro_fill.gdshaderinc\"\nuniform int max_steps = 64;" % TOOLS,
		"	for (int i = 0; i < steps; i++) {\n#ifdef WRAP": """	bool filled = false;
	Block block;
	if (!IN_SHADOW_PASS) {
		block = block_look(v_pos - v_ray, rd);
		if (block.fits) {
			// Once more by the formula, which also says what its colour is made of.
			float there = max(block.t - along, 0.0);
			d = carved(from + rd * there, detail, pixel * (along + there) / s, trap, at);
			filled = abs(d) < fill_off * pixel * block.t;
			t = there + d / max(-dot(rd, block.n), 0.3);
		}
		if (!filled) {
			t = max(block.free - along, 0.0);
		} else {
			steps = 0;
			d = 0.0;
		}
		eps = max(pixel * (along + t) * hit_pixels, least * s);
	}
	for (int i = 0; i < steps; i++) {
#ifdef WRAP""",
		"\n			n = life_normal(hit, aside, detail, near);\n": "\n			n = life_normal(hit, aside, detail, near);\n" if own else """
			if (filled) {
				n = block.n;
			} else {
				n = life_normal(hit, aside, detail, near);
			}
""",
		"		float occ = life_occlusion(hit, n, s, eps, detail);\n": """		float occ = block.occ;
		if (!filled) {
			occ = life_occlusion(hit, n, s, eps, detail);
		}
""",
		"		LIGHT_VERTEX = surf_view;\n		if (debug_view == 1)": "		LIGHT_VERTEX = surf_view;\n		if (fill_show && filled) {\n			ALBEDO = mix(ALBEDO, vec3(0.0, 1.0, 0.0), 0.5);\n		}\n		if (debug_view == 1)",
	})


static func _swapped(kind: String, inside: bool, swaps: Dictionary) -> Shader:
	var text := (load("res://Experiments/RayMarch/raymarch_life.gdshaderinc") as ShaderInclude).code
	for old: String in swaps:
		assert(text.count(old) == 1, old)
		text = text.replace(old, swaps[old])
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode depth_prepass_disabled, %s;\n#define LIFE_%s\n%s%s" % [
			"cull_front, shadows_disabled" if inside else "depth_behind", kind, "#define INSIDE\n" if inside else "", text]
	return shader


## The same for a wall.
static func wall_fill_shader(family: String, own: bool) -> Shader:
	var text := Walls.body()
	var swaps := {
		"uniform int max_steps = 96;": "#include \"%s/micro_fill.gdshaderinc\"\nuniform int max_steps = 96;" % TOOLS,
		"	if (IN_SHADOW_PASS && shadow_mode == 2) {": """	bool filled = false;
	Block block;
	if (!IN_SHADOW_PASS) {
		block = block_look(v_pos - v_ray, rd);
		if (block.fits) {
			float there = max(block.t - along, 0.0);
			float d = carved_distance(v_pos + rd * there, levels, eps, ds, trap);
			filled = abs(d) < fill_off * pixel * block.t && ds <= max(eps, hull_margin);
			t = max(there + d / max(-dot(rd, block.n), 0.3), 0.0);
			on_hull = filled && t < eps;
		}
		if (!filled) {
			t = max(block.free - along, 0.0);
		} else {
			steps = 0;
		}
		eps = max(pixel * (along + t) * hit_pixels, 1e-4);
	}
	if (IN_SHADOW_PASS && shadow_mode == 2) {""",
		"on_hull = i == 0;": "on_hull = i == 0 && t < eps;",
		"		float occ = 0.0;\n": "%s		float occ = 0.0;\n" % ("" if own else "		n = filled ? block.n : n;\n"),
		"i <= 4; i++) {\n			float h = reach": "i <= (filled ? 0 : 4); i++) {\n			float h = reach",
		"		occ = clamp(occ / 2.73, 0.0, 1.0);\n": "		occ = filled ? block.occ : clamp(occ / 2.73, 0.0, 1.0);\n",
		"		LIGHT_VERTEX = surf_view;\n": "		LIGHT_VERTEX = surf_view;\n		if (fill_show && filled) {\n			ALBEDO = mix(ALBEDO, vec3(0.0, 1.0, 0.0), 0.5);\n		}\n",
	}
	if not own:
		swaps["		if (on_hull) {\n			n = normalize(NORMAL);"] = "		if (filled) {\n		} else if (on_hull) {\n			n = normalize(NORMAL);"
	for old: String in swaps:
		assert(text.count(old) == 1, old)
		text = text.replace(old, swaps[old])
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode depth_prepass_disabled, depth_behind;\n#define SOLID_BOX\n#define FOLD_%s\n%s" % [family, text]
	return shader


func _put_wall(title: String) -> void:
	await super(title)
	for vp in _patches:
		vp.free()
	_patches = []
	var family: String = RayMarchPreset.Family.keys()[_thing.preset.family]
	_shaders = {"marched": _shaders["marched"]}
	for own: bool in [false, true]:
		for side in _sides:
			_shaders["%sfill %d" % ["own normal + " if own else "", side]] = [wall_fill_shader(family, own)]
	var block := ShaderMaterial.new()
	block.shader = Shader.new()
	block.shader.code = _draws[0].shader.code.get_slice("uniform float coarse_levels", 0) + "uniform float relaxation = 0.85;\n" + BLOCK_WALL
	_tell_same(block)
	for key: String in _param:
		block.set_shader_parameter(key, _param[key])
	_draws = [block]
	(_first.get_child(0) as ColorRect).material = block
	_thing._set_all("blocks", _first.get_texture())


## The shader of the blocks.
func _block_code(kind: String) -> String:
	return "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define LIFE_%s\n#include \"%s/micro_block_life.gdshaderinc\"\n" % [kind, TOOLS]


## A preset wide open and still.
func _put(title: String) -> void:
	var p := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	p.life_rate = 0.0
	p.life_sway = _sway
	p.first_pass = false
	_thing = FractalObject.new()
	var box := BoxMesh.new()
	box.size = p.hull_size
	_thing.mesh = box
	_thing.preset = p
	_thing.position.y = box.size.y * 0.5
	_vp.add_child(_thing)
	_thing._set_all("open_near", 0.0)
	_thing._set_all("open_far", 0.0)
	for key: String in _param:
		_thing._set_all(key, _param[key])
	var kind: String = RayMarchLifePreset.Kind.keys()[p.kind]
	var finds := ShaderMaterial.new()
	finds.shader = Shader.new()
	finds.shader.code = "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define LIFE_%s\n#include \"res://Experiments/RayMarch/life_first.gdshaderinc\"\n" % kind
	_tell_same(finds)
	(_finds.get_child(0) as ColorRect).material = finds
	var block := ShaderMaterial.new()
	block.shader = Shader.new()
	block.shader.code = _block_code(kind)
	_tell_same(block)
	_draws = [block]
	(_first.get_child(0) as ColorRect).material = block
	_thing._set_all("blocks", _first.get_texture())
	# What a preset with a first pass has now, beside plain marching.
	var mat := _thing.get_carved_material()
	_shaders = {"marched": [mat.shader, (mat.next_pass as ShaderMaterial).shader]}
	_shaders["first pass"] = [_life_shader(kind, false), _life_shader(kind, true)]
	for own: bool in [false, true]:
		for side in _sides:
			_shaders["%sfill %d" % ["own normal + " if own else "", side]] = [fill_shader(kind, false, own), fill_shader(kind, true, own)]
	_shaders["first pass + relief"] = _shaders["first pass"]
	_shaders["own normal + relief + fill 8"] = [fill_shader(kind, false, true), fill_shader(kind, true, true)]
	if p.relief == RayMarchLifePreset.Relief.NONE:
		var of: Array = RELIEFS.get(title, [RayMarchLifePreset.Relief.CRACKS, 0.7, 0.5])
		p.relief = of[0]
		p.relief_steep = of[1]
		p.relief_dark = of[2]
	var relieved := p.material_for(box)
	for key: String in ["relief_map", "relief_wide", "relief_steep", "relief_dark"]:
		_thing._set_all(key, _param.get(key, relieved.get_shader_parameter(key)))
	# It is not built again for this.
	p.first_pass = true
	_thing._first = RayMarchFirst.new(_thing, mat, p.first_material(box))
	_thing.add_child(_thing._first)
	RenderingServer.viewport_set_measure_render_time(_thing._first.get_atlas().get_viewport_rid(), true)


func _show(what: String) -> void:
	_thing.visible = what != "ground"
	var fills := "fill" in what
	if _title.begins_with("life_"):
		_thing._set_all("relief_levels", 3 if "relief" in what else 0)
	_first.render_target_update_mode = SubViewport.UPDATE_ALWAYS if fills else SubViewport.UPDATE_DISABLED
	if what == "ground":
		return
	if fills:
		var side := int(what.get_slice("fill ", 1))
		_first.size = (FULL + Vector2i.ONE * (side - 1)) / side
		(_first.get_child(0) as ColorRect).size = _first.size
	var pair: Array = _shaders[what]
	var mat := _thing.get_carved_material()
	mat.shader = pair[0]
	if pair.size() > 1:
		(mat.next_pass as ShaderMaterial).shader = pair[1]
	if _thing._first != null:
		_thing._first.first_pass = "first pass" in what


func _see(from: Transform3D) -> void:
	super(from)
	var high := tan(deg_to_rad(0.5 * FOV))
	var told := {"block_eye": from.origin - _thing.global_position, "block_axes": Basis(from.basis.x, -from.basis.y, -from.basis.z),
			"block_wide": Vector2(high * FULL.x / FULL.y, high)}
	for key: String in told:
		_thing._set_all(key, told[key])


## A slow creep to the side while it sways, each frame of it at a set moment: the middle of the picture, for shimmer.py, against one drawn
## twice as large each way that has the same relief.
func _motion(title: String, away: float) -> void:
	var start := _cam.global_transform
	for case: Array in ([["relief_reference", "first pass + relief"], ["relief_drawn", "first pass + relief"]] if _only else [["plain_reference", "marched"], ["plain_marched", "marched"], ["plain_filled", "own normal + fill 8"],
			["relief_reference", "first pass + relief"], ["relief_drawn", "first pass + relief"]]):
		var folder := _out.path_join("motion/%s_%d_%s" % [title, roundi(away * 100), case[0]])
		DirAccess.make_dir_recursive_absolute(folder)
		var twice := (case[0] as String).ends_with("reference")
		_vp.size = FULL * 2 if twice else FULL
		# Else it has finer levels of detail, and what moves in those counts as flicker.
		_thing._set_all("view_scale", 2.0 if twice else 1.0)
		_show(case[1])
		for f in _count:
			_thing._set_all("life_moment", f / 60.0)
			for mat in _draws:
				mat.set_shader_parameter("life_moment", f / 60.0)
			_see(start.translated_local(Vector3(0.2 * f / 60.0, 0, 0)))
			var img := await _picture(6 if f == 0 else 2)
			img = img.get_region(Rect2i(_vp.size / 4, _vp.size / 2))
			if twice:
				img.resize(FULL.x / 2, FULL.y / 2, Image.INTERPOLATE_BILINEAR)
			img.save_png(folder.path_join("%03d.png" % f))
	_vp.size = FULL
	_cam.global_transform = start


func _cost(title: String, away: float) -> void:
	var results := {}
	var plan: Array[Array] = [["ground", 1.0], ["marched", 1.0], ["marched", 0.67], ["marched", 0.5]]
	for what: String in _shaders:
		if what != "marched" and (not _only or what in _only):
			plan.append([what, 1.0])
			if "own normal" in what or what == "first pass":
				plan.append([what, 0.67])
	# The first round compiles.
	for round in _rounds + 1:
		for case in plan:
			_show(case[0])
			ViewScaling.apply(_vp, "off" if case[1] == 1.0 else "fsr1", case[1])
			var key: String = case[0] + ("" if case[1] == 1.0 else ", FSR 1 at %.2f" % case[1])
			var its: Array = [_first] if "fill" in case[0] else [_thing._first.get_atlas()] if "first pass" in case[0] else []
			var ms := await _time([_vp] + its)
			if round > 0:
				results.get_or_add(key, []).append(ms)
				if its:
					results.get_or_add(key + ": that pass alone", []).append(_ms(its))
	ViewScaling.apply(_vp, "off")
	print("micro_test: cost %s from %.1f m, GPU ms, middle of %d rounds, ground and shadow included" % [title, away, _rounds])
	var whole := _median(results["marched"])
	for key: String in results:
		var all: Array = results[key]
		print("  %-40s %6.2f  %4d%%   (%.2f to %.2f)" % [key, _median(all), roundi(100.0 * _median(all) / whole), all.min(), all.max()])


## Each pixel's distance, normal and occlusion as they are, for micro_count.py.
func _count_blocks(title: String, away: float) -> void:
	var vp := RayMarchGranule.target(FULL)
	root.add_child(vp)
	(vp.get_child(0) as ColorRect).material = _draws[-1]
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var img := await _picture()
	_save(img, "%s_%d" % [title, roundi(away * 100)])
	var file := FileAccess.open(_out.path_join("%s_%d.raw" % [title, roundi(away * 100)]), FileAccess.WRITE)
	var got := vp.get_texture().get_image()
	print("micro_test: ", title, " ", away, " format ", got.get_format() == Image.FORMAT_RGBAH)
	file.store_buffer(got.get_data())
	file.close()
	vp.free()
