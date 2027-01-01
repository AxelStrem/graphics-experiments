extends RefCounted
## How the camera has turned since the frame before, for the effects that keep a picture from frame
## to frame: the screen medium and the crawling sort. They move that picture along, so that it
## stays over what it was taken from.
##
## Where a place on the screen was a frame before depends on the turn alone and not on the distance, so it
## is known exactly, the sky included. What walking adds does depend on it, and is left out.
##
## The shaders' side is camera_turn.glslinc. Cells are numbered from 0, and a place in cells has the
## middle of the first at 0.5.

enum Follow {
	OFF, ## The picture stays where it is on the screen.
	SCROLL, ## It moves as one, by whole cells: right in the middle, too little at the edges.
	BEND, ## Every cell moves as the scene does there, and some are doubled or dropped.
}

## Numbers that `push` gives.
const PUSH_FLOATS := 12
## Points across and down the screen that a scroll is the mean of.
const POINTS := Vector2i(9, 5)

## Whether there is anything to follow in this frame.
var turns := false
## How far the scene has moved over the screen in all, in cells: the mean, as for a scroll.
var drift := Vector2.ZERO

var _basis := Basis.IDENTITY
## From view directions to clip space's x, y and w.
var _lens := Basis.IDENTITY
var _started := false
## Takes a place in cells, with 1 as the third number, to where it was the frame before.
var _back := Basis.IDENTITY
## What a scroll by whole cells still owes.
var _owed := Vector2.ZERO
var _rounding := Vector2(0.5, 0.5)
## The view of this frame, until `update`.
var _next_basis := Basis.IDENTITY
var _next_lens := Basis.IDENTITY


## Reads the camera, at the start of _render_callback.
func look(render_data: RenderData) -> void:
	var scene := render_data.get_render_scene_data() as RenderSceneDataRD
	if scene == null:
		return
	_next_basis = scene.get_cam_transform().basis.orthonormalized()
	var p := scene.get_cam_projection()
	_next_lens = Basis(Vector3(p.x.x, p.x.y, p.x.w), Vector3(p.y.x, p.y.y, p.y.w), Vector3(p.z.x, p.z.y, p.z.w))


## Works out the turn since the last call, for cells `cell` pixels wide on a frame of `raster` pixels.
func update(follow: Follow, raster: Vector2i, cell: int, number: int) -> void:
	var before := _basis
	var same := _next_basis.is_equal_approx(before)
	turns = follow != Follow.OFF and _started and not same
	# A turn too slow to tell from none is not forgotten, but counted with the next.
	if not same or not _started:
		_basis = _next_basis
	_lens = _next_lens
	_started = true
	# An orthographic view has no such matrix; its turns are not followed.
	if not turns or absf(_lens.determinant()) < 1.0e-9:
		turns = false
		return
	# The lens is this frame's for both: under TAA and FSR 2 it is shifted a little each frame, which is no turn.
	var turned := _lens * (before.inverse() * _basis) * _lens.inverse()
	var scale := Vector2(2.0 * cell / raster.x, 2.0 * cell / raster.y)
	var to_clip := Basis(Vector3(scale.x, 0.0, 0.0), Vector3(0.0, scale.y, 0.0), Vector3(-1.0, -1.0, 1.0))
	_back = to_clip.inverse() * turned * to_clip
	var size := Vector2(raster) / cell
	var moved := _mean_shift(size)
	drift += moved
	if follow == Follow.SCROLL:
		_owed += moved
		var whole := _owed.round()
		_owed -= whole
		turns = whole != Vector2.ZERO
		_back = Basis(Vector3.RIGHT, Vector3.UP, Vector3(-whole.x, -whole.y, 1.0))
		_rounding = Vector2(0.5, 0.5)
	else:
		# All cells are rounded alike in a frame, so that neighbours keep together, and the offsets of the
		# frames are spread evenly (Roberts' R2 sequence): in a slow turn errors cancel out soon, where random
		# ones would add up.
		_rounding = Vector2(fposmod(0.5 + number * 0.7548776662, 1.0), fposmod(0.5 + number * 0.5698402910, 1.0)) \
				.clampf(0.01, 0.99)


## The matrix as the shaders take it: from a cell to where it was, or the other way round.
func push(forwards := false) -> PackedFloat32Array:
	if not turns:
		var none := PackedFloat32Array()
		none.resize(PUSH_FLOATS)
		return none
	var m := _back.inverse() if forwards else _back
	return PackedFloat32Array([
		m.x.x, m.y.x, m.z.x, 1.0,
		m.x.y, m.y.y, m.z.y, _rounding.x,
		m.x.z, m.y.z, m.z.z, _rounding.y,
	])


## The mean way, in cells, that the scene has moved over the screen, the middle counting most.
func _mean_shift(size: Vector2) -> Vector2:
	var sum := Vector2.ZERO
	var weights := 0.0
	for y in POINTS.y:
		for x in POINTS.x:
			var part := (Vector2(x, y) + Vector2(0.5, 0.5)) / Vector2(POINTS)
			var now := part * size
			var was := _back * Vector3(now.x, now.y, 1.0)
			if was.z <= 0.01:
				continue
			var weight := exp(-2.0 * (part * 2.0 - Vector2.ONE).length_squared())
			sum += weight * (now - Vector2(was.x, was.y) / was.z)
			weights += weight
	# Nothing in view was in front of the camera before: everything moves out of sight.
	if weights == 0.0:
		return size * 2.0
	return sum / weights
