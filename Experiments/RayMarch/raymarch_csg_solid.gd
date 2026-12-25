@tool
class_name RayMarchCsgSolid
extends Resource
## One solid of a RayMarchPrefab: a primitive mesh, where it is, and how it joins the
## solids before it in its group.

enum Operation { UNION, SUBTRACTION, INTERSECTION }

## Its shape and size: any mesh RayMarchSolid.describe() knows.
@export var mesh: PrimitiveMesh
@export var position := Vector3.ZERO
@export var rotation_degrees := Vector3.ZERO
## A group's first solid has none, and the prefab's cutters always subtract.
@export var operation := Operation.UNION
## Rounds the join over about this width, in metres; 0 for a sharp one. It moves the
## surface by a quarter of it at most.
@export var smoothness := 0.0
## Copies along the prefab's axes, centred on `position`. They must not touch each other,
## and count as one solid for the shader's cost.
@export var copies := Vector3i.ONE
@export var spacing := Vector3.ZERO


static func make(of: PrimitiveMesh, at := Vector3.ZERO, changes := {}) -> RayMarchCsgSolid:
	var s := RayMarchCsgSolid.new()
	s.mesh = of
	s.position = at
	for key: String in changes:
		s.set(key, changes[key])
	return s


func basis() -> Basis:
	return Basis.from_euler(rotation_degrees * (PI / 180.0))


func has_copies() -> bool:
	return copies != Vector3i.ONE


## The spacing the shader divides by: never 0, which means nothing along an axis of one.
func safe_spacing() -> Vector3:
	return Vector3(
			spacing.x if copies.x > 1 else 1.0,
			spacing.y if copies.y > 1 else 1.0,
			spacing.z if copies.z > 1 else 1.0)


## Where each copy is.
func places() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for x in copies.x:
		for y in copies.y:
			for z in copies.z:
				var from_middle := Vector3(x, y, z) - (Vector3(copies) - Vector3.ONE) * 0.5
				out.append(Transform3D(basis(), position + from_middle * safe_spacing()))
	return out
