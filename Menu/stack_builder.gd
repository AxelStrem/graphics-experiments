extends PanelContainer
## Where a stack is put together: its base scene, the post-processes on top, and the settings
## of whichever is selected. The menu shows it over the whole window, with a button to launch
## the stack; the play scene shows it `live`, at the side of the running scene, where every
## change is seen at once and the base stays as it is.

const Registry := preload("res://Menu/menu_registry.gd")
const StackData := preload("res://Menu/stack_data.gd")
const SceneParams := preload("res://Menu/scene_params.gd")
const ParamPanel := preload("res://Menu/param_panel.gd")

## The stack is no longer as it was.
signal changed
signal launched
signal closed

## The uid of an entry, or this for the base.
const BASE := 0
const LIVE_WIDTH := 400
const FONT_SIZE := 14
const LIVE_FONT_SIZE := 12
const DIM := Color(0.65, 0.67, 0.74)

var data: StackData
var live := false

var _selected := BASE
var _rows: VBoxContainer
var _title: Label
var _about: Label
var _panel: ParamPanel
var _choices: VBoxContainer
var _reset: Button
var _name: LineEdit
var _said: Label


func setup(stack: StackData, is_live := false) -> void:
	data = stack
	live = is_live
	_build_ui()
	_show_stack()
	select(BASE)


## Shows the settings of the base or of one of the effects.
func select(uid: int) -> void:
	_selected = uid
	_choices.hide()
	_panel.show()
	_reset.show()
	var values := data.scene_values
	var settings: Array[Dictionary]
	if uid == BASE:
		var info := Registry.scene_info(data.base)
		_title.text = "Base: " + info.get("full_title", data.base.get_file())
		_about.text = str(info.get("description", "")).get_slice("\n\n", 0)
		settings = SceneParams.settings(data.kinds, values, data.base)
	else:
		var entry := data.entry_of(uid)
		var effect := Registry.effect(entry.id)
		_title.text = effect.title
		_about.text = effect.description
		values = entry.values
		settings = Registry.effect_settings(entry.id, data.kinds)
		if "splats" in data.kinds and settings.any(func(s: Dictionary) -> bool: return String(s.key).contains("depth") or String(s.key).contains("normal")):
			_about.text += "\nSplats have no depth: outlines and edges found by depth do not see them, only what is found by colour does."
		if Registry.make_effect(entry.id, data.kinds).tonemaps_itself():
			_about.text += "\nIt chooses its colours as they look on the screen, so the scene's glow is off while it is on."
	_panel.show_settings(settings, values)
	_mark()


## Where the builder says how things went.
func status() -> Label:
	return _about


func _build_ui() -> void:
	theme = Theme.new()
	theme.default_font_size = LIVE_FONT_SIZE if live else FONT_SIZE
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.07, 0.07, 0.09, 0.9 if live else 1.0)
	back.set_content_margin_all(8 if live else 24)
	add_theme_stylebox_override("panel", back)
	if live:
		set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
		offset_left = -LIVE_WIDTH
	else:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	add_child(column)
	var halves := BoxContainer.new()
	halves.vertical = live
	halves.size_flags_vertical = Control.SIZE_EXPAND_FILL
	halves.add_theme_constant_override("separation", 8 if live else 24)
	column.add_child(halves)

	var first := VBoxContainer.new()
	first.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	first.size_flags_vertical = Control.SIZE_EXPAND_FILL
	first.size_flags_stretch_ratio = 0.45 if live else 0.8
	halves.add_child(first)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	first.add_child(_scrolled(_rows))

	var second := VBoxContainer.new()
	second.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	second.size_flags_vertical = Control.SIZE_EXPAND_FILL
	halves.add_child(second)
	var head := HBoxContainer.new()
	second.add_child(head)
	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.add_theme_font_size_override("font_size", theme.default_font_size + 3)
	head.add_child(_title)
	_reset = _button("Reset all", _reset_selected, "Puts all of these settings back")
	head.add_child(_reset)
	_about = Label.new()
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.add_theme_color_override("font_color", DIM)
	second.add_child(_about)
	var both := VBoxContainer.new()
	both.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	second.add_child(_scrolled(both))
	_panel = ParamPanel.new()
	_panel.live = live
	_panel.changed.connect(_on_setting)
	both.add_child(_panel)
	_choices = VBoxContainer.new()
	both.add_child(_choices)

	var bottom := HFlowContainer.new()
	column.add_child(bottom)
	if not live:
		var go := _button("Launch", func() -> void: launched.emit(), "Opens the stack to walk through")
		go.add_theme_color_override("font_color", Color(0.6, 1.0, 0.65))
		bottom.add_child(go)
	_name = LineEdit.new()
	_name.placeholder_text = "name of the stack"
	_name.custom_minimum_size.x = 130 if live else 200
	_name.text = data.title
	_name.text_submitted.connect(func(_text: String) -> void: _save())
	bottom.add_child(_name)
	bottom.add_child(_button("Save", _save, "Keeps the stack under this name"))
	if not live:
		bottom.add_child(_button("Load", _pick_saved, "Opens a saved stack"))
	bottom.add_child(_button("Close (Tab)" if live else "< Menu (Esc)", func() -> void: closed.emit(), ""))
	_said = Label.new()
	_said.add_theme_color_override("font_color", DIM)
	if live:
		_said.text = "Click the scene to look around, Tab for the mouse."
	bottom.add_child(_said)


func _scrolled(content: Control) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	return scroll


func _button(text: String, does: Callable, tip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tip
	button.pressed.connect(does)
	if live:
		# Space and the arrows are the walker's.
		button.focus_mode = Control.FOCUS_NONE
	return button


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", DIM)
	return label


## The left side: the base, the effects in the order they run, and what adds one.
func _show_stack() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_rows.add_child(_label("Base scene"))
	var row := HBoxContainer.new()
	row.set_meta("uid", BASE)
	var name := _button(Registry.scene_info(data.base).get("full_title", data.base.get_file()), select.bind(BASE), "The settings of the scene itself")
	name.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name.clip_text = true
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name)
	if not live:
		row.add_child(_button("Change", _pick_base, "Another base scene, under the same effects"))
	_rows.add_child(row)
	_rows.add_child(_label("Effects on top, in the order they run"))
	for i in data.effects.size():
		_rows.add_child(_effect_row(data.effects[i], i))
	_rows.add_child(_button("+ Add an effect", _pick_effect, "Any of them goes on top of anything, more than once too"))
	_mark()


func _effect_row(entry: Dictionary, at: int) -> Control:
	var uid: int = entry.uid
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	row.set_meta("uid", uid)
	var on := CheckBox.new()
	on.button_pressed = entry.on
	on.tooltip_text = "On or off"
	if live:
		on.focus_mode = Control.FOCUS_NONE
	on.toggled.connect(func(now: bool) -> void:
		entry.on = now
		changed.emit())
	row.add_child(on)
	var name := _button(Registry.effect(entry.id).title, select.bind(uid), "The settings of this effect")
	name.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name.clip_text = true
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name)
	var up := _button("^", _moved.bind(uid, -1), "Earlier")
	up.disabled = at == 0
	row.add_child(up)
	var down := _button("v", _moved.bind(uid, 1), "Later")
	down.disabled = at == data.effects.size() - 1
	row.add_child(down)
	row.add_child(_button("Copy", func() -> void:
		var made := data.copy_of(uid)
		_stack_changed()
		select(made.uid), "The same once more, right after it"))
	row.add_child(_button("X", func() -> void:
		data.remove(uid)
		_stack_changed()
		if _selected == uid:
			select(BASE), "Take it off"))
	return row


func _moved(uid: int, by: int) -> void:
	data.move(uid, by)
	_stack_changed()


func _stack_changed() -> void:
	_show_stack()
	changed.emit()


## Lights up the row whose settings are shown.
func _mark() -> void:
	for row in _rows.get_children():
		if row.has_meta("uid"):
			var chosen: bool = row.get_meta("uid") == _selected and _panel.visible
			row.modulate = Color(1, 1, 1) if chosen else Color(0.72, 0.72, 0.76)


func _on_setting(key: String, value: Variant) -> void:
	var values: Dictionary = data.scene_values if _selected == BASE else data.entry_of(_selected).values
	if value == null:
		values.erase(key)
	else:
		values[key] = value
	if key == "splat_look":
		# The other splat settings start from the look's.
		select.call_deferred(BASE)
	changed.emit()


func _reset_selected() -> void:
	(data.scene_values if _selected == BASE else data.entry_of(_selected).values).clear()
	select(_selected)
	changed.emit()


## Fills the right side with things to choose from: [group, title, what it is, what it does].
func _offer(title: String, about: String, choices: Array) -> void:
	_title.text = title
	_about.text = about
	_panel.hide()
	_reset.hide()
	_choices.show()
	for child in _choices.get_children():
		_choices.remove_child(child)
		child.queue_free()
	var group := ""
	for choice: Array in choices:
		if choice[0] != group:
			group = choice[0]
			_choices.add_child(_label(group))
		var button := _button(choice[1], choice[3], choice[2])
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.mouse_entered.connect(func() -> void: _about.text = choice[2])
		_choices.add_child(button)
	_choices.add_child(_button("Cancel", select.bind(_selected), ""))
	_mark()


func _pick_base() -> void:
	var choices := []
	for path in Registry.bases():
		var info := Registry.scene_info(path)
		choices.append([info.group, info.title, str(info.description).get_slice("\n\n", 0), func() -> void:
			data.set_base(path)
			_stack_changed()
			select(BASE)])
	_offer("Choose a base scene", "A scene of its own things. It can only be at the start.", choices)


func _pick_effect() -> void:
	var choices := []
	for effect: Dictionary in Registry.effects():
		choices.append([effect.group if effect.group != "" else "Post-process", String(effect.title).get_slice(" > ", String(effect.title).get_slice_count(" > ") - 1),
				effect.description, func() -> void:
			var made := data.add(effect.id)
			_stack_changed()
			select(made.uid)])
	_offer("Add an effect", "Each changes the picture that the one before it left.", choices)


func _pick_saved() -> void:
	var choices := []
	for name in StackData.saved():
		choices.append(["Saved stacks", name, "Opens this stack. The one here is lost, if it was not saved.", func() -> void:
			var stack := StackData.load_from(StackData.file_of(name))
			if stack == null:
				_said.text = "%s cannot be read" % name
				return
			data = stack
			_name.text = data.title
			_stack_changed()
			select(BASE)])
	_offer("Load a stack", "Nothing is saved yet." if choices.is_empty() else "They are in %s." % ProjectSettings.globalize_path(StackData.DIR), choices)


func _save() -> void:
	var file := StackData.file_of(_name.text)
	if file == "":
		_said.text = "Give it a name first."
		return
	var title := _name.text.strip_edges()
	if FileAccess.file_exists(file) and data.title != title and _said.text != "%s is there already: Save again to replace it." % title:
		_said.text = "%s is there already: Save again to replace it." % title
		return
	data.title = title
	_said.text = "Saved as %s." % data.title if data.save_to(file) == OK else "It cannot be saved."
	changed.emit()
