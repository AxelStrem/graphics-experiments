extends CharacterBody3D
## A first-person walker for looking at the experiment scenes in motion. It builds its
## own capsule and camera, so it needs no scene file. The origin is at the feet.
##
## WASD move, mouse look, Shift run, Space jump (up while flying), Ctrl down while
## flying, F toggles flying with no collision. The play scene handles Esc.

const WALK_SPEED := 4.5
const RUN_SPEED := 9.0
const FLY_SPEED := 10.0
const FLY_FAST_SPEED := 40.0
const JUMP_SPEED := 5.0
const MOUSE_SENSITIVITY := 0.0025
const EYE_HEIGHT := 1.65

var flying := false
var camera: Camera3D

var _pitch := 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)


func _init() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.8
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position.y = 0.9
	add_child(collision)
	camera = Camera3D.new()
	camera.position.y = EYE_HEIGHT
	add_child(camera)
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.3


## Copies the lens of one of the scene's own cameras, so that the view matches its shots.
func copy_lens(from: Camera3D) -> void:
	camera.fov = from.fov
	camera.near = minf(from.near, 0.1)
	camera.far = from.far
	camera.attributes = from.attributes
	camera.environment = from.environment
	camera.compositor = from.compositor


## Puts the feet at `feet` and turns the view to `look` (a forward direction).
func place(feet: Vector3, look: Vector3) -> void:
	global_position = feet
	velocity = Vector3.ZERO
	var flat := Vector3(look.x, 0.0, look.z)
	if flat.length() > 0.001:
		rotation.y = atan2(-flat.x, -flat.z)
	_pitch = clampf(asin(clampf(look.normalized().y, -1.0, 1.0)), -1.5, 1.5)
	camera.rotation.x = _pitch


func set_flying(on: bool) -> void:
	flying = on
	velocity = Vector3.ZERO
	# Flying passes through everything: grass and foliage colliders can trap a walker.
	collision_mask = 0 if on else 1


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * MOUSE_SENSITIVITY
		_pitch = clampf(_pitch - event.relative.y * MOUSE_SENSITIVITY, -1.5, 1.5)
		camera.rotation.x = _pitch
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
		set_flying(not flying)


func _physics_process(delta: float) -> void:
	var input := Vector2(
		float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
	var fast := Input.is_key_pressed(KEY_SHIFT)
	if flying:
		# Fly where the camera looks.
		var dir := camera.global_basis * Vector3(input.x, 0.0, input.y)
		dir.y += float(Input.is_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL))
		velocity = dir.limit_length(1.0) * (FLY_FAST_SPEED if fast else FLY_SPEED)
		global_position += velocity * delta
		return
	var dir := global_basis * Vector3(input.x, 0.0, input.y)
	dir.y = 0.0
	dir = dir.limit_length(1.0)
	var speed := RUN_SPEED if fast else WALK_SPEED
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		if Input.is_key_pressed(KEY_SPACE):
			velocity.y = JUMP_SPEED
	else:
		velocity.y -= _gravity * delta
	move_and_slide()
