extends RefCounted
## Makes the simple mesh that casts the shadow of a living thing made of round parts, for FractalObject's `shadows` at SIMPLE: a ball
## for each head, an egg, a disc or a cone. To march a thing once more for the sun costs more than the picture of it does, and at the
## size of its parts' bumps the shadow looks the same.

## The parts' bumps stand out of the mesh by the rest, or it would lay its own shadow on them in patches.
const SUNK := 0.88
const ROUND := 20
const HIGH := 10

static var _made := {}


static func can_cast(preset: RayMarchPreset) -> bool:
	var living := preset as RayMarchLifePreset
	return living != null and (living.kind == RayMarchLifePreset.Kind.HEAD or living.kind == RayMarchLifePreset.Kind.BUDS)


## In the units of the preset, with the thing's foot at the origin. Things of the same shape share one.
static func mesh_of(preset: RayMarchLifePreset) -> Mesh:
	var key := []
	for name in RayMarchLifePreset.SAME + RayMarchLifePreset.HEAD_SAME + PackedStringArray(["kind", "cone_angle", "cone_length",
			"dome_heads", "dome_radius", "dome_size", "dome_uneven", "dome_low", "head_middle", "stalk_height", "stalk_radius"]):
		key.append(preset.get(name))
	var known: Mesh = (_made[key.hash()] as WeakRef).get_ref() if _made.has(key.hash()) else null
	if known != null:
		return known
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if preset.kind == RayMarchLifePreset.Kind.BUDS:
		_cone(st, preset)
	elif preset.head_body == RayMarchLifePreset.Body.DOME:
		_dome(st, preset)
	elif preset.head_body == RayMarchLifePreset.Body.BALL:
		_egg(st, preset)
	else:
		_disc(st, preset)
	var mesh := st.commit()
	_made[key.hash()] = weakref(mesh)
	return mesh


static func _dome(st: SurfaceTool, preset: RayMarchLifePreset) -> void:
	var foot := Vector3(0.0, preset.stalk_height, 0.0)
	for place in preset._head_places():
		var at := Vector3(place.x, place.y, place.z)
		_ball(st, at, Vector3.ONE * place.w * SUNK)
		if preset.stalk_radius > 0.0:
			_rod(st, foot, at, 0.6 * preset.stalk_radius)
	if preset.head_core > 0.0:
		_ball(st, preset.head_middle, Vector3.ONE * preset.head_core)
	if preset.stalk_radius > 0.0:
		_rod(st, Vector3.ZERO, foot, preset.stalk_radius)


static func _egg(st: SurfaceTool, preset: RayMarchLifePreset) -> void:
	# As ball_shape() in sdf_head.gdshaderinc, out to where the parts' cores are.
	var part := preset.ball_part_size * 0.5 * 3.5449 / sqrt(preset.ball_parts) * preset.ball_radius
	var radius := preset.ball_radius + 0.35 * part
	_ball(st, preset.head_middle, Vector3(1.0, preset.ball_long, 1.0) * radius, preset.ball_taper)
	if preset.stalk_radius > 0.0:
		_rod(st, Vector3.ZERO, preset.head_middle, preset.stalk_radius)


static func _disc(st: SurfaceTool, preset: RayMarchLifePreset) -> void:
	var disc := preset.disc_radius
	var outline: Array[Vector2] = [Vector2(0.0, -0.06 * disc), Vector2(0.95 * disc, -0.1 * disc)]
	if preset.petal_rings > 0.0:
		# The petals hang over, a skirt round the disc, and have gaps between their ends.
		outline.append(Vector2(0.75 * disc + 0.72 * preset.petal_length, -0.2 * disc - 0.24 * preset.petal_length))
	outline.append_array([Vector2(0.9 * disc, -0.3 * disc), Vector2(0.0, -0.3 * disc)])
	_turn(st, Transform3D(Basis(Vector3.RIGHT, preset.disc_lean), preset.head_middle), outline, 2 * ROUND)


static func _cone(st: SurfaceTool, preset: RayMarchLifePreset) -> void:
	var angle := deg_to_rad(preset.cone_angle)
	# The buds stand out of the cone: about halfway up them.
	var long := (1.0 + 0.3 * preset.bud_size) * preset.cone_length
	_turn(st, Transform3D(), [Vector2(0.0, cos(angle) * long), Vector2(sin(angle) * long, 0.0), Vector2.ZERO], 2 * ROUND)


## `narrow` is how much less wide it is towards its top.
static func _ball(st: SurfaceTool, middle: Vector3, radii: Vector3, narrow := 0.0) -> void:
	var outline: Array[Vector2] = []
	for j in HIGH + 1:
		var y := cos(PI * j / HIGH)
		outline.append(Vector2(sin(PI * j / HIGH) * (1.0 - narrow * y), y))
	_turn(st, Transform3D(Basis.from_scale(radii), middle), outline, ROUND)


static func _rod(st: SurfaceTool, from: Vector3, to: Vector3, radius: float) -> void:
	var up := to - from
	var across := up.cross(Vector3.RIGHT if absf(up.normalized().x) < 0.9 else Vector3.UP).normalized()
	_turn(st, Transform3D(Basis(across, up, across.cross(up.normalized())), from),
			[Vector2(0.0, 1.0), Vector2(radius, 1.0), Vector2(radius, 0.0), Vector2.ZERO], 8)


## An outline, each point's distance from the y axis and height, from the top down, turned round that axis. All goes in without an
## index: SurfaceTool.append_from() would bring one, which leaves out what came before.
static func _turn(st: SurfaceTool, place: Transform3D, outline: Array[Vector2], sides: int) -> void:
	for j in outline.size() - 1:
		for i in sides:
			for corner: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var at := outline[j + corner.y]
				var angle := TAU * (i + corner.x) / sides
				st.add_vertex(place * Vector3(cos(angle) * at.x, at.y, sin(angle) * at.x))
