extends RefCounted
## Builds the test menu's tree from Menu/effects.json and the scene folders.
##
## A menu node is a Dictionary: "title", "description", and either "children" (an Array
## of menu nodes) or "scene" (a scene path to open). A registry node naming a "folder"
## gets one child per <Scene>/<Scene>.tscn in that folder, the same rule the capture tool
## uses. Folders under Scenes/Experiments that no registry node names are listed under
## "Unlisted", so a new experiment is in the menu as soon as its scenes exist.
##
## The registry also says what can be stacked (stack_data.gd). A folder with an "effect" holds
## the baseline scenes with that post-process, which can go on top of anything; the scenes of
## all others can only be the base. "settings" names the kinds of settings of the scenes under
## a node (scene_params.gd).

const REGISTRY_PATH := "res://Menu/effects.json"
const EXPERIMENTS_DIR := "res://Scenes/Experiments"
const BASELINE_DIR := "res://Scenes/Baseline"
const SettingList := preload("res://Menu/setting_list.gd")

## What build() found, for the functions below: scenes by path, and effects by id, the name of
## their folder, both in the menu's order.
static var _scenes := {}
static var _effects := {}


## Returns the root menu node, or a root with an "error" key if the registry is unreadable.
static func build() -> Dictionary:
	var root := {"title": "Graphics experiments", "description": "", "children": []}
	var text := FileAccess.get_file_as_string(REGISTRY_PATH)
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("menu")) != TYPE_ARRAY:
		root["error"] = "%s is missing or not valid JSON" % REGISTRY_PATH
		data = {"menu": []}
	_scenes = {}
	_effects = {}
	var named := {}
	for entry: Variant in data["menu"]:
		var node := _convert(entry, named)
		if not node.is_empty():
			root["children"].append(node)
	var unlisted: Array = []
	for folder in _sorted_dirs(EXPERIMENTS_DIR):
		var path := EXPERIMENTS_DIR.path_join(folder)
		if named.has(path):
			continue
		var node := _folder_node(folder, "Not in Menu/effects.json yet.", path)
		if not node.is_empty():
			unlisted.append(node)
	if not unlisted.is_empty():
		root["children"].append({
			"title": "Unlisted",
			"description": "Experiment folders under Scenes/Experiments that Menu/effects.json does not name yet.",
			"children": unlisted,
		})
	_index(root, [])
	return root


## Fills _scenes and _effects from the finished tree.
static func _index(node: Dictionary, above: PackedStringArray) -> void:
	for child: Dictionary in node["children"]:
		if child.has("children"):
			var titles := above.duplicate()
			titles.append(child["title"])
			var id := str(child.get("folder", "")).get_file()
			if child.has("effect"):
				_effects[id] = {"id": id, "title": " > ".join(titles.slice(1)), "group": titles[1] if titles.size() > 2 else "",
						"description": child["description"], "script": child["effect"], "set": child.get("set", {})}
			_index(child, titles)
			continue
		var info := {"title": child["title"], "group": " > ".join(above), "description": child["description"],
				"full_title": child["title"] if above.is_empty() else "%s, %s" % [above[-1], child["title"]],
				"settings": PackedStringArray(child.get("settings", []))}
		if child.has("effect_id"):
			info["effect"] = child["effect_id"]
			info["base"] = BASELINE_DIR.path_join(child["title"]).path_join(child["title"] + ".tscn")
		_scenes[child["scene"]] = info


## What the menu says of a scene: "title", "group", "full_title", "description", "settings",
## and for a post-process scene "effect" and "base", the scene without it. Empty if the menu
## has no such scene.
static func scene_info(path: String) -> Dictionary:
	if _scenes.is_empty():
		build()
	return _scenes.get(path, {})


## The scenes that a stack can start from.
static func bases() -> PackedStringArray:
	if _scenes.is_empty():
		build()
	var out: PackedStringArray = []
	for path: String in _scenes:
		if not _scenes[path].has("effect"):
			out.append(path)
	return out


## The effects that can go on top: "id", "title", "group", "description", "script", "set".
static func effects() -> Array:
	if _effects.is_empty():
		build()
	return _effects.values()


## One of them by its id; empty if there is none.
static func effect(id: String) -> Dictionary:
	if _effects.is_empty():
		build()
	return _effects.get(id, {})


## A new effect with the values it has in the menu, for a base with these kinds of settings.
static func make_effect(id: String, kinds: PackedStringArray) -> PostFXEffect:
	var info := effect(id)
	var made: PostFXEffect = load(info["script"]).new()
	for key: String in info["set"]:
		made.set(key, info["set"][key])
	# Loaded here, as scene_params.gd is not needed by the menu's tree alone.
	if "normals_from_depth" in made and load("res://Menu/scene_params.gd").lacks_normals(kinds):
		made.set("normals_from_depth", true)
	return made


static func effect_settings(id: String, kinds: PackedStringArray) -> Array[Dictionary]:
	return SettingList.of_object(make_effect(id, kinds))


## Every scene path the tree opens, depth first.
static func scene_paths(node: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	if node.has("scene"):
		out.append(node["scene"])
	for child: Dictionary in node.get("children", []):
		out.append_array(scene_paths(child))
	return out


## Turns a registry entry into a menu node; empty if it has nothing to open.
static func _convert(entry: Variant, named: Dictionary, settings: Array = []) -> Dictionary:
	if typeof(entry) != TYPE_DICTIONARY:
		return {}
	settings = entry.get("settings", settings)
	var title := str(entry.get("title", "?"))
	var description := str(entry.get("description", ""))
	if entry.has("scene"):
		var scene := str(entry["scene"])
		if not ResourceLoader.exists(scene):
			push_warning("menu: %s names %s, which does not exist" % [title, scene])
			return {}
		return {"title": title, "description": description, "scene": scene, "settings": settings}
	if entry.has("folder"):
		var folder := str(entry["folder"]).trim_suffix("/")
		named[folder] = true
		var folder_node := _folder_node(title, description, folder, settings, entry.has("effect"))
		if not folder_node.is_empty() and entry.has("effect"):
			folder_node["effect"] = str(entry["effect"])
			folder_node["set"] = entry.get("set", {})
		return folder_node
	var children: Array = []
	for child: Variant in entry.get("children", []):
		var node := _convert(child, named, settings)
		if not node.is_empty():
			children.append(node)
	if children.is_empty():
		return {}
	return {"title": title, "description": description, "children": children}


static func _folder_node(title: String, description: String, folder: String, settings := [], with_effect := false) -> Dictionary:
	var children: Array = []
	for name in _sorted_dirs(folder):
		var scene := folder.path_join(name).path_join(name + ".tscn")
		if ResourceLoader.exists(scene):
			var child := {"title": name, "description": "%s\n\n%s" % [description, scene], "scene": scene, "settings": settings}
			if with_effect:
				child["effect_id"] = folder.get_file()
			children.append(child)
	if children.is_empty():
		return {}
	return {"title": title, "description": description, "folder": folder, "children": children}


static func _sorted_dirs(path: String) -> PackedStringArray:
	var dirs := DirAccess.get_directories_at(path)
	dirs.sort()
	return dirs
