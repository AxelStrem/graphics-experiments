extends RefCounted
## Builds the test menu's tree from Menu/effects.json and the scene folders.
##
## A menu node is a Dictionary: "title", "description", and either "children" (an Array
## of menu nodes) or "scene" (a scene path to open). A registry node naming a "folder"
## gets one child per <Scene>/<Scene>.tscn in that folder, the same rule the capture tool
## uses. Folders under Scenes/Experiments that no registry node names are listed under
## "Unlisted", so a new experiment is in the menu as soon as its scenes exist.

const REGISTRY_PATH := "res://Menu/effects.json"
const EXPERIMENTS_DIR := "res://Scenes/Experiments"


## Returns the root menu node, or a root with an "error" key if the registry is unreadable.
static func build() -> Dictionary:
	var root := {"title": "Graphics experiments", "description": "", "children": []}
	var text := FileAccess.get_file_as_string(REGISTRY_PATH)
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY or typeof(data.get("menu")) != TYPE_ARRAY:
		root["error"] = "%s is missing or not valid JSON" % REGISTRY_PATH
		data = {"menu": []}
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
	return root


## Every scene path the tree opens, depth first.
static func scene_paths(node: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	if node.has("scene"):
		out.append(node["scene"])
	for child: Dictionary in node.get("children", []):
		out.append_array(scene_paths(child))
	return out


## Turns a registry entry into a menu node; empty if it has nothing to open.
static func _convert(entry: Variant, named: Dictionary) -> Dictionary:
	if typeof(entry) != TYPE_DICTIONARY:
		return {}
	var title := str(entry.get("title", "?"))
	var description := str(entry.get("description", ""))
	if entry.has("scene"):
		var scene := str(entry["scene"])
		if not ResourceLoader.exists(scene):
			push_warning("menu: %s names %s, which does not exist" % [title, scene])
			return {}
		return {"title": title, "description": description, "scene": scene}
	if entry.has("folder"):
		var folder := str(entry["folder"]).trim_suffix("/")
		named[folder] = true
		return _folder_node(title, description, folder)
	var children: Array = []
	for child: Variant in entry.get("children", []):
		var node := _convert(child, named)
		if not node.is_empty():
			children.append(node)
	if children.is_empty():
		return {}
	return {"title": title, "description": description, "children": children}


static func _folder_node(title: String, description: String, folder: String) -> Dictionary:
	var children: Array = []
	for name in _sorted_dirs(folder):
		var scene := folder.path_join(name).path_join(name + ".tscn")
		if ResourceLoader.exists(scene):
			children.append({"title": name, "description": "%s\n\n%s" % [description, scene], "scene": scene})
	if children.is_empty():
		return {}
	return {"title": title, "description": description, "children": children}


static func _sorted_dirs(path: String) -> PackedStringArray:
	var dirs := DirAccess.get_directories_at(path)
	dirs.sort()
	return dirs
