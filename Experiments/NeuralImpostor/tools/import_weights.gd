extends SceneTree
## Saves each trained network's weights as a Godot resource: for every folder under the
## weights root holding net.json and weights.bin, writes weights.res beside them, an
## ImageTexture (FORMAT_RGBAF) that NeuralImpostor loads, so scenes reference a resource
## and do not need train.py's raw output to be read at load. Where net.json names an
## occupancy texture (tools/build_occupancy.py), it saves occupancy.png as occupancy.res too.
##
##   godot --headless --path . -s res://Experiments/NeuralImpostor/tools/import_weights.gd [-- <weights root>] [--only a,b]
##
## Run it again after training a mesh again, or building its occupancy.

const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")


func _initialize() -> void:
	var root := NeuralImpostorScript.WEIGHTS_ROOT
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
		if not FileAccess.file_exists(dir.path_join("net.json")):
			continue
		var net := NeuralImpostorScript.load_net(dir)
		var tex: ImageTexture = NeuralImpostorScript.texture_from_bin(dir, net) if not net.is_empty() else null
		if tex == null:
			errors += 1
			continue
		var err := ResourceSaver.save(tex, dir.path_join("weights.res"), ResourceSaver.FLAG_COMPRESS)
		if err != OK:
			printerr("import_weights: cannot save %s/weights.res (error %d)" % [name, err])
			errors += 1
			continue
		if net.has("occupancy"):
			var occ := NeuralImpostorScript.occupancy_from_png(dir, net)
			if occ == null or ResourceSaver.save(occ, dir.path_join("occupancy.res"), ResourceSaver.FLAG_COMPRESS) != OK:
				printerr("import_weights: cannot save %s/occupancy.res" % name)
				errors += 1
				continue
		done += 1
		print("  %s: %d x %d texels" % [name, tex.get_width(), tex.get_height()])
	print("import_weights: %d saved, %d errors" % [done, errors])
	quit(1 if errors > 0 else 0)
