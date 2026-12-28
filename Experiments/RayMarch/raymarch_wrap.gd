class_name RayMarchWrap
extends SubViewport
## Draws the wrap of one living thing (life_wrap.gdshaderinc) before each frame that shows it.
## FractalObject makes one for a RayMarchLifePreset with wrap_texels, as a child of itself: a
## viewport inside another is drawn before it, in the same frame, so nothing lags behind.

## So many pixels of the thing's own size go to one cell of the grid, if it is not as fine as it may be then: a
## finer one costs more to draw than it saves. And one smaller than this in the picture has none.
const PIXELS_A_CELL := 9.0
const LEAST_PIXELS := 120.0

var _object: FractalObject
var _bake: ShaderMaterial
var _carved: Array[ShaderMaterial] = []
var _box: Vector3
var _columns: float
var _most: int
var _texels := 0
## For tools/life_test.gd, to compare others.
var pixels_a_cell := PIXELS_A_CELL


func _init(object: FractalObject, preset: RayMarchLifePreset, carved: ShaderMaterial) -> void:
	_object = object
	_box = (object.mesh as BoxMesh).size
	_bake = preset.wrap_material(object.mesh)
	_most = mini(preset.wrap_texels, 128)
	var grid := _grid(_most)
	_columns = ceilf(sqrt(grid.y))
	disable_3d = true
	# Numbers as they are, not colours of 256 steps.
	use_hdr_2d = true
	size = Vector2i(int(_columns * grid.x), int(ceilf(grid.y / _columns) * grid.z) + 1)
	render_target_update_mode = UPDATE_DISABLED
	# The slices, which the shader makes only as large as the grid in use needs (a rect resized just before the
	# picture is drawn anew a frame too late), and the row that says for which pose they are.
	_rect(Rect2(Vector2.ZERO, size - Vector2i(0, 1)))
	_rect(Rect2(0, size.y - 1, 3, 1))
	tell("wrap_columns", _columns)
	tell("wrap_last", size.y - 1)
	_carved = [carved, carved.next_pass]
	for mat in _carved:
		mat.set_shader_parameter("wrap_columns", _columns)
		mat.set_shader_parameter("wrap", get_texture())


func _rect(where: Rect2) -> void:
	var rect := ColorRect.new()
	rect.position = where.position
	rect.size = where.size
	rect.material = _bake
	add_child(rect)


func _enter_tree() -> void:
	# The last moment before the picture: the camera is where it will be.
	RenderingServer.frame_pre_draw.connect(_follow)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_follow)


## What its shape goes by has changed.
func tell(parameter: String, value: Variant) -> void:
	_bake.set_shader_parameter(parameter, value)


func _follow() -> void:
	var view := _object.get_viewport()
	var camera := view.get_camera_3d() if view != null else null
	if camera == null or not _object.is_visible_in_tree() or _object.is_only_impostor() or not sees(camera, _object):
		render_target_update_mode = UPDATE_DISABLED
		return
	var from := camera.get_camera_transform().origin
	var place := _object.global_transform
	# As raymarch_life.gdshaderinc works it out: from how many pixels are drawn, before any upscaling.
	var high: float = view.size.y * view.scaling_3d_scale
	var projection := camera.get_camera_projection()
	var pixel := _object.view_scale * 2.0 / (absf(projection.y.y) * high)
	var away := from.distance_to(place.origin) if projection.z.w != 0.0 else 1.0
	var pixels := _box[_box.max_axis_index()] * place.basis.x.length() / maxf(pixel * away, 1e-6)
	if pixels < LEAST_PIXELS:
		render_target_update_mode = UPDATE_DISABLED
		return
	render_target_update_mode = UPDATE_ALWAYS
	var texels := clampi(ceili(pixels / pixels_a_cell / 8.0) * 8, mini(16, _most), _most)
	if texels != _texels:
		_texels = texels
		var grid := _grid(texels)
		tell("wrap_grid", grid)
		for mat in _carved:
			mat.set_shader_parameter("wrap_grid", grid)
	tell("wrap_pixel", pixel)
	tell("wrap_camera", from)
	tell("wrap_place", place.origin)
	tell("wrap_eye", place.affine_inverse() * from)


## How many points each way: two at least, for its two sides.
func _grid(texels: int) -> Vector3:
	return (_box / _box[_box.max_axis_index()] * texels).ceil().max(Vector3(2, 2, 2))


## Out of the picture it is not drawn; its shadow is marched without it then.
static func sees(camera: Camera3D, object: FractalObject) -> bool:
	var box := object.global_transform * object.get_aabb()
	for plane in camera.get_frustum():
		if plane.distance_to(box.get_support(-plane.normal)) > 0.0:
			return false
	return true
