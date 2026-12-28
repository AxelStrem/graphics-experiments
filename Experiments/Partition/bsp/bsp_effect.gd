@tool
class_name BspEffect
extends PostFXEffect
## The screen cut into convex shards by a binary space partition: each split is a straight
## line that cuts only its own region, and each leaf of the tree is filled with one colour or
## a 1D gradient. Where the line partition (LinesEffect) runs every line across the whole
## frame, here a split stays inside the region it divides, so shards gather where the
## picture needs them, there are as many regions as splits plus one, and a pixel finds its
## region in a test per level of the tree. The lines are fitted to the frame by the line
## partition's gradient descent; leaves of most error left are split along the colour edge
## there, and the splits whose removal costs least are merged, a few at a time. A split is
## born and dies by growing across its region like a crack, or by crossfading. All on the
## GPU, with no readback. Each frame:
##   1. partition_prep.glsl: the frame's colour and edge strength on a coarse fit grid;
##   2. bsp_geometry.glsl: each node's region polygon, its line's chord, the packed tree;
##   3. bsp_stats.glsl: each fit sample's leaf, and the leaves' and twigs' statistics;
##   4. bsp_solve.glsl: each leaf's and twig's fill, blended with its last;
##   5. bsp_grad.glsl: the energy's gradient for each split, removal costs, residuals, seeds;
##   6. bsp_update.glsl, bsp_spawn.glsl: a step of each line, fades, splits and merges;
##   7. bsp.glsl draws every pixel from its leaf's fill.
## See "BSP partition" in the README.
##
## PARTITION_PASS_TIMES=<file> writes each pass's GPU time a frame, from timestamps, and
## PARTITION_SET="name=value,..." overrides parameters, both for measuring.

enum Birth { CROSSFADE, GROW }
enum FillMode { FLAT, GRADIENT }
enum View { NONE, PASS_THROUGH, REGIONS, LINES, EDGES, RESIDUAL }

const FillStyle := preload("res://Experiments/Partition/partition_fill_style.gd")
const DIR := "res://Experiments/Partition/bsp/"
const PREP_SHADER := "res://Experiments/Partition/partition_prep.glsl"
const NODE_BYTES := 80
const TREE_BYTES := 32
const INFO_BYTES := 32
const FILL_BYTES := 64
const GSTRIDE := 8
const LSTRIDE := 16
## bsp_inc.glslinc's MAXN and the fit grid's most samples (its SEED_BITS).
const MAXN := 4096
const MAX_SAMPLES := 262143
const CTL_SINCE := 1
const CTL_WARM := 2
const WARM_FRAMES := 600
const PASSES := ["prep", "geometry", "stats", "solve", "grad", "update", "draw", "end"]

@export_group("Shards")
## How many leaves (shards) to keep. Splits and merges keep the count about here.
@export_range(2, 1536, 1) var leaves := 128
## How a split is born and dies: CROSSFADE blends its two shards in and out by its alpha;
## GROW runs its line across its region from a seed like a crack, and closes it again.
@export var birth := Birth.GROW
## Rows of the fit grid the shards are fitted to, whatever the resolution.
@export_range(90, 540, 1) var fit_rows := 270

@export_group("Fill")
## FLAT fills a shard with its mean colour; GRADIENT with the best 1D gradient across it.
@export var fill_mode := FillMode.GRADIENT
## Scales the gradient's slope: 1 is the least-squares fit, 0 flat.
@export_range(0.0, 1.5, 0.01) var gradient_strength := 1.0
## Share of the last frame's fill kept, so colours drift rather than flicker.
@export_range(0.0, 0.98, 0.01) var fill_smoothing := 0.8
@export_range(0.0, 2.0, 0.01) var saturation := 1.0

@export_group("Motion")
## Turn off to freeze the splits where they are.
@export var adapt := true
## The most a line moves a frame, in pixels of a 1080-high frame, at its middle and at its
## ends when it turns.
@export_range(0.0, 10.0, 0.05) var speed := 2.0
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

@export_group("Splits and merges")
## Frames between rounds of changes.
@export_range(1, 600, 1) var change_interval := 10
## Changes a round: splits, merges, or pairs of both at the target count.
@export_range(1, 64, 1) var max_changes := 2
## Frames a crossfade takes.
@export_range(1, 240, 1) var fade_frames := 20
## How fast a growing split extends, and a dying one retracts, at each end: pixels of a
## 1080-high frame a frame.
@export_range(0.5, 100.0, 0.5) var grow_px := 30.0
## Length over which a growing split's ends fade into the shard it is cutting, in pixels of
## a 1080-high frame.
@export_range(0.0, 200.0, 1.0) var grow_soft_px := 24.0
## At the target count, a leaf is split and a twig merged when the leaf's error is this
## many times what the merge would cost.
@export_range(1.0, 20.0, 0.1) var swap_ratio := 2.0
## The least error (summed over the shard, times the area of a fit sample) a shard must
## hold to be split.
@export_range(0.0, 0.01, 0.000001) var spawn_min := 0.00002
## Frames a split is left alone before it may be merged.
@export_range(0, 600, 1) var min_age := 45
## Leaves split a frame, whole and at once, while the effect warms up, until the count is
## met.
@export_range(1, 64, 1) var warm_births := 16
## Start again from one shard when the camera cuts: turns more than cut_degrees or moves
## more than cut_metres in a frame.
@export var reset_on_cut := true
@export_range(1.0, 180.0, 1.0) var cut_degrees := 20.0
@export_range(0.1, 100.0, 0.1) var cut_metres := 4.0
## The colour gradient between neighbouring fit samples (fitting space) that marks a clear
## edge, where a new split is seeded.
@export_range(0.001, 0.5, 0.001) var seed_gradient := 0.03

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
## Width of a dark ink line along every split, in pixels of a 1080-high frame, scaled by
## the split's alpha; 0 none.
@export_range(0.0, 8.0, 0.25) var ink_px := 1.0
@export_range(0.0, 1.0, 0.01) var ink_darkening := 0.5
## Width of the blend across a split, in pixels: anti-aliasing.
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
## REGIONS colours each shard at random, LINES marks the splits (born green, dying red),
## EDGES the edge strength, RESIDUAL each fit sample's error.
@export var view := View.NONE

var _shaders := {}
var _pipelines := {}
var _nodes: RID
var _tree: RID
var _info: RID
var _geo: RID
var _grads: RID
var _control: RID
var _samples: RID
var _ids: RID
var _errors: RID
var _fills: Array[RID] = [RID(), RID()]
var _stats: RID
var _cur := 0
var _size := Vector2i.ZERO
var _fit := Vector2i.ZERO
var _slots := 0
var _leaves_allocated := 0
var _env_checked := false
var _times_file: FileAccess
var _census := "0 0"
var _last_camera := Transform3D()
var _has_camera := false
var _cut := false


func tonemaps_itself() -> bool:
	return fill_style == FillStyle.Style.PALETTE


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	palette_exposure = scene_exposure
	palette_white = scene_white


func _get_shader_path() -> String:
	return DIR + "bsp.glsl"


## Worked out from the size and the parameters, not from the buffers, because PostFXEffect
## asks for them before _before_render has (re)allocated the buffers for a changed size.
func _get_params() -> PackedFloat32Array:
	_check_env()
	var size := _raster_size
	var scale := size.y / 1080.0
	var fit := _fit_grid(size)
	return PackedFloat32Array([
		view, ink_px * scale, ink_darkening, aa_px,
		fit.x, fit.y, saturation, grow_soft_px / 1080.0,
		0.0, 0.0, 0.0, 0.0,
	] + FillStyle.params(fill_style, pattern_px, palette_bands,
			-1.0 if input_is_display else palette_exposure, palette_white, size.y))


## Node slots: a tree of n leaves has 2n - 1 nodes; room for the changes under way.
func _slot_count() -> int:
	return mini(2 * (leaves + maxi(8, leaves / 8)), MAXN)


## fit_rows rows, fewer if the grid would hold more samples than a seed can index.
func _fit_grid(size: Vector2i) -> Vector2i:
	var aspect := float(size.x) / maxi(size.y, 1)
	var rows := fit_rows
	while rows > 16 and ceili(rows * aspect) * rows > MAX_SAMPLES:
		rows -= 1
	return Vector2i(ceili(rows * aspect), rows)


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so the buffers are freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_nodes, _tree, _info, _geo, _grads, _control, _samples, _ids, _errors,
				_fills[0], _fills[1], _stats]:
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
		_rd.capture_timestamp("bsp_end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	_check_env()
	if not _ensure_passes():
		return
	var fit := _fit_grid(size)
	if size != _size or fit != _fit or leaves != _leaves_allocated or not _nodes.is_valid():
		_allocate(size, fit)
	elif _cut:
		_reset_state()
	_cut = false
	_log_pass_times()
	_cur = 1 - _cur
	var fills := _fills[_cur]

	var aspect := float(size.x) / size.y
	var rows := fit.y
	var sample_area := 1.0 / (rows * rows)
	var h := band / rows
	var grow := 1.0 if birth == Birth.GROW else 0.0
	var fit_groups := Vector2i((fit.x + 7) / 8, (fit.y + 7) / 8)
	var node_groups := Vector2i((_slots + 63) / 64, 1)

	_rd.buffer_clear(_grads, 0, _slots * GSTRIDE * 4)
	_rd.buffer_clear(_stats, 0, _slots * LSTRIDE * 4)

	_stamp("prep")
	var prep_uniforms := uniforms.duplicate()
	prep_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_samples]))
	_dispatch("prep", prep_uniforms, [
		size.x, size.y, 0.0, frame,
		fit.x, fit.y, float(size.y) / rows, 0.0,
		depth_edge, normal_edge, color_edge, edge_smoothing,
	], fit_groups, true)

	_stamp("geometry")
	_dispatch("geometry", _storage([_nodes, _tree, _info, _geo]), [_slots, aspect, grow, 0.0], node_groups)

	_stamp("stats")
	_dispatch("stats", _storage([_samples, _tree, _info, _ids, _stats]), [fit.x, fit.y, 0.0, 0.0], fit_groups)

	_stamp("solve")
	_dispatch("solve", _storage([_tree, _info, _stats, fills, _fills[1 - _cur]]), [
		_slots, fill_mode, gradient_strength, sample_area,
		fill_smoothing, 0.0, 0.0, 0.0,
	], node_groups)

	_stamp("grad")
	_dispatch("grad", _storage([_samples, _ids, _tree, _geo, fills, _grads, _errors]), [
		fit.x, fit.y, h, edge_weight,
		seed_gradient, 0.0, 0.0, 0.0,
	], fit_groups)

	_stamp("update")
	_dispatch("update", _storage([_nodes, _grads, _geo]), [
		_slots, sample_area, speed / 1080.0, h,
		momentum, scale_smoothing, grad_floor, 0.0,
		grow, 1.0 / fade_frames, grow_px / 1080.0, 1.0 if adapt else 0.0,
	], node_groups)
	if adapt:
		_dispatch("spawn", _storage([_nodes, _grads, _control, _tree, _info, _geo, fills, _samples]), [
			_slots, leaves, min_age, aspect,
			grow, change_interval, swap_ratio, spawn_min,
			warm_births, h, sample_area, 2.0 * h,
			fit.x, fit.y, max_changes, WARM_FRAMES,
		], Vector2i(1, 1))
	_stamp("draw")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _nodes.is_valid():
		return []
	var extra: Array[RDUniform] = []
	var ids := [_tree, _info, _fills[_cur], _samples, _errors]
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
		"geometry": DIR + "bsp_geometry.glsl",
		"stats": DIR + "bsp_stats.glsl",
		"solve": DIR + "bsp_solve.glsl",
		"grad": DIR + "bsp_grad.glsl",
		"update": DIR + "bsp_update.glsl",
		"spawn": DIR + "bsp_spawn.glsl",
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


## (Re)creates the buffers with the tree a single leaf: the spawn pass then warms up,
## splitting the leaves of most error a few at a time.
func _allocate(size: Vector2i, fit: Vector2i) -> void:
	_free_buffers()
	_size = size
	_fit = fit
	_leaves_allocated = leaves
	_slots = _slot_count()

	_nodes = _zeroed_storage_buffer(_slots * NODE_BYTES)
	_tree = _zeroed_storage_buffer(_slots * TREE_BYTES)
	_info = _zeroed_storage_buffer(_slots * INFO_BYTES)
	_geo = _zeroed_storage_buffer(_slots * 16)
	_grads = _zeroed_storage_buffer(_slots * GSTRIDE * 4)
	_control = _zeroed_storage_buffer(64)
	_samples = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_ids = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_errors = _zeroed_storage_buffer(fit.x * fit.y * 16)
	for i in 2:
		_fills[i] = _zeroed_storage_buffer(_slots * FILL_BYTES)
	_stats = _zeroed_storage_buffer(_slots * LSTRIDE * 4)
	_reset_state()


## The tree back to one leaf, the root, and no fill solved, so the spawn pass warms up again.
func _reset_state() -> void:
	var data := PackedByteArray()
	data.resize(_slots * NODE_BYTES)
	for k in _slots:
		var o := k * NODE_BYTES
		# a.z (alpha) 1, c.y (extent) -1, children and parent NONE.
		data.encode_float(o + 8, 1.0)
		data.encode_float(o + 36, -1.0)
		if k == 0:
			data.encode_float(o + 48, 1.0)  # NODE_LEAF
		else:
			data.encode_float(o + 52, 10.0)  # dead long enough to be taken
		for w in 3:
			data.encode_u32(o + 64 + 4 * w, 0xffffffff)
	_rd.buffer_update(_nodes, 0, data.size(), data)
	var fills := PackedByteArray()
	fills.resize(_slots * FILL_BYTES)
	for k in _slots:
		fills.encode_float(k * FILL_BYTES + 12, -1.0)
	for i in 2:
		_rd.buffer_update(_fills[i], 0, fills.size(), fills)
	var control := PackedByteArray()
	control.resize(64)
	control.encode_u32(CTL_WARM * 4, 1)
	_rd.buffer_update(_control, 0, control.size(), control)


func _free_buffers() -> void:
	for rid in [_nodes, _tree, _info, _geo, _grads, _control, _samples, _ids, _errors,
			_fills[0], _fills[1], _stats]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_nodes = RID()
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
			_times_file.store_line("# frame leaves_target birth size leaves depth " + " ".join(PASSES.slice(0, PASSES.size() - 1)) + " total (ms)")


func _stamp(pass_name: String) -> void:
	if _times_file:
		_rd.capture_timestamp("bsp_" + pass_name)


## The GPU time of each pass, from the timestamps of some frames ago, as a line
## "<frame> <target> <birth> <WxH> <leaves> <depth> <ms per pass...> <total>". The leaf
## count and the tree's depth are read back from the GPU every 15 frames, only when
## measuring: the effect itself never reads anything back.
func _log_pass_times() -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("bsp_"):
			t[name.substr(4)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != PASSES.size():
		return
	var frame := _rd.get_captured_timestamps_frame()
	if frame % 15 == 0 and _control.is_valid():
		var control := _rd.buffer_get_data(_control, 0, 32)
		_census = "%d %d" % [control.decode_u32(0), control.decode_u32(16)]
	var line := "%d %d %s %dx%d %s" % [frame, leaves, Birth.keys()[birth], _size.x, _size.y, _census]
	for p in PASSES.size() - 1:
		line += " %.4f" % ((t[PASSES[p + 1]] - t[PASSES[p]]) / 1.0e6)
	line += " %.4f" % ((t["end"] - t["prep"]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
