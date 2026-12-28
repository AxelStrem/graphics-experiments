@tool
class_name PixelSortFittedEffect
extends VoronoiEffect
## Pixel sorting inside cells that follow the picture: VoronoiEffect fits its cells to the
## frame, and in place of a fill each cell gets its own pixels, sorted along a spiral in the
## shape of the cell. The cells' parameters are VoronoiEffect's; those of its fill do nothing
## here but for `line_px` and `line_darkening`.
##
## The cells move every frame, so the path list (see PixelSortEffect) is sorted every frame
## too. The PIXELSORT_ variables of pixel_sorter.gd work here, and VoronoiEffect's own.

const PixelSorter := preload("res://Experiments/PixelSort/pixel_sorter.gd")
const FITTED_DIR := "res://Experiments/PixelSort/fitted/"
const SORT_PASSES := ["copy", "fit", "path", "keys", "sort", "write", "end"]

@export_group("Order")
@export var sort_by := PixelSortEffect.SortKey.BRIGHTNESS
## Off, a cell's centre is dark; on, bright.
@export var descending := false
## BRIGHTNESS: how many of the key's low bits hold the hue instead.
@export_range(0, 10, 1) var hue_bits := 0
## Blend from the frame as it was (0) to the sorted one (1).
@export_range(0.0, 1.0, 0.01) var amount := 1.0

var _sorter := PixelSorter.new()
var _pixel_cells: RID
var _path: RID
var _sorted_size := Vector2i.ZERO
var _ready := false


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return FITTED_DIR + "pixel_sort_fitted_write.glsl"


## VoronoiEffect's, with those of its fill replaced: laid out as pixel_sort_fitted.glslinc
## reads them.
func _get_params() -> PackedFloat32Array:
	_sorter.read_env(self, SORT_PASSES)
	var params := super()
	var cell_bits := 0
	while (1 << cell_bits) < _slots():
		cell_bits += 1
	var passes := (cell_bits + PixelSortEffect.MIN_KEY_BITS + 7) / 8
	params.resize(16)
	params[10] = sort_by + (8 if descending else 0) + 16 * hue_bits
	params[11] = cell_bits
	params[12] = passes * 8 - cell_bits
	params[13] = amount
	# About a turn a pixel, so that none is seen.
	params[14] = maxf(0.5 * _raster_size.y * _bucket_side_for(_raster_size), 1.0)
	params[15] = 0.0
	return params


func _notification(what: int) -> void:
	# The method calls of the script are gone by now. The sorter frees its own.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_pixel_cells, _path]:
			if rid.is_valid():
				_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_sorter.stamp("copy")
	super(callback_type, render_data)
	_sorter.stamp("end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	if not _ready:
		_ready = _sorter.setup(_rd, _load_shader, {"keys": FITTED_DIR + "pixel_sort_fitted_keys.glsl"})
		_failed = _failed or not _ready
	if _failed:
		return
	var pixels := size.x * size.y
	if size != _sorted_size:
		_sorted_size = size
		for rid in [_pixel_cells, _path]:
			if rid.is_valid():
				_rd.free_rid(rid)
		_sorter.allocate(pixels)
		_pixel_cells = _zeroed_storage_buffer(pixels * 4)
		_path = _zeroed_storage_buffer(pixels * 4)
	_sorter.log_times("%d" % cells, size)
	_sorter.stamp("fit")
	super(size, uniforms, frame)

	var cell_bits := int(_push[4 + 11])
	var key_bits := int(_push[4 + 12])
	_sorter.stamp("path")
	_make_keys(size, uniforms, 0)
	_sorter.sort(4)
	_rd.buffer_copy(_sorter.values, _path, 0, 0, pixels * 4)
	_sorter.stamp("keys")
	_make_keys(size, uniforms, 1)
	_sorter.stamp("sort")
	var passes := (cell_bits + key_bits) / 8
	_sorter.sort(passes)
	if _sorter.checking and frame % 60 == 1:
		_sorter.check("colour", pixels * (passes % 2), key_bits, _pixel_cells, 13, _path, 1 << 13, frame)
	_sorter.stamp("write")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _path.is_valid():
		return []
	return PixelSorter.storage([_path, _sorter.values, _pixel_cells], 5)


func _make_keys(size: Vector2i, uniforms: Array[RDUniform], which: int) -> void:
	var push := _push.duplicate()
	push[2] = which
	_sorter.dispatch("keys", uniforms + PixelSorter.storage([_sites, _buckets, _pixel_cells, _sorter.keys, _sorter.values], 5),
			push.to_byte_array(), Vector2i((size.x + 7) / 8, (size.y + 7) / 8))
