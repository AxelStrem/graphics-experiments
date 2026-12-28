class_name RayMarchGranule
extends SubViewport
## Lets one picture of a bud stand for all the buds of a living thing (granule_buds.gdshaderinc). FractalObject makes one, as
## a child of itself, if its `granules` is on. It does two things:
##   - it has the picture drawn, once for all things of the same shape, and gives the thing the shaders that read it as soon as
##     it is there. Until then the thing is marched as without;
##   - it draws a first pass at a third of the view's size before each frame, by which the full rays start close to the thing
##     (life_first.gdshaderinc): a viewport inside another is drawn before it, in the same frame.

## The picture's side in texels, and its size against the thing's in the view from which a first pass is worth its cost.
const TEXELS := 512
const LEAST := 0.2
## The part of the view's size, each way.
const PART := 3
## What the picture goes by. One of another shape needs another.
const SHAPE: PackedStringArray = ["cone_slope", "bud_step", "bud_neighbours", "bud_size", "bud_upward", "bud_out", "bud_levels", "detail_levels"]

## The thing has been given the shaders that read the picture, or another picture.
signal shown

var _object: FractalObject
var _preset: RayMarchLifePreset
var _carved: Array[ShaderMaterial] = []
var _first: ShaderMaterial
var _picture: Picture
var _asked := false
var _settling := 0
## For the comparison, and to try without.
var first_pass := true


## The picture of a bud, for all things of its shape.
class Picture extends RefCounted:
	signal drawn

	## Height, slopes and nearness to a tip; and the occlusion and the seams; the highest place in it. Null until it is drawn.
	var shape: ImageTexture
	var shade: ImageTexture
	var most := 0.0

	static var _all := {}
	# So that one being drawn outlives who asked for it.
	static var _drawing: Array[Picture] = []

	## The one of a shape, by the values of SHAPE.
	static func of(tree: SceneTree, values: Dictionary, texels := TEXELS) -> Picture:
		var key := [values, texels].hash()
		var known: Picture = (_all[key] as WeakRef).get_ref() if _all.has(key) else null
		if known == null:
			known = Picture.new()
			_all[key] = weakref(known)
			_drawing.append(known)
			known._draw(tree, values, texels)
		return known

	func _draw(tree: SceneTree, values: Dictionary, texels: int) -> void:
		var targets: Array[SubViewport] = []
		# Each mipmap is drawn by itself, with the buds that a pixel as wide as its texels shows.
		for shading: bool in [false, true]:
			var side := texels
			while side > 0:
				var vp := RayMarchGranule.target(Vector2i.ONE * side)
				var mat := ShaderMaterial.new()
				mat.shader = load("res://Experiments/RayMarch/granule_buds_draw.gdshader")
				for key: String in values:
					mat.set_shader_parameter(key, values[key])
				mat.set_shader_parameter("life_sway", 0.0)
				mat.set_shader_parameter("shading", shading)
				mat.set_shader_parameter("granule_size", float(side))
				(vp.get_child(0) as ColorRect).material = mat
				vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
				targets.append(vp)
				# The tree may be busy adding the thing itself.
				tree.root.add_child.call_deferred(vp)
				side /= 2
		for i in 3:
			await RenderingServer.frame_post_draw
		var count := targets.size() / 2
		shape = _put_together(targets.slice(0, count), texels, Image.FORMAT_RGBAH)
		shade = _put_together(targets.slice(count), texels, Image.FORMAT_RG8)
		for vp in targets:
			vp.queue_free()
		_drawing.erase(self)
		drawn.emit()

	func _put_together(targets: Array[SubViewport], texels: int, format: Image.Format) -> ImageTexture:
		var data := PackedByteArray()
		var side := texels
		for vp in targets:
			var part := vp.get_texture().get_image()
			# A viewport is 2 wide at least.
			part.crop(mini(part.get_width(), side), mini(part.get_height(), side))
			if side == texels and format == Image.FORMAT_RGBAH:
				var heights := part.duplicate() as Image
				heights.convert(Image.FORMAT_RF)
				for high in heights.get_data().to_float32_array():
					most = maxf(most, high)
			part.convert(format)
			data.append_array(part.get_data())
			side /= 2
		return ImageTexture.create_from_image(Image.create_from_data(texels, texels, true, format, data))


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


func _init(object: FractalObject, preset: RayMarchLifePreset, carved: ShaderMaterial) -> void:
	_object = object
	_preset = preset
	_carved = [carved, carved.next_pass]
	_make_target(self, Vector2i(2, 2))
	_first = preset.granule_first_material(object.mesh)
	(get_child(0) as ColorRect).material = _first


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_follow)
	_ask()


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_follow)


## Whether it is drawn with the picture by now.
func is_ready() -> bool:
	return _picture != null and _picture.shape != null


## The thing's material has been told this too.
func tell(parameter: String, value: Variant) -> void:
	_first.set_shader_parameter(parameter, value)
	if parameter in SHAPE and not _asked:
		_asked = true
		_ask.call_deferred()


func _ask() -> void:
	_asked = false
	var values := {}
	for key in SHAPE:
		values[key] = _carved[0].get_shader_parameter(key)
	var picture := Picture.of(get_tree(), values)
	if picture == _picture:
		return
	if _picture != null and _picture.drawn.is_connected(_show):
		_picture.drawn.disconnect(_show)
	_picture = picture
	if picture.shape != null:
		_show()
	else:
		picture.drawn.connect(_show, CONNECT_ONE_SHOT)


func _show() -> void:
	for i in 2:
		_carved[i].shader = _preset.granule_shader(i == 1)
		_carved[i].set_shader_parameter("first_pass", get_texture())
	for mat: ShaderMaterial in [_carved[0], _carved[1], _first]:
		mat.set_shader_parameter("granule", _picture.shape)
		mat.set_shader_parameter("granule_shade", _picture.shade)
		mat.set_shader_parameter("granule_most", 1.02 * _picture.most)
	shown.emit()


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
		on = box.size.length() * scaled / maxf(from.origin.distance_to(place * box.get_center()) * 2.0 * wide.y, 1e-6) > LEAST and RayMarchWrap.sees(camera, _object)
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
