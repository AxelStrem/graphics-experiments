extends RefCounted
## A stack: a base scene, what is changed of the scene's own settings, and the post-processes
## on top of it in the order they run, each with what is changed of its settings. Only changed
## values are kept, so a stack follows the defaults of its scene and effects.
## Saved as JSON in user://stacks/.

const Registry := preload("res://Menu/menu_registry.gd")
const SettingList := preload("res://Menu/setting_list.gd")
const SceneParams := preload("res://Menu/scene_params.gd")
const DIR := "user://stacks"
## The stack that was open last, saved or not.
const LAST := "user://last_stack.json"
const VERSION := 1

var title := ""
## The base's scene file.
var base := ""
var scene_values := {}
## Of Dictionaries: "uid", which tells two of the same effect apart while the program runs;
## "id", the effect's in the registry; "on"; and "values".
var effects: Array[Dictionary] = []
## What kinds of settings the base has (SceneParams), told by the registry, or by the scene
## itself once it is open.
var kinds: PackedStringArray = []

static var _next_uid := 1


## The stack of a scene in the menu. A post-process scene is a baseline scene with an effect.
static func of_scene(path: String) -> RefCounted:
	var made := new()
	var info := Registry.scene_info(path)
	if info.has("effect"):
		made.set_base(info["base"])
		made.add(info["effect"])
	else:
		made.set_base(path)
	return made


func set_base(path: String) -> void:
	base = path
	kinds = Registry.scene_info(path).get("settings", PackedStringArray())
	var known := {}
	for setting in SceneParams.settings(kinds, scene_values, base):
		known[setting.key] = true
	for key: String in scene_values.keys():
		if not known.has(key):
			scene_values.erase(key)


func add(id: String, at := -1) -> Dictionary:
	var entry := {"uid": _next_uid, "id": id, "on": true, "values": {}}
	_next_uid += 1
	effects.insert(effects.size() if at < 0 else at, entry)
	return entry


func entry_of(uid: int) -> Dictionary:
	for entry in effects:
		if entry.uid == uid:
			return entry
	return {}


func copy_of(uid: int) -> Dictionary:
	var entry := entry_of(uid)
	var made := add(entry.id, effects.find(entry) + 1)
	made.on = entry.on
	made.values = entry.values.duplicate(true)
	return made


func move(uid: int, by: int) -> void:
	var at := effects.find(entry_of(uid))
	var to := clampi(at + by, 0, effects.size() - 1)
	var entry: Dictionary = effects.pop_at(at)
	effects.insert(to, entry)


func remove(uid: int) -> void:
	effects.erase(entry_of(uid))


## Whether opening the base would show the same.
func is_plain() -> bool:
	return scene_values.is_empty() and effects.is_empty()


## What the play scene's top line says.
func describe() -> String:
	var names: PackedStringArray = [Registry.scene_info(base).get("full_title", base.get_file().get_basename())]
	for entry in effects:
		names.append(Registry.effect(entry.id).get("title", entry.id) + ("" if entry.on else " (off)"))
	return ("%s: " % title if title != "" else "") + " + ".join(names)


func to_dictionary() -> Dictionary:
	var list := []
	for entry in effects:
		list.append({"effect": entry.id, "on": entry.on, "values": _packed(entry.values)})
	return {"version": VERSION, "title": title, "base": base, "scene": _packed(scene_values), "effects": list}


static func _packed(values: Dictionary) -> Dictionary:
	var out := {}
	for key: String in values:
		# Numbers, switches and names as they are, to be read and written by hand too.
		var plain := typeof(values[key]) in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]
		out[key] = values[key] if plain else JSON.from_native(values[key])
	return out


## Null if there is no such file or it is no stack. What it names that is gone, an effect or a
## setting, is left out with a warning.
static func load_from(path: String) -> RefCounted:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return from_dictionary(data) if data is Dictionary else null


static func from_dictionary(data: Dictionary) -> RefCounted:
	var path := str(data.get("base", ""))
	if not path.begins_with("res://") or path.get_extension() != "tscn" or not ResourceLoader.exists(path):
		push_warning("stack: no such base scene: %s" % path)
		return null
	var made := new()
	made.title = str(data.get("title", ""))
	made.set_base(path)
	var scene: Dictionary = data.scene if data.get("scene") is Dictionary else {}
	# A base that the registry does not name has kinds that only the open scene can tell, so
	# all are let through.
	var kinds_now: PackedStringArray = made.kinds if not Registry.scene_info(path).is_empty() else SceneParams.KINDS
	made.scene_values = _unpacked(scene, SceneParams.settings(kinds_now, {}, path), "the scene")
	var list: Array = data.effects if data.get("effects") is Array else []
	for one: Variant in list:
		if not one is Dictionary or Registry.effect(str(one.get("effect", ""))).is_empty():
			push_warning("stack: no such effect: %s" % [one.get("effect") if one is Dictionary else one])
			continue
		var entry: Dictionary = made.add(str(one.effect))
		entry.on = one.get("on", true) == true
		var values: Dictionary = one.values if one.get("values") is Dictionary else {}
		entry.values = _unpacked(values, Registry.effect_settings(entry.id, made.kinds), entry.id)
	return made


static func _unpacked(values: Dictionary, settings: Array[Dictionary], whose: String) -> Dictionary:
	var by_key := {}
	for setting in settings:
		by_key[setting.key] = setting
	var out := {}
	for key: Variant in values:
		var value: Variant = values[key]
		if value is Dictionary:
			value = JSON.to_native(value)
		value = SettingList.fitted(by_key[key], value) if by_key.has(key) else null
		if value == null:
			push_warning("stack: %s has no setting %s that can be %s" % [whose, key, values[key]])
		else:
			out[key] = value
	return out


func save_to(path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(to_dictionary(), "\t"))
	return OK


## The file of a saved stack of this name; "" if no name is left of it.
static func file_of(name: String) -> String:
	name = name.strip_edges().validate_filename().trim_prefix(".")
	return DIR.path_join(name + ".json") if name != "" else ""


static func saved() -> PackedStringArray:
	var names: PackedStringArray = []
	if DirAccess.dir_exists_absolute(DIR):
		for file in DirAccess.get_files_at(DIR):
			if file.get_extension() == "json":
				names.append(file.get_basename())
	names.sort()
	return names
