extends SceneTree
## Turns or moves a camera and measures how far the effects that follow it are from the scene they are
## laid over, with `follow_turns` off, on scroll and on bend, or with `follow_moves` off and on, all in the
## same frames.
##
##   godot --path . --fixed-fps 60 -s res://Experiments/Medium/tools/turn_test.gd -- [options]
##
##   --scene <name>     a baseline scene (default RuinsVista)
##   --only <A,B>       effects by folder name (default: every screen medium, and the crawl)
##   --part <i>/<n>     only every n-th of the effects, from the i-th: for several runs at once
##   --rate <a,b>       degrees a second, at 60 frames a second (default 90)
##   --axis <yaw|pitch> (default yaw); pitch goes up 20 degrees and down again
##   --frames <n>       frames turned (default 60); the last half is measured, every sixth frame
##   --back             turns half the frames one way and half back
##   --walk <m>         walks so many metres a second as well, backwards below 0
##   --strafe <m>       goes sideways, to the right above 0
##   --rise <m>         goes up
##   --moves            compares nothing followed, bend alone, and bend with `follow_moves`. Then
##                      --rate is 0 unless it is given
##   --set <n=v,...>    settings for the effects
##   --upscale <kind> --scale <x>   as for the capture tool
##   --still            does not turn, and measures the last half just the same
##   --shots <folder>   keeps the last frame of each; with --clip every frame, in folders
##
## The figures are the mean difference from the plain scene in grey levels of 255, for the middle third of
## the width and for the outer two.

const Registry := preload("res://Menu/menu_registry.gd")
const ViewScaling := preload("res://Tools/view_scaling.gd")
const SIZE := Vector2i(960, 540)
const TURNS: Array[Dictionary] = [{name = "off", turns = 0}, {name = "scroll", turns = 1}, {name = "bend", turns = 2}]
const MOVES: Array[Dictionary] = [{name = "off", turns = 0, moves = false}, {name = "bend", turns = 2, moves = false},
		{name = "moves", turns = 2, moves = true}]
const SETTLE := 90

var _views: Array[SubViewport] = []
var _cameras: Array[Camera3D] = []
var _start: Transform3D
var _args: PackedStringArray
var _modes := TURNS


func _initialize() -> void:
	_run.call_deferred()


func _option(name: String, default: String) -> String:
	var at := _args.find("--" + name)
	return _args[at + 1] if at >= 0 and at + 1 < _args.size() else default


func _run() -> void:
	_args = OS.get_cmdline_user_args()
	if "--moves" in _args:
		_modes = MOVES
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var scene_name := _option("scene", "RuinsVista")
	var world: World3D
	for i in _modes.size() + 1:
		var view := SubViewport.new()
		view.size = SIZE
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		view.msaa_3d = ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0)
		if world == null:
			view.own_world_3d = true
		else:
			view.world_3d = world
		if "--upscale" in _args:
			ViewScaling.apply(view, _option("upscale", "off"), float(_option("scale", "1.0")))
		get_root().add_child(view)
		if world == null:
			world = view.find_world_3d()
			view.add_child((load("res://Scenes/Baseline/%s/%s.tscn" % [scene_name, scene_name]) as PackedScene).instantiate())
		var camera := Camera3D.new()
		view.add_child(camera)
		_views.append(view)
		_cameras.append(camera)
	var shot: Camera3D = _views[0].find_children("Shot_*", "Camera3D", true, false)[0]
	_start = shot.global_transform
	for camera in _cameras:
		camera.fov = shot.fov
		camera.far = shot.far
		camera.near = shot.near
		camera.make_current()

	var only := _option("only", "")
	var part := _option("part", "0/1").split("/")
	var number := -1
	for effect: Dictionary in Registry.effects():
		var id: String = effect.id
		if not id in only.split(",") and not (only == "" and (id.begins_with("Medium") or id.begins_with("PixelSortCrawl"))):
			continue
		number += 1
		if number % int(part[1]) != int(part[0]):
			continue
		for rate in _option("rate", "0" if "--moves" in _args else "90").split(","):
			await _measure(id, float(rate))
	quit()


func _measure(id: String, rate: float) -> void:
	for i in _modes.size():
		var effect := Registry.make_effect(id, PackedStringArray())
		for pair in _option("set", "").split(",", false):
			effect.set(pair.get_slice("=", 0), str_to_var(pair.get_slice("=", 1)))
		effect.set("follow_turns", _modes[i].turns)
		if _modes[i].has("moves"):
			effect.set("follow_moves", _modes[i].moves)
		var compositor := Compositor.new()
		compositor.compositor_effects = [effect]
		_cameras[i + 1].compositor = compositor
	var frames := int(_option("frames", "60"))
	var sums := PackedFloat64Array()
	sums.resize(_modes.size() * 2)
	var counted := 0
	var shots := _option("shots", "")
	var clip := "--clip" in _args
	for frame in SETTLE + frames:
		var step := maxi(frame - SETTLE + 1, 0)
		_place(step, frames, rate)
		await process_frame
		if step == 0 or not (clip or (step > frames / 2 and step % 6 == 0) or step == frames):
			continue
		await RenderingServer.frame_post_draw
		var images: Array[Image] = []
		for view in _views:
			var image := view.get_texture().get_image()
			image.convert(Image.FORMAT_RGB8)
			images.append(image)
		if step > frames / 2 and step % 6 == 0:
			counted += 1
			for i in _modes.size():
				var differs := _difference(images[0], images[i + 1])
				sums[i * 2] += differs.x
				sums[i * 2 + 1] += differs.y
		if shots != "" and (clip or step == frames):
			for i in images.size():
				var folder := shots.path_join("%s_%d_%s" % [id, int(rate), "plain" if i == 0 else _modes[i - 1].name])
				if clip:
					DirAccess.make_dir_recursive_absolute(folder)
					images[i].save_png(folder.path_join("%04d.png" % step))
				else:
					DirAccess.make_dir_recursive_absolute(shots)
					images[i].save_png(folder + ".png")
	var line := "turn_test: %s %d deg/s, middle/edges:" % [id, int(rate)]
	for i in _modes.size():
		line += "  %s %.1f/%.1f" % [_modes[i].name, sums[i * 2] / counted, sums[i * 2 + 1] / counted]
	print(line)


func _place(step: int, frames: int, rate: float) -> void:
	var gone := float(step)
	if "--back" in _args:
		gone = minf(step, frames - step)
	if "--still" in _args:
		gone = 0.0
	var angle := deg_to_rad(rate) * gone / 60.0
	var place := _start
	if _option("axis", "yaw") == "pitch":
		place.basis = _start.basis * Basis(Vector3.RIGHT, pingpong(angle, deg_to_rad(20.0)))
	else:
		place.basis = Basis(Vector3.UP, -angle) * _start.basis
	place.origin += (_start.basis.x * float(_option("strafe", "0")) + _start.basis.y * float(_option("rise", "0"))
			- _start.basis.z * float(_option("walk", "0"))) * gone / 60.0
	for camera in _cameras:
		camera.global_transform = place


func _difference(a: Image, b: Image) -> Vector2:
	var one := a.get_data()
	var other := b.get_data()
	var middle := 0
	var edges := 0
	var in_middle := 0
	var at_edges := 0
	# A prime step, so that the places compared lie all over the picture.
	for pixel in range(0, SIZE.x * SIZE.y, 7):
		var at := pixel * 3
		var differs := absi(one[at] - other[at]) + absi(one[at + 1] - other[at + 1]) + absi(one[at + 2] - other[at + 2])
		if (pixel % SIZE.x) * 3 / SIZE.x == 1:
			middle += differs
			in_middle += 1
		else:
			edges += differs
			at_edges += 1
	return Vector2(middle / 3.0 / in_middle, edges / 3.0 / at_edges)
