extends Node
## Compares granules with marching, in a scene that has each thing twice in the same place: under each node of the group
## `granule_station` one FractalObject named Marched and one named Granules. A line down the screen divides them, the marched
## one on its left. Neither draws the other's side, and only one casts the shadow.
##
## G goes through divided, all marched and all granules; Q and E move the line; B times both, undivided, from where the
## camera is. One that is no living form has the tiles of the trial instead, from the file in its metadata `patch`.
##
## It compares any two like that: another scene has a form without a relief on its skin and with one, and says so in `ways`.

const Walls := preload("res://Experiments/RayMarch/granule_walls.gd")
const GROUP := &"granule_station"
enum Mode { DIVIDED, MARCHED, GRANULES }
## Of a timing: how often both take turns, and how many frames each time, after those whose times are still the other's.
const ROUNDS := 5
const COUNTED := 9
const PASSED_OVER := 8

@export var mode := Mode.DIVIDED:
	set(value):
		mode = value
		if is_node_ready():
			_show()
## What the left and the right are called.
@export var ways: PackedStringArray = ["marched", "granules"]
## Where the line is, as a part of the screen's width.
@export_range(0.0, 1.0) var line := 0.5:
	set(value):
		line = clampf(value, 0.02, 0.98)
		if is_node_ready():
			_show()

var _marched: Array[FractalObject] = []
var _granules: Array[FractalObject] = []
var _halves := {}
var _rule: ColorRect
var _label: Label
var _result := ""
## Where it was timed.
var _timed_at := Vector3.ZERO
var _timing := false


func _ready() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_rule = ColorRect.new()
	_rule.color = Color(1, 1, 1, 0.7)
	_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_rule)
	_label = Label.new()
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	layer.add_child(_label)
	# The tree is not told of a scene's groups before all of it is there.
	for station in get_tree().get_nodes_in_group(GROUP):
		if not get_parent().is_ancestor_of(station):
			continue
		for right: bool in [false, true]:
			var object := station.get_node("Granules" if right else "Marched") as FractalObject
			(_granules if right else _marched).append(object)
			if not right and object.preset is RayMarchLifePreset and (station.get_node("Granules") as FractalObject).granules:
				# Plain marching is what granules are compared with, as in README.md.
				object.preset = object.preset.duplicate()
				(object.preset as RayMarchLifePreset).first_pass = false
				object.build()
			object.built.connect(_dress.bind(object, right))
			_dress(object, right)
	_show()


## Gives the thing the shaders that draw one side only. Again each time it gets others: when its materials are made anew, and
## when its granule is there.
func _dress(object: FractalObject, right: bool) -> void:
	var granule := object.get_granule()
	if granule != null and not granule.shown.is_connected(_dress):
		granule.shown.connect(_dress.bind(object, right))
	var mat := object.get_carved_material()
	if right and object.has_meta("patch") and mat != null:
		var patch := object.get_meta("patch") as Resource
		mat.shader = _tiles(object.preset.family)
		for key in patch.get_meta_list():
			mat.set_shader_parameter(key, patch.get_meta(key))
	while mat != null:
		mat.shader = _half(mat.shader, right)
		mat.set_shader_parameter("split_at", line)
		mat = mat.next_pass as ShaderMaterial


func _half(shader: Shader, right: bool) -> Shader:
	# One that is a half already.
	if shader in _halves.values():
		return shader
	var key := [shader, right]
	if not _halves.has(key):
		_halves[key] = Walls.one_side(shader, right)
	return _halves[key]


func _tiles(family: int) -> Shader:
	var key := "tiles %d" % family
	if not _halves.has(key):
		_halves[key] = Walls.one_side(Walls.wall_shader(RayMarchPreset.Family.keys()[family], "tiles", false), true)
	return _halves[key]


func _show() -> void:
	var at: float = [line, 2.0, -1.0][mode]
	for object in _marched:
		object.visible = mode != Mode.GRANULES
		object.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if mode == Mode.MARCHED else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for object in _granules:
		object.visible = mode != Mode.MARCHED
	for object: FractalObject in _marched + _granules:
		var mat := object.get_carved_material()
		while mat != null:
			mat.set_shader_parameter("split_at", at)
			mat = mat.next_pass as ShaderMaterial
	_rule.visible = mode == Mode.DIVIDED


func _process(delta: float) -> void:
	var on := get_viewport().get_visible_rect().size
	if not _timing and get_viewport().gui_get_focus_owner() == null:
		var way := float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q))
		if way != 0.0 and mode == Mode.DIVIDED:
			line += 0.4 * way * delta
	_rule.position = Vector2(roundf(line * on.x) - 1.0, 0.0)
	_rule.size = Vector2(2.0, on.y)
	var text := "%s   G: next   Q, E: move the line   B: time both" % ["divided: %s | %s" % [ways[0], ways[1]] if mode == Mode.DIVIDED else "all " + ways[mode - 1]]
	if _granules.any(func(o: FractalObject) -> bool: return o.has_meta("patch") and _is_near(o)):
		text += "\nThis wall's tiles are made for a distance of 0.4 m; nearer they are blurred, farther they look too even."
	var camera := get_viewport().get_camera_3d()
	if camera != null and not _timing and camera.global_position.distance_to(_timed_at) > 0.05:
		_result = ""
	if _timing:
		text = "timing: do not move"
	elif _result != "":
		text += "\n" + _result
	_label.text = text
	_label.position = Vector2(12.0, on.y - _label.get_minimum_size().y - 10.0)


func _is_near(object: FractalObject) -> bool:
	var camera := get_viewport().get_camera_3d()
	return camera != null and (object.global_transform * object.get_aabb()).grow(1.5).has_point(camera.global_position)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or _timing:
		return
	if key.keycode == KEY_G:
		mode = (mode + 1) % Mode.size() as Mode
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_B:
		get_viewport().set_input_as_handled()
		time_both()


## GPU ms of each way alone, in turns: [left, right], or the time from frame to frame where the GPU's cannot be read.
func time_both() -> PackedFloat64Array:
	_timing = true
	var before := mode
	var vsync := DisplayServer.window_get_vsync_mode()
	var most := Engine.max_fps
	# With frames to wait for, a GPU slows its clock, and would look slower in the cheaper way.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var views: Array[Viewport] = [get_viewport()]
	for object: FractalObject in _marched + _granules:
		# What is drawn for it before the picture: its granule, its first pass, its wrap.
		for child in object.get_children(true):
			if child is SubViewport:
				views.append(child)
	for view in views:
		RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	var gpu: Array[Array] = [[], []]
	var frames: Array[Array] = [[], []]
	# The first round is for the shaders to be made ready.
	for round in ROUNDS + 1:
		for way in 2:
			mode = Mode.MARCHED if way == 0 else Mode.GRANULES
			for f in PASSED_OVER:
				await RenderingServer.frame_post_draw
			var last := Time.get_ticks_usec()
			for f in COUNTED:
				await RenderingServer.frame_post_draw
				var now := Time.get_ticks_usec()
				if round > 0:
					frames[way].append((now - last) * 1e-3)
					gpu[way].append(_gpu_ms(views))
				last = now
	DisplayServer.window_set_vsync_mode(vsync)
	Engine.max_fps = most
	mode = before
	_timing = false
	var camera := get_viewport().get_camera_3d()
	_timed_at = camera.global_position if camera != null else Vector3.ZERO
	var read := _median(gpu[0]) > 0.0
	var ms := PackedFloat64Array([_median(gpu[0] if read else frames[0]), _median(gpu[1] if read else frames[1])])
	_result = "%s: %s %.2f ms, %s %.2f ms, %d%% of it" % ["GPU" if read else "a frame", ways[0], ms[0], ways[1], ms[1], roundi(100.0 * ms[1] / maxf(ms[0], 1e-3))]
	print("granule_compare: ", _result)
	return ms


func _gpu_ms(views: Array[Viewport]) -> float:
	var sum := 0.0
	for view in views:
		# One that is not drawn now has its last time still.
		if view is SubViewport and view != get_viewport() and view.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			continue
		sum += RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid())
	return sum


func _median(values: Array) -> float:
	values.sort()
	return values[values.size() / 2]
