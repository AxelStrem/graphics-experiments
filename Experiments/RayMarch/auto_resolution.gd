class_name AutoResolution
extends Node
## Keeps a least frame rate by drawing the 3D view of its viewport smaller, only while the GPU is too slow for it, and
## letting FSR 1 make the full size of that. Put one into a scene, or add it in code; when it leaves, the viewport is as it was.
##
## Down it goes when frames come late and the GPU's time is why, at once as far as is needed; up a step when the time to expect
## there has been well short for a while. The GPU's time alone does not do: with vsync and little to do a GPU lowers its clock,
## and looks slow while no frame is late. So once none has been for a while it also just tries a step up, and less often after each failure.
## Where the GPU's time cannot be read, as on Metal, late frames and trying are all it has.

## The parts of the size to choose from, each way. A new one means new buffers, so there are few.
const STEPS: PackedFloat64Array = [1.0, 0.77, 0.67, 0.5, 0.4, 0.33]
## The middle one of the GPU's last times counts, and the mean of the frames' without the slowest, so that a single slow
## one changes nothing. With vsync frames are on time or a whole one late, of which a middle one would tell nothing.
const COUNTED := 5
const FRAMES_COUNTED := 12
## The times read are some frames old: so many after a change are not of the new size yet.
const PASSED_OVER := 6
## How much longer than they should the frames take when they are late, how much of a frame's time the GPU then has to take
## for it to be the reason, and how much is to be expected at most to go up.
const LATE := 1.05
const TOO_LONG := 0.85
const SHORT := 0.8
## The part of the time that goes with the number of pixels. Measured close to living things, between 0.5 and 0.7.
const BY_PIXELS := 0.6
## Seconds that it has to look short before it goes up, seconds without a late frame before a try, and what these grow to.
const PATIENCE := 1.0
const TRY_AFTER := 4.0
const LONGEST_WAIT := 16.0
## A step up that lasts no longer than this has failed.
const FAILED_WITHIN := 2.0

## The frame rate to keep.
@export_range(20.0, 240.0) var target_fps := 60.0
## It goes no lower than this part of the size.
@export_range(0.33, 1.0) var lowest := 0.5
## Go by the frames' time even where the GPU's can be read, to see how it does without.
@export var ignore_gpu_time := false

## The scale it has chosen, and the time in ms that it went by last.
var scale := 1.0
var took_ms := 0.0
## Whether that was the GPU's time.
var by_gpu := false

var _step := 0
var _mode := Viewport.SCALING_3D_MODE_BILINEAR
var _own_scale := 1.0
## The viewports inside this one, such as those of RayMarchWrap: their time comes on top.
var _inner: Array[SubViewport] = []
## The last time of each that is drawn only when told to: the same again means that it was not.
var _last_of := {}
var _times: Array[float] = []
var _frames: Array[float] = []
var _pass_over := 0
var _last_tick := 0
var _short_for := 0.0
var _fine_for := 0.0
var _since_up := INF
## How many times longer it waits before going up.
var _caution := 1.0


func _enter_tree() -> void:
	var view := get_viewport()
	_mode = view.scaling_3d_mode
	_own_scale = view.scaling_3d_scale
	# Never switched off again: there is no telling who else reads it.
	RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	_step = 0
	_caution = 1.0
	_since_up = INF
	_last_tick = 0
	for node in view.find_children("*", "", true, false):
		_notice(node)
	get_tree().node_added.connect(_notice)
	_set_scale()


func _exit_tree() -> void:
	get_tree().node_added.disconnect(_notice)
	var view := get_viewport()
	view.scaling_3d_mode = _mode
	view.scaling_3d_scale = _own_scale
	for them: RayMarchImpostors in get_tree().get_nodes_in_group(RayMarchImpostors.GROUP):
		them.fixed_scale = 0.0
	_inner.clear()
	_last_of.clear()


func _notice(node: Node) -> void:
	if node is SubViewport and get_viewport().is_ancestor_of(node):
		RenderingServer.viewport_set_measure_render_time(node.get_viewport_rid(), true)
		_inner.append(node)
	elif node is RayMarchImpostors and node.get_viewport() == get_viewport():
		# Else each step would have many of them drawn anew, just when there is no time for it.
		node.fixed_scale = 1.0


func _process(_delta: float) -> void:
	# Not delta, which the engine smooths and cuts.
	var now := Time.get_ticks_usec()
	var frame := (now - _last_tick) * 1e-3
	var first := _last_tick == 0
	_last_tick = now
	if first:
		return
	_since_up += frame * 1e-3
	if _since_up > FAILED_WITHIN and _since_up < INF:
		_caution = 1.0
		_since_up = INF
	var gpu := _gpu_ms()
	if _pass_over > 0:
		_pass_over -= 1
		return
	by_gpu = gpu > 0.0
	_times.append(gpu)
	if _times.size() > COUNTED:
		_times.pop_front()
	_frames.append(frame)
	if _frames.size() > FRAMES_COUNTED:
		_frames.pop_front()
	if _frames.size() == FRAMES_COUNTED:
		_choose(frame * 1e-3)


func _choose(delta: float) -> void:
	var usual: float = (_frames.reduce(func(sum: float, ms: float) -> float: return sum + ms, 0.0) - _frames.max()) / (FRAMES_COUNTED - 1)
	took_ms = usual
	if by_gpu:
		var sorted := _times.duplicate()
		sorted.sort()
		took_ms = sorted[COUNTED / 2]
	var budget := _frame_budget()
	if usual > budget * LATE:
		_short_for = 0.0
		_fine_for = 0.0
		# Something else is slow, which fewer pixels would not mend.
		if by_gpu and took_ms < budget * TOO_LONG:
			return
		var to := _step + 1
		# A late frame under vsync does not tell by how much, so only the GPU's time can be reckoned with.
		while by_gpu and _allows(to + 1) and _expected(to) > budget * TOO_LONG:
			to += 1
		if _allows(to):
			if _since_up < INF:
				_caution = minf(_caution * 2.0, LONGEST_WAIT)
			_since_up = INF
			_step = to
			_set_scale()
		return
	if _step == 0:
		return
	_fine_for += delta
	_short_for = _short_for + delta if _expected(_step - 1) < budget * SHORT else 0.0
	if _short_for >= minf(PATIENCE * _caution, LONGEST_WAIT) or _fine_for >= minf(TRY_AFTER * _caution, LONGEST_WAIT):
		_step -= 1
		_since_up = 0.0
		_set_scale()


func _allows(step: int) -> bool:
	return step < STEPS.size() and STEPS[step] >= lowest - 0.001


## What a frame would take at another step.
func _expected(step: int) -> float:
	return took_ms * (1.0 - BY_PIXELS + BY_PIXELS * pow(STEPS[step] / STEPS[_step], 2.0))


## How long a frame lasts that is not late: longer than asked for, where the screen or the project allows no more frames.
func _frame_budget() -> float:
	var fps := target_fps
	if Engine.max_fps > 0:
		fps = minf(fps, Engine.max_fps)
	if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		var rate := DisplayServer.screen_get_refresh_rate()
		if rate > 0.0:
			fps = minf(fps, rate)
	return 1000.0 / fps


func _set_scale() -> void:
	scale = STEPS[_step]
	get_viewport().scaling_3d_scale = scale
	_times.clear()
	_frames.clear()
	_pass_over = PASSED_OVER
	_short_for = 0.0
	_fine_for = 0.0


## The GPU's time for the viewport and those inside it, or 0 if it cannot be read.
func _gpu_ms() -> float:
	if ignore_gpu_time:
		return 0.0
	var ms := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	if ms <= 0.0:
		return 0.0
	for i in range(_inner.size() - 1, -1, -1):
		# Freed, or on its way out.
		if not is_instance_valid(_inner[i]) or not _inner[i].is_inside_tree():
			_inner.remove_at(i)
			continue
		var inner := _inner[i]
		if inner.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			continue
		var its := RenderingServer.viewport_get_measured_render_time_gpu(inner.get_viewport_rid())
		if inner.render_target_update_mode == SubViewport.UPDATE_ONCE:
			var before: float = _last_of.get(inner.get_instance_id(), 0.0)
			_last_of[inner.get_instance_id()] = its
			if its == before:
				continue
		ms += its
	return ms
