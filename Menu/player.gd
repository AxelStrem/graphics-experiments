extends CharacterBody3D
## A first-person walker for looking at the experiment scenes in motion. It builds its
## own capsule and camera, so it needs no scene file. The origin is at the feet.
##
## WASD move, mouse look, Shift run, Space jump (up while flying), Ctrl down while
## flying, F toggles flying with no collision, the mouse wheel sets how fast it moves. The play
## scene handles Esc.

const WALK_SPEED := 4.5
const RUN_SPEED := 9.0
const FLY_SPEED := 10.0
const FLY_FAST_SPEED := 40.0
const JUMP_SPEED := 5.0
const MOUSE_SENSITIVITY := 0.0025
const EYE_HEIGHT := 1.65
## What a notch of the wheel does to the speed, and how slow and fast it gets: slow enough to
## look at a needle of a tree from a few centimetres.
const SPEED_NOTCH := 1.25
const SPEED_LEAST := 0.02
const SPEED_MOST := 4.0
## Near enough for that too. Depth is stored as a reversed float, so the far view loses nothing.
const NEAR := 0.02

var flying := false
## Off while something is being typed, as the walker asks which keys are down by itself.
var hears_keys := true
## Set by the wheel, for walking and flying alike.
var speed_scale := 1.0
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
	camera.near = minf(from.near, NEAR)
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
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var by := SPEED_NOTCH if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / SPEED_NOTCH
		speed_scale = clampf(speed_scale * by, SPEED_LEAST, SPEED_MOST)
		# Back to exactly 1 after as many notches the other way.
		if is_equal_approx(speed_scale, 1.0):
			speed_scale = 1.0
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
		set_flying(not flying)


func _physics_process(delta: float) -> void:
	var input := Vector2(
		float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
	var fast := Input.is_key_pressed(KEY_SHIFT)
	var up := Input.is_key_pressed(KEY_SPACE)
	var down := Input.is_key_pressed(KEY_CTRL)
	if not hears_keys:
		input = Vector2.ZERO
		up = false
		down = false
	if flying:
		# Fly where the camera looks.
		var dir := camera.global_basis * Vector3(input.x, 0.0, input.y)
		dir.y += float(up) - float(down)
		velocity = dir.limit_length(1.0) * (FLY_FAST_SPEED if fast else FLY_SPEED) * speed_scale
		global_position += velocity * delta
		return
	var dir := global_basis * Vector3(input.x, 0.0, input.y)
	dir.y = 0.0
	dir = dir.limit_length(1.0)
	var speed := (RUN_SPEED if fast else WALK_SPEED) * speed_scale
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		if up:
			velocity.y = JUMP_SPEED
	else:
		velocity.y -= _gravity * delta
	move_and_slide()
