extends FractalObject
## Plain from afar, and carved as the camera comes near.

@export var plain_from := 14.0
@export var full_from := 5.0


func _ready() -> void:
	# FractalObject itself does nothing each frame.
	set_process(true)


func _process(delta: float) -> void:
	super(delta)
	if Engine.is_editor_hint():
		return
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		intensity = smoothstep(plain_from, full_from, camera.global_position.distance_to(global_position))
