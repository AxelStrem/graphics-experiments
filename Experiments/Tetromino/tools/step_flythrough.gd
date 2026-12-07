extends "res://Tools/capture/capture.gd"
## Steps each scene's benchmark flythrough one camera step a frame, as capture.gd's --video
## does, so that two runs render the same frames whatever their frame rate, and the work a
## dynamic tiling does per frame is the same. Unlike --video, it reads no frame back unless
## asked: a readback every frame stops the GPU timestamps an effect captures from reaching
## it, and TetrominoFixedEffect's pass times (TETROMINO_PASS_TIMES) come from those.
##
##   godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes <dir> --out <dir> --video --no-stills [--only A] [--seconds 10] [--fps 30] [--save-every <n>]
##
## The options are capture.gd's; --video is what selects the flythrough. --save-every <n>
## writes every n-th frame of it as <out>/<Scene>/frame_<i>.png (no clip), for comparing
## two runs frame by frame; the frames between are not read back.

var _save_every := 0


func _parse_args(args: PackedStringArray) -> void:
	var rest := PackedStringArray()
	var i := 0
	while i < args.size():
		if args[i] == "--save-every" and i + 1 < args.size():
			_save_every = int(args[i + 1])
			i += 2
			continue
		rest.append(args[i])
		i += 1
	super(rest)


func _record_video(root: Node, scene_name: String, out_dir: String) -> void:
	var found := _find_bench_path(root, scene_name, "not stepped")
	if found.is_empty():
		return
	var cam: Camera3D = found.camera
	var place: Callable = found.place
	var seconds := _seconds if _seconds > 0.0 else float(found.seconds)
	var frames := maxi(2, int(round(seconds * _fps)))
	DirAccess.make_dir_recursive_absolute(out_dir)

	cam.make_current()
	place.call(0.0)
	for i in _settle:
		await RenderingServer.frame_post_draw
	for i in frames:
		place.call(float(i) / (frames - 1))
		await RenderingServer.frame_post_draw
		if _save_every > 0 and i % _save_every == 0:
			var file := out_dir.path_join("frame_%05d.png" % i)
			if _viewport.get_texture().get_image().save_png(file) != OK:
				_fail("cannot write %s" % file)
				return
	print("step_flythrough:   %s, %d frames" % [scene_name, frames])
