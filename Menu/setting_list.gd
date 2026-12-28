extends RefCounted
## What the settings panel (param_panel.gd) shows: a list of settings, each a Dictionary with
##   key, label, group, help   its name in a stack, and what the panel says of it
##   kind                      "float", "int", "bool", "enum", "color", "colors" or "vector"
##   default                   the value that counts as untouched
##   min, max, step, open      of numbers; `open` ones may go past max, and `loose` ones have no
##                             range at all, so no slider either
##   options                   of an enum: [text, value] pairs
##   closed                    whether its group starts folded up
## of_object() makes the list from a script's own @export lines, so that an effect needs
## nothing but those to be tuned.

const HELP_PATH := "res://Menu/param_help.json"
## The stack sets these from the scene (PostFXEffect.set_scene_tonemap): the scene's own
## Exposure is what a person changes.
const HIDDEN: PackedStringArray = ["exposure", "white", "palette_exposure", "palette_white"]

static var _help: Variant = null


## The settings of an object whose values now are its defaults.
static func of_object(object: Object) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var group := ""
	for p in object.get_property_list():
		if p.usage & (PROPERTY_USAGE_CATEGORY):
			group = ""
		elif p.usage & PROPERTY_USAGE_GROUP:
			group = p.name
		elif p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and p.usage & PROPERTY_USAGE_EDITOR and not p.name in HIDDEN:
			var setting := _of_property(object, p)
			if not setting.is_empty():
				setting.group = group
				setting.closed = group == "Debug"
				out.append(setting)
	# Debug last, whichever script of the effect's line it comes from.
	var first := out.filter(func(s: Dictionary) -> bool: return not s.closed)
	first.append_array(out.filter(func(s: Dictionary) -> bool: return s.closed))
	return first


static func _of_property(object: Object, p: Dictionary) -> Dictionary:
	var setting := {"key": p.name, "label": label_of(p.name), "help": help_of(object.get_script(), p.name),
			"default": object.get(p.name)}
	match p.type:
		TYPE_BOOL:
			setting.kind = "bool"
		TYPE_COLOR:
			setting.kind = "color"
		TYPE_PACKED_COLOR_ARRAY:
			setting.kind = "colors"
		TYPE_VECTOR3:
			setting.kind = "vector"
			setting.merge({"min": -100.0, "max": 100.0, "step": 0.01, "open": true})
		TYPE_INT, TYPE_FLOAT:
			if p.hint == PROPERTY_HINT_ENUM:
				setting.kind = "enum"
				setting.options = _options(p.hint_string)
			else:
				setting.kind = "int" if p.type == TYPE_INT else "float"
				setting.merge(_range(p))
		_:
			return {}
	return setting


## "Voronoi Cells:1,Squares" as the enum hint writes it: a value counts on from the last.
static func _options(hint: String) -> Array:
	var out := []
	var value := 0
	for part in hint.split(","):
		var at := part.rfind(":")
		if at >= 0:
			value = int(part.substr(at + 1))
			part = part.substr(0, at)
		out.append([part.capitalize(), value])
		value += 1
	return out


static func _range(p: Dictionary) -> Dictionary:
	var step := 1.0 if p.type == TYPE_INT else 0.01
	if p.hint != PROPERTY_HINT_RANGE:
		return {"min": -100000.0, "max": 100000.0, "step": step, "open": true, "loose": true}
	var parts: PackedStringArray = p.hint_string.split(",")
	return {"min": float(parts[0]), "max": float(parts[1]),
			"step": float(parts[2]) if parts.size() > 2 and parts[2].is_valid_float() else step,
			"open": "or_greater" in parts}


static func label_of(name: String) -> String:
	var label := name.capitalize()
	for unit: Array in [[" Px", " (px)"], [" Degrees", " (degrees)"], [" Metres", " (m)"], [" Frames", " (frames)"]]:
		if label.ends_with(unit[0]):
			label = label.trim_suffix(unit[0]) + unit[1]
	return label


## The `##` comment of an exported variable, from the file that Tools/gen_param_help.gd writes:
## an exported build has no comments left. Looks up the scripts it extends too.
static func help_of(script: Script, name: String) -> String:
	if _help == null:
		_help = JSON.parse_string(FileAccess.get_file_as_string(HELP_PATH))
		if not _help is Dictionary:
			_help = {}
	while script != null:
		var texts: Dictionary = _help.get(script.resource_path, {})
		if texts.has(name):
			return texts[name]
		script = script.get_base_script()
	return ""


## A value from a file as this setting can take it; null if it cannot. Numbers are held to the
## range, as some sizes far outside of it would stall the GPU.
static func fitted(setting: Dictionary, value: Variant) -> Variant:
	var want := typeof(setting.default)
	var number := want == TYPE_INT or want == TYPE_FLOAT
	if typeof(value) != want and not (number and (value is int or value is float)):
		return null
	match setting.kind:
		"int", "float":
			value = maxf(value, setting.min) if setting.get("open", false) else clampf(value, setting.min, setting.max)
			if is_nan(value) or is_inf(value):
				return null
		"enum":
			if not setting.options.any(func(o: Array) -> bool: return o[1] == value):
				return null
	return type_convert(value, want)


static func same(a: Variant, b: Variant) -> bool:
	if a is float and b is float:
		return is_equal_approx(a, b)
	if a is Vector3 and b is Vector3 or a is Color and b is Color:
		return a.is_equal_approx(b)
	return typeof(a) == typeof(b) and a == b
