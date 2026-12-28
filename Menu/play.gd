extends Node
## Opens one experiment scene (chosen in the menu, see menu_state.gd) with a first-person
## walker. The scene itself is not changed: its cameras are switched off, bare meshes get
## collision so the walker has ground to stand on, and the walker's camera takes over.
##
## Run directly with a scene path: godot --path . res://Menu/play.tscn -- <scene.tscn>
## [--screenshot <file.png>], which saves a frame once the scene has settled and quits.
## --view <n> starts with the nth of VIEW_SETTINGS, --no-shadows with the shadows off,
## --mode <n> with the nth display mode (display_modes.gd), counted from 0 as well.

const State := preload("res://Menu/menu_state.gd")
const ViewScaling := preload("res://Tools/view_scaling.gd")
const DisplayModes := preload("res://Menu/display_modes.gd")
const PlayerScript := preload("res://Menu/player.gd")
const MENU_SCENE := "res://Menu/main_menu.tscn"
## Bodies under a node whose name holds one of these do not block the walker: grass
## prefabs import with trimesh colliders that a capsule cannot step over.
const PASSABLE := ["Grass"]
## What the U key goes through: [name, ViewScaling kind, scale], or "auto" for the kind, which
## leaves the scale to an AutoResolution. The first is the
## project's own setting, so a scene looks as it was made until the key is pressed.
const VIEW_SETTINGS := [
	["native", "", 1.0],
	["FSR 1 at 0.77", "fsr1", 0.77],
	["FSR 1 at 0.67", "fsr1", 0.67],
	["FSR 1 at 0.5", "fsr1", 0.5],
	["FSR 1 at 0.4", "fsr1", 0.4],
	["FSR 1 at 0.33", "fsr1", 0.33],
	["FSR 2 at 1.0 (antialiasing)", "fsr2", 1.0],
	["FSR 2 at 0.67", "fsr2", 0.67],
	["auto, 60 fps", "auto", 1.0],
]

var player: CharacterBody3D
var _scene: Node
var _shots: Array[Camera3D] = []
var _spawn := Transform3D.IDENTITY
var _overlay: Label
var _keys_text := ""
var _own_view: Dictionary
## The scene's lights that cast shadows as it was made: the only ones the H key touches.
var _shadow_lights: Array[Light3D] = []
var _display: DisplayModes
var _auto: AutoResolution


func _ready() -> void:
	_own_view = ViewScaling.save(get_viewport())
	_set_view(State.view_setting)
	var path := State.scene_path
	for arg in OS.get_cmdline_user_args():
		if arg.ends_with(".tscn"):
			path = arg
			State.scene_title = arg
	var view_arg := OS.get_cmdline_user_args().find("--view")
	if view_arg >= 0 and view_arg + 1 < OS.get_cmdline_user_args().size():
		_set_view(clampi(int(OS.get_cmdline_user_args()[view_arg + 1]), 0, VIEW_SETTINGS.size() - 1))
	if OS.get_cmdline_user_args().has("--no-shadows"):
		State.shadows = false
	var mode_arg := OS.get_cmdline_user_args().find("--mode")
	if mode_arg >= 0 and mode_arg + 1 < OS.get_cmdline_user_args().size():
		State.display_mode = clampi(int(OS.get_cmdline_user_args()[mode_arg + 1]), 0, DisplayModes.MODES.size() - 1)
	_build_overlay()
	var packed: PackedScene = load(path) if path != "" and ResourceLoader.exists(path) else null
	if packed == null:
		_overlay.text = "Could not load the scene '%s'.\nEsc: back to the menu." % path
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	_scene = packed.instantiate()
	add_child(_scene)
	move_child(_scene, 0)
	_set_view(State.view_setting)
	for light: Light3D in _scene.find_children("*", "Light3D", true, false):
		if light.shadow_enabled:
			_shadow_lights.append(light)
	_set_shadows(State.shadows)

	for cam: Camera3D in _scene.find_children("*", "Camera3D", true, false):
		cam.current = false
		if cam.name.begins_with("Shot_"):
			_shots.append(cam)
	_shots.sort_custom(func(a: Camera3D, b: Camera3D) -> bool: return String(a.name) < String(b.name))
	var added := _add_collision(_scene)
	_make_passable(_scene)

	player = PlayerScript.new()
	player.name = "Player"
	add_child(player)
	var reference: Camera3D = _shots[0] if not _shots.is_empty() else null
	if reference == null:
		var any := _scene.find_children("*", "Camera3D", true, false)
		reference = any[0] if not any.is_empty() else null
	if reference != null:
		player.copy_lens(reference)
		_spawn = reference.global_transform
	player.camera.make_current()
	_display = DisplayModes.new(_scene, player.camera)
	_display.apply(State.display_mode)
	player.global_position = _spawn.origin
	print("play: %s, %d collider(s) added, %d shot(s)" % [path, added, _shots.size()])

	_keys_text = "WASD move   mouse look   wheel speed   Shift run   Space jump   F fly (Space/Ctrl up/down)\n" \
			+ "1-%d jump to the scene's shots   R respawn   U upscaling   H shadows   V display mode   Esc free mouse, Esc again: menu" % maxi(1, mini(9, _shots.size()))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# The colliders added above are in the physics space only after a physics frame.
	player.set_physics_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_respawn()
	player.set_physics_process(true)
	var args := OS.get_cmdline_user_args()
	var at := args.find("--screenshot")
	if at >= 0 and at + 1 < args.size():
		await _screenshot(args[at + 1])


## The window outlives this scene, and the menu wants it as it was.
func _exit_tree() -> void:
	ViewScaling.restore(get_viewport(), _own_view)
	if _display != null:
		_display.restore()


func _set_view(setting: int) -> void:
	State.view_setting = setting
	var chosen: Array = VIEW_SETTINGS[setting]
	if _auto != null and chosen[1] != "auto":
		_auto.free()
		_auto = null
	if chosen[1] == "":
		ViewScaling.restore(get_viewport(), _own_view)
	elif chosen[1] == "auto":
		if _auto == null:
			ViewScaling.restore(get_viewport(), _own_view)
			_auto = AutoResolution.new()
			add_child(_auto)
	else:
		ViewScaling.apply(get_viewport(), chosen[1], chosen[2])
	if _scene != null:
		ViewScaling.tell_shaders(_scene, chosen[1], chosen[2])


func _view_text() -> String:
	var text: String = VIEW_SETTINGS[State.view_setting][0]
	if _auto != null:
		text += ": native" if _auto.scale == 1.0 else ": FSR 1 at %s" % _auto.scale
	return text


func _set_shadows(on: bool) -> void:
	State.shadows = on
	for light in _shadow_lights:
		light.shadow_enabled = on


func _screenshot(file: String) -> void:
	for i in 90:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(file)
	print("play: saved ", file)
	get_tree().quit()


func _process(_delta: float) -> void:
	if player == null:
		return
	if player.global_position.y < _spawn.origin.y - 300.0:
		_respawn()
	_overlay.text = "%s   %d fps   %s, speed x%.2f   %s%s%s\n%s" % [State.scene_title, Engine.get_frames_per_second(),
			"FLYING" if player.flying else "walking", player.speed_scale, _view_text(),
			"" if State.shadows else "   shadows off",
			"" if State.display_mode == 0 else "   showing " + DisplayModes.MODES[State.display_mode][0], _keys_text]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and player != null:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			get_tree().change_scene_to_file(MENU_SCENE)
	elif event is InputEventKey and event.pressed and not event.echo and player != null:
		if event.keycode == KEY_R:
			_respawn()
		elif event.keycode == KEY_U:
			_set_view((State.view_setting + 1) % VIEW_SETTINGS.size())
		elif event.keycode == KEY_H:
			_set_shadows(not State.shadows)
		elif event.keycode == KEY_V:
			State.display_mode = (State.display_mode + 1) % DisplayModes.MODES.size()
			_display.apply(State.display_mode)
		elif event.keycode >= KEY_1 and event.keycode <= KEY_9:
			var i: int = event.keycode - KEY_1
			if i < _shots.size():
				# A shot's view exactly, so it can be held against the stills: flying keeps it there.
				player.set_flying(true)
				player.place(_shots[i].global_position - Vector3(0.0, PlayerScript.EYE_HEIGHT, 0.0),
						-_shots[i].global_basis.z)


## Stands the walker on whatever is below the spawn camera, looking the way it looks.
func _respawn() -> void:
	var from := _spawn.origin
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 1000.0)
	query.exclude = [player.get_rid()]
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	var look := -_spawn.basis.z
	if hit.is_empty():
		# Nothing to stand on: start flying at the camera.
		player.set_flying(true)
		player.place(from - Vector3(0.0, PlayerScript.EYE_HEIGHT, 0.0), look)
	else:
		player.set_flying(false)
		# Walking starts level; the shot cameras often look down from above.
		player.place(hit["position"] + Vector3.UP * 0.05, Vector3(look.x, 0.0, look.z))


## Gives every scriptless MeshInstance3D that has no body of its own a static trimesh
## body. Hidden meshes count too: a scene that draws its ground as splats keeps the mesh,
## hidden, and it is still the ground. Scripted meshes (impostor quads) and meshes an
## effect makes at run time (splat instances, which have no owner) are skipped, as their
## mesh is not the shape of the object.
func _add_collision(root: Node) -> int:
	var count := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or mi.owner == null or mi.get_script() != null or _has_body(mi):
			continue
		var shape := mi.mesh.create_trimesh_shape()
		if shape == null:
			continue
		var body := StaticBody3D.new()
		body.name = "_WalkCollision"
		var collision := CollisionShape3D.new()
		collision.shape = shape
		body.add_child(collision)
		mi.add_child(body)
		count += 1
	return count


func _has_body(node: Node) -> bool:
	if not node.find_children("*", "CollisionObject3D", true, false).is_empty():
		return true
	var p := node.get_parent()
	while p != null and p != self:
		if p is CollisionObject3D:
			return true
		p = p.get_parent()
	return false


func _make_passable(root: Node) -> void:
	for body: CollisionObject3D in root.find_children("*", "CollisionObject3D", true, false):
		var path := String(body.get_path())
		for word: String in PASSABLE:
			if path.contains(word):
				body.collision_layer = 0
				break


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_overlay = Label.new()
	_overlay.position = Vector2(12, 8)
	_overlay.add_theme_color_override("font_color", Color.WHITE)
	_overlay.add_theme_color_override("font_outline_color", Color.BLACK)
	_overlay.add_theme_constant_override("outline_size", 4)
	layer.add_child(_overlay)
