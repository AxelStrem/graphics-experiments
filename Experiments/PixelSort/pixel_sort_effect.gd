@tool
class_name PixelSortEffect
extends PostFXEffect
## Pixel sorting: the screen is divided into grains, and inside each the frame's pixels are
## moved so that they lie in order of brightness (or hue, ...) along a path through the
## grain, such as a spiral from its centre. No colour is made or lost.
##
## One sort does it for any division of the screen. Two lists of all pixels are kept:
##   path    by (grain, place along the grain's path): only sorted again when the grains
##           change, as it does not depend on the picture;
##   colour  by (grain, colour key): sorted every frame.
## A grain has the same stretch of both lists, so the i-th pixel of the first gets the colour
## of the i-th of the second. Each frame:
##   1. pixel_sort_keys.glsl: a key a pixel;
##   2. GDGS's radix sort (addons/gdgs, used as it is), 8 bits a pass;
##   3. pixel_sort.glsl: the colours written along the paths.
##
## PIXELSORT_SET="name=value,..." overrides parameters, PIXELSORT_PASS_TIMES=<file> writes
## each pass's GPU time a frame, and PIXELSORT_CHECK=1 counts faults in the sorts and prints
## them every 60 frames; all for measuring.

## TRIANGLES: a jittered grid cut along random diagonals. VORONOI: cells of jittered sites.
## SQUARES: a plain grid. SCREEN: the whole frame as one grain.
enum Grains { TRIANGLES, VORONOI, SQUARES, SCREEN }
## SPIRAL: round, from the grain's centre outwards. INSET: a spiral in the shape of the
## grain's own outline. LINEAR: across the grain. HILBERT: a space-filling curve.
enum Path { SPIRAL, INSET, LINEAR, HILBERT }
enum SortKey { BRIGHTNESS, HUE, SATURATION, DEPTH }
enum View { NONE, PASS_THROUGH, GRAINS }

const DIR := "res://Experiments/PixelSort/"
const SORT_DIR := "res://addons/gdgs/runtime/render/compute/shaders/radix_sort_"
## Keys a workgroup of the radix sort takes, and its histogram buffer: a count, 4 global
## histograms and room for 4096 partitions' (16.7M pixels), 256 bins each.
const SORT_PARTITION := 4096
const SORT_HISTOGRAM_HEAD := 4 * (1 + 4 * 256)
const SORT_HISTOGRAM_BYTES := SORT_HISTOGRAM_HEAD + 4 * 4096 * 256
## Fewest bits of colour key: 256 levels a stop of brightness.
const MIN_KEY_BITS := 12
const PASSES := ["copy", "path", "keys", "sort", "write", "end"]

@export_group("Grains")
@export var grains := Grains.TRIANGLES
## About how many grains the frame is divided into.
@export_range(1, 16384, 1) var count := 512
## How far the grid's points are moved from their places: 0 regular, 1 the most.
@export_range(0.0, 1.0, 0.01) var jitter := 1.0
@export_range(0, 1000, 1) var seed := 1
## Frames in which each point of the grid goes once round its place, so that the grains
## slowly change shape; 0 keeps them still. While they move, the paths are sorted every frame.
@export_range(0, 7200, 1) var drift_frames := 0
## Frames between new random divisions; 0 never.
@export_range(0, 7200, 1) var reshuffle_frames := 0

@export_group("Path")
@export var path := Path.SPIRAL
## Distance between the spirals' turns, in pixels of a 1080-high frame. At 1 the turns are
## not seen, and the colours lie in rings; wide ones show as arms.
@export_range(1.0, 100.0, 0.5) var pitch_px := 1.0
## LINEAR: the direction the key grows in, and how much of a full turn is added at random
## for each grain.
@export_range(-180.0, 180.0, 1.0) var angle_degrees := 90.0
@export_range(0.0, 1.0, 0.01) var angle_random := 0.0

@export_group("Order")
@export var sort_by := SortKey.BRIGHTNESS
## Off, the lowest key is at the path's start (a spiral's centre is dark); on, the highest.
@export var descending := false
## BRIGHTNESS: how many of the key's low bits hold the hue instead. Pixels of nearly the same
## brightness then lie by hue, in patches, rather than mixed at random; each bit halves the
## levels of brightness told apart.
@export_range(0, 10, 1) var hue_bits := 0

@export_group("Look")
## Blend from the frame as it was (0) to the sorted one (1).
@export_range(0.0, 1.0, 0.01) var amount := 1.0
## Width of a dark line between grains, in pixels of a 1080-high frame; 0 none.
@export_range(0.0, 8.0, 0.25) var line_px := 0.0
@export_range(0.0, 1.0, 0.01) var line_darkening := 0.5

@export_group("Debug")
## GRAINS colours each grain at random.
@export var view := View.NONE

var _shaders := {}
var _pipelines := {}
## Two halves each: the sort goes from one to the other and back.
var _keys: RID
var _values: RID
var _histogram: RID
var _grain_ids: RID
var _path: RID
var _seen: RID
var _faults: RID
var _size := Vector2i.ZERO
## What the path list was last sorted for.
var _path_state := PackedFloat32Array()
var _env_checked := false
var _check := false
var _times_file: FileAccess


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return DIR + "pixel_sort.glsl"


## Laid out as pixel_sort_inc.glslinc reads them.
func _get_params() -> PackedFloat32Array:
	_check_env()
	var scale := _raster_size.y / 1080.0
	var grid := _grid()
	var grain_bits := _bits(_grain_count(grid))
	var kind := mini(grains, Grains.SQUARES)
	var phase := fmod(float(_frame) / drift_frames, 1.0) if drift_frames > 0 else 0.0
	var reshuffles := _frame / reshuffle_frames if reshuffle_frames > 0 else 0
	return PackedFloat32Array([
		grid.x, grid.y, kind + 8 * path, line_darkening,
		maxf(pitch_px * scale, 1.0), deg_to_rad(angle_degrees), angle_random, jitter,
		sort_by + (8 if descending else 0) + 16 * hue_bits, view, grain_bits, _sort_passes(grain_bits) * 8 - grain_bits,
		phase, (seed + reshuffles) % 100000, amount, line_px * scale,
	])


## The grid the grains come from, of about square cells: two triangles a cell, or one grain.
func _grid() -> Vector2i:
	if grains == Grains.SCREEN:
		return Vector2i.ONE
	var cells := maxf(count / (2.0 if grains == Grains.TRIANGLES else 1.0), 1.0)
	var side := sqrt(float(_raster_size.x) * _raster_size.y / cells)
	return Vector2i(maxi(roundi(_raster_size.x / side), 1), maxi(roundi(_raster_size.y / side), 1))


## How many grain numbers there are, with the rim of grains that reach in over the border.
func _grain_count(grid: Vector2i) -> int:
	match grains:
		Grains.TRIANGLES:
			return (grid.x + 2) * (grid.y + 2) * 2
		Grains.VORONOI:
			return (grid.x + 4) * (grid.y + 4)
	return grid.x * grid.y


## Bits needed for the numbers 0 to n - 1.
func _bits(n: int) -> int:
	var bits := 0
	while (1 << bits) < n:
		bits += 1
	return bits


func _sort_passes(grain_bits: int) -> int:
	return (grain_bits + MIN_KEY_BITS + 7) / 8


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so the buffers are freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_keys, _values, _histogram, _grain_ids, _path, _seen, _faults]:
			if rid.is_valid():
				_rd.free_rid(rid)
		# Freeing a shader frees the pipeline made from it.
		for rid in _shaders.values():
			_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_stamp("copy")
	super(callback_type, render_data)
	_stamp("end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	if not _ensure_passes():
		return
	if size != _size or not _keys.is_valid():
		_allocate(size)
	_log_pass_times()
	var pixels := size.x * size.y
	var grain_bits := int(_push[4 + 10])
	var key_bits := int(_push[4 + 11])

	_stamp("path")
	# The parameters the path list depends on: the grid, the path, the bits and the motion.
	var state := _push.slice(4, 7) + _push.slice(8, 12) + _push.slice(14, 15) + _push.slice(16, 18)
	if state != _path_state:
		_path_state = state
		_make_keys(size, uniforms, 0)
		_sort(pixels, 4)
		_rd.buffer_copy(_values, _path, 0, 0, pixels * 4)
		if _check:
			_check_sort("path", pixels, 0, mini(32 - grain_bits, 31), false, frame)

	_stamp("keys")
	_make_keys(size, uniforms, 1)
	_stamp("sort")
	var passes := (grain_bits + key_bits) / 8
	_sort(pixels, passes)
	if _check and frame % 60 == 1:
		_check_sort("colour", pixels, pixels * (passes % 2), key_bits, true, frame)
	_stamp("write")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _path.is_valid():
		return []
	return [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_path]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 6, [_values]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 7, [_grain_ids]),
	]


## Fills the first half of the keys and values: for the path (which 0) or the colours (1).
func _make_keys(size: Vector2i, uniforms: Array[RDUniform], which: int) -> void:
	var push := _push.duplicate()
	push[2] = which
	var with_buffers := uniforms.duplicate()
	var buffers := [_grain_ids, _keys, _values]
	for b in buffers.size():
		with_buffers.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5 + b, [buffers[b]]))
	_dispatch("keys", with_buffers, push.to_byte_array(), Vector2i((size.x + 7) / 8, (size.y + 7) / 8))


## Sorts the keys, and the values with them, by their low `passes` bytes. The result is in
## the first half of the buffers after an even number of passes and in the second after an odd.
func _sort(pixels: int, passes: int) -> void:
	_rd.buffer_clear(_histogram, 0, SORT_HISTOGRAM_HEAD)
	_rd.buffer_update(_histogram, 0, 4, PackedInt32Array([pixels]).to_byte_array())
	var partitions := Vector2i((pixels + SORT_PARTITION - 1) / SORT_PARTITION, 1)
	for p in passes:
		var from := pixels * (p % 2)
		var push := PackedInt32Array([p, from, pixels - from, 0]).to_byte_array()
		_dispatch("upsweep", _storage([_histogram, _keys]), push, partitions)
		_dispatch("spine", _storage([_histogram]), push, Vector2i(256, 1))
		_dispatch("downsweep", _storage([_histogram, _keys, _values]), push, partitions)


func _check_sort(what: String, pixels: int, offset: int, key_bits: int, has_path: bool, frame: int) -> void:
	if not _seen.is_valid():
		_seen = _zeroed_storage_buffer(pixels * 4)
		_faults = _zeroed_storage_buffer(16)
	_rd.buffer_clear(_seen, 0, pixels * 4)
	_rd.buffer_clear(_faults, 0, 16)
	for stage in 2:
		var push := PackedInt32Array([pixels, offset, key_bits, stage + (2 if has_path else 0)]).to_byte_array()
		_dispatch("check", _storage([_keys, _values, _grain_ids, _path, _seen, _faults]), push,
				Vector2i(256, (pixels + 65535) / 65536))
	var f := _rd.buffer_get_data(_faults).to_int32_array()
	print("PixelSortEffect check: frame %d, %s sort of %d pixels: %d not once, %d out of order, %d in a wrong grain, %d places of another grain" % [
			frame, what, pixels, f[0], f[1], f[2], f[3]])


func _dispatch(pass_name: String, uniforms: Array[RDUniform], push: PackedByteArray, groups: Vector2i) -> void:
	var uniform_set := UniformSetCacheRD.get_cache(_shaders[pass_name], 0, uniforms)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipelines[pass_name])
	_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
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
		"keys": DIR + "pixel_sort_keys.glsl",
		"upsweep": SORT_DIR + "upsweep.glsl",
		"spine": SORT_DIR + "spine.glsl",
		"downsweep": SORT_DIR + "downsweep.glsl",
	}
	if _check:
		paths["check"] = DIR + "pixel_sort_check.glsl"
	for pass_name in paths:
		var shader := _load_shader(paths[pass_name])
		if not shader.is_valid():
			_failed = true
			return false
		_shaders[pass_name] = shader
	for pass_name in paths:
		_pipelines[pass_name] = _rd.compute_pipeline_create(_shaders[pass_name])
	return true


## 24 bytes a pixel: 50 MB at 1080p, 199 MB at 4K.
func _allocate(size: Vector2i) -> void:
	for rid in [_keys, _values, _histogram, _grain_ids, _path, _seen, _faults]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_seen = RID()
	_faults = RID()
	_size = size
	_path_state = PackedFloat32Array()
	var pixels := size.x * size.y
	_keys = _zeroed_storage_buffer(pixels * 8)
	_values = _zeroed_storage_buffer(pixels * 8)
	_histogram = _zeroed_storage_buffer(SORT_HISTOGRAM_BYTES)
	_grain_ids = _zeroed_storage_buffer(pixels * 4)
	_path = _zeroed_storage_buffer(pixels * 4)


## The PIXELSORT_ variables, read once.
func _check_env() -> void:
	if _env_checked:
		return
	_env_checked = true
	for pair in OS.get_environment("PIXELSORT_SET").split(",", false):
		var kv := pair.split("=", true, 1)
		if kv.size() == 2:
			set(kv[0].strip_edges(), str_to_var(kv[1].strip_edges()))
	_check = OS.get_environment("PIXELSORT_CHECK") != ""
	var file := OS.get_environment("PIXELSORT_PASS_TIMES")
	if file != "":
		_times_file = FileAccess.open(file, FileAccess.WRITE)
		if _times_file:
			_times_file.store_line("# frame count size " + " ".join(PASSES.slice(0, PASSES.size() - 1)) + " total (ms)")


func _stamp(pass_name: String) -> void:
	if _times_file and _rd:
		_rd.capture_timestamp("pixelsort_" + pass_name)


## The GPU time of each pass, from the timestamps of some frames ago.
func _log_pass_times() -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("pixelsort_"):
			t[name.substr(10)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != PASSES.size():
		return
	var line := "%d %d %dx%d" % [_rd.get_captured_timestamps_frame(), count, _size.x, _size.y]
	for p in PASSES.size() - 1:
		line += " %.4f" % ((t[PASSES[p + 1]] - t[PASSES[p]]) / 1.0e6)
	line += " %.4f" % ((t["end"] - t["copy"]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
