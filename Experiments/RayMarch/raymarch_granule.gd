class_name RayMarchGranule
extends RayMarchFirst
## Lets one picture of a part stand for all the parts of a living thing: a cone's buds (granule_buds.gdshaderinc), or those of a
## head (granule_head.gdshaderinc). FractalObject makes one, as
## a child of itself, if its `granules` is on. It does two things:
##   - it has the picture drawn, once for all things of the same shape, and gives the thing the shaders that read it as soon as
##     it is there. Until then the thing is marched as without;
##   - it draws a first pass before each frame, as RayMarchFirst does, by the same picture.

## The picture's side in texels.
const TEXELS := 512
## Its first pass pays from a smaller size on, in a scene full of them. One thing alone loses up to 0.1 ms by it below the view's
## height. At 0.2 a scene gained no more, and the CPU had a third more to lay out.
const LEAST_WITH_PICTURE := 0.3

## The thing has been given the shaders that read the picture, or another picture.
signal shown

var _preset: RayMarchLifePreset
var _picture: Picture
var _asked := false


## The picture of a part, for all things of its shape.
class Picture extends RefCounted:
	signal drawn

	## Height, slopes and nearness to a tip; and the occlusion and the seams; the highest place in it. Null until it is drawn.
	var shape: ImageTexture
	var shade: ImageTexture
	var most := 0.0

	static var _all := {}
	# So that one being drawn outlives who asked for it.
	static var _drawing: Array[Picture] = []

	## The one of a shape, by the shader that draws it and the values it goes by.
	static func of(tree: SceneTree, shader: Shader, values: Dictionary, texels := TEXELS) -> Picture:
		var key := [shader.resource_path, values, texels].hash()
		var known: Picture = (_all[key] as WeakRef).get_ref() if _all.has(key) else null
		if known == null:
			known = Picture.new()
			_all[key] = weakref(known)
			_drawing.append(known)
			known._draw(tree, shader, values, texels)
		return known

	func _draw(tree: SceneTree, shader: Shader, values: Dictionary, texels: int) -> void:
		var targets: Array[SubViewport] = []
		# Each mipmap is drawn by itself, with the buds that a pixel as wide as its texels shows.
		for shading: bool in [false, true]:
			var side := texels
			while side > 0:
				var vp := RayMarchGranule.target(Vector2i.ONE * side)
				var mat := ShaderMaterial.new()
				mat.shader = shader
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


func _init(object: FractalObject, preset: RayMarchLifePreset, carved: ShaderMaterial) -> void:
	super(object, carved, preset.granule_first_material(object.mesh))
	_preset = preset
	_least = LEAST_WITH_PICTURE


func _enter_tree() -> void:
	super()
	_ask()


## Whether it is drawn with the picture by now.
func is_ready() -> bool:
	return _picture != null and _picture.shape != null


## The thing's material has been told this too.
func tell(parameter: String, value: Variant) -> void:
	super(parameter, value)
	if parameter in _preset.granule_shape() and not _asked:
		_asked = true
		_ask.call_deferred()


func _ask() -> void:
	_asked = false
	var values := {}
	for key in _preset.granule_shape():
		values[key] = _carved[0].get_shader_parameter(key)
	var picture := Picture.of(get_tree(), _preset.granule_draw_shader(), values)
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
	for mat: ShaderMaterial in [_carved[0], _carved[1], _first]:
		mat.set_shader_parameter("granule", _picture.shape)
		mat.set_shader_parameter("granule_shade", _picture.shade)
		mat.set_shader_parameter("granule_most", 1.02 * _picture.most)
	shown.emit()
