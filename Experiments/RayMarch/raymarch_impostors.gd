class_name RayMarchImpostors
extends Node3D
## Shows living things far away as pictures of themselves, so that a scene can hold hundreds. The things are
## the FractalObjects with `impostor` on. The first of them makes this node by itself; put one into the scene to choose its settings.
##
## Each thing has two pictures from the camera's place, an older and a newer (life_capture.gdshaderinc), and shows
## the one fading into the other (life_impostor.gdshader). As soon as the newer is a little wrong, by how the view has turned,
## how the thing sways, and how large it is, the older is drawn anew. A few are each frame, the most wrong ones first. A third
## picture is from the sun, for the shadow. All of them are in one atlas, and drawn in one go.
##
## It is for one camera, the viewport's current one, and the shadow of one sun; other lights get that one's shape.

const GROUP := &"raymarch_impostors"
const FORM_TEXELS := 10
## The sizes of tiles, each half of the one before it, so that two of one kind side by side are one of the last. A picture fills as
## much of one as it needs.
const TILES: Array[Vector2i] = [Vector2i(256, 256), Vector2i(256, 128), Vector2i(128, 128), Vector2i(128, 64), Vector2i(64, 64), Vector2i(64, 32), Vector2i(32, 32)]

## A thing smaller than this in the picture, in pixels along its box's longest side, is an impostor. It is
## marched again once it is HOLD times as large.
@export_range(20.0, 240.0) var below_pixels := 140.0
## How long the change from one to the other takes, in seconds.
@export_range(0.0, 2.0) var fade_time := 0.3
## How far off a picture may be, about, in pixels, before it is drawn anew.
@export_range(0.05, 4.0) var most_wrong := 0.35
## How many texels of pictures may be drawn in a frame.
@export var texels_a_frame := 60000
## Texels of a picture for each pixel that it covers, each way. It may be a fifth less, for a smaller tile, and gets less where the atlas is full.
@export_range(0.5, 2.0) var fineness := 1.25
## The sun that they cast a shadow from; the first one with shadows in the scene, if none is given.
@export var sun: DirectionalLight3D
## The two atlases have this many texels each way, at 16 bytes for both. Where they are full, new pictures are coarser.
@export_enum("1024:1024", "2048:2048", "4096:4096") var atlas_size := 2048
## The scale of the 3D view to choose and draw the pictures for, 0 for the viewport's own. AutoResolution sets it, so that they
## stay as they are when that changes.
var fixed_scale := 0.0

const HOLD := 1.15
## Of a frame's things, only every so manieth is looked at, but for those that fade.
const TURNS := 4
## The shadow's picture has this much of the texels that the thing's own would have, and is drawn anew this much less often.
const SUN_FINENESS := 0.7
const SUN_PATIENCE := 1.5
## How fast it sways, by RayMarchLifePreset's numbers, makes a picture so much wrong in a second, against its size.
const SWAY := 0.15


class Picture:
	var from := Vector3.ZERO
	var way := Vector3.ZERO
	var cell := 0.0
	var tile := Rect2i()
	# Which of TILES it has, or -1, and where.
	var kind := -1
	var corner := Vector2i.ZERO
	var pixels := 0.0
	var time := -INF
	var tilt := 0.0
	# How much coarser it is, as the atlas was full.
	var squeeze := 1.0


class Form:
	var object: FractalObject
	var index := 0
	# One for its shape and one for its colours.
	var materials: Array[ShaderMaterial] = []
	var fur := false
	var half := Vector3.ONE
	var place := Transform3D()
	var to_own := Transform3D()
	var size := 1.0
	var pictures: Array[Picture] = [Picture.new(), Picture.new(), Picture.new()]
	var newer := 0
	# Whether it is to be an impostor, and how much of it is one.
	var wanted := false
	var shown := 0.0
	# How fast it moves by itself, against its size.
	var restless := 0.0
	var reach := Vector2.ZERO
	# The colours and energies of the light through it and of its glow, as its shader has them.
	var light := {}
	# Something it is drawn by has changed: for its own pictures, and for the sun's.
	var stale := true
	var sun_stale := true
	var moved := true
	var drawn_in := -1
	var looked_in := -1
	# When it may ask for room again.
	var waits := 0.0


var _forms: Array[Form] = []
var _by_object := {}
var _free_rows: PackedInt32Array = []
var _rows := 0
var _data: PackedFloat32Array = []
var _data_new := false
var _table: ImageTexture
var _shapes: SubViewport
var _colors: SubViewport
var _items: Array[Array] = []
var _used := 0
var _mesh: MultiMeshInstance3D
# The same instances once more, for those with fur, which have a light of their own. Only where there are any.
var _fur_mesh: MultiMeshInstance3D
var _any_fur := false
var _looks: Array[ShaderMaterial] = []
var _clock := 0.0
var _last := 0.0
var _frame := 0
var _search_at := 0
# Those that change over or have been moved, which are looked at in each frame.
var _busy: Array[Form] = []
# Of this frame: where the camera is, a pixel's width at a distance of 1, what is in sight, and where the sun is.
var _from := Vector3.ZERO
var _pixel := 0.001
var _frustum: Array[Plane] = []
var _to_sun := Vector3.ZERO
# The free tiles of each kind.
var _free: Array[Dictionary] = []
# How much coarser all new pictures are, as the atlas is full, and until when none is asked for that found no room.
var _squeeze := 1.0
## For the tests: what the last frame drew, and what of the atlas is taken.
var drawn_pictures := 0
var drawn_texels := 0
var taken_texels := 0
var cpu_ms := 0.0


## The one of this viewport.
static func of(viewport: Viewport) -> RayMarchImpostors:
	for node in viewport.get_tree().get_nodes_in_group(GROUP):
		if node.get_viewport() == viewport and not node.is_queued_for_deletion():
			return node
	if viewport.has_meta(GROUP) and is_instance_valid(viewport.get_meta(GROUP)):
		return viewport.get_meta(GROUP)
	var made := RayMarchImpostors.new()
	made.name = "RayMarchImpostors"
	# The tree may be adding other nodes just now.
	viewport.set_meta(GROUP, made)
	viewport.add_child.call_deferred(made)
	return made


func _init() -> void:
	add_to_group(GROUP)
	for title in ["life_impostor", "life_impostor_fur"]:
		var look := ShaderMaterial.new()
		look.shader = load("res://Experiments/RayMarch/%s.gdshader" % title)
		_looks.append(look)


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	process_mode = PROCESS_MODE_ALWAYS
	top_level = true
	transform = Transform3D()
	# Of two viewports, one inside the other, the inner is drawn first: the colours need the shapes.
	_colors = _atlas()
	_shapes = _atlas()
	_colors.add_child(_shapes)
	add_child(_colors, false, Node.INTERNAL_MODE_BACK)
	for kind in TILES.size():
		_free.append({})
	for y in atlas_size / TILES[0].y:
		for x in atlas_size / TILES[0].x:
			_free[0][Vector2i(x, y) * TILES[0]] = true
	_tell_looks("shapes", _shapes.get_texture())
	_tell_looks("colors", _colors.get_texture())
	for form in _forms:
		form.materials[1].set_shader_parameter("shapes", _shapes.get_texture())
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	# The shader puts the corners elsewhere, but within the box.
	quad.custom_aabb = AABB(-Vector3.ONE, 2.0 * Vector3.ONE)
	_mesh = MultiMeshInstance3D.new()
	_mesh.multimesh = MultiMesh.new()
	_mesh.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_mesh.multimesh.mesh = quad
	_mesh.material_override = _looks[0]
	add_child(_mesh, false, Node.INTERNAL_MODE_BACK)
	_fur_mesh = MultiMeshInstance3D.new()
	_fur_mesh.multimesh = _mesh.multimesh
	_fur_mesh.material_override = _looks[1]
	_mesh.add_child(_fur_mesh)
	_make_room()


## As TIME goes in the shaders: not by the wall, and on when the game is paused.
func _process(delta: float) -> void:
	_clock += delta


func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		RenderingServer.frame_pre_draw.connect(_follow)


func _exit_tree() -> void:
	if not Engine.is_editor_hint():
		RenderingServer.frame_pre_draw.disconnect(_follow)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# Without it all are marched again.
		for form in _forms:
			if is_instance_valid(form.object):
				_show(form, 0.0)
				form.object._impostors = null
		for pair in _items:
			for item: RID in pair:
				RenderingServer.free_rid(item)


func _atlas() -> SubViewport:
	var vp := SubViewport.new()
	vp.disable_3d = true
	# Numbers as they are, with the fourth one, and all tiles stay but those that are drawn anew.
	vp.use_hdr_2d = true
	vp.transparent_bg = true
	vp.size = Vector2i(atlas_size, atlas_size)
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return vp


## FractalObject calls this, and those below.
func join(object: FractalObject, preset: RayMarchLifePreset) -> void:
	var form := Form.new()
	form.object = object
	for i in 2:
		var mat := preset.capture_material(object.mesh)
		mat.set_shader_parameter("coloring", i == 1)
		form.materials.append(mat)
	if _shapes != null:
		form.materials[1].set_shader_parameter("shapes", _shapes.get_texture())
	form.half = (object.mesh as BoxMesh).size * 0.5
	# Its waves, and the beating of a body.
	form.restless = absf(preset.life_rate) * (0.5 * preset.life_sway + preset.body_pulse + 0.02)
	form.reach = Vector2(preset.open_near, preset.open_far)
	if _free_rows.is_empty():
		form.index = _rows
		_rows += 1
	else:
		form.index = _free_rows[-1]
		_free_rows.remove_at(_free_rows.size() - 1)
	_forms.append(form)
	_by_object[object] = form
	form.fur = preset.has_fur()
	_any_fur = _any_fur or form.fur
	_make_room()
	var scale := form.half.y * 2.0 / preset.hull_size.y
	for same: String in ["through_color", "through_energy", "glow_color", "glow_energy"]:
		form.light[same] = preset.get(same)
	_put(form, 0, form.half.x, form.half.y, form.half.z, preset.shadow_push * scale)
	if preset.has_fur():
		_put(form, 1, preset.fur_length * scale, preset.fur_shine, preset.fur_gloss, 1.0)
	else:
		_put_light(form, 1, "through", 1.0)
	_put_light(form, 2, "glow", 0.0)


func _put_light(form: Form, column: int, which: String, fourth: float) -> void:
	var color: Color = (form.light[which + "_color"] as Color).srgb_to_linear() * float(form.light[which + "_energy"])
	_put(form, column, color.r, color.g, color.b, fourth)


func leave(object: FractalObject) -> void:
	var form: Form = _by_object.get(object)
	if form == null:
		return
	for picture in form.pictures:
		_give_back(picture)
	_show(form, 0.0)
	_by_object.erase(object)
	_forms.erase(form)
	_busy.erase(form)
	_free_rows.append(form.index)


func moved(object: FractalObject) -> void:
	var form: Form = _by_object[object]
	if not form.moved:
		form.moved = true
		_busy.append(form)


func has_all_of(object: FractalObject) -> bool:
	var form: Form = _by_object.get(object)
	return form != null and form.shown >= 1.0


## A parameter of its shader has changed.
func tell(object: FractalObject, parameter: String, value: Variant) -> void:
	var form: Form = _by_object.get(object)
	if form == null or parameter == "faded":
		return
	for mat in form.materials:
		mat.set_shader_parameter(parameter, value)
	form.stale = true
	form.sun_stale = true
	match parameter:
		"open_near":
			form.reach.x = value
		"open_far":
			form.reach.y = value
		"ao_strength":
			_data[(form.index * FORM_TEXELS + 1) * 4 + 3] = value
			_data_new = true
		"through_color", "through_energy", "glow_color", "glow_energy":
			form.light[parameter] = value
			# Of fur that column says how it shines.
			if parameter.begins_with("glow"):
				_put_light(form, 2, "glow", _data[(form.index * FORM_TEXELS + 2) * 4 + 3])
			elif not form.fur:
				_put_light(form, 1, "through", _data[(form.index * FORM_TEXELS + 1) * 4 + 3])


func _make_room() -> void:
	var rows := maxi(nearest_po2(_rows), 16)
	if _data.size() < rows * FORM_TEXELS * 4:
		_data.resize(rows * FORM_TEXELS * 4)
		_table = null
	_data_new = true
	if _mesh != null and _mesh.multimesh.instance_count < rows:
		_mesh.multimesh.instance_count = rows
		for form in _forms:
			form.moved = true
	if _mesh != null:
		_mesh.multimesh.visible_instance_count = _rows
		_fur_mesh.visible = _any_fur


func _tell_looks(parameter: String, value: Variant) -> void:
	for look in _looks:
		look.set_shader_parameter(parameter, value)


func _put(form: Form, column: int, x: float, y: float, z: float, w: float) -> void:
	var at := (form.index * FORM_TEXELS + column) * 4
	_data[at] = x
	_data[at + 1] = y
	_data[at + 2] = z
	_data[at + 3] = w
	_data_new = true


## What each row of the table has: half its box and how far behind it the shadow starts; the light through it (of fur: how long it is,
## and how it shines) and how
## strong its occlusion is; its glow and how much of it is an impostor; when the fade to the newer picture began, by how much it goes on
## in a second, which that is, and whether it has fur; then for each picture where it is from with a texel's size, and its tile.
func _tell_form(form: Form, which: int) -> void:
	var p := form.pictures[which]
	_put(form, 4 + 2 * which, p.from.x, p.from.y, p.from.z, p.cell)
	_put(form, 5 + 2 * which, p.tile.position.x, p.tile.position.y, p.tile.size.x, p.tile.size.y)


func _show(form: Form, shown: float) -> void:
	form.shown = shown
	_data[(form.index * FORM_TEXELS + 2) * 4 + 3] = shown
	_data_new = true
	if not is_instance_valid(form.object):
		return
	form.object._set_all("faded", shown)
	# The renderer skips what is on no layer, its shadow too.
	RenderingServer.instance_set_layer_mask(form.object.get_instance(), 0 if shown >= 1.0 else form.object.layers)


func _follow() -> void:
	var ticks := Time.get_ticks_usec()
	drawn_pictures = 0
	drawn_texels = 0
	if _mesh == null or not is_inside_tree():
		return
	_frame += 1
	if not _forms.is_empty():
		_draw_wrong_ones(_clock - _last)
	_last = _clock
	# What has left is to go from the picture too.
	if _data_new:
		_upload()
	cpu_ms = (Time.get_ticks_usec() - ticks) * 1e-3


func _draw_wrong_ones(delta: float) -> void:
	var view := get_viewport()
	var camera := view.get_camera_3d()
	if camera == null:
		return
	_from = camera.get_camera_transform().origin
	# As raymarch_life.gdshaderinc works it out.
	_pixel = 2.0 / (absf(camera.get_camera_projection().y.y) * view.size.y * (fixed_scale if fixed_scale > 0.0 else view.scaling_3d_scale))
	_frustum = camera.get_frustum()
	if not is_instance_valid(sun) and _frame >= _search_at:
		_search_at = _frame + 60
		sun = _find_sun()
	_to_sun = sun.global_basis.z if is_instance_valid(sun) and sun.is_visible_in_tree() else Vector3.ZERO
	# With room to spare, finer ones again.
	if _squeeze > 1.0 and taken_texels < 0.75 * atlas_size * atlas_size:
		_squeeze = maxf(_squeeze * (1.0 - 0.05 * delta), 1.0)
	var wrong: Array[Array] = []
	# Those that go on changing are put in the new list, by either loop.
	var busy := _busy
	_busy = []
	for i in range(posmod(-_frame, TURNS), _forms.size(), TURNS):
		_look_at_form(_forms[i], delta, wrong)
	for form in busy:
		if form.looked_in != _frame:
			_look_at_form(form, delta, wrong)
	# Its shadow has turns of its own: were both due at once, one would wait, and the fades last unevenly.
	if _to_sun != Vector3.ZERO:
		for i in range(posmod(TURNS / 2 - _frame, TURNS), _forms.size(), TURNS):
			if _forms[i].wanted:
				_look_at_shadow(_forms[i], wrong)
	for pair in _items.slice(0, _used):
		RenderingServer.canvas_item_clear(pair[0])
		RenderingServer.canvas_item_clear(pair[1])
	_used = 0
	if not wrong.is_empty():
		wrong.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		for one in wrong:
			if drawn_texels > 0 and drawn_texels + one[3] > texels_a_frame:
				break
			# Its materials can be told of one picture in a frame.
			if (one[1] as Form).drawn_in == _frame:
				continue
			(one[1] as Form).drawn_in = _frame
			_draw(one[1], one[2])
	if _used > 0:
		_shapes.render_target_update_mode = SubViewport.UPDATE_ONCE
		_colors.render_target_update_mode = SubViewport.UPDATE_ONCE
	_tell_looks("now", _clock)


func _upload() -> void:
	_data_new = false
	var rows := _data.size() / (FORM_TEXELS * 4)
	var image := Image.create_from_data(FORM_TEXELS, rows, false, Image.FORMAT_RGBAF, _data.to_byte_array())
	if _table == null:
		_table = ImageTexture.create_from_image(image)
		_tell_looks("forms", _table)
	else:
		_table.update(image)


## Whether it is to be an impostor, how far the change to that has gone, and how wrong its pictures are, in pixels.
func _look_at_form(form: Form, delta: float, wrong: Array[Array]) -> void:
	form.looked_in = _frame
	if form.moved:
		form.moved = false
		form.place = form.object.global_transform
		form.to_own = form.place.affine_inverse()
		form.size = 2.0 * form.half[form.half.max_axis_index()] * form.place.basis.x.length()
		_mesh.multimesh.set_instance_transform(form.index, form.place * Transform3D(Basis.from_scale(form.half), Vector3.ZERO))
	var away := _from.distance_to(form.place.origin)
	var pixels := form.size / maxf(_pixel * form.object.view_scale * away, 1e-6)
	form.wanted = pixels < below_pixels * (HOLD if form.wanted else 1.0) and form.object.is_visible_in_tree()
	if form.shown < 1.0 if form.wanted else form.shown > 0.0:
		_change(form, delta)
	if not form.wanted:
		return
	var newest := form.pictures[form.newer]
	var off := INF
	if newest.cell > 0.0 and not form.stale:
		# The depth of a picture mends most of what the turning of the view does.
		off = (form.to_own * _from).normalized().distance_to(newest.way) * pixels * 0.25
		off += absf(pixels / newest.pixels - 1.0) * pixels * 0.1
		# Little, as one pose fades into the next.
		off += minf(_clock - newest.time, 1.0) * form.restless * pixels * SWAY
		if form.reach.x != form.reach.y:
			off += absf(_opening(form, away) - newest.tilt) * pixels * 0.5
		if off > most_wrong and not _seen(form):
			off *= 0.1
	# This one makes room, so it does not wait for any.
	var too_fine := _is_too_fine(form.pictures[0]) or _is_too_fine(form.pictures[1])
	if too_fine:
		off = maxf(off, 1.01 * most_wrong)
	if off > most_wrong and (too_fine or _clock >= form.waits):
		# With no older one to draw anew, only the newer has room to give.
		var only_one := too_fine and form.pictures[1 - form.newer].cell <= 0.0
		wrong.append([off, form, form.newer if only_one else 1 - form.newer, _texels_of(pixels)])


func _seen(form: Form) -> bool:
	for plane in _frustum:
		if plane.distance_to(form.place.origin) > form.size:
			return false
	return true


## From marched to impostor, once there is a picture of it, or back.
func _change(form: Form, delta: float) -> void:
	var step := delta / maxf(fade_time, 1e-3)
	if not form.wanted:
		_show(form, maxf(form.shown - step, 0.0))
		if form.shown <= 0.0:
			for which in 3:
				_give_back(form.pictures[which])
				_tell_form(form, which)
			return
	elif form.pictures[form.newer].cell > 0.0:
		_show(form, minf(form.shown + step, 1.0))
		if form.shown >= 1.0:
			return
	_busy.append(form)


func _look_at_shadow(form: Form, wrong: Array[Array]) -> void:
	if form.object.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or form.object.has_simple_shadow():
		return
	var pixels := form.size / maxf(_pixel * form.object.view_scale * _from.distance_to(form.place.origin), 1e-6)
	var shade := form.pictures[2]
	var off := INF
	if shade.cell > 0.0 and not form.sun_stale:
		off = (form.to_own.basis * _to_sun).normalized().distance_to(shade.way) * pixels
		off += minf(_clock - shade.time, 1.0) * form.restless * pixels * SWAY / SUN_PATIENCE
		off += absf(pixels / shade.pixels - 1.0) * pixels * 0.05
		if _is_too_fine(shade):
			off = maxf(off, 1.01 * most_wrong)
	if off > most_wrong and _clock >= form.waits:
		# The thing first, then its shadow.
		wrong.append([minf(off, 1e6), form, 2, _texels_of(pixels * SUN_FINENESS)])


## How far open it is, or near to it, as life_now() in life_pose.gdshaderinc has it.
func _opening(form: Form, away: float) -> float:
	return smoothstep(form.reach.y, form.reach.x, away)


## Whether it takes more of a full atlas than new ones may. What stands still would never give its room to others by itself.
func _is_too_fine(picture: Picture) -> bool:
	return picture.cell > 0.0 and _squeeze > 1.3 * picture.squeeze


func _texels_of(pixels: float) -> int:
	return int(pixels * pixels * fineness * fineness * 0.7)


func _draw(form: Form, which: int) -> void:
	var from := _from
	var pixel := _pixel * form.object.view_scale
	var picture := form.pictures[which]
	var own_eye := form.to_own * from
	var away := from.distance_to(form.place.origin)
	var pixels := form.size / maxf(pixel * away, 1e-6)
	var of_sun := which == 2
	# From the sun as from very far away.
	var at := own_eye if not of_sun else (form.to_own.basis * _to_sun).normalized() * 200.0 * form.half.length()
	var off := at.length()
	# How large the box is on the picture's plane.
	var view := picture_basis(at)
	var wide := Vector2.ZERO
	for i in 8:
		var corner := form.half * Vector3(1 if i & 1 else -1, 1 if i & 2 else -1, 1 if i & 4 else -1)
		var grow := off / (off + corner.dot(view.z))
		wide = wide.max(Vector2(absf(corner.dot(view.x)), absf(corner.dot(view.y))) * grow)
	var cell := pixel * own_eye.length() / fineness * _squeeze / (SUN_FINENESS if of_sun else 1.0)
	var kind := _kind_for(wide, cell)
	if picture.kind < 0 or picture.kind != kind and picture.kind != kind - 1:
		_give_back(picture)
		if not _take(picture, kind):
			# No room. All that come next are coarser, until there is enough again.
			_squeeze = minf(_squeeze * 1.05, 3.0)
			form.waits = _clock + 0.25
			_tell_form(form, which)
			return
	var tile := TILES[picture.kind]
	# With a texel of nothing on each side.
	cell = maxf(cell, maxf(2.0 * wide.x / (tile.x - 2), 2.0 * wide.y / (tile.y - 2)))
	var size := (Vector2i((2.0 * wide / cell).ceil()) + Vector2i(2, 2)).min(tile)
	var corner := picture.corner
	picture.from = at
	picture.way = at / off
	picture.cell = cell
	picture.tile = Rect2i(corner, size)
	picture.pixels = pixels
	picture.squeeze = _squeeze
	picture.tilt = _opening(form, away) if form.reach.x != form.reach.y else 0.0
	if not of_sun:
		# As long as the one before it was good for, so that a slow sway goes on evenly.
		var before := form.pictures[form.newer]
		# One that has been told something else is quick about it.
		var lasted := clampf(_clock - before.time, 0.02, 0.1 if form.stale else 1.0) if before != picture and before.cell > 0.0 and form.shown > 0.0 else 0.0
		_put(form, 3, _clock, 1.0 / (0.9 * lasted) if lasted > 0.0 else 1e6, which, 1.0 if form.fur else 0.0)
		form.newer = which
		form.stale = false
	else:
		form.sun_stale = false
	picture.time = _clock
	_tell_form(form, which)
	if _used == _items.size():
		var pair := []
		for vp: SubViewport in [_shapes, _colors]:
			var item := RenderingServer.canvas_item_create()
			RenderingServer.canvas_item_set_parent(item, vp.find_world_2d().canvas)
			pair.append(item)
		_items.append(pair)
	var told: PackedVector4Array = [
		Vector4(from.x, from.y, from.z, pixel),
		Vector4(form.place.origin.x, form.place.origin.y, form.place.origin.z, cell),
		Vector4(own_eye.x, own_eye.y, own_eye.z, 1.0 if of_sun else 0.0),
		Vector4(at.x, at.y, at.z, 0.0),
		Vector4(corner.x, corner.y, size.x, size.y)]
	for i in 1 if of_sun else 2:
		var mat := form.materials[i]
		mat.set_shader_parameter("told", told)
		RenderingServer.canvas_item_add_rect(_items[_used][i], Rect2(corner, size), Color.WHITE)
		RenderingServer.canvas_item_set_material(_items[_used][i], mat.get_rid())
	_used += 1
	drawn_pictures += 1
	drawn_texels += size.x * size.y


## view_of() of impostor_view.gdshaderinc.
static func picture_basis(from: Vector3) -> Basis:
	var ahead := -from.normalized()
	var side := ahead.cross(Vector3.UP if absf(ahead.y) < 0.98 else Vector3.RIGHT).normalized()
	return Basis(side, side.cross(ahead), ahead)


## The smallest of TILES that holds a picture of that size, or that would with a fifth less texels each way.
func _kind_for(wide: Vector2, cell: float) -> int:
	var needed := 2.0 * wide / (cell * 1.25)
	for kind in range(TILES.size() - 1, 0, -1):
		if TILES[kind].x - 2 >= needed.x and TILES[kind].y - 2 >= needed.y:
			return kind
	return 0


## Gives the picture a tile of that kind; false if there is none.
func _take(picture: Picture, kind: int) -> bool:
	var from := kind
	while from >= 0 and _free[from].is_empty():
		from -= 1
	if from < 0:
		return false
	var at: Vector2i = _free[from].keys()[0]
	_free[from].erase(at)
	# The other half of a larger one stays free.
	while from < kind:
		from += 1
		_free[from][at + _to_twin(from)] = true
	picture.kind = kind
	picture.corner = at
	taken_texels += TILES[kind].x * TILES[kind].y
	return true


## From one half of a larger tile to the other.
func _to_twin(kind: int) -> Vector2i:
	return Vector2i(0, TILES[kind].y) if TILES[kind].x > TILES[kind].y else Vector2i(TILES[kind].x, 0)


func _give_back(picture: Picture) -> void:
	picture.cell = 0.0
	var kind := picture.kind
	if kind < 0:
		return
	picture.kind = -1
	taken_texels -= TILES[kind].x * TILES[kind].y
	var at := picture.corner
	# Two free halves are one again.
	while kind > 0:
		var twin := _to_twin(kind)
		var whole := at - at % TILES[kind - 1]
		var other := whole if at != whole else at + twin
		if not _free[kind].erase(other):
			break
		at = whole
		kind -= 1
	_free[kind][at] = true


func _find_sun() -> DirectionalLight3D:
	for light: DirectionalLight3D in get_viewport().find_children("*", "DirectionalLight3D", true, false):
		if light.shadow_enabled and light.is_visible_in_tree():
			return light
	return null
