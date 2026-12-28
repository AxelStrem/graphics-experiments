extends RefCounted
## The settings of the base scenes themselves: their light, the ray marched fractals, the
## splats and the neural nets. settings() lists them without the scene, for the menu; an
## instance puts them on an open one.
##
## Most say how to change what the scene has, not what to set: one ray marched building has 50
## materials with values of their own, which "0.5 times" or "30 degrees further" keeps apart.
## Nothing is written to the scene's files, and restore() puts back what is shared with the
## next opening.

const SettingList := preload("res://Menu/setting_list.gd")
const LOOKS := "res://Experiments/GaussianSplat/looks"

## carved: patterns cut into solids. free: fractals that stand free. sets: Mandelbulbs, Julia
## sets and the like, of either. bent: free ones in bent space. drift: patterns that change with distance or time. life:
## plants and creatures. trees. splats: Gaussian ones. neural_grid: impostors whose net moves
## a grid's vertices.
const KINDS: PackedStringArray = ["carved", "free", "sets", "bent", "drift", "life", "trees", "splats", "neural_impostor", "neural_grid", "neural_splat"]
const MARCHED := ["carved", "free", "life", "trees"]
## What draws no normals for post-processes to read: ray marched things and impostors.
const WITHOUT_NORMALS: PackedStringArray = ["carved", "free", "life", "trees", "neural_impostor", "neural_splat"]

## key, label, group, first value, least, most, step, what it says; how it changes a shader's
## parameters: "times", "plus", "turn" (degrees, onto a rotation), "hue", "saturation" or
## "value" (of colours); and which parameters. A prefab's have g0_, g1_ ... before the name.
const SHAPE := "Fractal shape"
const COLOUR := "Fractal colour"
const MOTION := "Motion"
const MARCH := [
	[["carved", "free"], "detail", "Detail", SHAPE, 0, -5, 5, 1, "How many more or fewer times the pattern is folded into itself.", "plus", ["iterations", "skin_iterations"], [1.0, 12.0]],
	[["carved", "free"], "fold_scale", "Fold scale", SHAPE, 1.0, 0.6, 1.5, 0.005, "How much finer each fold's detail is than the last's, times what it is. Small changes make other fractals.", "times", ["fold_scale", "skin_scale"]],
	[["carved", "free"], "fold_turn", "Fold turn (degrees)", SHAPE, Vector3.ZERO, -180, 180, 1, "Turned further before each fold, about x, y and z.", "turn", ["fold_rotation", "skin_rotation"]],
	[["carved", "free"], "fold_offset", "Fold offset", SHAPE, 1.0, 0.5, 1.5, 0.005, "How far each fold moves the pattern, times what it is.", "times", ["fold_offset", "skin_offset"]],
	[["carved"], "cell", "Pattern size", SHAPE, 1.0, 0.25, 3.0, 0.01, "The size of the pattern's cells, times what it is.", "times", ["cell", "cell_shift"]],
	[["carved"], "depth", "Carving depth", SHAPE, 1.0, 0.0, 1.6, 0.01, "How deep the pattern is cut, times what it is; 0 leaves the plain solid.", "times", ["shell_depth"]],
	[["sets"], "zoom", "How much of a set", SHAPE, 1.0, 0.3, 2.0, 0.01, "How much of a Mandelbulb, Julia set or the like is shown: less is closer.", "times", ["set_zoom"]],
	[["bent"], "bend", "Bending", SHAPE, 1.0, 0.0, 3.0, 0.01, "How far the fractals in bent space are bent, times what it is.", "times", ["warp_height", "flow_time"]],
	[["free", "life", "trees"], "growth", "Growth", SHAPE, 1.0, 0.05, 1.0, 0.01, "How much of each free-standing fractal, plant or creature has grown.", "times", ["grown"]],
	[["life"], "variety", "Variety", SHAPE, 0.0, -1.0, 1.0, 0.01, "How much more the parts of a plant or creature differ.", "plus", ["life_variety"], [0.0, 1.0]],

	[MARCHED, "hue", "Hue", COLOUR, 0.0, -0.5, 0.5, 0.005, "Turns every colour of the ray marched things; 0.5 is the opposite one.", "hue", ["*"]],
	[MARCHED, "saturation", "Saturation", COLOUR, 1.0, 0.0, 3.0, 0.01, "Of the ray marched things' colours.", "saturation", ["*"]],
	[MARCHED, "brightness", "Brightness", COLOUR, 1.0, 0.0, 2.0, 0.01, "Of the ray marched things' colours.", "value", ["*"]],
	[["carved", "free"], "palette", "Palette shift", COLOUR, 0.0, 0.0, 1.0, 0.005, "Moves on through the palette, for the things coloured by one; 1 is once round.", "plus", ["palette_phase"]],
	[["carved", "free"], "traps", "Pattern colours", COLOUR, 1.0, 0.0, 2.0, 0.01, "How strongly the pattern colours the surface, times what it is.", "times", ["trap_strength"], [0.0, 1.0]],
	[["carved", "free"], "crease", "Light in the creases", COLOUR, 1.0, 0.0, 4.0, 0.01, "For the things that have it, times what it is.", "times", ["crease_energy"]],
	[["carved", "free"], "crease_more", "Add light to creases", COLOUR, 0.0, 0.0, 4.0, 0.01, "Lights up the creases of everything, orange where a thing has no colour for it. Glow makes it bloom from about 1.3.", "plus", ["crease_energy"]],
	[["carved", "free"], "metal", "Metal", COLOUR, 0.0, -1.0, 1.0, 0.01, "Added to what is there.", "plus", ["metallic"], [0.0, 1.0]],
	[MARCHED, "roughness", "Roughness", COLOUR, 1.0, 0.0, 2.0, 0.01, "Times what it is: lower is shinier.", "times", ["roughness", "life_roughness", "leaf_roughness"], [0.03, 1.0]],
	[["life", "trees"], "through", "Light through leaves", COLOUR, 1.0, 0.0, 4.0, 0.01, "Times what it is.", "times", ["through_energy", "leaf_through_energy"]],
	[["life", "trees"], "own_glow", "Glow of their own", COLOUR, 0.0, 0.0, 4.0, 0.01, "Added to the glow of creatures' spots and of leaves.", "plus", ["glow_energy", "leaf_glow_energy"]],

	[MARCHED, "speed", "Speed", MOTION, 1.0, 0.0, 4.0, 0.01, "Of all that moves by itself, times what it is; 0 stops it. Things jump while this is changed.", "times",
			["spin_speed", "breathe_speed", "drift_speed", "drift_noise_speed", "drift_glow_rate", "run_speed", "warp_speed", "life_speed", "wind_speed"]],
	[["carved", "free"], "spin", "Turn the folds (degrees a second)", MOTION, 0.0, -45.0, 45.0, 0.5, "Added to what the patterns turn already.", "plus", ["spin_speed"]],
	[["life", "trees"], "sway", "Sway", MOTION, 1.0, 0.0, 3.0, 0.01, "How far plants and creatures move, times what it is.", "times", ["life_sway", "wind_bend", "wind_wave"]],

	[["drift"], "drift_distance", "Change with distance", "Drift", 1.0, 0.0, 4.0, 0.01, "How fast the pattern changes as you come nearer, times what it is.", "times", ["drift_distance"]],
	[["drift"], "drift_noise", "Change over the surface", "Drift", 1.0, 0.0, 4.0, 0.01, "Times what it is.", "times", ["drift_noise"]],
	[["drift"], "drift_reach", "How much it turns, screws and bends", "Drift", 1.0, 0.0, 4.0, 0.01, "What a change does to the pattern, times what it is.", "times", ["drift_rotation", "drift_twist", "drift_bend", "drift_offset"]],
	[["drift"], "cell_variety", "Cells that differ", "Drift", 0.0, 0.0, 1.0, 0.01, "Added to how much one cell of the pattern differs from the next.", "plus", ["cell_variety"]],
	[["drift"], "cells_whole", "Cells left whole", "Drift", 0.0, 0.0, 1.0, 0.01, "Added to the part of the cells with no pattern.", "plus", ["cells_whole"], [0.0, 1.0]],
	[["drift"], "cells_missing", "Cells cut out", "Drift", 0.0, 0.0, 1.0, 0.01, "Added to the part of the cells cut down to the bottom.", "plus", ["cells_missing"], [0.0, 1.0]],
	[["drift"], "glow_palette", "Light from the palette", "Drift", 0.0, 0.0, 1.0, 0.01, "How much more of the creases' light takes the palette's colours.", "plus", ["glow_palette"], [0.0, 1.0]],
]
const LIGHT := [
	["sun_energy", "Sun", "Light", 1.0, 0.0, 4.0, 0.01, "The sun's strength, times what it is."],
	["sun_turn", "Sun direction (degrees)", "Light", 0.0, -180.0, 180.0, 1.0, "Turns the sun round the scene."],
	["sun_height", "Sun height (degrees)", "Light", 0.0, -90.0, 90.0, 1.0, "Raises the sun, or lowers it to below the horizon."],
	["sun_color", "Sun colour", "Light", Color.WHITE, 0, 0, 0, "Tints the sun; white leaves it."],
	["ambient", "Light from all sides", "Light", 1.0, 0.0, 4.0, 0.01, "Times what it is: lower makes the shadows darker."],
	["sky", "Sky", "Light", 1.0, 0.0, 4.0, 0.01, "The sky's brightness, times what it is."],
	["exposure", "Exposure", "Light", 1.0, 0.1, 4.0, 0.01, "How bright the picture is, times what it is."],
	["glow", "Glow", "Light", 1.0, 0.0, 6.0, 0.01, "Light that spills over from what is bright, times what it is. Off while an effect with a palette does the tonemapping."],
	["glow_spread", "Glow of darker things", "Light", 0.0, 0.0, 1.0, 0.01, "Lets all of the picture spill over, not only what is bright."],
	["fog", "Fog", "Light", 1.0, 0.0, 6.0, 0.01, "Times what the scene has, for those that have it."],
	["fog_more", "Add fog", "Light", 0.0, 0.0, 0.2, 0.001, "Its density, added to what the scene has."],
	["fog_color", "Fog colour", "Light", Color.WHITE, 0, 0, 0, "Tints the fog; white leaves it."],
]
const NEURAL := {
	"neural_splat": [
		["split_px", "Split at (px)", 216.0, 20.0, 1000.0, 1.0],
		["fade_band", "Fade band", 0.25, 0.0, 2.0, 0.01],
		["coverage_bias", "Coverage", 2.0, -4.0, 10.0, 0.1],
		["force_level", "Only this level", -1, -1, 4, 1],
		["debug_level", "Tint by level", false, 0, 0, 0],
		["unshaded", "Without light", false, 0, 0, 0],
	],
	"neural_grid": [
		["grid_cells", "Grid cells", 0, 0, 64, 1],
		["offset_gain", "Bend of the grid", 1.0, -2.0, 6.0, 0.05],
	],
	"neural_impostor": [
		["unshaded", "Without light", false, 0, 0, 0],
	],
}
const NEURAL_SCRIPTS := {
	"neural_splat": "res://Experiments/NeuralSplat/neural_splat.gd",
	"neural_grid": "res://Experiments/NeuralImpostor/neural_impostor.gd",
	"neural_impostor": "res://Experiments/NeuralImpostor/neural_impostor.gd",
}

## A parameter of one material: whose it is, what it was, what it is now, and what changes it.
class Knob:
	var material: ShaderMaterial
	# Or of a FractalObject's material, which that has to be asked for.
	var object: FractalObject
	var surface := 0
	var name := ""
	var first: Variant
	var now: Variant
	var by: Array = []

	func put(value: Variant) -> void:
		now = value
		if object != null:
			object.set_carved_parameter(surface, name, value)
		else:
			material.set_shader_parameter(name, value)


var kinds: PackedStringArray = []

var _scene: Node
var _values := {}
var _knobs: Array[Knob] = []
## By shader: [name, name without a prefab's prefix, whether it is a colour].
var _uniforms := {}
var _suns: Array[DirectionalLight3D] = []
var _sun_first: Array[Dictionary] = []
var _environment_first: Environment
var _splats: Array[CompositorEffect] = []
var _splat_first: Array[Resource] = []
var _neural := {}


## The settings of a base with these kinds, as setting_list.gd describes them. `values` are the
## ones chosen, as a splat look brings the first values of others, and `base` its scene.
static func settings(of_kinds: PackedStringArray, values := {}, base := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if "splats" in of_kinds:
		var look: String = values.get("splat_look", "")
		var options := [["As made", ""]]
		for name in _looks():
			options.append([name.capitalize(), name])
		out.append({"key": "splat_look", "label": "Look", "group": "Splats", "kind": "enum", "default": "", "options": options,
				"help": "A saved look for every splat, to start from.", "rebuild": true, "closed": false})
		for setting in SettingList.of_object(_style_of(look)):
			setting.key = "splat_" + setting.key
			setting.group = "Splats: " + setting.group.to_lower()
			out.append(setting)
	for kind: String in NEURAL:
		if not kind in of_kinds:
			continue
		for row: Array in NEURAL[kind]:
			# A scene with both kinds of nets has one switch for the light of both.
			if out.any(func(o: Dictionary) -> bool: return o.key == "neural_" + row[0]):
				continue
			out.append(_setting(["neural_" + row[0], row[1], "Neural nets", row[2], row[3], row[4], row[5],
					SettingList.help_of(load(NEURAL_SCRIPTS[kind]), row[0])]))
			if row[0] == "debug_level" and base.contains("/NeuralSplatLevels/"):
				out[-1].default = true
	for row: Array in MARCH:
		if row[0].any(func(k: String) -> bool: return k in of_kinds):
			out.append(_setting(row.slice(1)))
	for row: Array in LIGHT:
		out.append(_setting(row))
	return out


static func _setting(row: Array) -> Dictionary:
	var kind: String = {TYPE_FLOAT: "float", TYPE_INT: "int", TYPE_BOOL: "bool", TYPE_COLOR: "color", TYPE_VECTOR3: "vector"}[typeof(row[3])]
	return {"key": row[0], "label": row[1], "group": row[2], "kind": kind, "default": row[3],
			"min": float(row[4]), "max": float(row[5]), "step": float(row[6]), "help": row[7], "closed": false}


static func lacks_normals(of_kinds: PackedStringArray) -> bool:
	return Array(of_kinds).any(func(k: String) -> bool: return k in WITHOUT_NORMALS)


static func _looks() -> PackedStringArray:
	var names: PackedStringArray = []
	for file in ResourceLoader.list_directory(LOOKS):
		if file.get_extension() == "tres":
			names.append(file.get_basename())
	names.sort()
	return names


static func _style_of(look: String) -> SplatStyle:
	var path := LOOKS.path_join(look + ".tres")
	return load(path).duplicate() if look != "" and ResourceLoader.exists(path) else SplatStyle.new()


## `environment` is the scene's own, `effects` those of its compositor.
func _init(scene: Node, environment: Environment, effects: Array[CompositorEffect]) -> void:
	_scene = scene
	_environment_first = environment
	for light: DirectionalLight3D in scene.find_children("*", "DirectionalLight3D", true, false):
		_suns.append(light)
		_sun_first.append({"energy": light.light_energy, "color": light.light_color, "basis": light.global_basis})
	var found := {}
	for effect in effects:
		if effect is GaussianCompositorEffect:
			_splats.append(effect)
			_splat_first.append(effect.style)
			found.splats = true
	var seen := {}
	for node: GeometryInstance3D in scene.find_children("*", "GeometryInstance3D", true, false):
		if node is FractalObject:
			_find_in_object(node, found)
			# Its materials are made anew when its preset is changed, and know nothing of this.
			node.built.connect(_rebuilt.bind(node))
			continue
		var materials: Array[Material] = [node.material_override, node.material_overlay]
		if node is MeshInstance3D and node.mesh != null:
			for s in node.mesh.get_surface_count():
				materials.append(node.get_active_material(s))
		for material in materials:
			while material != null and not seen.has(material):
				seen[material] = true
				_find_in(material as ShaderMaterial, null, 0, found)
				material = material.next_pass
	for node in scene.find_children("*", "Node3D", true, false):
		var script: Script = node.get_script()
		if script == null:
			continue
		if script.resource_path == NEURAL_SCRIPTS.neural_splat:
			_neural.get_or_add("neural_splat", []).append(node)
		elif script.resource_path == NEURAL_SCRIPTS.neural_impostor:
			_neural.get_or_add("neural_impostor", []).append(node)
			if String(node.weights_dir).contains("/weights_vnet"):
				_neural.get_or_add("neural_grid", []).append(node)
	found.merge(_neural)
	for kind in KINDS:
		if found.has(kind):
			kinds.append(kind)


## What kinds of settings a material has, by the file name that tools/gen_shaders.py gave its
## shader, or as a prefab's.
static func _kinds_of(material: ShaderMaterial) -> PackedStringArray:
	# One made at run time says which it was made from (granule_walls.gd).
	var path: String = material.shader.get_meta(&"made_from", material.shader.resource_path) if material != null and material.shader != null else ""
	var file := path.get_file().get_basename()
	var out: PackedStringArray = []
	if path.begins_with("res://Experiments/RayMarch/prefabs/"):
		out = ["carved"]
	elif path.begins_with("res://Experiments/RayMarch/shaders/"):
		if file.begins_with("free_"):
			out = ["free"]
			if file.ends_with("_warp") or file.ends_with("_flow"):
				out.append("bent")
		elif file.begins_with("life_"):
			out = ["life"]
		elif file.begins_with("tree_"):
			out = ["trees"]
		else:
			out = ["carved"]
			if file.ends_with("_drift"):
				out.append("drift")
		if out[0] in ["carved", "free"] and material.get_shader_parameter("set_zoom") != null:
			out.append("sets")
	return out


func _find_in_object(object: FractalObject, found: Dictionary) -> void:
	for s in object.mesh.get_surface_count() if object.mesh != null else 0:
		_find_in(object.get_carved_material(s), object, s, found)


func _find_in(material: ShaderMaterial, object: FractalObject, surface: int, found: Dictionary) -> void:
	var of := _kinds_of(material)
	if of.is_empty():
		return
	for kind in of:
		found[kind] = true
	for uniform: Array in _uniforms_of(material.shader):
		var by := []
		for row: Array in MARCH:
			if not row[0].any(func(k: String) -> bool: return k in of):
				continue
			var hues: bool = row[9] == "hue" and uniform[1] in ["trap_a_hsv", "trap_b_hsv", "deep_hsv"]
			if uniform[1] in row[10] or uniform[2] and "*" in row[10] or hues:
				by.append(row)
		if by.is_empty():
			continue
		var knob := Knob.new()
		knob.material = material
		knob.object = object
		knob.surface = surface
		knob.name = uniform[0]
		knob.first = object.get_carved_parameter(surface, uniform[0]) if object != null else material.get_shader_parameter(uniform[0])
		if knob.first == null:
			knob.first = RenderingServer.shader_get_parameter_default(material.shader.get_rid(), uniform[0])
		if knob.first == null:
			continue
		knob.now = knob.first
		knob.by = by
		_knobs.append(knob)


func _uniforms_of(shader: Shader) -> Array:
	if not _uniforms.has(shader):
		var list := []
		for u in shader.get_shader_uniform_list():
			var plain: String = u.name
			var at := plain.find("_")
			if plain.begins_with("g") and at > 1 and plain.substr(1, at - 1).is_valid_int():
				plain = plain.substr(at + 1)
			list.append([u.name, plain, u.type == TYPE_COLOR])
		_uniforms[shader] = list
	return _uniforms[shader]


func _rebuilt(object: FractalObject) -> void:
	_knobs = _knobs.filter(func(k: Knob) -> bool: return k.object != object)
	var from := _knobs.size()
	_find_in_object(object, {})
	_turn_knobs(_knobs.slice(from))


## Puts the chosen values on the scene; those not in `values` are as the scene has them.
func apply(values: Dictionary) -> void:
	if values == _values:
		return
	_values = values.duplicate(true)
	_turn_knobs(_knobs)
	for i in _suns.size():
		_light(_suns[i], _sun_first[i])
	_draw_splats()
	for kind: String in _neural:
		for row: Array in NEURAL[kind]:
			for node: Node in _neural[kind]:
				if not is_instance_valid(node):
					continue
				var key: String = "neural_" + row[0]
				var kept := "first_" + key
				if values.has(key) and not node.has_meta(kept):
					node.set_meta(kept, node.get(row[0]))
				if node.has_meta(kept):
					var value: Variant = values.get(key, node.get_meta(kept))
					# Each of them makes its materials anew when it is set.
					if node.get(row[0]) != value:
						node.set(row[0], value)


## How many parameters of the scene's materials each ray marching setting changes, by its key:
## for Tools/check_stacks.gd. The headless renderer knows of none.
func reach() -> Dictionary:
	var out := {}
	for knob in _knobs:
		for row: Array in knob.by:
			out[row[1]] = out.get(row[1], 0) + 1
	return out


## What of the environment the chosen values change, by property, with every one that they
## could, so that it also says what to put back.
func environment(values: Dictionary) -> Dictionary:
	var own := _environment_first
	var fog: float = own.fog_density if own.fog_enabled else 0.0
	fog = fog * values.get("fog", 1.0) + values.get("fog_more", 0.0)
	return {
		"ambient_light_energy": own.ambient_light_energy * values.get("ambient", 1.0),
		"background_energy_multiplier": own.background_energy_multiplier * values.get("sky", 1.0),
		"tonemap_mode": own.tonemap_mode,
		"tonemap_exposure": own.tonemap_exposure * values.get("exposure", 1.0),
		"tonemap_white": own.tonemap_white,
		"adjustment_enabled": own.adjustment_enabled,
		"glow_enabled": own.glow_enabled or values.get("glow", 1.0) > 1.0 or values.get("glow_spread", 0.0) > 0.0,
		"glow_intensity": own.glow_intensity * values.get("glow", 1.0),
		"glow_bloom": minf(own.glow_bloom + values.get("glow_spread", 0.0), 1.0),
		"fog_enabled": fog > 0.0 or own.fog_enabled and not values.has("fog"),
		"fog_density": fog if fog > 0.0 else own.fog_density,
		"fog_light_color": own.fog_light_color * values.get("fog_color", Color.WHITE),
	}


## Materials and effects are resources, which stay loaded after the scene is gone: what is left
## changed in them would show the next time it is opened.
func restore() -> void:
	apply({})
	for i in _splats.size():
		_splats[i].style = _splat_first[i]


func _light(sun: DirectionalLight3D, first: Dictionary) -> void:
	if not is_instance_valid(sun) or not sun.is_inside_tree():
		return
	sun.light_energy = first.energy * _values.get("sun_energy", 1.0)
	sun.light_color = first.color * _values.get("sun_color", Color.WHITE)
	var turned: Basis = first.basis
	var raised: float = _values.get("sun_height", 0.0)
	if raised != 0.0:
		# It shines along -z, so z points at it. About the level line across that, and no
		# further than straight up or down, where it would come over to the other side.
		var level: Vector3 = Vector3.UP.cross(turned.z)
		level = level.normalized() if level.length() > 1e-4 else turned.x
		var height := asin(clampf(turned.z.normalized().y, -1.0, 1.0))
		var to := clampf(height + deg_to_rad(raised), -PI / 2 + 0.01, PI / 2 - 0.01)
		turned = turned.rotated(level, height - to)
	turned = turned.rotated(Vector3.UP, deg_to_rad(_values.get("sun_turn", 0.0)))
	if not sun.global_basis.is_equal_approx(turned):
		sun.global_basis = turned


func _draw_splats() -> void:
	if _splats.is_empty():
		return
	var chosen := {}
	for key: String in _values:
		if key.begins_with("splat_") and key != "splat_look":
			chosen[key.trim_prefix("splat_")] = _values[key]
	var look: String = _values.get("splat_look", "")
	for i in _splats.size():
		if chosen.is_empty() and look == "":
			_splats[i].style = _splat_first[i]
			continue
		# A new one, as the render thread may be reading the last.
		var style := _style_of(look) if look != "" or _splat_first[i] == null else _splat_first[i].duplicate() as SplatStyle
		for key: String in chosen:
			style.set(key, chosen[key])
		_splats[i].style = style


func _turn_knobs(knobs: Array[Knob]) -> void:
	for knob in knobs:
		if knob.object != null and not is_instance_valid(knob.object):
			continue
		var value: Variant = knob.first
		for row: Array in knob.by:
			if _values.has(row[1]):
				value = _changed(value, row, _values[row[1]])
		# Every one that is told something new draws its far pictures again (RayMarchImpostors).
		if value != knob.now:
			knob.put(value)


static func _changed(value: Variant, row: Array, by: Variant) -> Variant:
	var out: Variant = value
	match row[9]:
		"times":
			out = value * by
		"plus":
			var more: float = deg_to_rad(by) if row[10][0] == "spin_speed" else float(by)
			out = value + Vector3.ONE * more if value is Vector3 else value + more
		"turn":
			out = value * Basis.from_euler(by * (PI / 180.0))
		"hue", "saturation", "value":
			if not value is Color and row[10][0] == "*" and value is Vector3:
				# How a carved model's colours differ from its texture's: the hue comes first.
				return value + Vector3(by, 0.0, 0.0)
			var c: Color = value
			match row[9]:
				"hue":
					out = Color.from_hsv(fposmod(c.h + by, 1.0), c.s, c.v, c.a)
				"saturation":
					out = Color.from_hsv(c.h, clampf(c.s * by, 0.0, 1.0), c.v, c.a)
				"value":
					out = Color.from_hsv(c.h, c.s, c.v * by, c.a)
	if row.size() > 11 and (out is float or out is int):
		out = clampf(out, row[11][0], row[11][1])
	return int(roundf(out)) if value is int and out is float else out
