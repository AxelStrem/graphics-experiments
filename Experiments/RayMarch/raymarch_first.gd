class_name RayMarchFirst
extends Node
## The first pass of one living thing (life_first.gdshaderinc), drawn before each frame that shows it large: few rays, at a third of
## the view's size, find how far the full ones may go at once, and those start there. FractalObject makes one as a child of itself.
## RayMarchFirstAtlas draws those of all things in a viewport in one picture. RayMarchGranule is one that has more to do.

## The thing's size against the view's height from which a first pass is worth its cost: where it just fills the view it
## still costs what it saves.
const LEAST := 1.6

var _object: FractalObject
var _carved: Array[ShaderMaterial] = []
var _first: ShaderMaterial
var _least := LEAST
var _atlas: RayMarchFirstAtlas
var _item := RID()
# Of its box: the corners, and the middle with the length of the diagonal.
var _corners: PackedVector3Array = []
var _drawn := false
var _reach := 0.0
var _middle := Vector3.ZERO
## For comparisons, and to try without.
var first_pass := true
## Of this frame, for RayMarchFirstAtlas: which texels of a pass of the whole view it needs, where in the atlas they are, and whether
## they are there.
var rect := Rect2i()
var corner := Vector2i.ZERO
var has_room := false
## Far from large enough, so that it need not be looked at in each frame.
var far := false


## A viewport that one shader fills, with numbers as they are, not colours of 256 steps.
static func target(of_size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.use_hdr_2d = true
	# Or what is in alpha is lost.
	vp.transparent_bg = true
	vp.size = of_size
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var all := ColorRect.new()
	all.size = of_size
	vp.add_child(all)
	return vp


## `carved` is the thing's material, with FIRST_PASS in its shaders, and `first` the one that draws the pass.
func _init(object: FractalObject, carved: ShaderMaterial, first: ShaderMaterial) -> void:
	_object = object
	var box := object.get_aabb()
	for i in 8:
		_corners.append(box.get_endpoint(i))
	_reach = box.size.length()
	_middle = box.get_center()
	_carved = [carved, carved.next_pass]
	_first = first


func _enter_tree() -> void:
	_atlas = RayMarchFirstAtlas.of(get_viewport())
	_atlas.join(self)
	for mat in _carved:
		mat.set_shader_parameter("first_pass", _atlas.get_texture())


func _exit_tree() -> void:
	if is_instance_valid(_atlas):
		_atlas.leave(self)
	_atlas = null
	show_drawn(false)
	if _item.is_valid():
		RenderingServer.free_rid(_item)
		_item = RID()


## What draws it.
func get_atlas() -> RayMarchFirstAtlas:
	return _atlas


## Whether it was drawn for the last frame.
func is_drawn() -> bool:
	return _drawn


## Whether the thing's shaders read it by now.
func is_ready() -> bool:
	return true


## The thing's material has been told this too.
func tell(parameter: String, value: Variant) -> void:
	_first.set_shader_parameter(parameter, value)


## Whether it is to have a pass in this frame, and then its `rect`, out of a picture `whole` texels wide and high.
func find_rect(to_camera: Transform3D, wide: Vector2, whole: Vector2i, nearest: float) -> bool:
	has_room = false
	far = false
	if not first_pass or not is_ready():
		return false
	var place := _object.global_transform
	var high := _reach * place.basis.x.length()
	var middle := to_camera * (place * _middle)
	var limit := _least * maxf(middle.length() * 2.0 * wide.y, 1e-6)
	if high <= limit:
		far = high < 0.7 * limit
		return false
	# A ball around it that is behind the camera or beside the view.
	if middle.z - 0.5 * high > -nearest or absf(middle.x) + middle.z * wide.x > 0.5 * high * sqrt(1.0 + wide.x * wide.x) \
			or absf(middle.y) + middle.z * wide.y > 0.5 * high * sqrt(1.0 + wide.y * wide.y):
		return false
	if not _object.is_visible_in_tree() or _object.is_only_impostor():
		return false
	# The corners that are ahead of the camera, and where the edges to the others come from behind it, hold all that is seen of the box.
	var corners := (to_camera * place) * _corners
	var least := Vector2(INF, INF)
	var most := -least
	for a in corners:
		if a.z <= -nearest:
			var at := Vector2(a.x, -a.y) / -a.z
			least = least.min(at)
			most = most.max(at)
	for i in 8 if middle.z + 0.5 * high > -nearest else 0:
		var a := corners[i]
		if a.z > -nearest:
			continue
		# The ends of get_endpoint() differ by one bit along each edge.
		for bit: int in [1, 2, 4]:
			var b := corners[i ^ bit]
			if b.z > -nearest:
				var cut := a.lerp(b, (-nearest - a.z) / (b.z - a.z))
				var at := Vector2(cut.x, -cut.y) / nearest
				least = least.min(at)
				most = most.max(at)
	if least.x > most.x:
		return false
	# With a texel more on each side.
	var texels := Vector2(whole)
	var from := ((least / wide * 0.5 + Vector2(0.5, 0.5)) * texels).floor() - Vector2.ONE
	var to := ((most / wide * 0.5 + Vector2(0.5, 0.5)) * texels).ceil() + Vector2.ONE
	from = from.clamp(Vector2.ZERO, texels)
	to = to.clamp(Vector2.ZERO, texels)
	rect = Rect2i(Vector2i(from), Vector2i(to - from))
	return rect.has_area()


## Has it drawn into its place, as the camera sees it, and tells the thing where that is.
func show_from(camera: Transform3D, wide: Vector2, whole: Vector2i, pixel: float) -> void:
	var place := _object.global_transform
	var eye := place.affine_inverse() * camera.origin
	var turned := (place.basis / place.basis.x.length()).inverse() * camera.basis
	var axes := Basis(turned.x, -turned.y, -turned.z)
	var part := Rect2(Vector2(rect.position) / Vector2(whole), Vector2(rect.size) / Vector2(whole))
	_first.set_shader_parameter("seen_eye", eye)
	_first.set_shader_parameter("seen_axes", axes)
	_first.set_shader_parameter("seen_wide", wide)
	_first.set_shader_parameter("seen_part", Vector4(part.position.x, part.position.y, part.size.x, part.size.y))
	_first.set_shader_parameter("seen_pixel", _object.view_scale * pixel)
	_first.set_shader_parameter("seen_camera", camera.origin)
	_first.set_shader_parameter("seen_place", place.origin)
	# In one, as setting each costs the CPU.
	var told: PackedVector4Array = [
		Vector4(eye.x, eye.y, eye.z, 0.0),
		Vector4(axes.x.x, axes.x.y, axes.x.z, wide.x),
		Vector4(axes.y.x, axes.y.y, axes.y.z, wide.y),
		Vector4(axes.z.x, axes.z.y, axes.z.z, 0.0),
		Vector4(rect.position.x, rect.position.y, whole.x, whole.y),
		Vector4(rect.size.x, rect.size.y, corner.x, corner.y)]
	for mat in _carved:
		mat.set_shader_parameter("first_told", told)
	if not _item.is_valid():
		_item = RenderingServer.canvas_item_create()
		RenderingServer.canvas_item_set_parent(_item, _atlas.find_world_2d().canvas)
		RenderingServer.canvas_item_set_material(_item, _first.get_rid())
	RenderingServer.canvas_item_clear(_item)
	RenderingServer.canvas_item_add_rect(_item, Rect2(corner, rect.size), Color.WHITE)


func show_drawn(drawn: bool) -> void:
	if drawn == _drawn:
		return
	_drawn = drawn
	if _item.is_valid():
		RenderingServer.canvas_item_set_visible(_item, drawn)
	for mat in _carved:
		mat.set_shader_parameter("first_drawn", drawn)
