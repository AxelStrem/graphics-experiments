extends RefCounted
## The prefabs as code: where gen_prefabs.gd --define takes their RayMarchPrefab from. All
## stand on y = 0 and reach 0.3 m below it, so that no gap shows over a carved ground.

const PRESETS := "res://Experiments/RayMarch/presets"
const SAND := Color(0.72, 0.6, 0.45)
const GREY := Color(0.62, 0.62, 0.64)
const BRASS := Color(0.75, 0.55, 0.3)
const CUT := {"operation": RayMarchCsgSolid.Operation.SUBTRACTION}
const KEEP := {"operation": RayMarchCsgSolid.Operation.INTERSECTION}


static func all() -> Dictionary:
	return {"arch": _arch(), "tower": _tower(), "stairs": _stairs(), "hall": _hall(), "dome": _dome(), "bridge": _bridge()}


static func _arch() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	p.groups = [
		_group("menger", SAND, [
			_solid(_box(9, 8, 2.4), Vector3(0, 3.7, 0)),
			_solid(_cylinder(1.1, 8), Vector3(0, 3.7, 0), {"smoothness": 0.8, "copies": Vector3i(2, 1, 1), "spacing": Vector3(9, 0, 0)}),
			_solid(_box(9.4, 0.8, 3.0), Vector3(0, 7.4, 0))]),
		# Horseshoes over the opening, before and behind, whose pattern turns.
		_group("clockwork", BRASS, [
			_solid(_torus(2.15, 0.4), Vector3(0, 3.5, 0), {"rotation_degrees": Vector3(90, 0, 0), "copies": Vector3i(1, 1, 2), "spacing": Vector3(0, 0, 2.4)}),
			_solid(_box(6, 3, 5), Vector3(0, 2, 0), CUT)]),
	]
	p.cutters = [
		_solid(_box(3.2, 4, 4), Vector3(0, 1.5, 0)),
		_solid(_cylinder(1.6, 4), Vector3(0, 3.5, 0), {"rotation_degrees": Vector3(90, 0, 0)}),
	]
	return p


static func _tower() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	var solids: Array[RayMarchCsgSolid] = [
		_solid(_cylinder(3.2, 12, 2.5), Vector3(0, 5.7, 0)),
		_solid(_cylinder(3.9, 1.8), Vector3(0, 0.6, 0), {"smoothness": 1.2}),
		_solid(_cylinder(3.2, 2.2), Vector3(0, 12.1, 0), {"smoothness": 1.0}),
		_solid(_cylinder(2.5, 2), Vector3(0, 13.2, 0), CUT),
	]
	# The battlement's gaps, and slits below them.
	for i in 3:
		solids.append(_solid(_box(9, 1.2, 0.9), Vector3(0, 13.2, 0), CUT.merged({"rotation_degrees": Vector3(0, 60 * i, 0)})))
	for i in 2:
		solids.append(_solid(_box(9, 2.0, 0.5), Vector3(0, 7.0, 0), CUT.merged({"rotation_degrees": Vector3(0, 45 + 90 * i, 0)})))
	solids.append(_solid(_box(1.6, 2.8, 2.4), Vector3(0, 1.1, 3.4), CUT))
	p.groups = [
		_group("kaleido_rock", SAND, solids, 0.45),
		_group("ember", GREY, [_solid(_sphere(1.2), Vector3(0, 13.3, 0))]),
	]
	return p


static func _stairs() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	# Ten steps of 0.3 m up towards +z, cut out of a block, which the pattern then fits.
	var solids: Array[RayMarchCsgSolid] = [_solid(_box(4, 3.3, 4.5), Vector3(0, 1.35, 2.25))]
	for i in 9:
		var tread := 0.3 * (i + 1)
		var size := Vector3(5, 3.4 - tread, 0.45 * (i + 1) + 0.3)
		solids.append(_solid(_box(size.x, size.y, size.z), Vector3(0, tread + size.y * 0.5, size.z * 0.5 - 0.3), CUT))
	var slope := rad_to_deg(atan2(3.0, 4.5))
	p.groups = [
		_group("paving", GREY, solids, 0.1),
		_group("kaleido_rock", SAND, [
			_solid(_box(0.5, 1.6, 5.6), Vector3(0, 1.65, 2.1), {"rotation_degrees": Vector3(-slope, 0, 0), "copies": Vector3i(2, 1, 1), "spacing": Vector3(4.1, 0, 0)}),
			_solid(_box(6, 6, 4.75), Vector3(0, 2.7, 2.125), KEEP)]),
	]
	# Through the steps' edges: the walker cannot climb the steps themselves.
	var up := Vector3(0, 3, 4.5).normalized()
	var ramp := _box(3.6, 0.5, Vector3(0, 3, 4.5).length())
	p.collider_only = [_solid(ramp, Vector3(0, 1.5, 1.8) - up.cross(Vector3.RIGHT) * 0.25, {"rotation_degrees": Vector3(-slope, 0, 0)})]
	return p


static func _hall() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	p.groups = [
		_group("kaleido_twist", SAND, [
			_solid(_cylinder(0.6, 6.4), Vector3(0, 2.9, 0), {"copies": Vector3i(3, 1, 5), "spacing": Vector3(4.5, 0, 4.2)})]),
		_group("menger", GREY, [
			_solid(_box(13, 1.4, 21), Vector3(0, 6.4, 0)),
			_solid(_box(13, 0.4, 21), Vector3(0, -0.1, 0))]),
	]
	# The columns flare out into the roof and the floor.
	p.blend = 1.0
	p.cutters = [_solid(_cylinder(1.2, 3), Vector3(0, 6.4, 0), {"smoothness": 0.4, "copies": Vector3i(2, 1, 4), "spacing": Vector3(4.5, 0, 4.2)})]
	return p


static func _dome() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	p.groups = [
		_group("rosette", SAND, [
			_solid(_sphere(6), Vector3.ZERO),
			_solid(_cylinder(6.6, 1.4), Vector3(0, 0.4, 0), {"smoothness": 1.0}),
			_solid(_sphere(5.2), Vector3.ZERO, CUT),
			_solid(_box(15, 8, 15), Vector3(0, 3.7, 0), KEEP)], 0.35),
		_group("ember", GREY, [_solid(_torus(1.9, 0.35), Vector3(0, 5.65, 0))]),
		_group("chrome", GREY, [
			_solid(_sphere(1.3), Vector3(0, 1.7, 0)),
			_solid(_cylinder(1.6, 0.7), Vector3(0, 0.05, 0), {"smoothness": 1.0})]),
	]
	# Two ways through, crossing in the middle: only the shell is in them.
	var cuts: Array[RayMarchCsgSolid] = []
	for x in [0, 90]:
		for side in [-1, 1]:
			var at: Vector3 = Vector3(0, 0, 5.8 * side).rotated(Vector3.UP, deg_to_rad(x))
			cuts.append(_solid(_capsule(1.4, 6.4), at, {"smoothness": 0.3}))
	cuts.append(_solid(_cylinder(1.6, 3), Vector3(0, 6, 0), {}))
	p.cutters = cuts
	return p


static func _bridge() -> RayMarchPrefab:
	var p := RayMarchPrefab.new()
	p.groups = [
		_group("mandelbox", SAND, [
			_solid(_box(18, 3.3, 4.4), Vector3(0, 1.35, 0)),
			_solid(_cylinder(2.1, 6), Vector3(0, 0.2, 0), CUT.merged({"smoothness": 0.4, "rotation_degrees": Vector3(90, 0, 0),
					"copies": Vector3i(3, 1, 1), "spacing": Vector3(5.4, 0, 0)}))], 0.2),
		_group("kaleido", GREY, [
			_solid(_box(18, 1.4, 0.4), Vector3(0, 3.3, 0), {"copies": Vector3i(1, 1, 2), "spacing": Vector3(0, 0, 4.2)})]),
		_group("ember", GREY, [
			_solid(_sphere(0.45), Vector3(0, 4.2, 0), {"copies": Vector3i(4, 1, 2), "spacing": Vector3(5.4, 0, 4.2)})]),
	]
	return p


static func _group(preset: String, albedo: Color, solids: Array[RayMarchCsgSolid], shell := 0.0) -> RayMarchGroup:
	return RayMarchGroup.make(load("%s/%s.tres" % [PRESETS, preset]), albedo, solids, shell)


static func _solid(mesh: PrimitiveMesh, at: Vector3, changes := {}) -> RayMarchCsgSolid:
	return RayMarchCsgSolid.make(mesh, at, changes)


static func _box(x: float, y: float, z: float) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = Vector3(x, y, z)
	return m


static func _cylinder(radius: float, height: float, top := -1.0) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.bottom_radius = radius
	m.top_radius = radius if top < 0.0 else top
	m.height = height
	m.rings = 0
	return m


static func _sphere(radius: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	return m


static func _capsule(radius: float, height: float) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = height
	return m


## By the radius of the ring's middle and of the tube.
static func _torus(ring: float, tube: float) -> TorusMesh:
	var m := TorusMesh.new()
	m.inner_radius = ring - tube
	m.outer_radius = ring + tube
	return m
