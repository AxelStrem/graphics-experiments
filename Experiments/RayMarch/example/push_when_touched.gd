extends RigidBody3D
## Lets a CharacterBody3D push the body, which Godot does not do by itself.

@export var push := 12.0
## How near counts as touching, from the body's centre.
@export var reach := 1.2

var _near := Area3D.new()


func _ready() -> void:
	var shape := CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	shape.shape.radius = reach
	_near.add_child(shape)
	add_child(_near)


func _physics_process(_delta: float) -> void:
	for body in _near.get_overlapping_bodies():
		if body is CharacterBody3D:
			var away: Vector3 = global_position - body.global_position
			away.y = 0.0
			apply_central_force(away.normalized() * push * mass)
