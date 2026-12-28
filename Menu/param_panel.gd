extends VBoxContainer
## The rows that change a list of settings (setting_list.gd), under their groups, which fold.
## It knows nothing of what they belong to: `changed` tells what was chosen, with null for a
## setting put back to what it was.

const SettingList := preload("res://Menu/setting_list.gd")

signal changed(key: String, value: Variant)

const LABEL_SHARE := 0.8
## A range this many times larger than its least value is stretched where the small ones are.
const WIDE_RANGE := 200.0

## Whether nothing here but text may take the keyboard, as the walker needs it.
var live := false
## The groups folded up or opened by hand, by title, kept from one list to the next.
var _folded := {}


## `values` are the changed ones; the others show their defaults.
func show_settings(settings: Array[Dictionary], values: Dictionary) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var group: Variant = null
	var rows: VBoxContainer
	for setting in settings:
		if setting.group != group:
			group = setting.group
			rows = _add_group(group, setting.closed)
		rows.add_child(_row(setting, values.get(setting.key, setting.default)))
	if settings.is_empty():
		var none := Label.new()
		none.text = "Nothing to set here."
		add_child(none)


func _add_group(title: String, closed: bool) -> VBoxContainer:
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 1)
	if title != "":
		var head := Button.new()
		head.flat = true
		head.alignment = HORIZONTAL_ALIGNMENT_LEFT
		head.add_theme_color_override("font_color", Color(0.6, 0.78, 1.0))
		_quiet(head)
		var fold := func(on: bool) -> void:
			_folded[title] = on
			rows.visible = not on
			head.text = ("+ " if on else "- ") + title
		fold.call(_folded.get(title, closed))
		head.pressed.connect(func() -> void: fold.call(rows.visible))
		add_child(head)
	add_child(rows)
	return rows


func _row(setting: Dictionary, value: Variant) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.name = "Row_" + setting.key
	var label := Label.new()
	label.text = setting.label
	label.tooltip_text = _wrapped(setting.help)
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if label.tooltip_text == "":
		label.tooltip_text = setting.label
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_stretch_ratio = LABEL_SHARE
	row.add_child(label)
	var back := Button.new()
	var tell := func(now: Variant) -> void:
		var own := SettingList.same(now, setting.default)
		# Not hidden, or the row would jump under the mouse.
		back.disabled = own
		back.modulate.a = 0.0 if own else 1.0
		changed.emit(setting.key, null if own else now)
	# Returns what sets the control without telling.
	var editor: Array = _editor(setting, value, tell)
	var control: Control = editor[0]
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.tooltip_text = label.tooltip_text
	row.add_child(control)
	back.text = "reset"
	back.flat = true
	back.add_theme_font_size_override("font_size", 11)
	back.tooltip_text = "Back to what it was"
	_quiet(back)
	var own := SettingList.same(value, setting.default)
	back.disabled = own
	back.modulate.a = 0.0 if own else 1.0
	back.pressed.connect(func() -> void:
		editor[1].call(setting.default)
		tell.call(setting.default))
	row.add_child(back)
	return row


func _editor(setting: Dictionary, value: Variant, tell: Callable) -> Array:
	match setting.kind:
		"bool":
			var box := CheckBox.new()
			box.button_pressed = value
			_quiet(box)
			# The empty box alone is hard to see.
			var say := func(on: bool) -> void: box.text = "on" if on else "off"
			say.call(value)
			box.toggled.connect(func(on: bool) -> void:
				say.call(on)
				tell.call(on))
			return [box, func(on: bool) -> void:
				box.set_pressed_no_signal(on)
				say.call(on)]
		"enum":
			var list := OptionButton.new()
			_quiet(list)
			list.fit_to_longest_item = false
			for option: Array in setting.options:
				list.add_item(option[0])
			var choose := func(now: Variant) -> void:
				for i in setting.options.size():
					if setting.options[i][1] == now:
						list.select(i)
			choose.call(value)
			list.item_selected.connect(func(i: int) -> void: tell.call(setting.options[i][1]))
			return [list, choose]
		"color":
			var picker := _picker(value)
			picker.color_changed.connect(tell)
			return [picker, func(now: Color) -> void: picker.color = now]
		"colors":
			return _colors(value, tell)
		"vector":
			var three := HBoxContainer.new()
			var spins: Array[SpinBox] = []
			for i in 3:
				var spin := _spin(setting, value[i])
				spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				spins.append(spin)
				three.add_child(spin)
			for spin in spins:
				spin.value_changed.connect(func(_now: float) -> void:
					tell.call(Vector3(spins[0].value, spins[1].value, spins[2].value)))
			return [three, func(now: Vector3) -> void:
				for i in 3:
					spins[i].set_value_no_signal(now[i])]
	var both := HBoxContainer.new()
	var number := _spin(setting, value)
	number.value_changed.connect(func(now: float) -> void:
		tell.call(int(now) if setting.kind == "int" else now))
	if not setting.get("loose", false):
		var slider := HSlider.new()
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.custom_minimum_size.x = 70
		# The wheel is for scrolling the list.
		slider.scrollable = false
		_quiet(slider)
		number.share(slider)
		if setting.min > 0.0 and setting.max / setting.min > WIDE_RANGE:
			slider.exp_edit = true
		both.add_child(slider)
	both.add_child(number)
	return [both, number.set_value_no_signal]


func _spin(setting: Dictionary, value: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = setting.min
	spin.max_value = setting.max
	spin.step = setting.step
	spin.allow_greater = setting.get("open", false)
	# A value between two steps is kept as it is until it is changed.
	spin.set_value_no_signal(value)
	spin.custom_minimum_size.x = 74 if setting.kind != "vector" else 40
	spin.get_line_edit().add_theme_constant_override("minimum_character_width", 3)
	return spin


## A row of colours that can be added to and taken from. None at all means the effect's own.
func _colors(value: PackedColorArray, tell: Callable) -> Array:
	var flow := HFlowContainer.new()
	var now: Array[PackedColorArray] = [value.duplicate()]
	var again := func() -> void:
		tell.call(now[0].duplicate())
	var show_all := func(show_all: Callable) -> void:
		for child in flow.get_children():
			child.queue_free()
		for i in now[0].size():
			var picker := _picker(now[0][i])
			picker.custom_minimum_size = Vector2(26, 22)
			picker.color_changed.connect(func(c: Color) -> void:
				now[0][i] = c
				again.call())
			flow.add_child(picker)
		for sign: String in ["+", "-"]:
			var button := Button.new()
			button.text = sign
			button.disabled = sign == "-" and now[0].is_empty()
			_quiet(button)
			button.pressed.connect(func() -> void:
				if sign == "+":
					now[0].append(Color.from_hsv(fmod(now[0].size() * 0.38, 1.0), 0.6, 0.8))
				else:
					now[0].remove_at(now[0].size() - 1)
				show_all.call(show_all)
				again.call())
			flow.add_child(button)
	show_all.call(show_all)
	return [flow, func(to: PackedColorArray) -> void:
		now[0] = to.duplicate()
		show_all.call(show_all)]


func _picker(value: Color) -> ColorPickerButton:
	var picker := ColorPickerButton.new()
	picker.color = value
	picker.edit_alpha = false
	picker.custom_minimum_size.y = 22
	_quiet(picker)
	return picker


func _quiet(control: Control) -> void:
	if live:
		control.focus_mode = Control.FOCUS_NONE


## Tooltips do not wrap by themselves.
static func _wrapped(text: String) -> String:
	var out := ""
	var line := ""
	for word in text.split(" ", false):
		if line.length() + word.length() > 60:
			out += line.strip_edges() + "\n"
			line = ""
		line += word + " "
	return out + line.strip_edges()
