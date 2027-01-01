class_name RayMarchFirstAtlas
extends SubViewport
## Draws the first passes of all living things in a viewport (RayMarchFirst) before each frame, in one picture: a viewport costs
## the GPU about 0.1 to 0.2 ms however little is in it, so one for each thing would cost as much as a hundred of them save.
##
## Each thing has a rectangle, as large as its box is on the screen at a third of the view's size. It is a piece cut out of a first
## pass of the whole view, so each texel stands for the same pixels wherever the rectangle begins. All are laid out anew in each
## frame, as nothing is kept from the one before. The first thing makes this node by itself, as a child of the view: a viewport
## inside another is drawn before it, in the same frame.

const META := &"raymarch_first_atlas"
## The part of the view's size, each way.
const PART := 3
## It has room for so many pictures of the whole view, each way.
const VIEWS := 3
## Of the things that are far too small for a pass, only every so manieth is looked at in a frame.
const TURNS := 8

var _forms: Array[RayMarchFirst] = []
# Those that had a pass in the last frame.
var _shown: Array[RayMarchFirst] = []
var _settling := 0
var _frame := 0
## For the tests: how many have a pass in this frame, how many found no room, and what it took to lay them out. And less room than
## there would be.
var drawn_forms := 0
var left_out := 0
var cpu_ms := 0.0
var views := VIEWS


## The one of this viewport.
static func of(viewport: Viewport) -> RayMarchFirstAtlas:
	if viewport.has_meta(META) and is_instance_valid(viewport.get_meta(META)):
		return viewport.get_meta(META)
	var made := RayMarchFirstAtlas.new()
	made.name = "RayMarchFirstAtlas"
	viewport.set_meta(META, made)
	# The tree may be adding other nodes just now.
	viewport.add_child.call_deferred(made, false, Node.INTERNAL_MODE_BACK)
	return made


func _init() -> void:
	disable_3d = true
	# Numbers as they are, not colours of 256 steps, and with what is in alpha.
	use_hdr_2d = true
	transparent_bg = true
	size = Vector2i(2, 2)
	render_target_update_mode = UPDATE_DISABLED


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_follow)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_follow)


func join(form: RayMarchFirst) -> void:
	_forms.append(form)


func leave(form: RayMarchFirst) -> void:
	_forms.erase(form)
	_shown.erase(form)


## The last moment before the picture: the camera is where it will be.
func _follow() -> void:
	var ticks := Time.get_ticks_usec()
	drawn_forms = 0
	left_out = 0
	for form in _shown:
		form.has_room = false
	if _forms.is_empty():
		# The next scene may have none.
		size = Vector2i(2, 2)
		render_target_update_mode = UPDATE_DISABLED
		return
	var view := get_parent().get_viewport()
	var camera := view.get_camera_3d()
	var projection := camera.get_camera_projection() if camera != null else Projection()
	var seen: Array[RayMarchFirst] = []
	# An orthogonal camera's rays have no eye that they come from.
	if camera != null and projection.z.w != 0.0:
		var from := camera.get_camera_transform()
		from.basis = from.basis.orthonormalized()
		var wide := Vector2(1.0 / absf(projection.x.x), 1.0 / absf(projection.y.y))
		var drawn_size := Vector2(view.size) * view.scaling_3d_scale
		var whole: Vector2i = (Vector2i(drawn_size) + Vector2i.ONE * (PART - 1)) / PART
		var to_camera := from.affine_inverse()
		_frame += 1
		for i in _forms.size():
			var form := _forms[i]
			if form.far and (i + _frame) % TURNS != 0:
				continue
			if form.find_rect(to_camera, wide, whole, 0.5 * camera.near):
				seen.append(form)
		if not seen.is_empty():
			if size != whole * views:
				size = whole * views
				# What is resized now is drawn a frame too late.
				_settling = 2
			if _settling == 0:
				_lay_out(seen)
			for form in seen:
				if form.has_room:
					form.show_from(from, wide, whole, 2.0 * wide.y / drawn_size.y)
	for form in _shown:
		if not form.has_room:
			form.show_drawn(false)
	_shown.clear()
	for form in seen:
		if form.has_room:
			form.show_drawn(true)
			_shown.append(form)
	drawn_forms = _shown.size()
	render_target_update_mode = UPDATE_ALWAYS if not seen.is_empty() else UPDATE_DISABLED
	_settling = maxi(_settling - 1, 0)
	cpu_ms = (Time.get_ticks_usec() - ticks) * 1e-3


## In rows, the highest first, each in the first row that has room for it. What finds none has no pass in this frame, and is
## marched all the way.
func _lay_out(seen: Array[RayMarchFirst]) -> void:
	seen.sort_custom(func(a: RayMarchFirst, b: RayMarchFirst) -> bool: return a.rect.size.y > b.rect.size.y)
	# Where each row ends, and its top.
	var rows: Array[Vector2i] = []
	var below := 0
	for form in seen:
		var its := form.rect.size
		for i in rows.size():
			if rows[i].x + its.x <= size.x:
				form.corner = rows[i]
				form.has_room = true
				rows[i].x += its.x
				break
		if form.has_room:
			continue
		if below + its.y > size.y:
			left_out += 1
			continue
		form.corner = Vector2i(0, below)
		form.has_room = true
		rows.append(Vector2i(its.x, below))
		below += its.y
