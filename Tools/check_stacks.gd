extends SceneTree
## Checks the stacks of the test menu (Menu/stack_data.gd and what it uses).
##
##   godot --headless --path . -s res://Tools/check_stacks.gd
##       Without pictures: Menu/param_help.json is up to date; every effect of the menu has the
##       values its scenes have saved; and each setting of each effect, moved in the panel, comes
##       back the same through a file and arrives at the effect, and goes back again.
##   godot --path . -s res://Tools/check_stacks.gd -- --scenes [--only <A,B>]
##       In a window: each base scene has the kinds of settings that Menu/effects.json says, each
##       of its ray marching settings changes something, and leaving the scene puts it all back.
##       Splat files take minutes to read, so a few splats stand in for each.
##   godot --path . -s res://Tools/check_stacks.gd -- --render <folder> [--only <A,B>] [--part <i>/<n>]
##       In a window: each effect on RuinsVista against its own saved scene, then each on a ray
##       marched scene, with the pictures in the folder. --only takes the effects' folder names.
##   godot --path . -s res://Tools/check_stacks.gd -- --live <folder>
##       In a window: a stack built, reordered, tuned and taken apart on a running scene, which
##       ends as it began, in its picture and in memory, and is as made when opened again.
##   godot --path . -s res://Tools/check_stacks.gd -- --ui <folder>
##       In a window: the way through the menu, the builder, the scene and back, by its buttons
##       and keys.

const Registry := preload("res://Menu/menu_registry.gd")
const StackData := preload("res://Menu/stack_data.gd")
const EffectStack := preload("res://Menu/effect_stack.gd")
const SceneParams := preload("res://Menu/scene_params.gd")
const SettingList := preload("res://Menu/setting_list.gd")
const ParamPanel := preload("res://Menu/param_panel.gd")
const State := preload("res://Menu/menu_state.gd")
const Splats := preload("res://Experiments/GaussianSplat/gaussian_splat.gd")
const Help := preload("res://Tools/gen_param_help.gd")
const MARCHED := "res://Scenes/Experiments/RayMarchKaleidoscope/Blockout/Blockout.tscn"
const VISTA := "res://Scenes/Baseline/RuinsVista/RuinsVista.tscn"
## The mean difference of two pictures, of 255, that passes for the same. The partitions and the
## tilings that settle over time do not take the same way twice: for those, a few times what
## the saved scene differs from itself when it is opened again.
const SAME := 0.5
const LIKE_ITSELF := 2.0
const TRIES := 3
const SETTLE := 90

var _errors := 0
var _only: PackedStringArray = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	State.keep_stack = false
	# Pictures of one run are compared: whoever is at the machine is not to maximise it.
	get_root().unresizable = true
	var args := OS.get_cmdline_user_args()
	var at := args.find("--only")
	if at >= 0:
		_only = args[at + 1].split(",")
	if args.has("--scenes"):
		await _check_scenes()
	elif args.has("--ui"):
		await _check_ui(args[args.find("--ui") + 1])
	elif args.has("--live"):
		await _check_live(args[args.find("--live") + 1])
	elif args.has("--render"):
		var part := args.find("--part")
		await _render(args[args.find("--render") + 1], args[part + 1].split("/") if part >= 0 else PackedStringArray(["0", "1"]))
	else:
		_check_help()
		for effect: Dictionary in Registry.effects():
			_check_saved(effect)
			_check_settings(effect.id, Registry.effect_settings(effect.id, []))
		_check_settings("", SceneParams.settings(SceneParams.KINDS))
		_check_bad_files()
	print("check_stacks: %d error(s)" % _errors)
	quit(1 if _errors > 0 else 0)


func _fail(text: String) -> void:
	printerr("check_stacks: ", text)
	_errors += 1


func _check_help() -> void:
	if FileAccess.get_file_as_string(SettingList.HELP_PATH) != Help.text():
		_fail("Menu/param_help.json is behind: run Tools/gen_param_help.gd")


## The effect as the registry makes it against the one in each of its scenes.
func _check_saved(info: Dictionary) -> void:
	var made := Registry.make_effect(info.id, [])
	var scenes := 0
	for path: String in Registry._scenes:
		if Registry._scenes[path].get("effect") != info.id:
			continue
		scenes += 1
		if not ResourceLoader.exists(Registry._scenes[path].base):
			_fail("%s has no baseline scene" % path)
		var saved: PostFXEffect = null
		var state := (load(path) as PackedScene).get_state()
		for i in state.get_node_count():
			for p in state.get_node_property_count(i):
				var value: Variant = state.get_node_property_value(i, p)
				if value is Compositor:
					saved = value.compositor_effects[0] as PostFXEffect
		if saved == null or saved.get_script() != made.get_script():
			_fail("%s: the scene has another effect than Menu/effects.json says" % path)
			continue
		for setting in SettingList.of_object(made):
			if not SettingList.same(saved.get(setting.key), setting.default):
				_fail("%s: %s is %s in the scene and %s in the menu" % [path, setting.key, saved.get(setting.key), setting.default])
	print("check_stacks: %s, %d scene(s), %d settings" % [info.id, scenes, SettingList.of_object(made).size()])


## Another value than the setting has.
func _other(setting: Dictionary) -> Variant:
	match setting.kind:
		"bool":
			return not setting.default
		"enum":
			for option: Array in setting.options:
				if option[1] != setting.default:
					return option[1]
		"color":
			return Color(0.25, 0.5, 0.75)
		"colors":
			return PackedColorArray([Color(1, 0, 0), Color(0, 0.5, 1)])
		"vector":
			return Vector3(10, -20, 30)
	var other: float = setting.min if absf(setting.default - setting.min) > setting.step else setting.min + 2 * setting.step
	if setting.get("loose", false):
		other = setting.default + 3.0
	return type_convert(other, typeof(setting.default))


## `id` is the effect's, "" for the scene's own settings.
func _check_settings(id: String, settings: Array[Dictionary]) -> void:
	var keys := {}
	var told := {}
	var panel := ParamPanel.new()
	get_root().add_child(panel)
	panel.changed.connect(func(key: String, value: Variant) -> void: told[key] = value)
	panel.show_settings(settings, {})
	var data := StackData.new()
	data.base = VISTA
	data.kinds = []
	var values: Dictionary = data.scene_values if id == "" else data.add(id).values
	for setting in settings:
		if keys.has(setting.key):
			_fail("%s: two settings are called %s" % [id, setting.key])
		keys[setting.key] = true
		if panel.find_child("Row_" + setting.key, true, false) == null:
			_fail("%s: %s has no row in the panel" % [id, setting.key])
		var other: Variant = _other(setting)
		values[setting.key] = other
	if not told.is_empty():
		_fail("%s: showing the settings changes %s" % [id, told.keys()])
	_move_controls(id, panel, settings, told)
	panel.free()
	var read: Dictionary = StackData._unpacked(JSON.parse_string(JSON.stringify(StackData._packed(values))), settings, id)
	for setting in settings:
		if not read.has(setting.key) or not SettingList.same(read[setting.key], values[setting.key]):
			_fail("%s: %s comes back from a file as %s, not %s" % [id, setting.key, read.get(setting.key), values[setting.key]])
	if id == "":
		return
	# Through a file and onto the effect, and back.
	var file := "user://check_stack.json"
	data.save_to(file)
	var loaded: StackData = StackData.load_from(file)
	DirAccess.remove_absolute(file)
	if loaded == null or loaded.effects.size() != 1:
		_fail("%s: the stack does not load" % id)
		return
	var scene := Node3D.new()
	var camera := Camera3D.new()
	scene.add_child(camera)
	get_root().add_child(scene)
	var stack := EffectStack.new(scene, camera, loaded, VISTA)
	stack.apply()
	var effect: PostFXEffect = camera.compositor.compositor_effects[0]
	for setting in settings:
		if not SettingList.same(effect.get(setting.key), values[setting.key]):
			_fail("%s: %s is %s on the effect, not %s" % [id, setting.key, effect.get(setting.key), values[setting.key]])
	loaded.effects[0].values.clear()
	stack.apply()
	for setting in settings:
		if not SettingList.same(effect.get(setting.key), setting.default):
			_fail("%s: %s does not go back" % [id, setting.key])
	loaded.effects.clear()
	stack.apply()
	if not camera.compositor.compositor_effects.is_empty():
		_fail("%s: the effect stays when it is taken off" % id)
	scene.free()


## Moves each number and switch as a hand would, and presses its reset.
func _move_controls(id: String, panel: ParamPanel, settings: Array[Dictionary], told: Dictionary) -> void:
	for setting in settings:
		var row := panel.find_child("Row_" + setting.key, true, false)
		var other: Variant = _other(setting)
		if row == null:
			continue
		var control := row.get_child(1)
		match setting.kind:
			"bool":
				(control as CheckBox).button_pressed = other
			"int", "float":
				(control.get_child(-1) as SpinBox).value = other
			"vector":
				for i in 3:
					(control.get_child(i) as SpinBox).value = other[i]
			_:
				continue
		if not told.has(setting.key) or not SettingList.same(told[setting.key], other):
			_fail("%s: the panel tells %s for %s, not %s" % [id, told.get(setting.key), setting.key, other])
		(row.get_child(2) as Button).pressed.emit()
		if told[setting.key] != null:
			_fail("%s: %s is not reset" % [id, setting.key])


## Files that are wrong are to be refused, or read without what is wrong in them.
func _check_bad_files() -> void:
	print("check_stacks: warnings about wrong stacks are to follow")
	var wrong := [{}, {"base": 5}, {"base": "res://no/such.tscn"}, {"base": "res://Menu/play.gd"}]
	for data: Dictionary in wrong:
		if StackData.from_dictionary(data) != null:
			_fail("a wrong stack is taken: %s" % data)
	var odd: StackData = StackData.from_dictionary({"base": VISTA, "scene": {"no_such": 1.0, "exposure": "f"}, "effects": [
			3, {"effect": "NoSuch"}, {"effect": "PixelSort", "values": {"count": 1e12, "grains": 77, "jitter": [1], "x": 2}}]})
	if odd == null or odd.effects.size() != 1 or not odd.scene_values.is_empty() or odd.effects[0].values != {"count": 16384}:
		_fail("an odd stack is not put right: %s" % [odd.to_dictionary() if odd != null else null])


func _open(stack: StackData, path: String) -> Node:
	State.stack = stack
	State.scene_path = path
	State.scene_title = path
	var play: Node = load("res://Menu/play.tscn").instantiate()
	get_root().add_child(play)
	# The view is not to follow whoever is at the mouse meanwhile.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if play.player != null:
		play.player.set_process_unhandled_input(false)
	return play


func _close(play: Node) -> void:
	play.queue_free()
	await process_frame
	await process_frame


## Before a node reads its splat file: a few splats, as if they had been read from it.
func _stand_in(node: Node) -> void:
	if not node is Splats or node.source_path == "" or Splats._decoded.has(node.source_path):
		return
	var few: Dictionary = Splats.BuilderScript.create_canonical(8)
	for i in 8:
		few.positions[i] = Vector3(i, i % 2, i % 3)
		few.scales_linear[i] = Vector3.ONE * 0.1
		few.rotations[i] = Quaternion.IDENTITY
		few.opacities[i] = 1.0
	Splats._decoded[node.source_path] = few


func _check_scenes() -> void:
	node_added.connect(_stand_in)
	for path in Registry.bases():
		if not _only.is_empty() and not Array(_only).any(func(o: String) -> bool: return path.contains("/%s/" % o)):
			continue
		var stack: StackData = StackData.of_scene(path)
		var told := stack.kinds
		var play := _open(stack, path)
		for i in 10:
			await physics_frame
		var params: SceneParams = play._stack.params
		var info := Registry.scene_info(path)
		if Array(told) != Array(params.kinds):
			_fail("%s has settings of kinds %s, and Menu/effects.json says %s" % [path, params.kinds, told])
		var reach := params.reach()
		var idle: PackedStringArray = []
		for row: Array in SceneParams.MARCH:
			if row[0].any(func(k: String) -> bool: return k in params.kinds) and not reach.has(row[1]):
				idle.append(row[1])
		if not idle.is_empty():
			_fail("%s: nothing for %s to change" % [path, ", ".join(idle)])
		# All of them moved at once and drawn, then back.
		var before := _state_of(params)
		for setting in SceneParams.settings(params.kinds, {}, path):
			if setting.key != "splat_look":
				stack.scene_values[setting.key] = _other(setting)
		play._show_stack()
		var moved := _state_of(params)
		for i in 5:
			await process_frame
		stack.scene_values.clear()
		play._show_stack()
		if _differing(before, _state_of(params)) > 0:
			_fail("%s: something does not go back" % path)
		print("check_stacks: %s: %s, %d parameters, %d of them moved" % [info.full_title, ", ".join(params.kinds), before.size(), _differing(before, moved)])
		await _close(play)


func _state_of(params: SceneParams) -> Array:
	var out := []
	for knob in params._knobs:
		out.append(knob.object.get_carved_parameter(knob.surface, knob.name) if knob.object != null else knob.material.get_shader_parameter(knob.name))
		# What was never set reads as nothing until it is.
		if out[-1] == null:
			out[-1] = knob.first
	for effect in params._splats:
		out.append(effect.style)
	for sun in params._suns:
		out.append_array([sun.light_energy, sun.light_color, sun.basis])
	return out


func _differing(a: Array, b: Array) -> int:
	var count := 0
	for i in a.size():
		# Turned there and back, a direction differs in its last digits.
		if a[i] is Basis and b[i] is Basis and a[i].is_equal_approx(b[i]):
			continue
		if a[i] != b[i]:
			count += 1
	return count


func _shoot(stack: StackData, path: String, file: String) -> Image:
	var play := _open(stack, path)
	play._overlay.hide()
	for i in SETTLE:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := get_root().get_texture().get_image()
	image.save_png(file)
	await _close(play)
	return image


func _render(folder: String, part: PackedStringArray) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var number := -1
	for effect: Dictionary in Registry.effects():
		if not _only.is_empty() and not effect.id in _only:
			continue
		number += 1
		if number % int(part[1]) != int(part[0]):
			continue
		var saved: String = "res://Scenes/Experiments/%s/RuinsVista/RuinsVista.tscn" % effect.id
		if ResourceLoader.exists(saved):
			var one := await _shoot(null, saved, folder.path_join(effect.id + "_saved.png"))
			var other := await _shoot(StackData.of_scene(saved), VISTA, folder.path_join(effect.id + "_stack.png"))
			var differs := _difference(one, other)
			var itself := 0.0
			for i in TRIES if differs > SAME else 0:
				itself = maxf(itself, _difference(one, await _shoot(null, saved, folder.path_join(effect.id + "_again.png"))))
			print("check_stacks: %s: %.2f of 255 from its own scene%s" % [effect.id, differs, ", which is up to %.2f from itself" % itself if itself > 0.0 else ""])
			if differs > maxf(SAME, LIKE_ITSELF * itself):
				_fail("%s on RuinsVista is not as its own scene" % effect.id)
		var marched: StackData = StackData.of_scene(MARCHED)
		marched.add(effect.id)
		await _shoot(marched, MARCHED, folder.path_join(effect.id + "_marched.png"))


func _picture(file: String, frames := 20) -> Image:
	for i in frames:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := get_root().get_texture().get_image()
	image.save_png(file)
	return image


func _check_live(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var path := "res://Scenes/Experiments/RayMarch/Blockout/Blockout.tscn"
	var play := _open(null, path)
	play._overlay.hide()
	var first := await _picture(folder.path_join("live_0_as_made.png"), SETTLE)
	play._open_builder()
	play._builder.hide()
	var stack: StackData = play._stack.data
	var same := _difference(first, await _picture(folder.path_join("live_1_opened.png")))
	if same > SAME:
		_fail("opening the settings changes the picture by %.2f" % same)
	var memory := 0
	for round in 4:
		var a: Dictionary = stack.add("TetrominoPalette")
		play._show_stack()
		await _picture(folder.path_join("live_2_mosaic.png"))
		if play.player.camera.environment.tonemap_mode != Environment.TONE_MAPPER_LINEAR:
			_fail("an effect that tonemaps leaves the scene's tonemapper on")
		var b: Dictionary = stack.add("PixelSortVoronoi")
		b.values.count = 100
		play._show_stack()
		await _picture(folder.path_join("live_3_mosaic_sorted.png"))
		stack.move(b.uid, -1)
		stack.copy_of(b.uid)
		play._show_stack()
		await _picture(folder.path_join("live_4_sorted_twice_mosaic.png"))
		a.on = false
		stack.scene_values = {"hue": 0.4, "cell": 1.7, "crease_more": 1.5, "sun_turn": 90.0, "fog_more": 0.02}
		play._show_stack()
		await _picture(folder.path_join("live_5_scene_sorted.png"))
		for mode in play.DisplayModes.MODES.size():
			State.display_mode = mode
			play._show_stack()
			await process_frame
		State.display_mode = 0
		for entry: Dictionary in stack.effects.duplicate():
			stack.remove(entry.uid)
		play._show_stack()
		await _picture(folder.path_join("live_6_scene_tuned.png"))
		stack.scene_values.clear()
		play._show_stack()
		var last := await _picture(folder.path_join("live_7_all_taken_off.png"), SETTLE)
		var differs := _difference(first, last)
		var now := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED))
		print("check_stacks: round %d: %.2f of 255 from as made, %.0f MB of video memory" % [round, differs, now / 1e6])
		if differs > SAME:
			_fail("the scene is not as made with everything taken off")
		if round == 0:
			memory = now
		elif now > memory + 8e6:
			_fail("video memory grows")
	stack.scene_values = {"hue": 0.4, "depth": 0.2}
	play._show_stack()
	await _close(play)
	var again := _difference(first, await _shoot(null, path, folder.path_join("live_8_opened_again.png")))
	print("check_stacks: opened again: %.2f of 255 from as made" % again)
	if again > SAME:
		_fail("what was tuned is still there when the scene is opened again")
	# A post-process scene as it is saved, whose environment has the tonemapper off for its effect.
	play = _open(null, "res://Scenes/Experiments/TetrominoPalette/RuinsVista/RuinsVista.tscn")
	play._overlay.hide()
	first = await _picture(folder.path_join("live_9_palette_as_made.png"), SETTLE)
	play._open_builder()
	play._builder.hide()
	var adopted := _difference(first, await _picture(folder.path_join("live_10_palette_opened.png")))
	play._stack.data.effects[0].on = false
	play._show_stack()
	var bare := await _picture(folder.path_join("live_11_palette_off.png"))
	await _close(play)
	var off := _difference(bare, await _shoot(null, VISTA, folder.path_join("live_12_baseline.png")))
	print("check_stacks: a saved palette scene: %.2f of 255 from as made with its settings open, %.2f from the baseline with the effect off" % [adopted, off])
	if adopted > SAME or off > SAME:
		_fail("a saved palette scene does not open in the settings as it is")


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		Input.parse_input_event(event)
		await process_frame
		await process_frame


## Clicks the middle of the first visible button of that text, as the mouse would.
func _click(text: String) -> void:
	for button: Button in current_scene.find_children("*", "Button", true, false):
		if button.text != text or not button.is_visible_in_tree() or button.disabled:
			continue
		var scroll := button.get_parent()
		while scroll != null and not scroll is ScrollContainer:
			scroll = scroll.get_parent()
		if scroll != null:
			(scroll as ScrollContainer).ensure_control_visible(button)
			await process_frame
			await process_frame
		var at := button.get_global_transform_with_canvas() * (button.size / 2.0)
		var over := InputEventMouseMotion.new()
		over.position = at
		get_root().push_input(over, true)
		for down in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.position = at
			event.pressed = down
			get_root().push_input(event, true)
			await process_frame
		await process_frame
		return
	_fail("there is no button \"%s\" to click" % text)


func _expect(what: String, holds: bool) -> void:
	print("check_stacks: %s %s" % ["ok   " if holds else "FAILS", what])
	if not holds:
		_errors += 1


func _until_play() -> Node:
	for i in 600:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == "res://Menu/play.tscn" and current_scene.player != null and current_scene.player.is_physics_processing():
			return current_scene
	_fail("the scene does not open")
	return null


func _check_ui(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	change_scene_to_file("res://Menu/main_menu.tscn")
	for i in 5:
		await process_frame
	await _picture(folder.path_join("ui_1_menu.png"), 5)
	await _click("Post-process  >")
	await _click("Cel shading  >")
	await _picture(folder.path_join("ui_2_scenes.png"), 5)
	await _click("Tune")
	var builder: Node = current_scene._builder
	_expect("Tune opens the builder", builder != null)
	_expect("  with the baseline scene and the effect", builder.data.base.contains("/Baseline/") and builder.data.effects.size() == 1 and builder.data.effects[0].id == "Cel")
	await _click("Change")
	await _picture(folder.path_join("ui_3_bases.png"), 5)
	await _click("PropShowcase")
	await _click("+ Add an effect")
	await _picture(folder.path_join("ui_4_effects.png"), 5)
	await _click("Streaks")
	_expect("an effect is added under another base", builder.data.base.ends_with("PropShowcase.tscn") and builder.data.effects.size() == 2)
	await _click("^")
	_expect("  and moved up", builder.data.effects[0].id == "PixelSortStreaks")
	await _picture(folder.path_join("ui_5_built.png"), 5)
	await _click("Launch")
	var play := await _until_play()
	if play == null:
		return
	play.player.set_process_unhandled_input(false)
	var camera: Camera3D = play.player.camera
	_expect("Launch opens it with both", camera.compositor.compositor_effects.size() == 2)
	await _key(KEY_TAB)
	_expect("Tab opens the settings and frees the mouse", play._builder.visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE)
	await _click("Copy")
	_expect("  where an effect can be copied", camera.compositor.compositor_effects.size() == 3)
	await _picture(folder.path_join("ui_6_live.png"), 20)
	await _click("X")
	_expect("  and taken off", camera.compositor.compositor_effects.size() == 2)
	play._builder._name.grab_focus()
	play._builder._name.edit()
	await process_frame
	await process_frame
	_expect("the walker stands still while something is typed", not play.player.hears_keys)
	await _key(KEY_ESCAPE)
	if play._builder.visible:
		await _key(KEY_ESCAPE)
	await process_frame
	await process_frame
	_expect("Esc closes them, and the walker hears again", not play._builder.visible and play.player.hears_keys)
	await _key(KEY_ESCAPE)
	await _key(KEY_ESCAPE)
	for i in 10:
		await process_frame
	_expect("Esc twice goes back to the builder, as it was", current_scene.scene_file_path.ends_with("main_menu.tscn") and current_scene._builder != null and current_scene._builder.data.effects.size() == 2)
	await _key(KEY_ESCAPE)
	_expect("  and once more to the menu", current_scene._builder == null)


func _difference(a: Image, b: Image) -> float:
	if a.get_size() != b.get_size():
		_fail("the window went from %s to %s during the check: run it again" % [a.get_size(), b.get_size()])
		return INF
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	return a.compute_image_metrics(b, false).mean
