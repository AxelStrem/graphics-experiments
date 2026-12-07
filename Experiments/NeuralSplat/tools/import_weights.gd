extends SceneTree
## Saves each mesh's splat networks as a Godot resource: for every folder under the
## weights root holding a trained tree.json and weights.bin, writes weights.res beside
## them, an ImageTexture (FORMAT_RGBAF) that NeuralSplat loads, so scenes reference a
## resource and do not need train_splats.py's raw output to be read at load. Where
## tree.json names an occupancy texture (tools/build_occupancy.py), it saves occupancy.png
## as occupancy.res too, and where it names early-out networks (train/train_earlyout.py),
## early.bin as early.res.
##
##   godot --headless --path . -s res://Experiments/NeuralSplat/tools/import_weights.gd [-- <weights root>] [--only a,b]
##
## Run it again after training a mesh again, or building its occupancy: NeuralSplat falls back to weights.bin, with
## a warning, only when weights.res has the wrong number of rows.

const NeuralSplatScript := preload("res://Experiments/NeuralSplat/neural_splat.gd")


func _initialize() -> void:
	var root := NeuralSplatScript.WEIGHTS_ROOT
	var only: PackedStringArray = []
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		if args[i] == "--only" and i + 1 < args.size():
			only = args[i + 1].split(",", false)
			i += 1
		else:
			root = args[i]
		i += 1

	var errors := 0
	var done := 0
	for name in DirAccess.get_directories_at(root):
		if not only.is_empty() and not only.has(name):
			continue
		var dir := root.path_join(name)
		if not FileAccess.file_exists(dir.path_join("tree.json")):
			continue
		var tree := NeuralSplatScript.load_tree(dir)
		var tex: ImageTexture = NeuralSplatScript.texture_from_bin(dir, tree) if not tree.is_empty() else null
		if tex == null:
			errors += 1
			continue
		var err := ResourceSaver.save(tex, dir.path_join("weights.res"), ResourceSaver.FLAG_COMPRESS)
		if err != OK:
			printerr("import_weights: cannot save %s/weights.res (error %d)" % [name, err])
			errors += 1
			continue
		if tree.has("occupancy"):
			var occ := NeuralSplatScript.occupancy_from_png(dir, tree)
			if occ == null or ResourceSaver.save(occ, dir.path_join("occupancy.res"), ResourceSaver.FLAG_COMPRESS) != OK:
				printerr("import_weights: cannot save %s/occupancy.res" % name)
				errors += 1
				continue
		if tree.has("early"):
			var early := NeuralSplatScript.early_from_bin(dir, tree)
			if early == null or ResourceSaver.save(early, dir.path_join("early.res"), ResourceSaver.FLAG_COMPRESS) != OK:
				printerr("import_weights: cannot save %s/early.res" % name)
				errors += 1
				continue
		done += 1
		print("  %s: %d nodes, %d x %d texels" % [name, tree.nodes.size(), tex.get_width(), tex.get_height()])
	print("import_weights: %d saved, %d errors" % [done, errors])
	quit(1 if errors > 0 else 0)
