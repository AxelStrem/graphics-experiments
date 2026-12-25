extends Node3D
## Turns the node, and moves it up and down. Any node will do: the fractal goes with it.

@export var degrees_a_second := Vector3(0, 20, 0)
@export var height := 0.3
@export var seconds := 5.0

var _from: Vector3
var _time := 0.0


func _ready() -> void:
	_from = position


# In step with physics, for the collider's sake.
func _physics_process(delta: float) -> void:
	_time += delta
	position.y = _from.y + height * sin(TAU * _time / seconds)
	rotation_degrees += degrees_a_second * delta
