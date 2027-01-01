@tool
class_name PixelCrawlEffect
extends PostFXEffect
## Pixel sorting spread over time: a picture is kept from frame to frame, each frame some of
## its pixels are replaced by the new one's, and a few steps of a sort by swapping neighbours are done on
## it. The sort never ends, so the picture runs like wet paint, and smears as the camera moves.
##
## The PIXELSORT_ variables of pixel_sorter.gd work here too, but there is no sort to check.

const PixelSorter := preload("res://Experiments/PixelSort/pixel_sorter.gd")
const CameraTurn := preload("res://Experiments/Medium/camera_turn.gd")
const DIR := "res://Experiments/PixelSort/crawl/"
const PASSES := ["copy", "steps", "write", "end"]

enum Along { COLUMNS, ROWS }

@export var along := Along.COLUMNS
## Off, bright pixels sink (or go right); on, dark ones do.
@export var descending := false
## Swaps a pixel may make in a frame.
@export_range(1, 64, 1) var steps := 32
## How far a swap reaches, in pixels of a 1080-high frame.
@export_range(1, 32, 1) var reach_px := 2
## Share of the pixels replaced by the new frame's each frame, at random. The lower, the
## longer the drips. Replaced and not blended, as a blend looks like a blur.
@export_range(0.0, 1.0, 0.005) var refresh := 0.4
## Only pixels between these two grey levels move.
@export_range(0.0, 1.0, 0.005) var low := 0.0
@export_range(0.0, 1.0, 0.005) var high := 1.0
@export_range(0.0, 1.0, 0.01) var amount := 1.0
## Moves the picture along when the camera turns, so that it stays over what it came from. Scroll moves it
## as one, which fits the middle of the screen and is too slow at the edges. Bend moves every
## pixel as the scene moves there.
@export var follow_turns := CameraTurn.Follow.OFF
## Moves the picture along when the camera moves forward, back, sideways or up, each pixel by how far away
## the scene is there. What moves by itself is not followed. Works with any way to follow turns.
@export var follow_moves := false

@export_group("Strength by depth")
## Above 0, near things hold still and look as they are, and what is far runs; below 0 the other way
## round. At 0 the depth makes no difference.
@export_range(-1.0, 1.0, 0.01) var depth_strength := 0.0
## Up to this far from the camera, in metres, things are near.
@export_range(0.1, 200.0, 0.1, "exp") var near_m := 4.0
## From this far on, in metres, they are far.
@export_range(0.5, 1000.0, 0.5, "exp") var far_m := 40.0
## How many times as many swaps pixels may make far away.
@export_range(1.0, 4.0, 0.05) var far_boost := 1.0

var _sorter := PixelSorter.new()
var _kept: RID
## What a turn or movement is written to, which then is the kept one; only there while they are followed.
var _spare: RID
var _turn := CameraTurn.new()
var _size := Vector2i.ZERO
var _ready := false


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return DIR + "pixel_crawl.glsl"


func _get_params() -> PackedFloat32Array:
	_sorter.read_env(self, PASSES)
	return PackedFloat32Array([
		along, 1 - along, 1.0 if descending else 0.0, refresh if _size == _raster_size else 1.0,
		low, high, amount, 0.0,
		log(near_m) / log(2.0), log(far_m) / log(2.0), depth_strength, far_boost,
	])


func _notification(what: int) -> void:
	# The method calls of the script are gone by now. The sorter frees its own.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_kept, _spare]:
			if rid.is_valid():
				_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_sorter.stamp("copy")
	_turn.look(render_data)
	super(callback_type, render_data)
	_sorter.stamp("end")


func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame_number: int) -> void:
	if not _ready:
		_ready = _sorter.setup(_rd, _load_shader, {
			"step": DIR + "pixel_crawl_step.glsl", "turn": DIR + "pixel_crawl_turn.glsl"})
		_failed = not _ready
	if _failed:
		return
	_turn.update(follow_turns, follow_moves, size, 1, frame_number)
	_turn.tell(_rd)
	var resized := size != _size
	if resized:
		_size = size
		if _kept.is_valid():
			_rd.free_rid(_kept)
		_kept = _make_picture()
	if _spare.is_valid() and (resized or (follow_turns == CameraTurn.Follow.OFF and not follow_moves)):
		_rd.free_rid(_spare)
		_spare = RID()
	_sorter.log_times("%d" % steps, size)
	_sorter.stamp("steps")
	if (_turn.turns or _turn.moves) and not resized:
		if not _spare.is_valid():
			_spare = _make_picture()
		_sorter.dispatch("turn", uniforms + ([
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 5, [_kept]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 6, [_turn.buffer]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 7, [_spare]),
		] as Array[RDUniform]), _push.to_byte_array(), Vector2i((size.x + 7) / 8, (size.y + 7) / 8))
		var moved := _spare
		_spare = _kept
		_kept = moved
	var with_kept := uniforms + _get_extra_uniforms(0)
	var groups := Vector2i((size.x + 7) / 8, (size.y + 7) / 8)
	var reach := maxi(roundi(reach_px * size.y / 1080.0), 1)
	for i in roundi(steps * far_boost) + 1:
		var push := _push.duplicate()
		push[2] = 0 if i == 0 else reach if i % 2 == 1 else -reach
		push[16] = i
		_sorter.dispatch("step", with_kept, push.to_byte_array(), groups)
	_sorter.stamp("write")


## As large as the frame, and black.
func _make_picture() -> RID:
	var format := RDTextureFormat.new()
	format.width = _size.x
	format.height = _size.y
	format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var rid := _rd.texture_create(format, RDTextureView.new())
	_rd.texture_clear(rid, Color.BLACK, 0, 1, 0, 1)
	return rid


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _kept.is_valid():
		return []
	return [_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 5, [_kept])]
