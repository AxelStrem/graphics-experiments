extends SceneTree
## Writes Menu/param_help.json: the `##` comment above each exported variable of the effects
## and of the scenes' own nodes, which the settings panel shows as a tooltip. An exported build
## has no comments in it to read. Run it after changing such a comment, or adding an effect:
##
##   godot --headless --path . -s res://Tools/gen_param_help.gd
##
## Tools/check_stacks.gd fails when the file is behind.

const Registry := preload("res://Menu/menu_registry.gd")
const SettingList := preload("res://Menu/setting_list.gd")
const SceneParams := preload("res://Menu/scene_params.gd")


func _initialize() -> void:
	var file := FileAccess.open(SettingList.HELP_PATH, FileAccess.WRITE)
	file.store_string(text())
	print("gen_param_help: wrote ", SettingList.HELP_PATH)
	quit()


static func text() -> String:
	var scripts := {"res://Experiments/GaussianSplat/splat_style.gd": true}
	for path: String in SceneParams.NEURAL_SCRIPTS.values():
		scripts[path] = true
	for effect: Dictionary in Registry.effects():
		var script: Script = load(effect.script)
		while script != null:
			scripts[script.resource_path] = true
			script = script.get_base_script()
	var out := {}
	for path: String in scripts:
		var texts := _comments(FileAccess.get_file_as_string(path))
		if not texts.is_empty():
			out[path] = texts
	return JSON.stringify(out, "\t", true) + "\n"


static func _comments(source: String) -> Dictionary:
	var name_of := RegEx.create_from_string("^@export.*?\\bvar (\\w+)")
	var out := {}
	var comment: PackedStringArray = []
	for line in source.split("\n"):
		line = line.strip_edges(false, true)
		if line.begins_with("##"):
			comment.append(line.trim_prefix("##").strip_edges())
			continue
		var found := name_of.search(line)
		if found != null and not comment.is_empty():
			out[found.get_string(1)] = " ".join(comment)
		comment.clear()
	return out
