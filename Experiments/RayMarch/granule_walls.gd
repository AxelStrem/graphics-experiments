extends RefCounted
## Shaders for the comparison of granules with marching (granule_compare.gd, tools/granule_test.gd), made out of the ones there
## are by changing some of their lines, so that those stay as they are. The tiles for walls do not pay (README.md, "Granules").

const TOOLS := "res://Experiments/RayMarch/tools"
## The metadata by which Menu/scene_params.gd knows what kind of shader one without a file is.
const MADE_FROM := &"made_from"


static func body() -> String:
	return (load("res://Experiments/RayMarch/raymarch_body.gdshaderinc") as ShaderInclude).code


## The solids' shader, marched at coarse_levels only and filled with the granule, or with a start from the first pass.
static func wall_shader(family: String, kind: String, first: bool) -> Shader:
	var text := body()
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
	shader.set_meta(MADE_FROM, "res://Experiments/RayMarch/shaders/box_%s.gdshader" % family.to_lower())
	return shader


## The same shader for one side of a line down the screen, at `split_at` of its width: nothing of the other side is marched. Its
## shadow stays whole.
static func one_side(shader: Shader, right: bool) -> Shader:
	var text := shader.code
	for path: String in ["res://Experiments/RayMarch/raymarch_life.gdshaderinc", "res://Experiments/RayMarch/raymarch_body.gdshaderinc"]:
		text = text.replace("#include \"%s\"" % path, (load(path) as ShaderInclude).code)
	const START := "void fragment() {\n"
	assert(START in text)
	text = text.replace(START, START + "	if (!IN_SHADOW_PASS && (FRAGCOORD.x < split_at * VIEWPORT_SIZE.x) == %s) {\n		discard;\n	}\n" % right)
	var modes := text.find(";", text.find("render_mode")) + 1
	var half := Shader.new()
	half.code = text.insert(modes, "\nuniform float split_at = 0.5;")
	half.set_meta(MADE_FROM, shader.get_meta(MADE_FROM, shader.resource_path))
	return half
