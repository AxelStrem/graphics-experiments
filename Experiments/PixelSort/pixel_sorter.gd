extends RefCounted
## What the pixel sorting effects share: the lists being sorted, GDGS's radix sort run on
## them (addons/gdgs, its shaders used as they are), the check of a finished sort, and the
## compute passes an effect adds. All calls are made on the render thread.
##
## `keys` and `values` hold two halves of `pixels` numbers each. A sort reads the first and
## goes from one to the other and back, 8 bits a pass, so its result is in the first half
## after an even number of passes and in the second after an odd one. It is stable: numbers
## with equal keys stay in the order they were in. So a list sorted by one key and then by
## another is in order of the second, and of the first where the second is the same.
##
## The effects also measure and check themselves through it, by these variables:
##   PIXELSORT_SET="name=value,..."  overrides the effect's parameters;
##   PIXELSORT_PASS_TIMES=<file>     writes each pass's GPU time a frame;
##   PIXELSORT_CHECK=1               counts faults in the sorts and prints them every 60 frames.

const DIR := "res://Experiments/PixelSort/"
const SORT_DIR := "res://addons/gdgs/runtime/render/compute/shaders/radix_sort_"
## Keys a workgroup of the radix sort takes, and its histogram buffer: a count, 4 global
## histograms and room for 4096 partitions' (16.7M pixels), 256 bins each.
const PARTITION := 4096
const HISTOGRAM_HEAD := 4 * (1 + 4 * 256)
const HISTOGRAM_BYTES := HISTOGRAM_HEAD + 4 * 4096 * 256

var keys: RID
var values: RID
var pixels := 0
## PIXELSORT_CHECK is set.
var checking := false

var _rd: RenderingDevice
var _histogram: RID
var _seen: RID
var _faults: RID
var _shaders := {}
var _pipelines := {}
var _env_read := false
var _times_file: FileAccess
## The names stamped each frame, in order; the last marks the end.
var _stamps := []


## Loads the sort's shaders, and those in `extra` (pass name to path) for `dispatch`.
## `load_shader` is PostFXEffect's _load_shader. False when one of them fails.
func setup(rd: RenderingDevice, load_shader: Callable, extra: Dictionary) -> bool:
	_rd = rd
	var paths := {
		"upsweep": SORT_DIR + "upsweep.glsl",
		"spine": SORT_DIR + "spine.glsl",
		"downsweep": SORT_DIR + "downsweep.glsl",
	}
	paths.merge(extra)
	if checking:
		paths["check"] = DIR + "pixel_sort_check.glsl"
	for pass_name in paths:
		var shader: RID = load_shader.call(paths[pass_name])
		if not shader.is_valid():
			return false
		_shaders[pass_name] = shader
		_pipelines[pass_name] = _rd.compute_pipeline_create(shader)
	return true


## 16 bytes a pixel, and 4 MB.
func allocate(count: int) -> void:
	for rid in [keys, values, _histogram, _seen, _faults]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_seen = RID()
	_faults = RID()
	pixels = count
	keys = zeroed_buffer(pixels * 8)
	values = zeroed_buffer(pixels * 8)
	_histogram = zeroed_buffer(HISTOGRAM_BYTES)


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so everything is freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [keys, values, _histogram, _seen, _faults]:
			if rid.is_valid():
				_rd.free_rid(rid)
		# Freeing a shader frees the pipeline made from it.
		for rid in _shaders.values():
			_rd.free_rid(rid)


## Sorts the keys, and the values with them, by the keys' low `passes` bytes.
func sort(passes: int) -> void:
	_rd.buffer_clear(_histogram, 0, HISTOGRAM_HEAD)
	_rd.buffer_update(_histogram, 0, 4, PackedInt32Array([pixels]).to_byte_array())
	var partitions := Vector2i((pixels + PARTITION - 1) / PARTITION, 1)
	for p in passes:
		var from := pixels * (p % 2)
		var push := PackedInt32Array([p, from, pixels - from, 0]).to_byte_array()
		dispatch("upsweep", storage([_histogram, keys]), push, partitions)
		dispatch("spine", storage([_histogram]), push, Vector2i(256, 1))
		dispatch("downsweep", storage([_histogram, keys, values]), push, partitions)


## Counts on the GPU what is wrong with a finished sort and prints it. For use
## when `checking`. `groups` holds each value's group in its low
## `group_bits` bits; `path` is the list the result is written along, or invalid when
## that is the order of the numbers themselves. Groups from `skip_from` on are not compared.
func check(what: String, offset: int, key_bits: int, groups: RID, group_bits: int, path: RID, skip_from: int, frame: int) -> void:
	if not _seen.is_valid():
		_seen = zeroed_buffer(pixels * 4)
		_faults = zeroed_buffer(16)
	_rd.buffer_clear(_seen, 0, pixels * 4)
	_rd.buffer_clear(_faults, 0, 16)
	for stage in 2:
		var push := PackedInt32Array([pixels, offset, key_bits, stage + (2 if path.is_valid() else 4),
				skip_from, (1 << group_bits) - 1, 0, 0]).to_byte_array()
		dispatch("check", storage([keys, values, groups, path if path.is_valid() else groups, _seen, _faults]), push, rows())
	var f := _rd.buffer_get_data(_faults).to_int32_array()
	print("PixelSort check: frame %d, %s sort of %d pixels: %d not once, %d out of order, %d in a wrong group, %d places of another group" % [
			frame, what, pixels, f[0], f[1], f[2], f[3]])


## The workgroups of a pass over the list that has 256 threads each: in rows of 256 groups,
## as a 4K frame has more than one side may.
func rows() -> Vector2i:
	return Vector2i(256, (pixels + 65535) / 65536)


func dispatch(pass_name: String, uniforms: Array[RDUniform], push: PackedByteArray, groups: Vector2i) -> void:
	var uniform_set := UniformSetCacheRD.get_cache(_shaders[pass_name], 0, uniforms)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipelines[pass_name])
	_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	_rd.compute_list_end()


## Storage buffers at bindings `first` and up.
static func storage(buffers: Array, first := 0) -> Array[RDUniform]:
	var out: Array[RDUniform] = []
	for b in buffers.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = first + b
		u.add_id(buffers[b])
		out.append(u)
	return out


## Cleared, as PostFXEffect._zeroed_storage_buffer is and for its reason.
func zeroed_buffer(bytes: int) -> RID:
	var rid := _rd.storage_buffer_create(bytes)
	_rd.buffer_clear(rid, 0, bytes)
	return rid


## Reads the PIXELSORT_ variables, the first time it is called. `stamps` are the names the
## effect gives to `stamp` each frame, the last of them at its end.
func read_env(effect: Object, stamps: Array) -> void:
	if _env_read:
		return
	_env_read = true
	_stamps = stamps
	for pair in OS.get_environment("PIXELSORT_SET").split(",", false):
		var kv := pair.split("=", true, 1)
		if kv.size() == 2:
			effect.set(kv[0].strip_edges(), str_to_var(kv[1].strip_edges()))
	checking = OS.get_environment("PIXELSORT_CHECK") != ""
	var file := OS.get_environment("PIXELSORT_PASS_TIMES")
	if file != "":
		_times_file = FileAccess.open(file, FileAccess.WRITE)
		if _times_file:
			_times_file.store_line("# frame setting size " + " ".join(stamps.slice(0, stamps.size() - 1)) + " total (ms)")


func stamp(pass_name: String) -> void:
	if _times_file:
		RenderingServer.get_rendering_device().capture_timestamp("pixelsort_" + pass_name)


## Writes the GPU time of each pass, from the timestamps of some frames ago.
func log_times(setting: String, size: Vector2i) -> void:
	if _times_file == null:
		return
	var t := {}
	for i in _rd.get_captured_timestamps_count():
		var name := _rd.get_captured_timestamp_name(i)
		if name.begins_with("pixelsort_"):
			t[name.substr(10)] = _rd.get_captured_timestamp_gpu_time(i)
	if t.size() != _stamps.size():
		return
	var line := "%d %s %dx%d" % [_rd.get_captured_timestamps_frame(), setting, size.x, size.y]
	for p in _stamps.size() - 1:
		line += " %.4f" % ((t[_stamps[p + 1]] - t[_stamps[p]]) / 1.0e6)
	line += " %.4f" % ((t[_stamps[-1]] - t[_stamps[0]]) / 1.0e6)
	_times_file.store_line(line)
	_times_file.flush()
