@tool
class_name DelaunayEffect
extends PostFXEffect
## The screen cut into the Delaunay triangles of a few hundred moving vertices, each
## triangle filled by the linear interpolation of its three vertex colours: a low-poly look.
## Where the Voronoi partition fits its sites so that the cell *boundaries* lie on the
## edges, which puts the sites inside the objects, here the *vertices* are fitted to lie on
## the edges and corners, so the triangles' sides run along them. Every frame the vertices
## take a step down the gradient of the fill's error, their colours a step of the
## least-squares fit, vertices are born where the error is worst and retired where they
## cost least, a few at a time; the frame's corners and vertices sliding along its sides
## keep the whole frame covered. All on the GPU, with no readback. Each frame:
##   1. partition_prep.glsl: the frame's colour and edge strength on a coarse fit grid;
##   2. delaunay_stats.glsl: each fit sample's triangle, the fill's residual, and the
##      per-vertex sums of the colour fit and the energy's gradient;
##   3. delaunay_update.glsl: a Jacobi step of each colour and a descent step of each vertex;
##   4. delaunay_spawn.glsl: a few births and deaths, to keep the count;
##   5. voronoi_grid.glsl: the vertices sorted into buckets;
##   6. delaunay_tri.glsl: the Delaunay triangulation, as a fan round each vertex;
##   7. delaunay.glsl draws every pixel from its triangle.
## See "Delaunay partition" in the README.
##
## PARTITION_PASS_TIMES=<file> writes each pass's GPU time a frame, from timestamps, and
## PARTITION_SET="name=value,..." overrides parameters, both for measuring.

enum FillMode { LINEAR, FLAT }
enum View { NONE, PASS_THROUGH, TRIANGLES, VERTICES, EDGES, RESIDUAL }

const FillStyle := preload("res://Experiments/Partition/partition_fill_style.gd")
const DIR := "res://Experiments/Partition/delaunay/"
const PREP_SHADER := "res://Experiments/Partition/partition_prep.glsl"
const GRID_SHADER := "res://Experiments/Partition/voronoi/voronoi_grid.glsl"
const SITE_BYTES := 32
## delaunay_inc.glslinc's FSTRIDE and ASTRIDE, and its control block.
const FSTRIDE := 20
const ASTRIDE := 12
const CONTROL_INTS := 8
## The fit grid's most samples, for delaunay_inc.glslinc's SEED_BITS.
const MAX_SAMPLES := 262143
const KIND_FREE := 0
const KIND_LEFT := 1
const KIND_RIGHT := 2
const KIND_TOP := 3
const KIND_BOTTOM := 4
const KIND_CORNER := 5
## Vertices to a group in delaunay_tri.glsl's fan pass (its VPG).
const TRI_VPG := 4
const PASSES := ["prep", "stats", "update", "grid", "tri", "check", "draw", "end"]

@export_group("Vertices")
## How many free vertices to keep, beside those on the frame's sides and corners. They are
## born and retired around this count.
@export_range(16, 4096, 1) var vertices := 256
## Rows of the fit grid the triangles are fitted to, whatever the resolution.
@export_range(90, 540, 1) var fit_rows := 270

@export_group("Fill")
## LINEAR fills each triangle with the linear interpolation of its vertex colours (the fill
## that is fitted); FLAT with their mean, for facets with hard edges.
@export var fill_mode := FillMode.LINEAR
## Share of the colour fit's step taken a frame (the Jacobi step's damping): 1 the whole
## step, lower drifts more slowly.
@export_range(0.05, 1.0, 0.01) var color_rate := 0.5
@export_range(0.0, 2.0, 0.01) var saturation := 1.0

@export_group("Motion")
## Turn off to freeze the vertices where they are; the colours are still fitted.
@export var adapt := true
## The most a vertex moves a frame, in pixels of a 1080-high frame, for a vertex whose edges
## are of the typical length (the frame over `vertices`); longer edges move faster, shorter
## ones slower, within 4x.
@export_range(0.0, 10.0, 0.05) var speed := 1.5
## Share of the gradient's running mean kept a frame (momentum).
@export_range(0.0, 0.99, 0.01) var momentum := 0.85
## Share of the gradient's running mean square kept a frame.
@export_range(0.0, 0.999, 0.001) var scale_smoothing := 0.95
## Gradients below this (error x height units) are not scaled up to full speed.
@export_range(0.0, 0.1, 0.0001) var grad_floor := 0.0005
## Pull of triangle edges onto edges of the picture (depth, normals, colour), against the
## colour fit.
@export_range(0.0, 1.0, 0.0001) var edge_weight := 0.002
## Half-width of the band along each triangle edge that the edge term is taken over, in fit
## samples.
@export_range(1.0, 8.0, 0.5) var band := 2.0
## Angles below this are penalised, so the vertices do not form slivers.
@export_range(0.0, 40.0, 0.5) var min_angle_degrees := 15.0
## Weight of that penalty against the colour fit.
@export_range(0.0, 1.0, 0.001) var sliver_weight := 0.02

@export_group("Births and deaths")
## Most vertices born, and most retired, in one round.
@export_range(1, 64, 1) var max_changes := 4
## Frames between swaps (one vertex born, one retired) at the target count; 0 never swaps.
@export_range(0, 600, 1) var swap_interval := 4
## A birth's residual has to be this many times the retired vertex's removal cost.
@export_range(1.0, 20.0, 0.1) var swap_ratio := 3.0
## Frames a new vertex is left alone before it may be retired.
@export_range(0, 600, 1) var min_age := 45
## Frames a dying vertex takes to collapse onto its nearest neighbour.
@export_range(1, 240, 1) var fade_frames := 20
## Start again from vertices spread evenly when the camera cuts: turns more than
## cut_degrees or moves more than cut_metres in a frame. Otherwise the last shot's vertices
## linger in the new one, clustered where its objects were, until births and deaths have
## moved them.
@export var reset_on_cut := true
@export_range(1.0, 180.0, 1.0) var cut_degrees := 20.0
@export_range(0.1, 100.0, 0.1) var cut_metres := 4.0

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
## Width of a dark wire along the triangle edges, in pixels of a 1080-high frame; 0 none.
@export_range(0.0, 8.0, 0.25) var line_px := 0.0
@export_range(0.0, 1.0, 0.01) var line_darkening := 0.5

@export_group("Fill style")
## How each triangle is drawn (partition_fill_style.glslinc): SMOOTH its linear fill;
## PALETTE in flat bands of the EARTH_16 palette (its scenes set the tonemapper to Linear);
## HALFTONE as dots and HATCH as strokes along the slope, of the fill's two end colours.
@export var fill_style: FillStyle.Style = FillStyle.Style.SMOOTH
## Period of the HALFTONE and HATCH patterns, in pixels of a 1080-high frame.
@export_range(2.0, 32.0, 0.5) var pattern_px := 6.0
## PALETTE: how many flat bands a triangle's gradient is cut into.
@export_range(1, 8, 1) var palette_bands := 3
## PALETTE: the scene's exposure and ACES white, applied before choosing (as TetrominoPalette).
@export_range(0.1, 4.0, 0.01) var palette_exposure := 0.85
@export_range(1.0, 16.0, 0.01) var palette_white := 3.29

@export_group("Debug")
## TRIANGLES colours each triangle at random, VERTICES marks the vertices (born green,
## dying red, the sides' grey), EDGES shows the edge strength, RESIDUAL each pixel's error.
@export var view := View.NONE

var _shaders := {}
var _pipelines := {}
var _sites: RID
var _infos: RID
var _colors: RID
var _fans: RID
var _acc: RID
var _samples: RID
var _fitted: RID
var _buckets: RID
var _control: RID
var _size := Vector2i.ZERO
var _fit := Vector2i.ZERO
var _nmax := 0
var _vertices_allocated := 0
var _bucket_grid := Vector2i.ZERO
var _bucket_side := 1.0
var _env_checked := false
var _times_file: FileAccess
var _census := "0 0 0 0 0 0"
var _last_camera := Transform3D()
var _has_camera := false
var _cut := false


func tonemaps_itself() -> bool:
	return fill_style == FillStyle.Style.PALETTE


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	palette_exposure = scene_exposure
	palette_white = scene_white


func _get_shader_path() -> String:
	return DIR + "delaunay.glsl"


## Worked out from the size and the parameters, not from the buffers, because PostFXEffect
## asks for them before _before_render has (re)allocated the buffers for a changed size.
func _get_params() -> PackedFloat32Array:
	_check_env()
	var size := _raster_size
	var scale := size.y / 1080.0
	var grid := _bucket_layout(size)
	var fit := _fit_grid(size)
	return PackedFloat32Array([
		_slots(size), grid.x, grid.y, _bucket_side_for(size),
		view, line_px * scale, line_darkening, saturation,
		fit.x, fit.y, min_age, fill_mode,
	] + FillStyle.params(fill_style, pattern_px, palette_bands,
			-1.0 if input_is_display else palette_exposure, palette_white, size.y))


## The vertices on the frame's sides: per side of the frame, as many as a triangulation of
## the typical edge length would put along it, halved, and at least one.
func _side_counts(size: Vector2i) -> Vector2i:
	var aspect := float(size.x) / maxi(size.y, 1)
	var edge := _typical_edge(aspect)
	return Vector2i(maxi(1, int(aspect / edge * 0.5)), maxi(1, int(1.0 / edge * 0.5)))


func _border_count(size: Vector2i) -> int:
	var sides := _side_counts(size)
	return 4 + 2 * sides.x + 2 * sides.y


## Slots: the sides' and corners' vertices, the free ones, and room for births while the
## retired ones are still collapsing.
func _slots(size: Vector2i) -> int:
	return _border_count(size) + vertices + maxi(32, vertices / 4)


## The edge length of an equilateral triangulation of the frame with `vertices` vertices.
func _typical_edge(aspect: float) -> float:
	return sqrt(2.0 * aspect / (sqrt(3.0) * vertices))


## fit_rows rows, fewer if the grid would hold more samples than a seed can index.
func _fit_grid(size: Vector2i) -> Vector2i:
	var aspect := float(size.x) / maxi(size.y, 1)
	var rows := fit_rows
	while rows > 16 and ceili(rows * aspect) * rows > MAX_SAMPLES:
		rows -= 1
	return Vector2i(ceili(rows * aspect), rows)


## Buckets about the size of a vertex's share of the frame, so a bucket holds about one.
func _bucket_side_for(size: Vector2i) -> float:
	var aspect := float(size.x) / maxi(size.y, 1)
	return sqrt(aspect / (vertices + _border_count(size)))


func _bucket_layout(size: Vector2i) -> Vector2i:
	var side := _bucket_side_for(size)
	return Vector2i(ceili(float(size.x) / maxi(size.y, 1) / side), ceili(1.0 / side))


func _all_buffers() -> Array:
	return [_sites, _infos, _colors, _fans, _acc, _samples, _fitted, _buckets, _control]


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so the buffers are freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_sites, _infos, _colors, _fans, _acc, _samples, _fitted, _buckets, _control]:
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
		_rd.capture_timestamp("delaunay_end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	_check_env()
	if not _ensure_passes():
		return
	var fit := _fit_grid(size)
	if size != _size or fit != _fit or vertices != _vertices_allocated or not _sites.is_valid():
		_allocate(size, fit)
	elif _cut:
		_reset_state()
	_cut = false
	_log_pass_times()

	var aspect := float(size.x) / size.y
	var rows := fit.y
	var sample_area := 1.0 / (rows * rows)
	var edge := _typical_edge(aspect)
	var fit_groups := Vector2i((fit.x + 7) / 8, (fit.y + 7) / 8)
	var vertex_groups := Vector2i((_nmax + 63) / 64, 1)

	_rd.buffer_clear(_acc, 0, _nmax * ASTRIDE * 4)
	_rd.buffer_clear(_control, 0, CONTROL_INTS * 4)

	_stamp("prep")
	var prep_uniforms := uniforms.duplicate()
	prep_uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_samples]))
	_dispatch("prep", prep_uniforms, [
		size.x, size.y, 0.0, frame,
		fit.x, fit.y, float(size.y) / rows, 0.0,
		depth_edge, normal_edge, color_edge, edge_smoothing,
	], fit_groups, true)

	_stamp("stats")
	_dispatch("stats", _storage([_samples, _sites, _buckets, _fans, _colors, _acc, _fitted, _control]), [
		fit.x, fit.y, 0.0, _nmax,
		_bucket_grid.x, _bucket_grid.y, _bucket_side, 0.0,
		band / rows, edge_weight, 0.25 * edge, 0.0,
	], fit_groups)

	_stamp("update")
	_dispatch("update", _storage([_sites, _infos, _colors, _acc, _fans, _samples]), [
		_nmax, sample_area, speed / 1080.0, color_rate,
		momentum, scale_smoothing, grad_floor * edge, sliver_weight,
		aspect, edge, 2.0 / 1080.0, fit.x,
		fit.y, deg_to_rad(min_angle_degrees), 1.0 if adapt else 0.0, 0.0,
	], vertex_groups)
	if adapt:
		var swap := 1.0 if swap_interval > 0 and frame % swap_interval == 0 else 0.0
		_dispatch("spawn", _storage([_sites, _infos, _colors, _acc, _fans, _fitted, _control]), [
			_nmax, vertices, min_age, swap,
			swap_ratio, max_changes, fade_frames, 0.0,
			fit.x, fit.y, 0.0, 0.0,
		], Vector2i(1, 1))

	_stamp("grid")
	var grid_storage := _storage([_sites, _buckets])
	var grid_params := [_nmax, _bucket_grid.x, _bucket_grid.y, _bucket_side]
	_rd.buffer_clear(_buckets, 0, _bucket_bytes())
	_dispatch("grid", grid_storage, grid_params + [0.0, 0, 0, 0], Vector2i((_nmax + 255) / 256, 1))
	_dispatch("grid", grid_storage, grid_params + [1.0, 0, 0, 0], Vector2i(1, 1))
	_dispatch("grid", grid_storage, grid_params + [2.0, 0, 0, 0], Vector2i((_nmax + 255) / 256, 1))

	_stamp("tri")
	var tri_storage := _storage([_sites, _buckets, _fans, _control, _infos])
	var tri_params := [_nmax, _bucket_grid.x, _bucket_grid.y, _bucket_side]
	# The fans: 4 vertices to a group of 64, each searched and wrapped by 16 threads, so that
	# a few hundred vertices still spread over all of the GPU's multiprocessors and the long
	# search of a vertex in an empty stretch is shared. The check: a thread per vertex.
	_dispatch("tri", tri_storage, tri_params + [0.0, aspect, 0, 0], Vector2i((_nmax + TRI_VPG - 1) / TRI_VPG, 1))
	_stamp("check")
	_dispatch("tri", tri_storage, tri_params + [1.0, aspect, 0, 0], Vector2i((_nmax + 63) / 64, 1))
	_stamp("draw")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _sites.is_valid():
		return []
	var extra: Array[RDUniform] = []
	var ids := [_sites, _colors, _buckets, _fans, _samples, _infos]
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
		"stats": DIR + "delaunay_stats.glsl",
		"update": DIR + "delaunay_update.glsl",
		"spawn": DIR + "delaunay_spawn.glsl",
		"grid": GRID_SHADER,
		"tri": DIR + "delaunay_tri.glsl",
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


## (Re)creates the buffers, and starts the vertices afresh (_reset_state).
func _allocate(size: Vector2i, fit: Vector2i) -> void:
	_free_buffers()
	_size = size
	_fit = fit
	_vertices_allocated = vertices
	_nmax = _slots(size)
	_bucket_side = _bucket_side_for(size)
	_bucket_grid = _bucket_layout(size)
	_sites = _zeroed_storage_buffer(_nmax * SITE_BYTES)
	_infos = _zeroed_storage_buffer(_nmax * 16)
	_colors = _zeroed_storage_buffer(_nmax * 16)
	_fans = _zeroed_storage_buffer(_nmax * FSTRIDE * 4)
	_acc = _zeroed_storage_buffer(_nmax * ASTRIDE * 4)
	_samples = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_fitted = _zeroed_storage_buffer(fit.x * fit.y * 16)
	_buckets = _zeroed_storage_buffer(_bucket_bytes())
	_control = _zeroed_storage_buffer(CONTROL_INTS * 4)
	_reset_state()


## The vertices as at the start: the four corners, the sides' vertices evenly spaced (with a
## little jitter, so that no four are on one circle), `vertices` free ones spread over the
## frame by the R2 low-discrepancy sequence, and the rest of the slots free for births. The
## colours are unset, and each takes the fit sample under it on the next frame; the fans
## are empty until the triangulation pass at the end of that frame.
func _reset_state() -> void:
	var aspect := float(_size.x) / _size.y
	var positions: Array[Vector2] = []
	var kinds: Array[int] = []
	for c in [Vector2(0, 0), Vector2(aspect, 0), Vector2(0, 1), Vector2(aspect, 1)]:
		positions.append(c)
		kinds.append(KIND_CORNER)
	var sides := _side_counts(_size)
	for k in sides.x:
		var x := (k + 0.5 + 0.1 * sin(k * 12.9898)) / sides.x * aspect
		positions.append(Vector2(x, 0.0))
		kinds.append(KIND_TOP)
		positions.append(Vector2(clampf(x + 0.37 / sides.x, 0.01, aspect - 0.01), 1.0))
		kinds.append(KIND_BOTTOM)
	for k in sides.y:
		var y := (k + 0.5 + 0.1 * sin(k * 78.233)) / sides.y
		positions.append(Vector2(0.0, y))
		kinds.append(KIND_LEFT)
		positions.append(Vector2(aspect, clampf(y + 0.29 / sides.y, 0.01, 0.99)))
		kinds.append(KIND_RIGHT)
	for k in vertices:
		var p := Vector2(fmod(0.5 + k * 0.7548776662, 1.0) * aspect, fmod(0.5 + k * 0.5698402910, 1.0))
		positions.append(p.clamp(Vector2(0.01, 0.01), Vector2(aspect - 0.01, 0.99)))
		kinds.append(KIND_FREE)

	var sites := PackedByteArray()
	sites.resize(_nmax * SITE_BYTES)
	var infos := PackedByteArray()
	infos.resize(_nmax * 16)
	var colors := PackedByteArray()
	colors.resize(_nmax * 16)
	var fans := PackedByteArray()
	fans.resize(_nmax * FSTRIDE * 4)
	for k in _nmax:
		colors.encode_float(k * 16 + 12, -1.0)
		infos.encode_s32(k * 16 + 4, -1)
		fans.encode_s32((k * FSTRIDE + 2) * 4, -1)
		if k < positions.size():
			sites.encode_float(k * SITE_BYTES, positions[k].x)
			sites.encode_float(k * SITE_BYTES + 4, positions[k].y)
			# Old enough to be a source of births and to be retired at once.
			sites.encode_float(k * SITE_BYTES + 24, 60.0)
			sites.encode_u32(k * SITE_BYTES + 28, 1)
			infos.encode_s32(k * 16, kinds[k])
	_rd.buffer_update(_sites, 0, sites.size(), sites)
	_rd.buffer_update(_infos, 0, infos.size(), infos)
	_rd.buffer_update(_colors, 0, colors.size(), colors)
	_rd.buffer_update(_fans, 0, fans.size(), fans)
	# The buckets of the last frame's vertices would send the first searches astray.
	_rd.buffer_clear(_buckets, 0, _bucket_bytes())


func _free_buffers() -> void:
	for rid in _all_buffers():
		if rid.is_valid():
			_rd.free_rid(rid)
	_sites = RID()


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
			_times_file.store_line("# frame vertices size live triangles mismatched truncated open walk_fail "
					+ " ".join(PASSES.slice(0, PASSES.size() - 1)) + " total (ms)")


func _stamp(pass_name: String) -> void:
	if _times_file:
		_rd.capture_timestamp("delaunay_" + pass_name)


## The GPU time of each pass, from the timestamps of some frames ago, as a line
## "<frame> <target> <WxH> <live> <triangles> <mismatched> <truncated> <open> <walk_fail>
## <ms per pass...> <total>". The counters are read back from the GPU every 15 frames, only
## when measuring: the effect itself never reads anything back. `mismatched` counts the
## fan triangles not found in their other corners' fans, `open` the free vertices whose fan
## did not close, `walk_fail` the fit samples whose walk found no triangle.
func _log_pass_times() -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("delaunay_"):
			t[name.substr(9)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != PASSES.size():
		return
	var frame := _rd.get_captured_timestamps_frame()
	if frame % 15 == 0 and _control.is_valid():
		var c := _rd.buffer_get_data(_control, 0, CONTROL_INTS * 4)
		# CTL_LIVE, CTL_TRIANGLES, CTL_FAN_MISMATCH, CTL_TRUNCATED, CTL_OPEN, CTL_WALK_FAIL
		_census = "%d %d %d %d %d %d" % [c.decode_s32(12), c.decode_s32(0), c.decode_s32(4),
				c.decode_s32(8), c.decode_s32(20), c.decode_s32(16)]
	var line := "%d %d %dx%d %s" % [frame, vertices, _size.x, _size.y, _census]
	for p in PASSES.size() - 1:
		line += " %.4f" % ((t[PASSES[p + 1]] - t[PASSES[p]]) / 1.0e6)
	line += " %.4f" % ((t["end"] - t["prep"]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
