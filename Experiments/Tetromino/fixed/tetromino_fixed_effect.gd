@tool
class_name TetrominoFixedEffect
extends TetrominoDynamicEffect
## The tetromino mosaic with one fixed colour per piece type, as in classic falling-block
## games: every I piece is cyan, every O yellow, and so on. The image is made by choosing the
## shapes: a blue region is tiled with J pieces, a red one with Z pieces. Where no tetromino
## fits the colours, a 1-cell filler stands in, grey or in the frame's own colour.
##
## It is the dynamic tiling (TetrominoDynamicEffect) with another cost in its repair pass.
## Each frame, on the GPU and with no readback:
##   1. edges.glsl measures the depth edges, as in the dynamic effect;
##   2. cells.glsl measures each cell's colour as it looks on screen, in Oklab;
##   3. repair_fixed.glsl re-tiles windows of 4 x 4 cells for the shapes whose type colours
##      match the cells best, with fillers where that pays, changing few pieces a frame;
##   4. the pre-pass gives each piece its type's colour, and the mosaic draws it.
##
## The effect does the scene's ACES tonemapping itself, as TetrominoPaletteEffect does, so
## the colours it writes are the colours on screen: its scene copies set the environment to
## Linear with exposure 1, glow and adjustments off (apply_postfx.gd --env).

enum FillerMode { FIXED, SCENE, NEAREST }

const FIXED_DIR := "res://Experiments/Tetromino/fixed/"
## The usual colours of the seven types, in the order I, O, T, S, Z, J, L (sRGB).
const CLASSIC := ["00f0f0", "f0f000", "a000f0", "00f000", "f00000", "0000f0", "f0a000"]

@export_group("Fixed colours")
## The colour of each piece type, in the order I, O, T, S, Z, J, L (sRGB). Fewer than seven
## leaves the rest at the classic colours.
@export var type_colours := PackedColorArray()
## The colour of the 1-cell filler under filler_mode FIXED.
@export var filler_colour := Color(0.5, 0.5, 0.5)
## FIXED draws fillers in filler_colour; SCENE in the colour of the frame under them;
## NEAREST in the colour of the type that matches their cell best, so that they blend into
## the region of that colour and only their outline shows them.
@export var filler_mode := FillerMode.NEAREST
## How much of the frame's lightness a piece takes: 0 draws the flat type colours, 1 keeps the
## type's hue and chroma at the lightness of the frame under the piece (in Oklab).
@export_range(0.0, 1.0, 0.01) var shade := 0.7

@export_group("Choosing shapes")
## What a filler costs, per cell, in Oklab distance: the higher, the fewer fillers, and the
## worse the colours of the tetrominoes that take their place.
@export_range(0.0, 1.0, 0.005) var filler_cost := 0.03
## How much lightness counts in matching a cell to a colour, against hue and chroma: 0
## matches by hue and chroma alone, which suits shade 1.
@export_range(0.0, 1.0, 0.01) var lightness_weight := 0.3
## The cells' chroma is multiplied by this before they are matched to the type colours: the
## scenes are pastel, and the type colours are not, so at 1 most cells match the one or two
## types nearest grey.
@export_range(0.0, 8.0, 0.05) var match_chroma := 5.0
## How much a piece joining two cells across a depth edge costs, per unit of edge strength.
@export_range(0.0, 1.0, 0.01) var edge_weight := 0.05
## How much of the last frame's cell colour is kept, 0 to 1: steadier pieces, slower to follow.
@export_range(0.0, 0.95, 0.01) var colour_smoothing := 0.5
## Fillers per 4 x 4 window, at most.
@export_range(0, 16, 1) var max_fillers := 16
## Search steps per window and frame, a bound on the worst case. The search tries the
## cheapest types first, so 256 steps find tilings as good as 2048 found before it did.
@export_range(64, 65536, 64) var max_steps := 256

@export_group("Tonemap")
## Exposure and white of the scene's ACES tonemapper, which this effect stands in for. The
## baselines use 0.85 and 3.29.
@export_range(0.0, 16.0, 0.01) var exposure := 0.85
@export_range(1.0, 16.0, 0.01) var white := 3.29

var _cells_shader: RID
var _cells_pipeline: RID
var _fixed_repair_shader: RID
var _fixed_repair_pipeline: RID
var _cells: RID
var _fixed: RID
var _fixed_bytes := PackedByteArray()
## Where the GPU times of the cells and repair passes go, one line a frame, when the
## environment variable TETROMINO_PASS_TIMES names a file; null otherwise.
var _times_file: FileAccess
var _times_checked := false
## Where the colour cost of the tiling goes, one line a frame, when TETROMINO_TILING_COST
## names a file (tiling_cost.glsl). Each frame then waits for the GPU, so the frame rate and
## the pass times of such a run mean nothing.
var _cost_file: FileAccess
var _cost_shader: RID
var _cost_pipeline: RID
var _cost_sums: RID


func _init() -> void:
	super()
	# Each of these brings in colours other than the fixed ones; off by default.
	piece_jitter = 0.0
	detail = 0.0
	# Colour, unlike depth edges, is wrong almost everywhere under the starting torus, and
	# changes wherever the camera moves: many more windows want to change a frame.
	max_changes = 1024
	accept_margin = 0.04
	change_cost = 0.01


func tonemaps_itself() -> bool:
	return true


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	exposure = scene_exposure
	white = scene_white


func _get_shader_path() -> String:
	return FIXED_DIR + "tetromino_fixed.glsl"


func _get_prepass_path() -> String:
	return FIXED_DIR + "tetromino_fixed_prepass.glsl"


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_cells, _fixed, _cost_sums, _cells_shader, _fixed_repair_shader, _cost_shader]:
			if rid.is_valid():
				_rd.free_rid(rid)


## The colours of the types and the filler, display-referred linear.
func colours() -> PackedColorArray:
	var out := PackedColorArray()
	for i in CLASSIC.size():
		var c: Color = type_colours[i] if i < type_colours.size() else Color.html(CLASSIC[i])
		out.append(c.srgb_to_linear())
	out.append(filler_colour.srgb_to_linear())
	return out


## Writes the colour table, which every pass after the edges reads.
func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	var data := PackedFloat32Array([-1.0 if input_is_display else exposure, TetrominoPaletteEffect.aces_white(white), shade, filler_mode,
		lightness_weight, match_chroma, 0.0, 0.0])
	for c in colours():
		data.append_array([c.r, c.g, c.b, 1.0])
	var bytes := data.to_byte_array()
	if not _fixed.is_valid():
		_fixed = _rd.storage_buffer_create(bytes.size(), bytes)
		_fixed_bytes = bytes
	elif bytes != _fixed_bytes:
		_rd.buffer_update(_fixed, 0, bytes.size(), bytes)
		_fixed_bytes = bytes
	_log_pass_times()
	super(size, uniforms, frame)


## The GPU times of the cells and repair passes, read from the timestamps _repair captured
## some frames ago, as "<frame> <cells ms> <repair ms>" lines in the file named by
## TETROMINO_PASS_TIMES. Off unless that variable is set.
func _log_pass_times() -> void:
	if not _times_checked:
		_times_checked = true
		var path := OS.get_environment("TETROMINO_PASS_TIMES")
		if path != "":
			_times_file = FileAccess.open(path, FileAccess.WRITE)
		path = OS.get_environment("TETROMINO_TILING_COST")
		if path != "":
			_cost_file = FileAccess.open(path, FileAccess.WRITE)
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("tetromino_fixed_"):
			t[name] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() == 3:
		var cells: float = (t["tetromino_fixed_repair"] - t["tetromino_fixed_cells"]) / 1.0e6
		var repair: float = (t["tetromino_fixed_end"] - t["tetromino_fixed_repair"]) / 1.0e6
		_times_file.store_line("%d %.4f %.4f" % [_rd.get_captured_timestamps_frame(), cells, repair])
		_times_file.flush()


## The cell colours, then the repair by colour in place of the dynamic effect's.
func _repair(frame: int, uniforms: Array[RDUniform]) -> void:
	if not _ensure_fixed_passes():
		return
	var cell_uniforms := uniforms.duplicate()
	cell_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_cells]))
	cell_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 6, [_fixed]))
	var cell_set := UniformSetCacheRD.get_cache(_cells_shader, 0, cell_uniforms as Array[RDUniform])
	var push := PackedFloat32Array([_raster_size.x, _raster_size.y, 0.0, frame,
		_cell, _grid.x, _grid.y, samples,
		colour_smoothing, 0.0, 0.0, 0.0,
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]).to_byte_array()
	if _times_file:
		_rd.capture_timestamp("tetromino_fixed_cells")
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _cells_pipeline)
	_rd.compute_list_bind_uniform_set(list, cell_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, (_grid.x + 7) / 8, (_grid.y + 7) / 8, 1)
	_rd.compute_list_end()

	var windows := (_grid.x / WINDOW) * (_grid.y / WINDOW)
	var repair_push := _repair_order(frame).to_byte_array()
	repair_push.append_array(PackedFloat32Array([
		change_cost, accept_margin, edge_weight, filler_cost, lightness_weight,
	]).to_byte_array())
	repair_push.append_array(PackedInt32Array([filler_mode, max_steps, max_fillers]).to_byte_array())
	repair_push.append_array(PackedFloat32Array([match_chroma, 0.0, 0.0, 0.0]).to_byte_array())
	var repair_set := UniformSetCacheRD.get_cache(_fixed_repair_shader, 0, [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_state]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_edges]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, [_counter]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_cells]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 4, [_fixed]),
	] as Array[RDUniform])
	_rd.buffer_clear(_counter, 0, 4)
	if _times_file:
		_rd.capture_timestamp("tetromino_fixed_repair")
	list = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _fixed_repair_pipeline)
	_rd.compute_list_bind_uniform_set(list, repair_set, 0)
	_rd.compute_list_set_push_constant(list, repair_push, repair_push.size())
	_rd.compute_list_dispatch(list, (windows + 63) / 64, 1, 1)
	_rd.compute_list_end()
	if _times_file:
		_rd.capture_timestamp("tetromino_fixed_end")
	if _cost_file:
		_log_tiling_cost(frame)


## Sums the colour cost of the tiling the repair pass left, waits for it, and writes it as
## "<frame> <mean cost per cell> <share of cells in fillers> <mean cost per filler cell>".
func _log_tiling_cost(frame: int) -> void:
	if not _cost_pipeline.is_valid():
		_cost_shader = _load_shader(FIXED_DIR + "tiling_cost.glsl")
		if not _cost_shader.is_valid():
			_cost_file = null
			return
		_cost_pipeline = _rd.compute_pipeline_create(_cost_shader)
		_cost_sums = _rd.storage_buffer_create(16)
	var cells := _grid.x * _grid.y
	var cost_set := UniformSetCacheRD.get_cache(_cost_shader, 0, [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_state]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_cells]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, [_fixed]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_cost_sums]),
	] as Array[RDUniform])
	var push := PackedInt32Array([cells, filler_mode]).to_byte_array()
	push.append_array(PackedFloat32Array([filler_cost, lightness_weight, match_chroma, 0.0, 0.0, 0.0]).to_byte_array())
	_rd.buffer_clear(_cost_sums, 0, 16)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _cost_pipeline)
	_rd.compute_list_bind_uniform_set(list, cost_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, (cells + 63) / 64, 1, 1)
	_rd.compute_list_end()
	var sums := _rd.buffer_get_data(_cost_sums).to_int32_array()
	var n := maxi(1, sums[3])
	_cost_file.store_line("%d %.5f %.5f %.5f" % [frame, sums[0] / 4096.0 / n, float(sums[2]) / n,
		sums[1] / 4096.0 / maxi(1, sums[2])])
	_cost_file.flush()


func _get_extra_uniforms(view: int) -> Array[RDUniform]:
	var extra := super(view)
	if extra.is_empty() or not _fixed.is_valid():
		return extra
	extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 8, [_fixed]))
	extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 9, [_cells]))
	return extra


## The cell colour buffer goes with the grid; zeroed, so its first frame is taken whole.
func _allocate(grid: Vector2i, cell: int) -> void:
	super(grid, cell)
	if _cells.is_valid():
		_rd.free_rid(_cells)
	var bytes := PackedByteArray()
	bytes.resize(grid.x * grid.y * 16)
	_cells = _rd.storage_buffer_create(bytes.size(), bytes)


func _ensure_fixed_passes() -> bool:
	if _fixed_repair_pipeline.is_valid():
		return true
	_cells_shader = _load_shader(FIXED_DIR + "cells.glsl")
	_fixed_repair_shader = _load_shader(FIXED_DIR + "repair_fixed.glsl")
	if not (_cells_shader.is_valid() and _fixed_repair_shader.is_valid()):
		return false
	_cells_pipeline = _rd.compute_pipeline_create(_cells_shader)
	_fixed_repair_pipeline = _rd.compute_pipeline_create(_fixed_repair_shader)
	return _fixed_repair_pipeline.is_valid()
