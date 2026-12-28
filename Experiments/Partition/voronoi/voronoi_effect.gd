@tool
class_name VoronoiEffect
extends PostFXEffect
## The screen partitioned into Voronoi cells that flow from frame to frame, each filled with
## one colour or a 1D gradient. The cells are fitted to the frame by gradient descent: the
## sites move so that their cells' fills match the picture, boundaries settle on colour and
## depth edges, and cells are split where the picture needs more and retired where it
## needs fewer, a few at a time. All on the GPU, with no readback. Each frame:
##   1. partition_prep.glsl: the frame's colour and edge strength on a coarse fit grid;
##   2. voronoi_stats.glsl: each fit sample's nearest two sites, and each cell's statistics;
##   3. voronoi_solve.glsl: each cell's fill, from its statistics;
##   4. voronoi_grad.glsl: the energy's gradient for each site, residuals, removal costs;
##   5. voronoi_update.glsl: one damped step of each site down its gradient;
##   6. voronoi_spawn.glsl: a few splits and retirements (max_changes), to keep the count;
##   7. voronoi_grid.glsl: the sites sorted into buckets, for the next searches;
##   8. voronoi_jfa.glsl, with the JFA method only: the jump-flood buffer;
##   9. voronoi.glsl draws every pixel from its cell's fill.
## The cells live in screen space, as the dynamic tetromino's tiling does; with
## follow_motion, voronoi_advect.glsl first carries them along the motion vectors.
##
## PARTITION_PASS_TIMES=<file> writes each pass's GPU time a frame, from timestamps, and
## PARTITION_SET="name=value,..." overrides parameters, both for measuring.

enum Method { BRUTE, GRID, JFA }
enum FillMode { FLAT, GRADIENT }
enum View { NONE, PASS_THROUGH, CELLS, EDGES, RESIDUAL, SITES }

const FillStyle := preload("res://Experiments/Partition/partition_fill_style.gd")
const DIR := "res://Experiments/Partition/voronoi/"
const PREP_SHADER := "res://Experiments/Partition/partition_prep.glsl"
const SITE_BYTES := 32
const FILL_BYTES := 64
const STATS_STRIDE := 24
## How far outside the frame (height units) a site may be carried before it starts dying.
const EXIT_MARGIN := 0.02
const PASSES := ["prep", "stats", "solve", "grad", "update", "grid", "jfa", "draw", "end"]

@export_group("Cells")
## How many cells to keep. They are split and retired around this count.
@export_range(16, 4096, 1) var cells := 128
## How each pixel finds its cell: BRUTE tries every site, GRID searches buckets of sites
## near it, JFA reads a jump-flood buffer. The fit passes use GRID unless BRUTE is chosen.
@export var method := Method.GRID
## Rows of the fit grid the cells are fitted to, whatever the resolution.
@export_range(90, 540, 1) var fit_rows := 270

@export_group("Fill")
## FLAT fills a cell with its mean colour; GRADIENT with the best 1D gradient across it.
@export var fill_mode := FillMode.GRADIENT
## Scales the gradient's slope: 1 is the least-squares fit, 0 flat.
@export_range(0.0, 1.5, 0.01) var gradient_strength := 1.0
## Share of the last frame's fill kept, so colours drift rather than flicker.
@export_range(0.0, 0.98, 0.01) var fill_smoothing := 0.8
@export_range(0.0, 2.0, 0.01) var saturation := 1.0

@export_group("Motion")
## Turn off to freeze the cells where they are.
@export var adapt := true
## Carry the cells along with the scene's motion vectors, so they keep to objects as the
## camera moves; off, they stay in screen space and chase the edges at `speed`. Off by
## default: on the flythroughs it drains cells from where the picture flows out of the frame
## (see the README).
@export var follow_motion := false:
	set(value):
		follow_motion = value
		needs_motion_vectors = value
## The most a site moves a frame, in pixels of a 1080-high frame, for a cell of the typical
## size (the frame over `cells`); larger cells move faster, smaller ones slower.
@export_range(0.0, 10.0, 0.05) var speed := 1.5
## Share of the gradient's running mean kept a frame (momentum).
@export_range(0.0, 0.99, 0.01) var momentum := 0.85
## Share of the gradient's running mean square kept a frame.
@export_range(0.0, 0.999, 0.001) var scale_smoothing := 0.95
## Gradients below this (error x height units) are not scaled up to full speed.
@export_range(0.0, 0.1, 0.0001) var grad_floor := 0.002
## Pull of each site towards its cell's centroid, keeping cells round.
@export_range(0.0, 1.0, 0.001) var lloyd := 0.02
## Pull of boundaries towards edges (depth, normals, colour), against the colour fit.
@export_range(0.0, 1.0, 0.001) var edge_weight := 0.002
## Half-width of the band round each boundary that the gradient is taken over, in fit samples.
@export_range(1.0, 8.0, 0.5) var band := 3.0

@export_group("Births and deaths")
## Most cells split, and most retired, in one frame, to make up the count when the camera's
## motion carries cells out of the frame.
@export_range(1, 64, 1) var max_changes := 8
## Frames between swaps (one cell retired, one split) at the target count; 0 never swaps.
@export_range(0, 600, 1) var swap_interval := 4
## A split's residual has to be this many times the retired cell's removal cost.
@export_range(1.0, 20.0, 0.1) var swap_ratio := 3.0
## Frames a new cell is left alone before it may be split or retired.
@export_range(0, 600, 1) var min_age := 45
## How fast a dying cell shrinks: its weight falls by this share of a cell's area a frame.
@export_range(0.001, 0.5, 0.001) var death_rate := 0.03

@export_group("Edges")
## Relative break of the depth plane between neighbouring fit samples that makes an edge.
@export_range(0.005, 1.0, 0.005) var depth_edge := 0.06
## 1 - cos of the angle between normals that makes an edge; 0 off (no normal buffer).
@export_range(0.0, 1.0, 0.01) var normal_edge := 0.0:
	set(value):
		normal_edge = value
		needs_normal_roughness = value > 0.0
## Colour difference (in the fitting space) that makes a full edge; 0 off. The fit itself
## already pulls boundaries onto colour edges.
@export_range(0.0, 1.0, 0.01) var color_edge := 0.0
## Share of the last frame's edge strength kept.
@export_range(0.0, 0.95, 0.01) var edge_smoothing := 0.5

@export_group("Look")
## Width of a dark line along the boundaries, in pixels of a 1080-high frame; 0 none.
@export_range(0.0, 8.0, 0.25) var line_px := 0.0
@export_range(0.0, 1.0, 0.01) var line_darkening := 0.35
## Width of the blend between neighbouring cells, in pixels: anti-aliasing.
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
## CELLS colours each cell at random, EDGES shows the edge strength, RESIDUAL each cell's
## mean error, SITES marks the sites (dying ones red).
@export var view := View.NONE

var _shaders := {}
var _pipelines := {}
var _sites: RID
var _fills: RID
var _stats: RID
var _samples: RID
var _ids: RID
var _buckets: RID
var _jfa_a: RID
var _jfa_b: RID
var _jfa_final: RID
var _dummy: RID
var _size := Vector2i.ZERO
var _fit := Vector2i.ZERO
var _nmax := 0
var _cells_allocated := 0
var _bucket_grid := Vector2i.ZERO
var _bucket_side := 1.0
var _jfa_size := Vector2i.ZERO
var _env_checked := false
var _times_file: FileAccess
var _velocity: RID


func _init() -> void:
	super()
	needs_motion_vectors = follow_motion


func tonemaps_itself() -> bool:
	return fill_style == FillStyle.Style.PALETTE


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	palette_exposure = scene_exposure
	palette_white = scene_white


func _get_shader_path() -> String:
	return DIR + "voronoi.glsl"


## Worked out from the size and the parameters, not from the buffers, because PostFXEffect
## asks for them before _before_render has (re)allocated the buffers for a changed size.
func _get_params() -> PackedFloat32Array:
	_check_env()
	var size := _raster_size
	var scale := size.y / 1080.0
	var grid := _bucket_layout(size)
	var fit := _fit_grid(size)
	return PackedFloat32Array([
		_slots(), grid.x, grid.y, _bucket_side_for(size),
		method, view, line_px * scale, line_darkening,
		fit.x, fit.y, aa_px, saturation,
	] + FillStyle.params(fill_style, pattern_px, palette_bands,
			-1.0 if input_is_display else palette_exposure, palette_white, size.y))


## Site slots: the cells, and room for splits while retired cells are still shrinking.
func _slots() -> int:
	return cells + maxi(32, cells / 4)


func _fit_grid(size: Vector2i) -> Vector2i:
	return Vector2i(ceili(float(fit_rows) * size.x / maxi(size.y, 1)), fit_rows)


## Buckets about the size of a cell, so a bucket holds about one site.
func _bucket_side_for(size: Vector2i) -> float:
	return sqrt(float(size.x) / maxi(size.y, 1) / cells)


func _bucket_layout(size: Vector2i) -> Vector2i:
	var side := _bucket_side_for(size)
	return Vector2i(ceili(float(size.x) / maxi(size.y, 1) / side), ceili(1.0 / side))


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so the buffers are freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_sites, _fills, _stats, _samples, _ids, _buckets, _dummy, _jfa_a, _jfa_b]:
			if rid.is_valid():
				_rd.free_rid(rid)
		# Freeing a shader frees the pipeline made from it.
		for rid in _shaders.values():
			_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_velocity = RID()
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if follow_motion and buffers and buffers.has_texture(&"render_buffers", &"velocity"):
		_velocity = buffers.get_velocity_layer(0, false)
	super(callback_type, render_data)
	if _times_file and _rd:
		_rd.capture_timestamp("voronoi_end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	_check_env()
	if not _ensure_passes():
		return
	var fit := _fit_grid(size)
	if size != _size or fit != _fit or cells != _cells_allocated or not _sites.is_valid():
		_allocate(size, fit)
	if method == Method.JFA and _jfa_size != size:
		_allocate_jfa(size)
	_log_pass_times()

	var aspect := float(size.x) / size.y
	var sample_area := 1.0 / (fit_rows * fit_rows)
	var cell_size := sqrt(aspect / cells)
	var fit_groups := Vector2i((fit.x + 7) / 8, (fit.y + 7) / 8)
	var site_groups := (_nmax + 63) / 64
	var scan_method := Method.BRUTE if method == Method.BRUTE else Method.GRID

	_rd.buffer_clear(_stats, 0, _nmax * STATS_STRIDE * 4)

	_stamp("prep")
	var prep_uniforms := uniforms.duplicate()
	prep_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_samples]))
	_dispatch("prep", prep_uniforms, [
		size.x, size.y, 0.0, frame,
		fit.x, fit.y, float(size.y) / fit_rows, 0.0,
		depth_edge, normal_edge, color_edge, edge_smoothing,
	], fit_groups, true)

	if adapt and _velocity.is_valid():
		var advect_uniforms: Array[RDUniform] = [
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_sites]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_sampler, _velocity]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, [_fills]),
		]
		_dispatch("advect", advect_uniforms, [_nmax, aspect, 0.1, EXIT_MARGIN], Vector2i(site_groups, 1))

	_stamp("stats")
	_dispatch("stats", _storage([_samples, _ids, _sites, _stats, _buckets]), [
		fit.x, fit.y, 0.0, _nmax,
		_bucket_grid.x, _bucket_grid.y, _bucket_side, scan_method,
	], fit_groups)

	_stamp("solve")
	_dispatch("solve", _storage([_sites, _stats, _fills]), [
		_nmax, fill_mode, gradient_strength, sample_area,
		fill_smoothing,
	], Vector2i(site_groups, 1))

	_stamp("grad")
	_dispatch("grad", _storage([_samples, _ids, _sites, _stats, _fills]), [
		fit.x, fit.y, band / fit_rows, edge_weight,
	], fit_groups)

	_stamp("update")
	if adapt:
		_dispatch("update", _storage([_sites, _stats]), [
			_nmax, sample_area, speed / 1080.0, lloyd,
			momentum, scale_smoothing, grad_floor * cell_size, death_rate * cell_size * cell_size,
			aspect, EXIT_MARGIN, aspect / cells,
		], Vector2i(site_groups, 1))
		var swap := 1.0 if swap_interval > 0 and frame % swap_interval == 0 else 0.0
		_dispatch("spawn", _storage([_sites, _stats, _fills]), [
			_nmax, cells, min_age, 0.25 / 1080.0,
			swap, swap_ratio, aspect, max_changes,
		], Vector2i(1, 1))

	_stamp("grid")
	var grid_storage := _storage([_sites, _buckets])
	var grid_params := [_nmax, _bucket_grid.x, _bucket_grid.y, _bucket_side]
	_rd.buffer_clear(_buckets, 0, _bucket_bytes())
	_dispatch("grid", grid_storage, grid_params + [0.0, 0, 0, 0], Vector2i((_nmax + 255) / 256, 1))
	_dispatch("grid", grid_storage, grid_params + [1.0, 0, 0, 0], Vector2i(1, 1))
	_dispatch("grid", grid_storage, grid_params + [2.0, 0, 0, 0], Vector2i((_nmax + 255) / 256, 1))

	_stamp("jfa")
	if method == Method.JFA:
		_jump_flood(size)
	_stamp("draw")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _sites.is_valid():
		return []
	var jfa := _jfa_final if method == Method.JFA and _jfa_final.is_valid() else _dummy
	var extra: Array[RDUniform] = []
	var ids := [_sites, _fills, _buckets, jfa, _samples, _stats]
	for b in ids.size():
		extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5 + b, [ids[b]]))
	return extra


func _jump_flood(size: Vector2i) -> void:
	var groups := Vector2i((size.x + 7) / 8, (size.y + 7) / 8)
	_rd.buffer_clear(_jfa_a, 0, size.x * size.y * 4)
	_dispatch("jfa", _storage([_sites, _jfa_b, _jfa_a]), [size.x, size.y, 0, _nmax, 0.0],
			Vector2i((_nmax + 63) / 64, 1))
	var src := _jfa_a
	var dst := _jfa_b
	var step := 1
	while step * 2 < maxi(size.x, size.y):
		step *= 2
	var steps := []
	while step >= 1:
		steps.append(step)
		step /= 2
	steps.append(1)
	for s in steps:
		_dispatch("jfa", _storage([_sites, src, dst]), [size.x, size.y, s, _nmax, 1.0], groups)
		var t := src
		src = dst
		dst = t
	_jfa_final = src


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
		"stats": DIR + "voronoi_stats.glsl",
		"solve": DIR + "voronoi_solve.glsl",
		"grad": DIR + "voronoi_grad.glsl",
		"update": DIR + "voronoi_update.glsl",
		"spawn": DIR + "voronoi_spawn.glsl",
		"grid": DIR + "voronoi_grid.glsl",
		"jfa": DIR + "voronoi_jfa.glsl",
		"advect": DIR + "voronoi_advect.glsl",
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


func _bucket_bytes() -> int:
	var nb := _bucket_grid.x * _bucket_grid.y
	return (2 * nb + 1 + _nmax) * 4


## (Re)creates the buffers, with `cells` sites spread evenly over the frame (by the R2
## low-discrepancy sequence) and the rest of the slots free for splits.
func _allocate(size: Vector2i, fit: Vector2i) -> void:
	_free_buffers()
	_size = size
	_fit = fit
	_cells_allocated = cells
	_nmax = _slots()
	var aspect := float(size.x) / size.y
	_bucket_side = _bucket_side_for(size)
	_bucket_grid = _bucket_layout(size)

	var sites := PackedByteArray()
	sites.resize(_nmax * SITE_BYTES)
	var fills := PackedByteArray()
	fills.resize(_nmax * FILL_BYTES)
	for k in _nmax:
		var o := k * SITE_BYTES
		var pos := Vector2(fmod(0.5 + k * 0.7548776662, 1.0) * aspect, fmod(0.5 + k * 0.5698402910, 1.0))
		sites.encode_float(o, pos.x)
		sites.encode_float(o + 4, pos.y)
		sites.encode_u32(o + 28, 1 if k < cells else 0)
		fills.encode_float(k * FILL_BYTES + 12, -1.0)
	_sites = _rd.storage_buffer_create(sites.size(), sites)
	_fills = _rd.storage_buffer_create(fills.size(), fills)
	_stats = _zeroed_storage_buffer(_nmax * STATS_STRIDE * 4)
	_samples = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_ids = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_buckets = _zeroed_storage_buffer(_bucket_bytes())
	_dummy = _zeroed_storage_buffer(16)


func _allocate_jfa(size: Vector2i) -> void:
	for rid in [_jfa_a, _jfa_b]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_jfa_size = size
	_jfa_a = _zeroed_storage_buffer(size.x * size.y * 4)
	_jfa_b = _zeroed_storage_buffer(size.x * size.y * 4)
	_jfa_final = _jfa_a


func _free_buffers() -> void:
	for rid in [_sites, _fills, _stats, _samples, _ids, _buckets, _dummy, _jfa_a, _jfa_b]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_sites = RID()
	_jfa_a = RID()
	_jfa_b = RID()
	_jfa_final = RID()
	_jfa_size = Vector2i.ZERO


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
			_times_file.store_line("# frame cells method size " + " ".join(PASSES.slice(0, PASSES.size() - 1)) + " total (ms)")


func _stamp(pass_name: String) -> void:
	if _times_file:
		_rd.capture_timestamp("voronoi_" + pass_name)


## The GPU time of each pass, from the timestamps of some frames ago, as a line
## "<frame> <cells> <method> <WxH> <ms per pass...> <total>".
func _log_pass_times() -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("voronoi_"):
			t[name.substr(8)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != PASSES.size():
		return
	var line := "%d %d %s %dx%d" % [_rd.get_captured_timestamps_frame(), cells, Method.keys()[method], _size.x, _size.y]
	for p in PASSES.size() - 1:
		line += " %.4f" % ((t[PASSES[p + 1]] - t[PASSES[p]]) / 1.0e6)
	line += " %.4f" % ((t["end"] - t["prep"]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
