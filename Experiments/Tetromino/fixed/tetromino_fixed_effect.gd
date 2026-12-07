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
## Search steps per window and frame, a bound on the worst case.
@export_range(64, 65536, 64) var max_steps := 2048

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


func _get_shader_path() -> String:
	return FIXED_DIR + "tetromino_fixed.glsl"


func _get_prepass_path() -> String:
	return FIXED_DIR + "tetromino_fixed_prepass.glsl"


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_cells, _fixed, _cells_shader, _fixed_repair_shader]:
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
	var data := PackedFloat32Array([exposure, TetrominoPaletteEffect.aces_white(white), shade, filler_mode,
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
	super(size, uniforms, frame)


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
	list = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _fixed_repair_pipeline)
	_rd.compute_list_bind_uniform_set(list, repair_set, 0)
	_rd.compute_list_set_push_constant(list, repair_push, repair_push.size())
	_rd.compute_list_dispatch(list, (windows + 63) / 64, 1, 1)
	_rd.compute_list_end()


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
