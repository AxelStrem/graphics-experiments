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
## With a mask, the pixels outside it stay where they are and only the others are sorted. The
## path list is then split into the two each frame, with one pass of the sort.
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
enum SkyMask { ALL, LEAVE_OUT, ONLY }
enum View { NONE, PASS_THROUGH, GRAINS }

const DIR := "res://Experiments/PixelSort/"
const PixelSorter := preload("res://Experiments/PixelSort/pixel_sorter.gd")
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

@export_group("Mask")
## Only pixels between these two grey levels are sorted (0 black, 1 white and everything
## brighter), in steps of 1/255.
@export_range(0.0, 1.0, 0.005) var low := 0.0
@export_range(0.0, 1.0, 0.005) var high := 1.0
## Sort the pixels outside the two levels instead.
@export var invert := false
@export var sky := SkyMask.ALL

@export_group("Look")
## Blend from the frame as it was (0) to the sorted one (1).
@export_range(0.0, 1.0, 0.01) var amount := 1.0
## Width of a dark line between grains, in pixels of a 1080-high frame; 0 none.
@export_range(0.0, 8.0, 0.25) var line_px := 0.0
@export_range(0.0, 1.0, 0.01) var line_darkening := 0.5

@export_group("Debug")
## GRAINS colours each grain at random.
@export var view := View.NONE

var _sorter := PixelSorter.new()
var _grain_ids: RID
var _path: RID
## The path list with the pixels outside the mask moved to its end.
var _masked_path: RID
var _size := Vector2i.ZERO
## What the path list was last sorted for.
var _path_state := PackedFloat32Array()
var _ready := false


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return DIR + "pixel_sort.glsl"


## Laid out as pixel_sort_inc.glslinc reads them.
func _get_params() -> PackedFloat32Array:
	_sorter.read_env(self, PASSES)
	var scale := _raster_size.y / 1080.0
	var grid := _grid()
	var masked := _masked()
	var grain_bits := _bits(_grain_count(grid) + (1 if masked else 0))
	var kind := mini(grains, Grains.SQUARES)
	var phase := fmod(float(_frame) / drift_frames, 1.0) if drift_frames > 0 else 0.0
	var reshuffles := _frame / reshuffle_frames if reshuffle_frames > 0 else 0
	return PackedFloat32Array([
		grid.x, grid.y, kind + 8 * path, line_darkening,
		maxf(pitch_px * scale, 1.0), deg_to_rad(angle_degrees), angle_random, jitter,
		sort_by + (8 if descending else 0) + 16 * hue_bits, view + 4 * _mask_bits(masked), grain_bits, _sort_passes(grain_bits) * 8 - grain_bits,
		phase, (seed + reshuffles) % 100000, amount, line_px * scale,
	])


func _masked() -> bool:
	return low > 0.0 or high < 1.0 or invert or sky != SkyMask.ALL


## As pixel_sort_inc.glslinc unpacks them, above the view's two bits.
func _mask_bits(masked: bool) -> int:
	return (1 if invert else 0) + 2 * sky + (8 if masked else 0) + 16 * roundi(low * 255.0) + 4096 * roundi(high * 255.0)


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
	# The sorter frees its own.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_grain_ids, _path, _masked_path]:
			if rid.is_valid():
				_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_sorter.stamp("copy")
	super(callback_type, render_data)
	_sorter.stamp("end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	if not _ready:
		_ready = _sorter.setup(_rd, _load_shader, {"keys": DIR + "pixel_sort_keys.glsl"})
		_failed = not _ready
	if _failed:
		return
	if size != _size or not _path.is_valid():
		_allocate(size)
	_sorter.log_times("%d" % count, size)
	var pixels := size.x * size.y
	var grain_bits := int(_push[4 + 10])
	var key_bits := int(_push[4 + 11])

	_sorter.stamp("path")
	# The parameters the path list depends on: the grid, the path, the bits and the motion.
	var state := _push.slice(4, 7) + _push.slice(8, 12) + _push.slice(14, 15) + _push.slice(16, 18)
	if state != _path_state:
		_path_state = state
		_make_keys(size, uniforms, 0)
		_sorter.sort(4)
		_rd.buffer_copy(_sorter.values, _path, 0, 0, pixels * 4)
		if _sorter.checking:
			_sorter.check("path", 0, mini(32 - grain_bits, 31), _grain_ids, 20, _sorter.values, 1 << 20, frame)
	if _masked():
		if not _masked_path.is_valid():
			_masked_path = _zeroed_storage_buffer(pixels * 4)
		_make_keys(size, uniforms, 2)
		_sorter.sort(1)
		_rd.buffer_copy(_sorter.values, _masked_path, pixels * 4, 0, pixels * 4)

	_sorter.stamp("keys")
	_make_keys(size, uniforms, 1)
	_sorter.stamp("sort")
	var passes := (grain_bits + key_bits) / 8
	_sorter.sort(passes)
	if _sorter.checking and frame % 60 == 1:
		_sorter.check("colour", pixels * (passes % 2), key_bits, _grain_ids, 20, _path_in_use(),
				(1 << grain_bits) - 1 if _masked() else 1 << 20, frame)
	_sorter.stamp("write")


func _path_in_use() -> RID:
	return _masked_path if _masked() and _masked_path.is_valid() else _path


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _path.is_valid():
		return []
	return PixelSorter.storage([_path_in_use(), _sorter.values, _grain_ids], 5)


## Fills the first half of the sorter's lists: for the path (which 0), the colours (1) or the
## mask (2).
func _make_keys(size: Vector2i, uniforms: Array[RDUniform], which: int) -> void:
	var push := _push.duplicate()
	push[2] = which
	_sorter.dispatch("keys", uniforms + PixelSorter.storage([_grain_ids, _sorter.keys, _sorter.values, _path], 5),
			push.to_byte_array(), Vector2i((size.x + 7) / 8, (size.y + 7) / 8))


## 24 bytes a pixel with the sorter's 16: 50 MB at 1080p, 199 MB at 4K. A mask adds 4.
func _allocate(size: Vector2i) -> void:
	for rid in [_grain_ids, _path, _masked_path]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_masked_path = RID()
	_size = size
	_path_state = PackedFloat32Array()
	var pixels := size.x * size.y
	_sorter.allocate(pixels)
	_grain_ids = _zeroed_storage_buffer(pixels * 4)
	_path = _zeroed_storage_buffer(pixels * 4)
