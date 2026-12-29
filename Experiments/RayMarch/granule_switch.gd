extends Node
## G draws all living things of the scene that have granules without them, and with them again. Their shadows stay as they are.

var _things: Array[FractalObject] = []
var _label: Label
var on := true:
	set(value):
		on = value
		for thing in _things:
			thing.granules = value
		if _label != null:
			_label.text = "%s   G: %s" % ["granules" if on else "all marched", "all marched" if on else "granules"]


func _ready() -> void:
	for node in get_parent().find_children("*", "FractalObject", true, false):
		if (node as FractalObject).granules:
			_things.append(node)
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	layer.add_child(_label)
	on = on


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_G:
		on = not on
		get_viewport().set_input_as_handled()
