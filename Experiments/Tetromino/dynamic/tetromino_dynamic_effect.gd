@tool
class_name TetrominoDynamicEffect
extends TetrominoEffect
## The tetromino mosaic with a tiling that changes on the fly, so that piece boundaries
## settle onto the edges of objects. The tiling is a buffer of one entry per cell, starting
## as the fixed torus of TetrominoEffect. Each frame, on the GPU and with no readback:
##   1. edges.glsl measures, per cell boundary, how strongly the depth buffer breaks along it;
##   2. repair.glsl re-tiles windows of 4 x 4 cells where a piece straddles an edge, changing
##      as few pieces as it can: only for a clear gain, and only max_changes windows a frame;
##   3. tetromino_dynamic_prepass.glsl works out each piece's colour, as TetrominoEffect's
##      pre-pass does, and tetromino_dynamic.glsl draws the mosaic from the two buffers.
## The tiling lives in screen space, as the fixed one does: a moving camera makes pieces
## re-snap to edges as the edges slide under them. See repair.glsl for the search.

## FILLERS is for TetrominoFixedEffect only: there it draws the 1-cell fillers in white.
enum View { NONE, EDGES, CHANGES, INVALID, FILLERS }

const WINDOW := 4
const SHADER_DIR := "res://Experiments/Tetromino/dynamic/"
const TORUS := 32
## Primes for visiting the windows in a shuffled order, one that does not divide their count.
const SHUFFLE_PRIMES := [101, 103, 107, 109, 113, 127, 131, 137, 139, 149]

@export_group("Dynamic tiling")
## Turn off to keep the tiling as it is now.
@export var adapt := true
## Windows (4 x 4 cells) that may change per frame, over the whole screen: about 2500 at
## 1080p with 8 px cells. The fewer, the slower the pieces drift onto the edges.
@export_range(0, 2048, 1) var max_changes := 64
## A new tiling has to cost this much less than the current one, in edge strength: hysteresis,
## so the tiling does not flip between two near-equal ones.
@export_range(0.0, 4.0, 0.05) var accept_margin := 0.35
## What each new piece costs, in the same units: the price of changing the tiling.
@export_range(0.0, 2.0, 0.01) var change_cost := 0.15

@export_group("Edges")
## Relative break of the depth plane across a cell boundary that makes an edge.
@export_range(0.005, 1.0, 0.005) var depth_edge := 0.06
## 1 - cos of the angle between normals either side of a boundary that makes an edge; 0 uses
## depth alone (and saves rendering the normal buffer).
@export_range(0.0, 1.0, 0.01) var normal_edge := 0.0:
	set(value):
		normal_edge = value
		needs_normal_roughness = value > 0.0
## Pixel pairs tested along each cell boundary.
@export_range(1, 8, 1) var edge_samples := 4
## How much of the last frame's edge strength is kept, 0 to 1.
@export_range(0.0, 0.95, 0.01) var edge_smoothing := 0.5

@export_group("Debug view")
## EDGES draws the measured boundary strengths in red; CHANGES tints the pieces changed in
## the last 15 frames; INVALID paints magenta wherever the tiling is broken.
@export var view := View.NONE

var _init_shader: RID
var _init_pipeline: RID
var _edges_shader: RID
var _edges_pipeline: RID
var _repair_shader: RID
var _repair_pipeline: RID
var _state: RID
var _edges: RID
var _counter: RID
var _grid := Vector2i.ZERO
var _cell := 0


func _get_shader_path() -> String:
	return SHADER_DIR + "tetromino_dynamic.glsl"


func _get_prepass_path() -> String:
	return SHADER_DIR + "tetromino_dynamic_prepass.glsl"


func _get_params() -> PackedFloat32Array:
	var params := super._get_params()
	var cell := _cell_size(_raster_size)
	var grid := _grid_size(_raster_size, cell)
	params.append_array([view, cell, grid.x, grid.y])
	return params


## The shader of the static mosaic does the same sum, in float.
func _cell_size(size: Vector2i) -> int:
	return maxi(int(cell_px * size.y / 1080.0 + 0.5), 2)


func _grid_size(size: Vector2i, cell: int) -> Vector2i:
	return Vector2i(_round_up(ceili(float(size.x) / cell)), _round_up(ceili(float(size.y) / cell)))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_state, _edges, _counter, _init_shader, _edges_shader, _repair_shader]:
			if rid.is_valid():
				_rd.free_rid(rid)


## The edge and repair passes, then TetrominoEffect's pre-pass, which reads the tiling as
## the repair pass left it.
func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	if not _ensure_passes():
		return
	var cell := _cell_size(size)
	var grid := _grid_size(size, cell)
	if grid != _grid or cell != _cell or not _state.is_valid():
		_allocate(grid, cell)

	# The edge pass reads the buffers of the main one, and writes the edge strengths.
	var edge_uniforms := uniforms.duplicate()
	edge_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_edges]))
	var edge_set := UniformSetCacheRD.get_cache(_edges_shader, 0, edge_uniforms as Array[RDUniform])
	var push := PackedFloat32Array([size.x, size.y, 0.0, frame,
		_cell, _grid.x, _grid.y, depth_edge,
		normal_edge, edge_samples, edge_smoothing, 0.0,
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]).to_byte_array()
	var groups := Vector2i((_grid.x + 7) / 8, (_grid.y + 7) / 8)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _edges_pipeline)
	_rd.compute_list_bind_uniform_set(list, edge_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	_rd.compute_list_end()

	if adapt:
		_repair(frame, uniforms)
	super(size, uniforms, frame)


## The repair pass. `uniforms` are those of the main pass, for a subclass whose repair reads
## the frame.
func _repair(frame: int, _uniforms: Array[RDUniform]) -> void:
	var windows := (_grid.x / WINDOW) * (_grid.y / WINDOW)
	var repair_push := _repair_order(frame).to_byte_array()
	repair_push.append_array(PackedFloat32Array([change_cost, accept_margin, 0.0, 0.0]).to_byte_array())
	var repair_set := UniformSetCacheRD.get_cache(_repair_shader, 0, [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_state]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_edges]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, [_counter]),
	] as Array[RDUniform])
	_rd.buffer_clear(_counter, 0, 4)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _repair_pipeline)
	_rd.compute_list_bind_uniform_set(list, repair_set, 0)
	_rd.compute_list_set_push_constant(list, repair_push, repair_push.size())
	_rd.compute_list_dispatch(list, (windows + 63) / 64, 1, 1)
	_rd.compute_list_end()


## The start of the repair pass's push constant: the grid, this frame's window offset, the
## frame, max_changes and the shuffle of the windows.
func _repair_order(frame: int) -> PackedInt32Array:
	var windows := (_grid.x / WINDOW) * (_grid.y / WINDOW)
	var h := (frame * 0x9E3779B1) & 0xffffffff
	var perm_a := 1
	for p in SHUFFLE_PRIMES:
		if windows % p != 0:
			perm_a = p
			break
	return PackedInt32Array([
		_grid.x, _grid.y, (h >> 7) % WINDOW, (h >> 17) % WINDOW,
		frame, max_changes, perm_a, (h >> 3) % windows,
	])


func _get_extra_uniforms(view: int) -> Array[RDUniform]:
	if not _state.is_valid():
		return []
	var extra := super(view)
	extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_state]))
	extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 6, [_edges]))
	return extra


## The grid is a whole number of tori, so the generated tiling repeats across it exactly,
## and of windows.
func _round_up(cells: int) -> int:
	return ((cells - 1) / TORUS + 1) * TORUS


func _ensure_passes() -> bool:
	if _repair_pipeline.is_valid():
		return true
	_init_shader = _load_shader(SHADER_DIR + "init.glsl")
	_edges_shader = _load_shader(SHADER_DIR + "edges.glsl")
	_repair_shader = _load_shader(SHADER_DIR + "repair.glsl")
	if not (_init_shader.is_valid() and _edges_shader.is_valid() and _repair_shader.is_valid()):
		return false
	_init_pipeline = _rd.compute_pipeline_create(_init_shader)
	_edges_pipeline = _rd.compute_pipeline_create(_edges_shader)
	_repair_pipeline = _rd.compute_pipeline_create(_repair_shader)
	return _repair_pipeline.is_valid()


## (Re)creates the buffers for a grid, with the tiling at its start.
func _allocate(grid: Vector2i, cell: int) -> void:
	for rid in [_state, _edges, _counter]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_grid = grid
	_cell = cell
	var cells := grid.x * grid.y
	_state = _rd.storage_buffer_create(cells * 4)
	_edges = _rd.storage_buffer_create(cells * 8)
	_counter = _rd.storage_buffer_create(4)
	var init_set := UniformSetCacheRD.get_cache(_init_shader, 0, [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_state]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_edges]),
	] as Array[RDUniform])
	var push := PackedInt32Array([grid.x, grid.y, 0, 0]).to_byte_array()
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _init_pipeline)
	_rd.compute_list_bind_uniform_set(list, init_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, (grid.x + 7) / 8, (grid.y + 7) / 8, 1)
	_rd.compute_list_end()
