extends RefCounted
## Puts a stack (stack_data.gd) on an open scene, and follows its changes while it runs.
##
## The walker's camera gets a compositor and an environment of its own, which go before the
## scene's: first the scene's effects that are no post-process (GDGS, which draws the splats),
## then the stack's in their order. The scene's own post-processes are left out: a stack made
## from an open scene has them in it.

const StackData := preload("res://Menu/stack_data.gd")
const SceneParams := preload("res://Menu/scene_params.gd")
const Registry := preload("res://Menu/menu_registry.gd")

var data: StackData
var params: SceneParams

var _camera: Camera3D
var _own: Environment
var _environment: Environment
var _compositor := Compositor.new()
var _kept: Array[CompositorEffect] = []
## The effects made for the stack's entries, and the values they have as made, by uid.
var _made := {}
var _first := {}


## `camera` is the walker's, with its lens already copied. `base` is what the stack calls its
## base: where that is not the open scene but the baseline it was made from, the tonemapping
## is that one's, as an effect that tonemaps itself has its scenes saved without any.
func _init(scene: Node, camera: Camera3D, stack: StackData, opened: String) -> void:
	data = stack
	_camera = camera
	var compositor := camera.compositor
	_own = camera.environment
	for node: WorldEnvironment in scene.find_children("*", "WorldEnvironment", true, false):
		if compositor == null:
			compositor = node.compositor
		if _own == null:
			_own = node.environment
	if _own == null:
		_own = Environment.new()
	if data.base != opened:
		_own = _with_tonemap_of(data.base, _own)
	if compositor != null:
		for effect in compositor.compositor_effects:
			if effect != null and not effect is PostFXEffect:
				_kept.append(effect)
	_environment = _own.duplicate()
	params = SceneParams.new(scene, _own, _kept)
	data.kinds = params.kinds


static func _with_tonemap_of(base: String, own: Environment) -> Environment:
	var packed := load(base) as PackedScene
	if packed == null:
		return own
	var state := packed.get_state()
	for i in state.get_node_count():
		if state.get_node_type(i) != &"WorldEnvironment":
			continue
		for p in state.get_node_property_count(i):
			var from := state.get_node_property_value(i, p) as Environment
			if from != null:
				own = own.duplicate()
				for key: String in ["tonemap_mode", "tonemap_exposure", "tonemap_white", "glow_enabled", "adjustment_enabled"]:
					own.set(key, from.get(key))
	return own


## Shows the stack as it is now.
func apply() -> void:
	params.apply(data.scene_values)
	var wanted := params.environment(data.scene_values)
	var effects := _kept.duplicate()
	var uids := {}
	var display := false
	for entry in data.effects:
		uids[entry.uid] = true
		var effect := _effect_of(entry)
		effects.append(effect)
		effect.enabled = entry.on
		effect.input_is_display = display
		if entry.on and effect.tonemaps_itself():
			effect.set_scene_tonemap(wanted.tonemap_exposure, wanted.tonemap_white)
			display = true
	for uid: int in _made.keys():
		if not uids.has(uid):
			_made.erase(uid)
			_first.erase(uid)
	if display:
		# The colours that such an effect writes are the ones to be on the screen.
		wanted.merge({"tonemap_mode": Environment.TONE_MAPPER_LINEAR, "tonemap_exposure": 1.0, "tonemap_white": 1.0,
				"glow_enabled": false, "adjustment_enabled": false}, true)
	for key: String in wanted:
		if _environment.get(key) != wanted[key]:
			_environment.set(key, wanted[key])
	if _compositor.compositor_effects != effects:
		_compositor.compositor_effects = effects
	_camera.environment = _environment
	_camera.compositor = _compositor


func _effect_of(entry: Dictionary) -> PostFXEffect:
	if not _made.has(entry.uid):
		_made[entry.uid] = Registry.make_effect(entry.id, data.kinds)
		var first := {}
		for setting in Registry.effect_settings(entry.id, data.kinds):
			first[setting.key] = setting.default
		_first[entry.uid] = first
	var effect: PostFXEffect = _made[entry.uid]
	for key: String in _first[entry.uid]:
		var value: Variant = entry.values.get(key, _first[entry.uid][key])
		# Some have a setter that asks the renderer for more buffers.
		if effect.get(key) != value:
			effect.set(key, value)
	return effect


## Leaves nothing changed in what stays loaded after the scene.
func restore() -> void:
	params.restore()
