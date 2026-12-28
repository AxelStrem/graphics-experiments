@tool
class_name LinesEffect
extends PostFXEffect
## The screen cut by straight lines that cross it from edge to edge, each polygon of the
## cut filled with one colour or a 1D gradient. The lines are fitted to the frame by
## gradient descent, as the Voronoi partition's sites are (VoronoiEffect): each moves and
## turns so that the fills of the regions either side of it match the picture, and settles
## on colour and depth edges. New lines are born where a Hough transform of the error left
## finds a straight edge no line follows, and the least useful lines retire, a change at a
## time. A line is born and dies either by crossfading (its regions blended with the
## region it splits) or by growing (a crack running from its seed until it spans the
## frame, and closing again). All on the GPU, with no readback. Each frame:
##   1. partition_prep.glsl: the frame's colour and edge strength on a coarse fit grid;
##   2. lines_pack.glsl: the live lines packed into a list, and the frame's header;
##   3. lines_insert.glsl: each fit sample's region signature, and its slot in the table;
##   4. lines_stats.glsl: each region's statistics;
##   5. lines_solve.glsl: each region's fill, blended with its last;
##   6. lines_grad.glsl: the energy's gradient for each line, and its removal cost;
##   7. lines_hough.glsl: the Hough transform of the error left;
##   8. lines_update.glsl, lines_spawn.glsl: a step of each line, fades, births, retirements;
##   9. lines.glsl draws every pixel from its region's fill.
## See "Line partition" in the README.
##
## PARTITION_PASS_TIMES=<file> writes each pass's GPU time a frame, from timestamps, and
## PARTITION_SET="name=value,..." overrides parameters, both for measuring.

enum Birth { CROSSFADE, GROW }
enum FillMode { FLAT, GRADIENT }
enum View { NONE, PASS_THROUGH, REGIONS, LINES, HOUGH, EDGES, RESIDUAL }

const FillStyle := preload("res://Experiments/Partition/partition_fill_style.gd")
const DIR := "res://Experiments/Partition/lines/"
const PREP_SHADER := "res://Experiments/Partition/partition_prep.glsl"
const LINE_BYTES := 80
const PACKED_BYTES := 64
const FILL_BYTES := 64
const LSTRIDE := 16
const HOUGH_T := 180
const HOUGH_R := 256
const MAXL := 288
const NONE := 0xffffffff
const CTL_DIED_SLOT := 9
const CTL_WARM := 7
const WARM_FRAMES := 600
const PASSES := ["prep", "pack", "insert", "stats", "solve", "grad", "hough", "update", "draw", "end"]

@export_group("Lines")
## How many lines to keep. They are born and retired around this count.
@export_range(4, 256, 1) var lines := 32
## How a line is born and dies: CROSSFADE blends its regions in and out by its alpha; GROW
## runs it across the frame from a seed like a crack, and closes it again towards its middle.
@export var birth := Birth.GROW
## Rows of the fit grid the regions are fitted to, whatever the resolution.
@export_range(90, 540, 1) var fit_rows := 270

@export_group("Fill")
## FLAT fills a region with its mean colour; GRADIENT with the best 1D gradient across it.
@export var fill_mode := FillMode.GRADIENT
## Scales the gradient's slope: 1 is the least-squares fit, 0 flat.
@export_range(0.0, 1.5, 0.01) var gradient_strength := 1.0
## Share of the last frame's fill kept, so colours drift rather than flicker.
@export_range(0.0, 0.98, 0.01) var fill_smoothing := 0.8
@export_range(0.0, 2.0, 0.01) var saturation := 1.0

@export_group("Motion")
## Turn off to freeze the lines where they are.
@export var adapt := true
## The most a line moves a frame, in pixels of a 1080-high frame, at its middle and at its
## ends when it turns.
@export_range(0.0, 10.0, 0.05) var speed := 3.0
## Share of the gradient's running mean kept a frame (momentum).
@export_range(0.0, 0.99, 0.01) var momentum := 0.85
## Share of the gradient's running mean square kept a frame.
@export_range(0.0, 0.999, 0.001) var scale_smoothing := 0.95
## Gradients below this (error x height units) are not scaled up to full speed.
@export_range(0.0, 0.1, 0.0001) var grad_floor := 0.002
## Pull of lines towards edges (depth, normals, colour), against the colour fit.
@export_range(0.0, 1.0, 0.001) var edge_weight := 0.002
## Half-width of the band round each line that its gradient is taken over, in fit samples.
@export_range(1.0, 8.0, 0.5) var band := 3.0

@export_group("Births and deaths")
## Frames between changes (a birth or a retirement); with CROSSFADE also no change while
## a line is fading.
@export_range(1, 600, 1) var change_interval := 15
## Frames a crossfade takes.
@export_range(1, 240, 1) var fade_frames := 20
## How fast a growing line extends, and a dying one retracts, at each end: pixels of a
## 1080-high frame a frame.
@export_range(0.5, 100.0, 0.5) var grow_px := 30.0
## Length over which a growing line's ends fade into the region it is cutting, in pixels of
## a 1080-high frame.
@export_range(0.0, 200.0, 1.0) var grow_soft_px := 24.0
## A new line replaces the least useful one at the target count when its peak's error is
## this many times the other's removal cost.
@export_range(1.0, 20.0, 0.1) var swap_ratio := 2.0
## The least error (per unit width, along the line) a Hough peak must stand for to be
## given a line.
@export_range(0.0, 0.1, 0.00001) var spawn_min := 0.0003
## Frames a new line is left alone before it may be retired.
@export_range(0, 600, 1) var min_age := 45
## Lines born a frame while the effect warms up, whole and at once, until the count is met.
@export_range(1, 8, 1) var warm_births := 4
## Start again, with no lines, when the camera cuts: turns more than cut_degrees or moves
## more than cut_metres in a frame. One change at a time would take minutes to refit lines
## that are all in the wrong place.
@export var reset_on_cut := true
@export_range(1.0, 180.0, 1.0) var cut_degrees := 20.0
@export_range(0.1, 100.0, 0.1) var cut_metres := 4.0

@export_group("Hough")
## The colour gradient between neighbouring fit samples (fitting space) that gives a
## sample its full vote.
@export_range(0.001, 0.5, 0.001) var hough_gradient := 0.03
## Theta bins either side of a sample's edge direction it votes in.
@export_range(0, 10, 1) var hough_spread := 3
## A peak this close to a live line, in degrees and in pixels of a 1080-high frame, is not
## given a line.
@export_range(0.5, 30.0, 0.5) var separation_degrees := 4.0
@export_range(1.0, 100.0, 1.0) var separation_px := 12.0

@export_group("Edges")
## Relative break of the depth plane between neighbouring fit samples that makes an edge.
@export_range(0.005, 1.0, 0.005) var depth_edge := 0.06
## 1 - cos of the angle between normals that makes an edge; 0 off (no normal buffer).
@export_range(0.0, 1.0, 0.01) var normal_edge := 0.0:
	set(value):
		normal_edge = value
		needs_normal_roughness = value > 0.0
## Colour difference (in the fitting space) that makes a full edge; 0 off.
@export_range(0.0, 1.0, 0.01) var color_edge := 0.0
## Share of the last frame's edge strength kept.
@export_range(0.0, 0.95, 0.01) var edge_smoothing := 0.5

@export_group("Look")
## Width of a dark ink line along every line, in pixels of a 1080-high frame, scaled by
## the line's alpha; 0 none.
@export_range(0.0, 8.0, 0.25) var ink_px := 1.0
@export_range(0.0, 1.0, 0.01) var ink_darkening := 0.5
## Width of the blend across a line, in pixels: anti-aliasing.
@export_range(0.0, 4.0, 0.1) var aa_px := 1.5

@export_group("Fill style")
## How each region is drawn from its fill (partition_fill_style.glslinc): SMOOTH as fitted;
## PALETTE in flat bands of the EARTH_16 palette (its scenes set the tonemapper to Linear);
## HALFTONE as dots and HATCH as strokes along the slope, of the gradient's two end colours.
@export var fill_style: FillStyle.Style = FillStyle.Style.SMOOTH
## Period of the HALFTONE and HATCH patterns, in pixels of a 1080-high frame.
@export_range(2.0, 32.0, 0.5) var pattern_px := 6.0
## PALETTE: how many flat bands a region's gradient is cut into.
@export_range(1, 8, 1) var palette_bands := 3
## PALETTE: the scene's exposure and ACES white, applied before choosing (as TetrominoPalette).
@export_range(0.1, 4.0, 0.01) var palette_exposure := 0.85
@export_range(1.0, 16.0, 0.01) var palette_white := 3.29

@export_group("Debug")
## REGIONS colours each region at random, LINES marks the lines (born green, dying red),
## HOUGH shows the accumulator (theta across, rho down) with the live lines on it, EDGES
## the edge strength, RESIDUAL each fit sample's error.
@export var view := View.NONE

var _shaders := {}
var _pipelines := {}
var _lines: RID
var _grads: RID
var _control: RID
var _packed: RID
var _samples: RID
var _ids: RID
var _errors: RID
var _keys: Array[RID] = [RID(), RID()]
var _fills: Array[RID] = [RID(), RID()]
var _aux: RID
var _stats: RID
var _hough: RID
var _cur := 0
var _size := Vector2i.ZERO
var _fit := Vector2i.ZERO
var _slots := 0
var _table := 0
var _lines_allocated := 0
var _env_checked := false
var _times_file: FileAccess
var _last_camera := Transform3D()
var _has_camera := false
var _cut := false


func tonemaps_itself() -> bool:
	return fill_style == FillStyle.Style.PALETTE


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	palette_exposure = scene_exposure
	palette_white = scene_white


func _get_shader_path() -> String:
	return DIR + "lines.glsl"


## Worked out from the size and the parameters, not from the buffers, because PostFXEffect
## asks for them before _before_render has (re)allocated the buffers for a changed size.
func _get_params() -> PackedFloat32Array:
	_check_env()
	var size := _raster_size
	var scale := size.y / 1080.0
	var fit := _fit_grid(size)
	return PackedFloat32Array([
		_table_size(_slot_count(), fit) - 1, view, ink_px * scale, ink_darkening,
		fit.x, fit.y, aa_px, saturation,
		float(size.x) / maxi(size.y, 1), grow_soft_px / 1080.0, 0.0, 0.0,
	] + FillStyle.params(fill_style, pattern_px, palette_bands,
			-1.0 if input_is_display else palette_exposure, palette_white, size.y))


## Line slots: the lines, and room for the dying.
func _slot_count() -> int:
	return mini(lines + maxi(4, lines / 8), MAXL)


func _fit_grid(size: Vector2i) -> Vector2i:
	return Vector2i(ceili(float(fit_rows) * size.x / maxi(size.y, 1)), fit_rows)


## Room for every region the lines can cut, and as many merged ones, at a load of a third:
## n lines in general position cut the plane into 1 + n + n(n - 1)/2 regions, and there
## are never more regions than fit samples.
func _table_size(slots: int, fit: Vector2i) -> int:
	var regions := mini(1 + slots + slots * (slots - 1) / 2, fit.x * fit.y)
	return maxi(4096, nearest_po2(3 * regions))


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so the buffers are freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_lines, _grads, _control, _packed, _samples, _ids, _errors, _keys[0], _keys[1],
				_fills[0], _fills[1], _aux, _stats, _hough]:
			if rid.is_valid():
				_rd.free_rid(rid)
		# Freeing a shader frees the pipeline made from it.
		for rid in _shaders.values():
			_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	var scene_data := render_data.get_render_scene_data()
	if scene_data:
		var camera := scene_data.get_cam_transform()
		if _has_camera and reset_on_cut:
			var turn := rad_to_deg(_last_camera.basis.get_rotation_quaternion().angle_to(camera.basis.get_rotation_quaternion()))
			_cut = _cut or turn > cut_degrees or _last_camera.origin.distance_to(camera.origin) > cut_metres
		_last_camera = camera
		_has_camera = true
	super(callback_type, render_data)
	if _times_file and _rd:
		_rd.capture_timestamp("lines_end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	_check_env()
	if not _ensure_passes():
		return
	var fit := _fit_grid(size)
	if size != _size or fit != _fit or lines != _lines_allocated or not _lines.is_valid():
		_allocate(size, fit)
	elif _cut:
		_reset_state()
	_cut = false
	_log_pass_times()
	_cur = 1 - _cur
	var keys := _keys[_cur]
	var fills := _fills[_cur]

	var aspect := float(size.x) / size.y
	var sample_area := 1.0 / (fit_rows * fit_rows)
	var h := band / fit_rows
	var grow := 1.0 if birth == Birth.GROW else 0.0
	var fit_groups := Vector2i((fit.x + 7) / 8, (fit.y + 7) / 8)
	var mask := _table - 1

	_rd.buffer_clear(_grads, 0, _slots * 16)
	_rd.buffer_clear(keys, 0, _table * 16)
	_rd.buffer_clear(_stats, 0, _table * LSTRIDE * 4)
	_rd.buffer_clear(_hough, 0, HOUGH_T * HOUGH_R * 8)

	_stamp("prep")
	var prep_uniforms := uniforms.duplicate()
	prep_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_samples]))
	_dispatch("prep", prep_uniforms, [
		size.x, size.y, 0.0, frame,
		fit.x, fit.y, float(size.y) / fit_rows, 0.0,
		depth_edge, normal_edge, color_edge, edge_smoothing,
	], fit_groups, true)

	_stamp("pack")
	_dispatch("pack", _storage([_lines, _packed, _control]), [_slots, aspect, grow, 0.0], Vector2i(1, 1))

	_stamp("insert")
	_dispatch("insert", _storage([_packed, _control, _ids, keys, _aux]), [fit.x, fit.y, mask, 0.0], fit_groups)

	_stamp("stats")
	_dispatch("stats", _storage([_samples, _ids, keys, _stats]), [fit.x, fit.y, 0.0, 0.0], fit_groups)

	_stamp("solve")
	_dispatch("solve", _storage([keys, _aux, _stats, fills, _keys[1 - _cur], _fills[1 - _cur]]), [
		_table, fill_mode, gradient_strength, sample_area,
		fill_smoothing, fit.x, fit.y, 0.0,
	], Vector2i((_table + 63) / 64, 1))

	_stamp("grad")
	_dispatch("grad", _storage([_samples, _ids, _packed, _control, keys, fills, _grads, _errors]), [
		fit.x, fit.y, h, edge_weight,
		mask, 0.0, 0.0, 0.0,
	], fit_groups)

	_stamp("hough")
	_dispatch("hough", _storage([_samples, _errors, _hough]), [
		fit.x, fit.y, aspect, h,
		hough_gradient, hough_spread, 0.0, 0.0,
	], fit_groups)

	_stamp("update")
	_dispatch("update", _storage([_lines, _grads, _control]), [
		_slots, sample_area, speed / 1080.0, h,
		momentum, scale_smoothing, grad_floor, aspect,
		grow, 1.0 / fade_frames, grow_px / 1080.0, 1.0 if adapt else 0.0,
	], Vector2i((_slots + 63) / 64, 1))
	if adapt:
		_dispatch("spawn", _storage([_lines, _grads, _control, _hough]), [
			_slots, lines, min_age, aspect,
			grow, change_interval, swap_ratio, spawn_min,
			warm_births, h, sample_area, 2.0 * h,
			frame, deg_to_rad(separation_degrees), separation_px / 1080.0, WARM_FRAMES,
		], Vector2i(1, 1))
	_stamp("draw")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _lines.is_valid():
		return []
	var extra: Array[RDUniform] = []
	var ids := [_packed, _control, _keys[_cur], _fills[_cur], _samples, _errors, _hough]
	for b in ids.size():
		extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5 + b, [ids[b]]))
	return extra


## One compute list: the pipeline, a uniform set and push constant of 16 floats after the
## first `params`. With `postfx` the push constant is laid out as postfx_inc.glslinc's,
## whose first four floats `params` then holds itself.
func _dispatch(pass_name: String, uniforms: Array, params: Array, groups: Vector2i, postfx := false) -> void:
	var push := PackedFloat32Array(params)
	push.resize(16 if not postfx else 4 + MAX_PARAMS)
	var bytes := push.to_byte_array()
	var shader: RID = _shaders[pass_name]
	var uniform_set := UniformSetCacheRD.get_cache(shader, 0, uniforms as Array[RDUniform])
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipelines[pass_name])
	_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
	_rd.compute_list_set_push_constant(list, bytes, bytes.size())
	_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	_rd.compute_list_end()


func _storage(buffers: Array) -> Array[RDUniform]:
	var out: Array[RDUniform] = []
	for b in buffers.size():
		out.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, b, [buffers[b]]))
	return out


func _ensure_passes() -> bool:
	if not _pipelines.is_empty():
		return true
	var paths := {
		"prep": PREP_SHADER,
		"pack": DIR + "lines_pack.glsl",
		"insert": DIR + "lines_insert.glsl",
		"stats": DIR + "lines_stats.glsl",
		"solve": DIR + "lines_solve.glsl",
		"grad": DIR + "lines_grad.glsl",
		"hough": DIR + "lines_hough.glsl",
		"update": DIR + "lines_update.glsl",
		"spawn": DIR + "lines_spawn.glsl",
	}
	for pass_name in paths:
		var shader := _load_shader(paths[pass_name])
		if not shader.is_valid():
			_failed = true
			return false
		_shaders[pass_name] = shader
	for pass_name in paths:
		_pipelines[pass_name] = _rd.compute_pipeline_create(_shaders[pass_name])
	return true


## (Re)creates the buffers with no line alive: the spawn pass then warms up, giving the
## frame its lines a few at a time at the strongest Hough peaks.
func _allocate(size: Vector2i, fit: Vector2i) -> void:
	_free_buffers()
	_size = size
	_fit = fit
	_lines_allocated = lines
	_slots = _slot_count()
	_table = _table_size(_slots, fit)

	_lines = _zeroed_storage_buffer(_slots * LINE_BYTES)
	_grads = _zeroed_storage_buffer(_slots * 16)
	_control = _zeroed_storage_buffer(64)
	_packed = _zeroed_storage_buffer(_slots * PACKED_BYTES)
	_samples = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_ids = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_errors = _zeroed_storage_buffer(fit.x * fit.y * 16)
	for i in 2:
		_keys[i] = _zeroed_storage_buffer(_table * 16)
		# Read only where a key is found, so never before it is solved.
		_fills[i] = _zeroed_storage_buffer(_table * FILL_BYTES)
	_aux = _zeroed_storage_buffer(_table * 16)
	_stats = _zeroed_storage_buffer(_table * LSTRIDE * 4)
	_hough = _zeroed_storage_buffer(HOUGH_T * HOUGH_R * 8)
	_reset_state()


## No line alive, and the tables empty, so the spawn pass warms up again.
func _reset_state() -> void:
	var line_data := PackedByteArray()
	line_data.resize(_slots * LINE_BYTES)
	for k in _slots:
		# Dead (state 0) long enough to be taken.
		line_data.encode_float(k * LINE_BYTES + 52, 10.0)
	_rd.buffer_update(_lines, 0, line_data.size(), line_data)
	var control := PackedByteArray()
	control.resize(64)
	control.encode_u32(CTL_DIED_SLOT * 4, NONE)
	control.encode_u32(CTL_WARM * 4, 1)
	_rd.buffer_update(_control, 0, control.size(), control)
	for i in 2:
		_rd.buffer_clear(_keys[i], 0, _table * 16)


func _free_buffers() -> void:
	for rid in [_lines, _grads, _control, _packed, _samples, _ids, _errors, _keys[0], _keys[1],
			_fills[0], _fills[1], _aux, _stats, _hough]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_lines = RID()
	_keys = [RID(), RID()]
	_fills = [RID(), RID()]


## PARTITION_SET and PARTITION_PASS_TIMES, read once.
func _check_env() -> void:
	if _env_checked:
		return
	_env_checked = true
	for pair in OS.get_environment("PARTITION_SET").split(",", false):
		var kv := pair.split("=", true, 1)
		if kv.size() == 2:
			set(kv[0].strip_edges(), str_to_var(kv[1].strip_edges()))
	var path := OS.get_environment("PARTITION_PASS_TIMES")
	if path != "":
		_times_file = FileAccess.open(path, FileAccess.WRITE)
		if _times_file:
			_times_file.store_line("# frame lines birth size " + " ".join(PASSES.slice(0, PASSES.size() - 1)) + " total (ms)")


func _stamp(pass_name: String) -> void:
	if _times_file:
		_rd.capture_timestamp("lines_" + pass_name)


## The GPU time of each pass, from the timestamps of some frames ago, as a line
## "<frame> <lines> <birth> <WxH> <ms per pass...> <total>".
func _log_pass_times() -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("lines_"):
			t[name.substr(6)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != PASSES.size():
		return
	var line := "%d %d %s %dx%d" % [_rd.get_captured_timestamps_frame(), lines, Birth.keys()[birth], _size.x, _size.y]
	for p in PASSES.size() - 1:
		line += " %.4f" % ((t[PASSES[p + 1]] - t[PASSES[p]]) / 1.0e6)
	line += " %.4f" % ((t["end"] - t["prep"]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
