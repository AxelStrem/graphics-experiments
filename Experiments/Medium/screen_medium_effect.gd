@tool
class_name ScreenMediumEffect
extends PostFXEffect
## A layer between the viewer and the scene: a picture kept from frame to frame and shown
## instead of the scene. A random share of the frame's pixels gets into it each frame, each
## into its own place, and from then on they live by the layer's rules: they gather by colour, fall,
## drift, are painted over by snakes, or fight wars between hues. Or the layer is nothing but cells round
## points that wander over the screen, each in a colour it has brought along.
##
## All chances and speeds are for a frame, so it goes faster at a higher frame rate. All lengths
## are in the layer's own cells, `cell_px` wide.
##
## The scene's depth can take part: pixels can move along its slope, and move more or less, near the
## camera and far from it (medium_depth.glsl).
##
## Two textures hold the layer, and each pass reads one and writes the other (medium_inc.glslinc).
##
## It is measured and checked by these variables:
##   MEDIUM_SET="name=value,..."  overrides the parameters;
##   MEDIUM_TIMES=<file>          writes the GPU time of the layer, and of showing it, each frame;
##   MEDIUM_CHECK=1               says every 60 frames whether the layer still holds the same
##                                colours as 60 frames before, as it must while none are let in
##                                and pixels only change places. What the strength by depth lets in
##                                besides is off then.

const CameraTurn := preload("res://Experiments/Medium/camera_turn.gd")
const DIR := "res://Experiments/Medium/"
const PASSES := ["enter", "hues", "swap", "fall", "flow", "snakes", "wars", "frost", "depth", "cells", "cells_fill", "bucket_sort"]
const MAX_SNAKES := 16384
const SNAKE_BYTES := 32
## The points of the moving cells, which have the same memory as the snakes.
const MAX_POINTS := 4096
const POINT_BYTES := 160
const MEMORY_BYTES := MAX_POINTS * POINT_BYTES
## The Voronoi partition's sort of points into buckets, and how many buckets there may be.
const BUCKET_SORT := "res://Experiments/Partition/voronoi/voronoi_grid.glsl"
const MAX_BUCKETS := 8192

enum Behaviour {
	STILL, ## Nothing moves: the scene only seeps through.
	CLUSTER, ## Pixels change places to be near their like, or away from it.
	FALL, ## Pixels come loose, fall and pile up.
	SLIDE, ## The whole layer slides one way.
	CHAOS, ## Pixels wander at random and are stirred by eddies.
	SNAKES, ## Lines crawl over the layer and paint it in the colour they started from.
	HUE_WARS, ## Kinds of hue take each other's places in a circle.
	FROST, ## Snowflakes grow over whatever is of one colour.
	DEPTH_FLOW, ## Pixels move along the slope of the scene's depth.
	CELLS, ## Voronoi cells round points that wander over the screen and carry their colour along.
}
enum Start { SCENE, BLACK, MEAN_COLOUR }
enum Way { DOWN, UP, LEFT, RIGHT }
enum Pattern { CORNERS, WAVES, SPIRALS, SAME_COLOUR, ALONG_DEPTH }
enum DepthWay { FARTHER, NEARER, AROUND }
enum Fill { AVERAGE, GRADIENT }
enum GapLook { BLACK, SCENE, SHADE }
enum View { PICTURE, STRENGTH, DIRECTION }

## What the pixels do once they are in the layer.
@export var behaviour := Behaviour.CLUSTER
## The chance of each pixel of the scene to get into the layer in a frame. The lower, the more
## the layer goes its own way, and the longer the scene takes to show through.
@export_range(0.0, 1.0, 0.001) var entry := 0.02
## Width of the clumps pixels get in by; 1 lets them in one by one.
@export_range(1, 32, 1) var entry_size := 1
## Lets in more pixels where the layer differs from the scene, so that it follows what moves.
@export_range(0.0, 1.0, 0.01) var catch_up := 0.0
## Steps a frame: how fast everything but the entry goes.
@export_range(0.0, 32.0, 0.05) var speed := 4.0
## Size of the layer's pixels, in pixels of a 1080-high frame.
@export_range(1, 16, 1) var cell_px := 1
@export_range(0.0, 1.0, 0.01) var amount := 1.0
## Moves the layer along when the camera turns, so that it stays over what it came from. Scroll moves it
## as one, which fits the middle of the screen and is too slow at the edges. Bend moves every
## cell as the scene moves there.
@export var follow_turns := CameraTurn.Follow.OFF
## Moves the layer along when the camera moves forward, back, sideways or up, each cell by how far away the
## scene is there. What moves by itself is not followed. Works with any way to follow turns.
@export var follow_moves := false
## What the layer holds at first, and what comes into view later holds when turns or moves are
## followed: the scene, black, or the scene's mean colour.
@export var start := Start.SCENE
## Changing it, on or off, starts the layer again.
@export var restart := false
## What is shown: the layer; how strongly pixels move, white the most; or which way the depth sends
## them, a colour for each way.
@export var view := View.PICTURE

@export_group("Strength by depth")
## Above 0, near things hold still and look as they are, and what is far is on the move; below
## 0 the other way round. At 0 the depth makes no difference. It goes for every behaviour.
@export_range(-1.0, 1.0, 0.01) var depth_strength := 0.0
## Up to this far from the camera, in metres, things are near.
@export_range(0.1, 200.0, 0.1, "exp") var near_m := 4.0
## From this far on, in metres, they are far.
@export_range(0.5, 1000.0, 0.5, "exp") var far_m := 40.0
## How many times as strongly pixels move far away.
@export_range(1.0, 8.0, 0.05) var far_boost := 1.0
## Pixels do not cross from one thing to another behind it, so everything keeps its outline. This is
## the share by which the depth must jump; 0 lets them cross.
@export_range(0.0, 1.0, 0.005) var keep_outlines := 0.0
## Movement comes in waves that run away from the camera, and between them the scene is seen as it is.
@export_range(0.0, 1.0, 0.01) var depth_wave := 0.0
## From one wave to the next, in doublings of the distance.
@export_range(0.25, 10.0, 0.05) var wave_length := 3.0
## The time between two waves, in seconds at 60 frames a second.
@export_range(0.2, 30.0, 0.1) var wave_seconds := 4.0

@export_group("Along the depth")
## Farther sends pixels away from the camera, off the edges of things and up the ground. Nearer sends them
## the other way. Around circles things, along lines of one distance.
@export var depth_way := DepthWay.FARTHER
## Blurs the depth so far before its slope is taken, in pixels of a 1080-high frame, so that the
## movement bends round edges and reaches out from them. At 0 only the edge itself moves.
@export_range(0.0, 200.0, 0.5) var depth_smooth_px := 24.0
## At 0 pixels go equally fast on every slope, at 1 faster the steeper it is.
@export_range(0.0, 1.0, 0.01) var slope_speed := 0.0

@export_group("Cluster")
## Above 0, similar colours gather and different ones part. At 0 they mix. Below 0,
## different colours seek each other, so the picture dissolves into an even weave.
@export_range(-1.0, 1.0, 0.01) var attraction := 1.0
## Swings the attraction to its opposite and back in this many seconds at 60 frames a second, so
## that the picture dissolves and gathers again. 0 keeps it steady, and then a view that stands still settles into
## nearly the plain scene.
@export_range(0.0, 60.0, 0.1) var breath_seconds := 0.0
## How often pixels move the wrong way.
@export_range(0.0, 1.0, 0.005) var heat := 0.02
## How far apart two pixels that change places may be.
@export_range(1, 64, 1) var reach := 6

@export_group("Fall and slide")
@export var way := Way.DOWN
## The share of resting pixels that come loose each frame.
@export_range(0.0, 0.05, 0.0001) var loosen := 0.0001
## The chance of a falling pixel to leave its colour behind in each place it passes. Without
## it, it changes places with what it falls through.
@export_range(0.0, 1.0, 0.01) var trail := 1.0
## How much some pixels, or columns when sliding, are slower than others.
@export_range(0.0, 1.0, 0.01) var uneven := 0.5
## How much falling pixels stray sideways.
@export_range(0.0, 1.0, 0.01) var scatter := 0.1
## How long pixels stay in the pile at the bottom, in seconds at 60 frames a second.
@export_range(0.1, 60.0, 0.1) var pile_seconds := 4.0
## Width of the columns that slide as one.
@export_range(1, 256, 1) var column_width := 1

@export_group("Chaos")
## The share of pixels that change places at random in each step.
@export_range(0.0, 1.0, 0.01) var jitter := 0.2
## How far they go in one step.
@export_range(1, 64, 1) var jitter_reach := 2
## Strength of the eddies.
@export_range(0.0, 4.0, 0.01) var swirl := 1.0
@export_range(8.0, 1000.0, 1.0) var eddy_size := 120.0
## How fast the eddies change.
@export_range(0.0, 4.0, 0.01) var restlessness := 0.5

@export_group("Snakes")
## Corners turn at right angles; waves; spirals wind outwards; same colour follows what is of
## its colour in the scene, and so draws the scene; along depth goes the way that the scene's depth
## sends pixels.
@export var pattern := Pattern.SAME_COLOUR
@export_range(1, 16384, 1) var snakes := 1600
@export_range(1.0, 48.0, 0.5) var snake_width := 9.0
## How far one goes before another starts elsewhere.
@export_range(10.0, 4000.0, 10.0) var snake_length := 180.0
## The way between two corners, or half a wave.
@export_range(4.0, 400.0, 1.0) var turn_length := 40.0
## How dark a snake's edges are.
@export_range(0.0, 1.0, 0.01) var rim := 0.3

@export_group("Hue wars")
@export_range(3, 8, 1) var kinds := 3
## How many neighbours of the kind that beats it a pixel falls to.
@export_range(1, 5, 1) var threshold := 3
## The chance of a pixel to hold out for a step: ragged fronts instead of straight ones.
@export_range(0.0, 0.95, 0.01) var disorder := 0.0
## Draws the borders between the kinds so that each has as many pixels of the scene. Off, the hue circle
## is cut in equal parts, and in a scene of few hues one kind may have it all.
@export var equal_shares := true
## Where on the hue circle the first border is.
@export_range(0.0, 1.0, 0.005) var hue_turn := 0.0

@export_group("Frost")
## How many crystals start: the chance of a pixel in a frame, in millionths.
@export_range(0.0, 200.0, 0.5) var seeds := 0.5
## How different from the crystal's colour the scene may be where it grows.
@export_range(0.0, 1.0, 0.005) var tolerance := 0.15
@export_range(0.1, 30.0, 0.1) var melt_seconds := 4.0
## How much lighter ice is than what it covers.
@export_range(0.0, 1.0, 0.01) var shine := 0.5

@export_group("Cells")
## How many points there are, each with a cell round it.
@export_range(16, 4096, 1) var points := 600
## How far from its place a point's next one may be.
@export_range(1.0, 2000.0, 1.0) var move_distance := 300.0
## How long a point takes to get there, in seconds at 60 frames a second and a speed of 1.
@export_range(0.1, 60.0, 0.1) var travel_seconds := 3.0
## How long it rests before it sets out again, on average.
@export_range(0.0, 60.0, 0.1) var rest_seconds := 4.0
## At 0 points go straight, above it in a bend to either side.
@export_range(0.0, 2.0, 0.01) var curve := 0.0
## How fast a point takes on the colour of where it is going. At 1 it has it just as it gets there, at 2 halfway, below
## 1 only after it has come to rest.
@export_range(0.05, 10.0, 0.05) var colour_speed := 1.0
## How much of the scene's colour a resting point takes on in a frame. At 0 it keeps its colour until it
## moves again.
@export_range(0.0, 1.0, 0.005) var refresh := 0.05
## Cells of one colour, the mean of the scene round the point, or with a gradient.
@export var fill := Fill.AVERAGE
## Width of the gaps between cells.
@export_range(0.0, 64.0, 0.5) var gap := 4.0
## What is seen in the gaps: black, the scene, or the cell's own colour, darker.
@export var gap_look := GapLook.BLACK
## At 1 points go where there is room, so that cells stay about equally large. At 0 they go anywhere.
@export_range(0.0, 1.0, 0.01) var evenness := 0.7

var _shaders := {}
var _pipelines := {}
var _layer: Array[RID] = [RID(), RID()]
## Which of the two holds the layer now.
var _now := 0
var _memory: RID
## The points of the cells as the bucket search wants them, and the buckets.
var _sites: RID
var _buckets: RID
## What the scene's depth says for each cell, now and in the frame before, and two grids it is worked
## out in; only made once a setting asks for the depth.
var _field: RID
var _field_before: RID
var _grids: Array[RID] = [RID(), RID()]
## A single texel instead: the same strength everywhere.
var _no_field: RID
## Whether `_field` is of the frame before, when a frame begins.
var _field_known := false
var _by_depth := false
var _wave := 0.0
var _size := Vector2i.ZERO
var _cell := 1
## The settings that start the layer again when they change.
var _began := []
var _turn := CameraTurn.new()
## Steps not yet taken, below 1, when `speed` is no whole number.
var _due := 0.0
## How far a slide has come, and the eddies' clock.
var _travelled := 0.0
var _clock := 0.0
var _step := 0
var _env_read := false
var _times: FileAccess
var _checking := false
var _checked := PackedInt64Array()


func _init() -> void:
	super()
	needs_color_copy = true


func _get_shader_path() -> String:
	return DIR + "screen_medium.glsl"


func _get_params() -> PackedFloat32Array:
	_read_env()
	_cell = maxi(roundi(cell_px * _raster_size.y / 1080.0), 1)
	# The grid of the depth is no finer than a wide blur needs.
	var blur := depth_smooth_px * _raster_size.y / 1080.0
	var square := maxi(_cell, roundi(blur / 4.0))
	return PackedFloat32Array([
		_cell, amount, shine if behaviour == Behaviour.FROST else 0.0, view,
		0.0, square, blur / square, depth_way,
		log(near_m) / log(2.0), log(far_m) / log(2.0), depth_strength, far_boost,
		slope_speed, depth_wave, wave_length, _wave,
	])


func _notification(what: int) -> void:
	# The method calls of the script are gone by now, so everything is freed here inline.
	if what == NOTIFICATION_PREDELETE and _rd:
		for rid in [_layer[0], _layer[1], _memory, _sites, _buckets, _field, _field_before, _grids[0], _grids[1], _no_field]:
			if rid.is_valid():
				_rd.free_rid(rid)
		# Freeing a shader frees the pipeline made from it.
		for rid in _shaders.values():
			_rd.free_rid(rid)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_stamp("layer")
	_turn.look(render_data)
	super(callback_type, render_data)
	_stamp("end")


func _before_render(raster: Vector2i, uniforms: Array[RDUniform], frame_number: int) -> void:
	if _shaders.is_empty() and not _load_passes():
		_failed = true
	if _failed:
		return
	_log_times(raster)
	var size := (raster + Vector2i(_cell - 1, _cell - 1)) / _cell
	if size != _size:
		_make_layer(size)
	var begins := [size, behaviour, start, restart, kinds, equal_shares, hue_turn]
	var fresh := begins != _began
	_began = begins
	_step = 0
	# A movement is followed from the second frame on that the depth is read in.
	_turn.update(follow_turns, follow_moves and _field_known, raster, _cell, frame_number)
	_turn.tell(_rd)
	# The frame is the fifth of the uniforms: PostFXEffect's copy of it.
	var frame: RID = uniforms[4].get_ids()[1]
	if fresh:
		_due = 0.0
		_rd.buffer_clear(_memory, 0, maxi(MAX_SNAKES * SNAKE_BYTES, MEMORY_BYTES))
	_wave = fmod(_wave + 1.0 / (wave_seconds * 60.0), 1.0)
	_by_depth = depth_strength != 0.0 or far_boost > 1.0 or depth_wave > 0.0
	if _uses_depth():
		_read_depth(uniforms)
	_field_known = _uses_depth()

	if behaviour == Behaviour.HUE_WARS:
		_pass("hues", frame, frame_number, [0.0, hue_turn], _groups(size / 4 + Vector2i.ONE), false)
		_pass("hues", frame, frame_number, [1.0, hue_turn, 1.0 if fresh else 0.05], Vector2i.ONE, false)
	var own := []
	match behaviour:
		Behaviour.FALL:
			own = [loosen, 1.0 / maxf(pile_seconds * 60.0, 1.0)]
		Behaviour.HUE_WARS:
			own = [kinds, hue_turn, 1.0 if equal_shares else 0.0]
		Behaviour.FROST:
			own = [seeds * 1.0e-6, melt_seconds * 60.0]
	# The cells cover the whole layer anew in each frame.
	if behaviour != Behaviour.CELLS:
		_pass("enter", frame, frame_number, [entry, entry_size, catch_up, (start + 1.0) * (1.0 if fresh else -1.0), behaviour] + own, _groups(size))

	# Where movement is strongest it takes part in every step, and elsewhere in a share of them.
	var pace := speed * far_boost
	_due += pace
	var steps := int(_due)
	_due -= steps
	_travelled = fmod(_travelled + speed, 65536.0)
	_clock = fmod(_clock + restlessness / 60.0, 4096.0)
	_move(frame, frame_number, size, steps, pace)
	if behaviour == Behaviour.CELLS:
		_draw_cells(frame, frame_number, size, fresh)
	if _checking:
		_check(frame_number)
	_stamp("show")


## The steps of a frame.
func _move(frame: RID, number: int, size: Vector2i, steps: int, pace: float) -> void:
	var groups := _groups(size)
	var down: Vector2i = [Vector2i.DOWN, Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT][way]
	match behaviour:
		Behaviour.CLUSTER:
			var pull := attraction
			if breath_seconds > 0.0:
				pull *= cos(TAU * number / (breath_seconds * 60.0))
			for i in steps:
				var pair := _pair(number, i, reach)
				_pass("swap", frame, number, [pull, heat, 1.0, 0.0, pair.x, pair.y, pair.z], groups)
		Behaviour.FALL:
			for i in steps:
				_pass("fall", frame, number, [0.0, trail, uneven, scatter, down.x, down.y], groups)
				# Either side in turn.
				_pass("fall", frame, number, [1.0 + ((number + i) & 1), trail, uneven, scatter, down.x, down.y], groups)
		Behaviour.SLIDE:
			_pass("flow", frame, number, [0.0, pace, uneven, column_width, down.x, down.y, _travelled], groups)
		Behaviour.CHAOS:
			if swirl > 0.0 and speed > 0.0:
				_pass("flow", frame, number, [1.0, pace * swirl, 0.0, 0.0, 0.0, 0.0, _clock * TAU, 0.0, eddy_size, _turn.drift.x, _turn.drift.y], groups)
			if jitter > 0.0:
				for i in steps:
					var pair := _pair(number, i, jitter_reach)
					_pass("swap", frame, number, [0.0, 0.0, jitter, 0.0, pair.x, pair.y, pair.z], groups)
		Behaviour.SNAKES:
			# Those on their way go along with the camera in every frame.
			if steps > 0 or _turn.turns or _turn.moves:
				var count := mini(snakes, MAX_SNAKES)
				_pass("snakes", frame, number, [count, pattern, snake_width, snake_length, steps, rim, turn_length],
						Vector2i((count + 63) / 64, 1), false)
		Behaviour.HUE_WARS:
			for i in steps:
				_pass("wars", frame, number, [kinds, threshold, disorder], groups)
		Behaviour.FROST:
			for i in steps:
				# Whoever froze in this frame or the last few lets others freeze.
				_pass("frost", frame, number, [tolerance, 2.0 + ceilf(1.0 / maxf(pace, 0.05))], groups)
		Behaviour.DEPTH_FLOW:
			if pace > 0.0:
				_pass("flow", frame, number, [2.0, pace], groups)


## Moves the points, sorts them into buckets about as large as a cell, and paints the cells.
func _draw_cells(frame: RID, number: int, size: Vector2i, fresh: bool) -> void:
	var count := clampi(points, 2, MAX_POINTS)
	var extra: Array[RDUniform] = [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 7, [_sites]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 8, [_buckets]),
	]
	_pass("cells", frame, number, [count, move_distance, travel_seconds, rest_seconds,
			curve, colour_speed, refresh, fill,
			evenness, speed / 60.0, (start + 1.0) * (1.0 if fresh else -1.0)], Vector2i(MAX_POINTS / 64, 1), false, extra)
	var side := sqrt(float(size.x) * size.y / count)
	var grid := Vector2i((Vector2(size) / side).ceil())
	while grid.x * grid.y > MAX_BUCKETS:
		side *= 1.5
		grid = Vector2i((Vector2(size) / side).ceil())
	_rd.buffer_clear(_buckets, 0, _bucket_bytes())
	var sorted: Array[RDUniform] = [
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_sites]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_buckets]),
	]
	for mode in 3:
		var push := PackedFloat32Array([count, grid.x, grid.y, side, mode])
		push.resize(16)
		_run("bucket_sort", sorted, push.to_byte_array(), Vector2i.ONE if mode == 1 else Vector2i((count + 255) / 256, 1))
	_pass("cells_fill", frame, number, [count, grid.x, grid.y, side, gap, gap_look, fill], _groups(size), true, extra)


## For each bucket a count and a start, and then the points.
func _bucket_bytes() -> int:
	return (2 * MAX_BUCKETS + 1 + MAX_POINTS) * 4


func _uses_depth() -> bool:
	return _by_depth or follow_moves or keep_outlines > 0.0 or view != View.PICTURE or _uses_slope()


func _uses_slope() -> bool:
	return view == View.DIRECTION or behaviour == Behaviour.DEPTH_FLOW \
			or (behaviour == Behaviour.SNAKES and pattern == Pattern.ALONG_DEPTH)


## Fills `_field` (medium_depth.glsl).
func _read_depth(uniforms: Array[RDUniform]) -> void:
	if not _field.is_valid():
		_field = _make_texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
		_field_before = _make_texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
		for i in 2:
			_grids[i] = _make_texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	var before := _field_before
	_field_before = _field
	_field = before
	var push := _push.duplicate()
	var square: float = push[9]
	var grid := Vector2i((Vector2(_raster_size) / square).ceil())
	var source := 1
	for stage in 4:
		# Less than a quarter of a square is no blur to speak of, and only the slope is taken from it.
		if (stage == 1 or stage == 2) and (push[10] < 0.25 or not _uses_slope()):
			continue
		push[8] = stage
		var set_of := uniforms.duplicate()
		set_of.append_array([
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_sampler, _grids[source]]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 6, [_grids[1 - source]]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 7, [_field]),
		])
		_run("depth", set_of, push.to_byte_array(), _groups(grid if stage < 3 else _size))
		source = 1 - source


## The offset between the cells of a pair in one step, and where the bands start (medium_swap.glsl).
func _pair(number: int, i: int, far: int) -> Vector3i:
	var random := RandomNumberGenerator.new()
	random.seed = hash(Vector2i(number, i))
	var offset := Vector2i.ZERO
	while offset == Vector2i.ZERO:
		offset = Vector2i(random.randi_range(-far, far), random.randi_range(-far, far))
	return Vector3i(offset.x, offset.y, random.randi_range(0, 2 * far))


## Runs a pass over the layer. One that `turns` writes the other texture, which is the layer from then on;
## the others write where they like in the present one, or only to the memory.
func _pass(pass_name: String, frame: RID, number: int, values: Array, groups: Vector2i, turns := true,
		extra: Array[RDUniform] = []) -> void:
	var target := 1 - _now if turns else _now
	var set_of: Array[RDUniform] = [
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_sampler, _layer[1 - target]]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [_layer[target]]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, [_sampler, frame]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_memory]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 4, [_sampler, _depth_field()]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_sampler, _field_before if _field_before.is_valid() else _no_field]),
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 6, [_turn.buffer]),
	]
	set_of.append_array(extra)
	_step += 1
	var push := PackedInt32Array([_size.x, _size.y, hash(Vector2i(number, _step)) & 0x7fffffff, _cell]).to_byte_array()
	var floats := PackedFloat32Array(values)
	floats.resize(12)
	floats.append_array([keep_outlines, far_boost, 0.0 if _checking else 1.0, 1.0 if _by_depth else 0.0])
	push.append_array(floats.to_byte_array())
	_run(pass_name, set_of, push, groups)
	_now = target


func _run(pass_name: String, set_of: Array[RDUniform], push: PackedByteArray, groups: Vector2i) -> void:
	var uniform_set := UniformSetCacheRD.get_cache(_shaders[pass_name], 0, set_of)
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipelines[pass_name])
	_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	_rd.compute_list_end()


func _depth_field() -> RID:
	return _field if _uses_depth() and _field.is_valid() else _no_field


func _groups(size: Vector2i) -> Vector2i:
	return (size + Vector2i(7, 7)) / 8


func _load_passes() -> bool:
	for pass_name: String in PASSES:
		var shader := _load_shader(DIR + "medium_%s.glsl" % pass_name if pass_name != "bucket_sort" else BUCKET_SORT)
		if not shader.is_valid():
			return false
		_shaders[pass_name] = shader
		_pipelines[pass_name] = _rd.compute_pipeline_create(shader)
	_memory = _zeroed_storage_buffer(maxi(MAX_SNAKES * SNAKE_BYTES, MEMORY_BYTES))
	_sites = _zeroed_storage_buffer(MAX_POINTS * 32)
	_buckets = _zeroed_storage_buffer(_bucket_bytes())
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_no_field = _rd.texture_create(format, RDTextureView.new(), [PackedFloat32Array([0.0, 0.0, 1.0, 0.0]).to_byte_array()])
	return true


## 16 bytes a cell. What holds the depth takes 24 more, and is made when it is needed.
func _make_layer(size: Vector2i) -> void:
	_size = size
	for rid in [_layer[0], _layer[1], _field, _field_before, _grids[0], _grids[1]]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_field = RID()
	_field_before = RID()
	_field_known = false
	for i in 2:
		_grids[i] = RID()
		_layer[i] = _make_texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)


## The size of the layer, and cleared.
func _make_texture(data_format: RenderingDevice.DataFormat) -> RID:
	var format := RDTextureFormat.new()
	format.width = _size.x
	format.height = _size.y
	format.format = data_format
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var rid := _rd.texture_create(format, RDTextureView.new())
	_rd.texture_clear(rid, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	return rid


func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	if not _layer[_now].is_valid():
		return []
	return [
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_sampler, _layer[_now]]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, [_sampler, _depth_field()]),
	]


func _read_env() -> void:
	if _env_read:
		return
	_env_read = true
	for pair in OS.get_environment("MEDIUM_SET").split(",", false):
		var kv := pair.split("=", true, 1)
		if kv.size() == 2:
			set(kv[0].strip_edges(), str_to_var(kv[1].strip_edges()))
	_checking = OS.get_environment("MEDIUM_CHECK") != ""
	var file := OS.get_environment("MEDIUM_TIMES")
	if file != "":
		_times = FileAccess.open(file, FileAccess.WRITE)


func _stamp(what: String) -> void:
	if _times:
		RenderingServer.get_rendering_device().capture_timestamp("medium_" + what)


## The timestamps read here are of some frames ago.
func _log_times(raster: Vector2i) -> void:
	if _times == null:
		return
	var at := {}
	for i in _rd.get_captured_timestamps_count():
		at[_rd.get_captured_timestamp_name(i)] = _rd.get_captured_timestamp_gpu_time(i)
	if at.has("medium_layer") and at.has("medium_show") and at.has("medium_end"):
		_times.store_line("%dx%d %.4f %.4f" % [raster.x, raster.y,
				(at.medium_show - at.medium_layer) / 1.0e6, (at.medium_end - at.medium_show) / 1.0e6])
		_times.flush()


func _check(number: int) -> void:
	if number % 60 != 0:
		return
	var held := _rd.texture_get_data(_layer[_now], 0).to_int64_array()
	held.sort()
	if _checked.size() == held.size():
		print("ScreenMedium check: frame %d, %d cells, %s colours as 60 frames ago" % [
				number, held.size(), "the same" if held == _checked else "NOT the same"])
	_checked = held
