extends RefCounted
## The play scene's ways to show a scene besides its picture: wireframe, normals, depth and
## so on. Most are the viewport's debug_draw; the two it lacks are drawn by a quad on the
## walker's camera (display_modes.gdshader). Nothing is changed on disk, and `restore` puts
## back what a mode changed.

const QUAD_SHADER := preload("res://Menu/display_modes.gdshader")
## [name, debug_draw, what the quad draws ("" for no quad), whether splats are drawn].
## The first is the scene's own picture.
const MODES := [
	["normal picture", Viewport.DEBUG_DRAW_DISABLED, "", true],
	["wireframe", Viewport.DEBUG_DRAW_WIREFRAME, "", false],
	["normals", Viewport.DEBUG_DRAW_NORMAL_BUFFER, "", false],
	["normals from depth", Viewport.DEBUG_DRAW_DISABLED, "normals", false],
	["depth", Viewport.DEBUG_DRAW_DISABLED, "depth", false],
	["unshaded", Viewport.DEBUG_DRAW_UNSHADED, "", true],
	["lighting only", Viewport.DEBUG_DRAW_LIGHTING, "", false],
	["overdraw", Viewport.DEBUG_DRAW_OVERDRAW, "", false],
]

var _viewport: Viewport
var _scene: Node
var _camera: Camera3D
var _own_debug_draw: Viewport.DebugDraw
var _own_environment: Environment
## The compositor effects the scene has on: post-processes, and the splat renderer.
var _effects: Array[CompositorEffect] = []
var _quad: MeshInstance3D
## Leaves the quad's colours as they are: no tonemapping, glow, fog or sky.
var _plain := Environment.new()


## `scene` is the opened scene, `camera` the walker's, with its lens already copied.
func _init(scene: Node, camera: Camera3D) -> void:
	_viewport = camera.get_viewport()
	_scene = scene
	_camera = camera
	_own_debug_draw = _viewport.debug_draw
	_plain.background_mode = Environment.BG_COLOR
	_plain.background_color = Color.BLACK
	collect()


## Looks again which effects are on and what the camera has. For the play scene, when the
## effect stack has changed: only while the normal picture is shown, as the others turn
## effects off.
func collect() -> void:
	_own_environment = _camera.environment
	_effects.clear()
	var compositors: Array[Compositor] = [_camera.compositor]
	for node: WorldEnvironment in _scene.find_children("*", "WorldEnvironment", true, false):
		compositors.append(node.compositor)
	for compositor in compositors:
		if compositor == null:
			continue
		for effect in compositor.compositor_effects:
			if effect != null and effect.enabled and not _effects.has(effect):
				_effects.append(effect)


func apply(mode: int) -> void:
	var chosen: Array = MODES[mode]
	_viewport.debug_draw = chosen[1]
	for effect in _effects:
		# A post-process would draw over the mode. The splats are an effect as well, and
		# write neither depth nor normals.
		effect.enabled = mode == 0 or (chosen[3] and effect is GaussianCompositorEffect)
	var drawn: String = chosen[2]
	_camera.environment = _own_environment if drawn == "" else _plain
	if drawn != "" and _quad == null:
		_quad = _make_quad()
		_camera.add_child(_quad)
	if _quad != null:
		_quad.visible = drawn != ""
		(_quad.material_override as ShaderMaterial).set_shader_parameter("normals", drawn == "normals")


## The viewport outlives the scene, and so do its effects, in the resource cache: one left
## off would still be off when the scene is opened again.
func restore() -> void:
	apply(0)
	_viewport.debug_draw = _own_debug_draw


func _make_quad() -> MeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = QUAD_SHADER
	# After everything transparent.
	material.render_priority = Material.RENDER_PRIORITY_MAX
	var quad := MeshInstance3D.new()
	quad.name = "_DisplayMode"
	quad.mesh = QuadMesh.new()
	quad.material_override = material
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The shader puts it over the whole view, so it must never be culled.
	quad.extra_cull_margin = 16384.0
	return quad
