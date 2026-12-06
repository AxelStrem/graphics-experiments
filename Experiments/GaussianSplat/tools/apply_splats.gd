extends SceneTree
## Copies a baseline scene and draws its meshes as the splat clouds mesh_to_splats.gd made.
##
##   godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- [--data <dir>] [--out <root>] [--mesh-shadows] [--force]
##
## --data is the folder mesh_to_splats.gd wrote (default
## res://Experiments/GaussianSplat/data/meshes/PropShowcase); its manifest.json names the
## scene and, per .ply, the MeshInstance3Ds it stands in for. The scene's folder is copied
## with Tools/copy_scene.gd into <root>/<Name>/ (default
## res://Scenes/Experiments/GaussianSplat). In the copy, each of those meshes is hidden and
## a GaussianSplat named <mesh node>_Splats, reading the .ply, is added beside it with the
## same transform, so the cloud (in the mesh's object space) lands where the mesh was.
## GDGS's compositor effect is added to the WorldEnvironment. Meshes the manifest does not
## name (the ground, the sky) stay meshes. --force replaces a copy that exists.
##
## --mesh-shadows keeps each replaced mesh as a shadow caster only
## (SHADOW_CASTING_SETTING_SHADOWS_ONLY) instead of hiding it: it is drawn into the sun's
## shadow maps but not into the main pass, so it casts the props' shadows onto the ground
## while the splats draw the colour, and it writes no depth the splats could be hidden by.
##
## The copy then captures like the baseline:
##   godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/GaussianSplat --out res://Screenshots/gaussian_splat --bench

const CopyScene := preload("res://Tools/copy_scene.gd")
const DEFAULT_DATA := "res://Experiments/GaussianSplat/data/meshes/PropShowcase"
const DEFAULT_OUT := "res://Scenes/Experiments/GaussianSplat"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var data := DEFAULT_DATA
	var out := DEFAULT_OUT
	var force := false
	var mesh_shadows := false
	var i := 0
	while i < args.size():
		match args[i]:
			"--data":
				data = args[i + 1].trim_suffix("/"); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			"--force":
				force = true
			"--mesh-shadows":
				mesh_shadows = true
			_:
				printerr("usage: godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- [--data <dir>] [--out <root>] [--mesh-shadows] [--force]")
				quit(2)
				return
		i += 1
	quit(0 if _apply(data, out, force, mesh_shadows) == OK else 1)


func _apply(data: String, out_root: String, force: bool, mesh_shadows: bool) -> Error:
	var text := FileAccess.get_file_as_string(data.path_join("manifest.json"))
	var manifest = JSON.parse_string(text) if text != "" else null
	if not manifest is Dictionary:
		printerr("apply_splats: no manifest.json in %s - run mesh_to_splats.gd first" % data)
		return ERR_FILE_NOT_FOUND
	var src_scene: String = manifest["scene"]
	var src := src_scene.get_base_dir()
	var scene_name := src.get_file()
	var dst := out_root.path_join(scene_name)
	if DirAccess.dir_exists_absolute(dst):
		if not force:
			printerr("apply_splats: %s exists; --force replaces it" % dst)
			return ERR_ALREADY_EXISTS
		_remove_tree(ProjectSettings.globalize_path(dst))
	var err := CopyScene.copy_folder(src, dst)
	if err != OK:
		return err
	var scene_path := dst.path_join(scene_name + ".tscn")
	var packed := ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		printerr("apply_splats: cannot load %s" % scene_path)
		return ERR_CANT_OPEN
	var root := packed.instantiate()

	var envs := root.find_children("*", "WorldEnvironment", true, false)
	if envs.size() != 1:
		printerr("apply_splats: %s has %d WorldEnvironments, expected 1" % [scene_path, envs.size()])
		root.free()
		return ERR_INVALID_DATA
	var env := envs[0] as WorldEnvironment
	if env.compositor != null:
		# Keep the scene's own effects, on a compositor of the copy's own.
		env.compositor = env.compositor.duplicate()
	GaussianSplat.add_effect(env)

	var placed := 0
	var missing := 0
	for entry in manifest["entries"]:
		for path in entry["nodes"]:
			var mi := root.get_node_or_null(NodePath(path)) as MeshInstance3D
			if mi == null:
				printerr("apply_splats: %s has no mesh node %s" % [scene_name, path])
				missing += 1
				continue
			var splat := GaussianSplat.new()
			splat.name = String(mi.name) + "_Splats"
			splat.source_path = entry["file"]
			# A sibling with the mesh's own local transform stands where the mesh does.
			splat.transform = mi.transform
			mi.get_parent().add_child(splat)
			splat.owner = root
			if mesh_shadows:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			else:
				mi.visible = false
			# A property changed on a node inside an instanced scene is only saved when
			# every instance it sits in is marked editable ("Editable Children").
			var up := mi.get_parent()
			while up != null and up != root:
				if up.scene_file_path != "":
					root.set_editable_instance(up, true)
				up = up.get_parent()
			placed += 1

	var out := PackedScene.new()
	err = out.pack(root)
	root.free()
	if err == OK:
		err = ResourceSaver.save(out, scene_path)
	if err != OK:
		printerr("apply_splats: cannot save %s (error %d)" % [scene_path, err])
		return err
	print("apply_splats: %s -> %s, %d splat nodes, %d splats in all%s" % [src, dst, placed, int(manifest.get("total_splats", 0)), ", meshes cast shadows" if mesh_shadows else ""])
	return ERR_DOES_NOT_EXIST if missing > 0 else OK


func _remove_tree(abs_dir: String) -> void:
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	for d in DirAccess.get_directories_at(abs_dir):
		_remove_tree(abs_dir.path_join(d))
	DirAccess.remove_absolute(abs_dir)
