extends Control
## The project's main scene: a tree menu of the experiment scenes (see menu_registry.gd).
## Choosing a scene opens it in Menu/play.tscn with a first-person walker.

const Registry := preload("res://Menu/menu_registry.gd")
const State := preload("res://Menu/menu_state.gd")
const PLAY_SCENE := "res://Menu/play.tscn"

var _root: Dictionary
## The open branch, as child indices from the root.
var _branch: Array[int] = []

var _crumbs: Label
var _list: VBoxContainer
var _description: Label
var _back: Button


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_root = Registry.build()
	_build_ui()
	_branch = State.menu_branch.duplicate()
	if _node_at(_branch).is_empty():
		_branch = []
	_show()
	# --screenshot <file.png> [--open <i,j,...>]: open a branch, save a frame and quit.
	var args := OS.get_cmdline_user_args()
	var at := args.find("--screenshot")
	if at >= 0 and at + 1 < args.size():
		var open := args.find("--open")
		if open >= 0 and open + 1 < args.size():
			for part in args[open + 1].split(","):
				_branch.append(int(part))
			_show()
		for i in 10:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(args[at + 1])
		get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") or (event is InputEventKey and event.pressed and event.keycode == KEY_BACKSPACE):
		if not _branch.is_empty():
			_go_back()
			get_viewport().set_input_as_handled()


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.1)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 48)
	add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	margin.add_child(column)

	var title := Label.new()
	title.text = "Graphics experiments: walk-through"
	title.add_theme_font_size_override("font_size", 32)
	column.add_child(title)

	_crumbs = Label.new()
	_crumbs.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	column.add_child(_crumbs)

	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 32)
	column.add_child(row)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(420, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	row.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)

	_description = Label.new()
	_description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_description.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_description.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(_description)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	column.add_child(bottom)
	_back = Button.new()
	_back.text = "< Back (Esc)"
	_back.pressed.connect(_go_back)
	bottom.add_child(_back)
	var quit := Button.new()
	quit.text = "Quit"
	quit.pressed.connect(func() -> void: get_tree().quit())
	bottom.add_child(quit)
	var hint := Label.new()
	hint.text = "In a scene: WASD move, mouse look, Shift run, Space jump, F fly, Esc menu"
	hint.add_theme_color_override("font_color", Color(0.6, 0.6, 0.65))
	bottom.add_child(hint)


func _node_at(branch: Array[int]) -> Dictionary:
	var node := _root
	for i in branch:
		var children: Array = node.get("children", [])
		if i < 0 or i >= children.size():
			return {}
		node = children[i]
	return node


func _show() -> void:
	var node := _node_at(_branch)
	var names: PackedStringArray = []
	var walk := _root
	for i in _branch:
		walk = walk["children"][i]
		names.append(walk["title"])
	_crumbs.text = " > ".join(names) if not names.is_empty() else "Choose an idea"
	_back.disabled = _branch.is_empty()
	_description.text = _root.get("error", node.get("description", ""))

	for child in _list.get_children():
		child.queue_free()
	var children: Array = node.get("children", [])
	var first: Button = null
	for i in children.size():
		var child: Dictionary = children[i]
		var button := Button.new()
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_font_size_override("font_size", 20)
		var is_branch := child.has("children")
		button.text = child["title"] + ("  >" if is_branch else "")
		var desc: String = child.get("description", "")
		button.focus_entered.connect(func() -> void: _description.text = desc)
		button.mouse_entered.connect(func() -> void: _description.text = desc)
		button.pressed.connect(_choose.bind(i))
		_list.add_child(button)
		if first == null:
			first = button
	if first != null:
		first.grab_focus.call_deferred()


func _choose(index: int) -> void:
	var child: Dictionary = _node_at(_branch)["children"][index]
	if child.has("children"):
		_branch.append(index)
		_show()
		return
	State.scene_path = child["scene"]
	var names: PackedStringArray = []
	var walk := _root
	for i in _branch:
		walk = walk["children"][i]
		names.append(walk["title"])
	names.append(child["title"])
	State.scene_title = " > ".join(names)
	State.menu_branch = _branch.duplicate()
	# Loading blocks (splat scenes decode their clouds for many seconds), so say so first.
	_description.text = "Loading %s ...\n\nScenes with trained splats decode their cloud first, which can take a minute or more." % State.scene_title
	for button in _list.get_children():
		button.disabled = true
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().change_scene_to_file(PLAY_SCENE)


func _go_back() -> void:
	if _branch.is_empty():
		return
	_branch.pop_back()
	_show()
