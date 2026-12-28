class_name RayMarchFirst
extends SubViewport
## Draws the first pass of one living thing (life_first.gdshaderinc) before each frame that shows it large: few rays, at a third of
## the view's size, find how far the full ones may go at once, and those start there. FractalObject makes one as a child of itself: a
## viewport inside another is drawn before it, in the same frame. RayMarchGranule is one that has more to do.

## The thing's size against the view's height from which a first pass is worth its cost: where it just fills the view it
## still costs what it saves.
const LEAST := 1.6
## The part of the view's size, each way.
const PART := 3

var _object: FractalObject
var _carved: Array[ShaderMaterial] = []
var _first: ShaderMaterial
var _settling := 0
var _least := LEAST
## For comparisons, and to try without.
var first_pass := true


## A viewport that one shader fills, with numbers as they are, not colours of 256 steps.
static func target(of_size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	_make_target(vp, of_size)
	return vp


static func _make_target(vp: SubViewport, of_size: Vector2i) -> void:
	vp.disable_3d = true
	vp.use_hdr_2d = true
	# Or what is in alpha is lost.
	vp.transparent_bg = true
	vp.size = of_size
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.size = of_size
	vp.add_child(rect)


## `carved` is the thing's material, with FIRST_PASS in its shaders, and `first` the one that draws the pass.
func _init(object: FractalObject, carved: ShaderMaterial, first: ShaderMaterial) -> void:
	_object = object
	_carved = [carved, carved.next_pass]
	_make_target(self, Vector2i(2, 2))
	_first = first
	(get_child(0) as ColorRect).material = first
	for mat in _carved:
		mat.set_shader_parameter("first_pass", get_texture())


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_follow)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_follow)


## Whether the thing's shaders read it by now.
func is_ready() -> bool:
	return true


## The thing's material has been told this too.
func tell(parameter: String, value: Variant) -> void:
	_first.set_shader_parameter(parameter, value)


## The last moment before the picture: the camera is where it will be.
func _follow() -> void:
	var view := _object.get_viewport()
	var camera := view.get_camera_3d() if view != null else null
	var on := first_pass and camera != null and is_ready() and _object.is_visible_in_tree() and not _object.is_only_impostor()
	var projection := camera.get_camera_projection() if on else Projection()
	# An orthogonal camera's rays have no eye that they come from.
	on = on and projection.z.w != 0.0
	if on:
		var from := camera.get_camera_transform()
		var place := _object.global_transform
		var scaled := place.basis.x.length()
		var wide := Vector2(1.0 / absf(projection.x.x), 1.0 / absf(projection.y.y))
		var box := _object.get_aabb()
		on = box.size.length() * scaled / maxf(from.origin.distance_to(place * box.get_center()) * 2.0 * wide.y, 1e-6) > _least and RayMarchWrap.sees(camera, _object)
		var high: float = view.size.y * view.scaling_3d_scale
		var wanted: Vector2i = (Vector2i(Vector2(view.size) * view.scaling_3d_scale) + Vector2i.ONE * (PART - 1)) / PART
		if on and size != wanted:
			size = wanted
			(get_child(0) as ColorRect).size = wanted
			# What is resized now is drawn a frame too late.
			_settling = 2
		if on:
			var eye := place.affine_inverse() * from.origin
			var turned := (place.basis / scaled).inverse() * from.basis.orthonormalized()
			var axes := Basis(turned.x, -turned.y, -turned.z)
			_first.set_shader_parameter("seen_eye", eye)
			_first.set_shader_parameter("seen_axes", axes)
			_first.set_shader_parameter("seen_wide", wide)
			_first.set_shader_parameter("seen_pixel", _object.view_scale * 2.0 * wide.y / high)
			_first.set_shader_parameter("seen_camera", from.origin)
			_first.set_shader_parameter("seen_place", place.origin)
			for mat in _carved:
				mat.set_shader_parameter("first_eye", eye)
				mat.set_shader_parameter("first_axes", axes)
				mat.set_shader_parameter("first_wide", wide)
	render_target_update_mode = UPDATE_ALWAYS if on else UPDATE_DISABLED
	for mat in _carved:
		mat.set_shader_parameter("first_drawn", on and _settling == 0)
	_settling = maxi(_settling - 1, 0)
