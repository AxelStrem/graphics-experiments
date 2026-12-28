@tool
class_name PixelStreakEffect
extends PostFXEffect
## Pixel sorting as glitch art knows it: along lines at any angle, each run of pixels whose
## brightness lies between two levels is put in order of brightness, and the rest of the
## picture stays as it is. No colour is made or lost.
##
## Each frame:
##   1. pixel_streak_runs.glsl: each line's runs, and a colour key a pixel;
##   2. a sort of the whole screen by colour (pixel_sorter.gd);
##   3. pixel_streak_rekey.glsl and a second sort, by run. It is stable, so each run stays in
##      order of colour. A run's number is the address of its first pixel: together with the
##      colour it would not fit in the one 32-bit key the sort takes;
##   4. pixel_streak.glsl: the colours written along the lines.
##
## The PIXELSORT_ variables of pixel_sorter.gd work here too.

enum View { NONE, PASS_THROUGH, RUNS, FAULTS }

const PixelSorter := preload("res://Experiments/PixelSort/pixel_sorter.gd")
const DIR := "res://Experiments/PixelSort/streaks/"
const PASSES := ["copy", "runs", "sort_colour", "sort_run", "write", "end"]

@export_group("Runs")
## Only pixels between these two grey levels are sorted: 0 is black, 1 white and everything
## brighter.
@export_range(0.0, 1.0, 0.005) var low := 0.25
@export_range(0.0, 1.0, 0.005) var high := 0.8
## Sort the pixels outside the two levels instead.
@export var invert := false
@export var sky := PixelSortEffect.SkyMask.ALL
## Break runs where the depth does, so that streaks start and end at outlines: the least
## difference in depth, as a share of it, that is a break. 0 does not.
@export_range(0.0, 1.0, 0.005) var depth_edge := 0.0
## The longest run, in pixels of a 1080-high frame. Longer ones are cut, at places that
## differ from line to line. From the line's own length on, none are.
@export_range(2, 4096, 1) var max_length := 4096
## The direction in which the key grows: 0 right, 90 down.
@export_range(-180.0, 180.0, 1.0) var angle_degrees := 90.0
@export_range(0, 1000, 1) var seed := 1

@export_group("Order")
@export var sort_by := PixelSortEffect.SortKey.BRIGHTNESS
## Turn the order round.
@export var descending := false
## BRIGHTNESS: how many of the key's 16 bits hold the hue instead, so that pixels of nearly
## the same brightness lie by hue.
@export_range(0, 12, 1) var hue_bits := 8

@export_group("Look")
## Blend from the frame as it was (0) to the sorted one (1).
@export_range(0.0, 1.0, 0.01) var amount := 1.0

@export_group("Debug")
## RUNS colours each run at random; FAULTS shows in red a pixel out of its run's order, or
## one whose place on its line is worked out wrong.
@export var view := View.NONE

var _sorter := PixelSorter.new()
var _runs: RID
var _size := Vector2i.ZERO
var _ready := false


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return DIR + "pixel_streak.glsl"


## Laid out as pixel_streak_inc.glslinc reads them.
func _get_params() -> PackedFloat32Array:
	_sorter.read_env(self, PASSES)
	var way := Vector2.from_angle(deg_to_rad(angle_degrees))
	var steep := absf(way.y) > absf(way.x)
	var along := way.y if steep else way.x
	# A line's places always grow to the right or down; the other ways turn the order round.
	var turned := descending != (along < 0.0)
	return PackedFloat32Array([
		(way.x if steep else way.y) / along, 1.0 if steep else 0.0,
		maxi(roundi(max_length * _raster_size.y / 1080.0), 2), seed,
		low, high, (1 if invert else 0) + 2 * sky, depth_edge,
		sort_by + (8 if turned else 0) + 16 * hue_bits, amount, view, 0.0,
	])


func _notification(what: int) -> void:
	# The method calls of the script are gone by now. The sorter frees its own.
	if what == NOTIFICATION_PREDELETE and _rd and _runs.is_valid():
		_rd.free_rid(_runs)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_sorter.stamp("copy")
	super(callback_type, render_data)
	_sorter.stamp("end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame: int) -> void:
	if not _ready:
		_ready = _sorter.setup(_rd, _load_shader, {
			"runs": DIR + "pixel_streak_runs.glsl",
			"rekey": DIR + "pixel_streak_rekey.glsl",
		})
		_failed = not _ready
	if _failed:
		return
	var pixels := size.x * size.y
	if size != _size or not _runs.is_valid():
		_size = size
		if _runs.is_valid():
			_rd.free_rid(_runs)
		_runs = _zeroed_storage_buffer(pixels * 4)
		_sorter.allocate(pixels)
	_sorter.log_times("streaks", size)

	_sorter.stamp("runs")
	var steep := _push[4 + 1] > 0.5
	_sorter.dispatch("runs", uniforms + PixelSorter.storage([_runs, _sorter.keys, _sorter.values], 5),
			_push.to_byte_array(), Vector2i(size.x if steep else size.y, 1))
	_sorter.stamp("sort_colour")
	_sorter.sort(2)
	_sorter.stamp("sort_run")
	_sorter.dispatch("rekey", PixelSorter.storage([_runs, _sorter.keys, _sorter.values]),
			PackedInt32Array([pixels, 0, 0, 0]).to_byte_array(), _sorter.rows())
	# Addresses take 21 bits at 1080p and 23 at 4K; pixel_streak.glsl counts on 3 passes.
	_sorter.sort(3)
	if _sorter.checking and frame % 60 == 1:
		_sorter.check("run", pixels, 0, _runs, 31, RID(), 0x7fffffff, frame)
	_sorter.stamp("write")


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _runs.is_valid():
		return []
	return PixelSorter.storage([_runs, _sorter.values], 5)
