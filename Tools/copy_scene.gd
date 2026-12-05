extends SceneTree
## Copies a test scene's folder to a new, independent scene folder.
##
##   godot --headless --path . -s res://Tools/copy_scene.gd -- <source folder> <new folder>
##
## For example, to start an experiment on a copy of a baseline scene:
##   ... -- res://Scenes/Baseline/PropShowcase res://Scenes/Experiments/CelShading/PropShowcase
##
## A plain folder name is taken as relative to res://Scenes/Baseline for the source.
## Everything in the folder is copied, and in the copied .tscn/.tres files:
##   - paths into the source folder are pointed into the new folder, so the copy uses its
##     own copies of the scene's local files (baked meshes, materials, scripts);
##   - the uid of the scene itself and of those local files is dropped, so the copy can
##     never resolve back to the original's files - Godot gives the copies new uids the
##     next time the editor scans the project; binary resources (.res, .scn) get a new uid
##     written into them. Paths stored inside binary resources are not rewritten, so a
##     .res that points at another file of the folder still points at the original's;
##   - the main scene file, <Source>.tscn, is renamed with the new folder's name, and so is
##     its root node.
## References to the shared asset library (Prefabs/, Meshes/, Materials/, ...) are left as
## they are: the library is read-only and shared by every scene.
##
## .import and .uid files are not copied - the editor regenerates them. If the folder held
## imported assets (textures, glTF), open the editor once, or run
## `godot --headless --path . --import`, before loading the copy.

const BASELINE := "res://Scenes/Baseline"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("usage: godot --headless --path . -s res://Tools/copy_scene.gd -- <source folder> <new folder>")
		quit(2)
		return
	var src := _folder(args[0], true)
	var dst := _folder(args[1], false)
	var err := copy_folder(src, dst)
	if err == OK:
		print("copy_scene: %s -> %s" % [src, dst])
	quit(0 if err == OK else 1)


func _folder(arg: String, is_source: bool) -> String:
	var path := arg.trim_suffix("/")
	if not path.begins_with("res://"):
		path = (BASELINE if is_source else "res://Scenes").path_join(path)
	return path


## Also called by Tools/apply_postfx.gd, which preloads this script for it.
static func copy_folder(src: String, dst: String) -> Error:
	if not DirAccess.dir_exists_absolute(src):
		printerr("copy_scene: no folder %s" % src)
		return ERR_FILE_NOT_FOUND
	if DirAccess.dir_exists_absolute(dst):
		printerr("copy_scene: %s already exists - pick a new folder" % dst)
		return ERR_ALREADY_EXISTS
	var src_name := src.get_file()
	var dst_name := dst.get_file()
	if not FileAccess.file_exists(src.path_join(src_name + ".tscn")):
		printerr("copy_scene: %s has no %s.tscn" % [src, src_name])
		return ERR_FILE_NOT_FOUND

	for file in _files(src):
		var rel := file.substr(src.length() + 1)
		if rel.ends_with(".import") or rel.ends_with(".uid"):
			continue
		var out_rel := rel
		if rel == src_name + ".tscn":
			out_rel = dst_name + ".tscn"
		var out := dst.path_join(out_rel)
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		var err: Error
		if rel.get_extension() in ["tscn", "tres", "gd", "gdshader"]:
			err = _copy_text(file, out, src, dst, src_name, dst_name, rel == src_name + ".tscn")
		else:
			err = DirAccess.copy_absolute(file, out)
			# A binary resource carries its uid inside the file: give the copy its own.
			if err == OK and rel.get_extension() in ["res", "scn"]:
				err = ResourceSaver.set_uid(out, ResourceUID.create_id())
		if err != OK:
			printerr("copy_scene: cannot copy %s (error %d)" % [file, err])
			return err
	return OK


static func _copy_text(file: String, out: String, src: String, dst: String, src_name: String, dst_name: String, is_main: bool) -> Error:
	var text := FileAccess.get_file_as_string(file)
	var lines := text.split("\n")
	var uid_attr := RegEx.create_from_string(" uid=\"uid://[a-z0-9]+\"")
	for i in lines.size():
		var line := lines[i]
		var header := line.begins_with("[gd_scene") or line.begins_with("[gd_resource")
		var local := line.begins_with("[ext_resource") and line.contains("path=\"" + src + "/")
		if header or local:
			line = uid_attr.sub(line, "", true)
		if local:
			line = line.replace("path=\"" + src + "/" + src_name + ".tscn\"", "path=\"" + dst + "/" + dst_name + ".tscn\"")
			line = line.replace("path=\"" + src + "/", "path=\"" + dst + "/")
		lines[i] = line
	text = "\n".join(lines)
	if is_main:
		# The root node is the first [node] without a parent.
		var root := RegEx.create_from_string("\\[node name=\"[^\"]*\"((?:(?! parent=)[^\\]])*)\\]")
		var m := root.search(text)
		if m:
			text = text.substr(0, m.get_start()) + "[node name=\"" + dst_name + "\"" + m.get_string(1) + "]" + text.substr(m.get_end())
	# Scripts and shaders refer to their neighbours by path too (preload, #include).
	text = text.replace("\"" + src + "/", "\"" + dst + "/")
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	return OK


static func _files(dir: String) -> PackedStringArray:
	var result: PackedStringArray = []
	var d := DirAccess.open(dir)
	for f in d.get_files():
		result.append(dir.path_join(f))
	for sub in d.get_directories():
		result.append_array(_files(dir.path_join(sub)))
	return result
