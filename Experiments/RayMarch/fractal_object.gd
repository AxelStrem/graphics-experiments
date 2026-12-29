@tool
class_name FractalObject
extends MeshInstance3D
## A mesh with a fractal carved into it, to put into any 3D scene. Give it a mesh and a
## preset: a box, sphere, cylinder, cone, torus, capsule or prism works as it is, and any
## other mesh with a field that tools/bake_fields.gd baked of it. It can move, turn and be
## scaled evenly, and is lit, casts shadows and meets other meshes as a mesh does.
##
## With a preset that is free_standing the mesh, a box or a sphere, is only the room that the
## fractal stands in, and is not seen itself. A RayMarchTreePreset is a tree, in a box, and a
## RayMarchLifePreset a fern, a creature or the like.
##
## The mesh's own materials stay as they are, for its colours, and are what is drawn at an
## intensity of 0. The carved ones are handed to the renderer alone, so no scene saves them.

## How the carving casts its shadow: marched as in the picture, marched with less detail,
## or as the plain mesh's, which is the cheapest. SIMPLE is for a RayMarchLifePreset of the kinds HEAD and BUDS: a few balls or a
## cone cast it, and it is not marched again for the sun. Others cast it as with CHEAP.
enum Shadows { FULL, CHEAP, PLAIN, SIMPLE }

const SimpleShadow := preload("res://Experiments/RayMarch/raymarch_shadow.gd")

## The carved materials have been made anew, and know nothing of set_carved_parameter().
signal built

## What to carve. After changing a preset in code, call its emit_changed().
@export var preset: RayMarchPreset:
	set(value):
		_follow(preset, value)
		preset = value
		_queue_build()
## The mesh's baked field; not needed for the shapes above.
@export var field: RayMarchField:
	set(value):
		field = value
		_queue_build()
## From the plain mesh (0) to all of the preset (1); a free-standing set grows from nothing. Made to be animated: it changes a few
## numbers of the material, and builds nothing.
@export_range(0.0, 1.0) var intensity := 1.0:
	set(value):
		value = clampf(value, 0.0, 1.0)
		if value != intensity:
			intensity = value
			_show_intensity()
## Makes objects of one preset differ, if the preset has a drift_seed.
@export_range(0.0, 1.0) var pattern_seed := 0.0:
	set(value):
		pattern_seed = value
		_set_all("drift_own_seed", value)

@export_group("Size")
## Half a cell's size in the mesh's own metres, instead of the preset's. The presets are made
## for solids of a few metres: a small one wants less. 0 for the preset's own.
@export_range(0.0, 10.0, 0.01, "or_greater") var cell := 0.0:
	set(value):
		cell = value
		_queue_build()
## How deep it carves, in the same way.
@export_range(0.0, 10.0, 0.01, "or_greater") var shell_depth := 0.0:
	set(value):
		shell_depth = value
		_queue_build()

@export_group("Rendering")
@export var shadows := Shadows.CHEAP:
	set(value):
		shadows = value
		_set_all("shadow_mode", _shadow_mode())
		_make_simple_shadow()
## With FSR 2, the viewport's scaling_3d_scale, so that detail is drawn for the finished
## picture. Else 1.
@export_range(0.1, 1.0) var view_scale := 1.0:
	set(value):
		view_scale = value
		_set_all("view_scale", value)

## Far away, a picture of it is shown instead, lit and with depth, drawn anew as the camera and the thing move
## (RayMarchImpostors, whose node has the settings): for a scene with very many. For a RayMarchLifePreset.
@export var impostor := false:
	set(value):
		impostor = value
		_queue_build()

## One picture of a part, drawn once when the game runs, stands for all the finer parts (RayMarchGranule): about half the GPU
## time or less close up, but not quite the same picture. For a RayMarchLifePreset of the kind BUDS; others are marched as without.
@export var granules := false:
	set(value):
		granules = value
		_queue_build()

@export_group("Collision")
## Makes a collider of the plain mesh when the game runs, or of a tree's trunk or
## a creature's body alone. Under a physics body it becomes a
## shape of that body, and else a body of its own, which moves with this node.
@export var collider := false:
	set(value):
		collider = value
		_queue_build()
## The layer of its own body.
@export_flags_3d_physics var collision_layer := 1

var _built_mesh: Mesh
# For each surface its material, or null if that stays plain; what intensity changes in it,
# by parameter: [at 0, at 1].
var _carved: Array[ShaderMaterial] = []
var _ranges: Array[Dictionary] = []
# What set_carved_parameter() has changed in the first of them, for pictures that are asked for later.
var _told := {}
var _collision: Node3D
# What casts the shadow in its place, with Shadows.SIMPLE.
var _simple: MeshInstance3D
# Draws what the carved material finds its way by, for a preset that asks for it.
var _wrap: RayMarchWrap
# Finds how far rays may go at once. A RayMarchGranule has the picture drawn too that stands for its parts.
var _first: RayMarchFirst
# Draws the pictures of it, among those of others.
var _impostors: RayMarchImpostors
var _queued := false
var _preset_seen := 0


func _init() -> void:
	# set_mesh() has no signal of its own, but this one comes with it.
	property_list_changed.connect(func() -> void:
		if mesh != _built_mesh:
			_queue_build())


func _enter_tree() -> void:
	# The inspector does not tell a resource that it changed it.
	set_process(Engine.is_editor_hint())
	build()


func _exit_tree() -> void:
	_drop_collider()
	if _simple != null:
		_simple.free()
		_simple = null
	_leave_impostors()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and _impostors != null:
		_impostors.moved(self)
	# The materials go before the renderer's instance does, which must not ask for them then.
	if what == NOTIFICATION_PREDELETE:
		for s in _carved.size():
			RenderingServer.instance_set_surface_override_material(get_instance(), s, RID())


func _process(_delta: float) -> void:
	if Engine.is_editor_hint() and _preset_hash() != _preset_seen:
		_queue_build()


func _get_configuration_warnings() -> PackedStringArray:
	if mesh != null and preset == null:
		return ["Give it a RayMarchPreset: it is drawn as the plain mesh."]
	if mesh != null and preset.free_standing:
		var hull := RayMarchSolid.describe(mesh)
		if preset is RayMarchTreePreset or preset is RayMarchLifePreset:
			return [] if mesh is BoxMesh else ["A tree or a living thing needs a box to stand in: this mesh is drawn plain."]
		if hull.is_empty() or not hull[0] in RayMarchSolid.FREE_HULLS:
			return ["A free-standing set needs a box or a sphere to stand in: this mesh is drawn plain."]
		return []
	if mesh != null and field == null and RayMarchSolid.describe(mesh).is_empty():
		return ["This mesh is not one of the shapes with a formula. Bake a field of it with tools/bake_fields.gd: until then it is drawn plain."]
	return []


## Makes the materials and the collider. Called by itself when something they are made of
## has changed, at the end of that frame; call it to have them at once.
func build() -> void:
	_queued = false
	_follow(_built_mesh, mesh)
	_built_mesh = mesh
	_preset_seen = _preset_hash()
	# The renderer has the old ones until _show_intensity() gives it others.
	var old := _carved
	_carved = []
	_ranges = []
	_told = {}
	if _wrap != null:
		_wrap.free()
		_wrap = null
	if _first != null:
		_first.free()
		_first = null
	_leave_impostors()
	if mesh != null and preset != null:
		var fitted := preset
		if cell > 0.0 or shell_depth > 0.0:
			fitted = preset.duplicate() as RayMarchPreset
			fitted.cell = cell if cell > 0.0 else preset.cell
			fitted.shell_depth = shell_depth if shell_depth > 0.0 else preset.shell_depth
		for s in mesh.get_surface_count():
			_carve(get_active_material(s), fitted)
		# The editor's own camera is not one it could follow.
		if granules and fitted is RayMarchLifePreset and fitted.can_have_granules() and get_carved_material() != null and not Engine.is_editor_hint():
			_first = RayMarchGranule.new(self, fitted, get_carved_material())
			add_child(_first, false, Node.INTERNAL_MODE_BACK)
		elif fitted is RayMarchLifePreset and get_carved_material() != null and not Engine.is_editor_hint():
			if fitted.can_wrap():
				_wrap = RayMarchWrap.new(self, fitted, get_carved_material())
				add_child(_wrap, false, Node.INTERNAL_MODE_BACK)
			if fitted.can_have_first_pass():
				_first = RayMarchFirst.new(self, get_carved_material(), fitted.first_material(mesh))
				add_child(_first, false, Node.INTERNAL_MODE_BACK)
		if impostor and is_inside_tree() and fitted is RayMarchLifePreset and get_carved_material() != null and not Engine.is_editor_hint():
			# Once all of the scene is there, as it may have a node with settings of its own.
			_join_impostors.call_deferred(fitted)
		_set_all("drift_own_seed", pattern_seed)
		_set_all("shadow_mode", _shadow_mode())
		_set_all("view_scale", view_scale)
	_show_intensity()
	old.clear()
	_make_simple_shadow()
	_make_collider()
	update_configuration_warnings()
	built.emit()


## Whether nothing of it is marched, as it is far away and has an impostor.
func is_only_impostor() -> bool:
	return _impostors != null and _impostors.has_all_of(self)


## What has its granule drawn, or null if it has none: for a look at whether that is there yet.
func get_granule() -> RayMarchGranule:
	return _first as RayMarchGranule


## The carved material of a surface, or null: for a parameter this node does not have.
func get_carved_material(surface := 0) -> ShaderMaterial:
	return _carved[surface] if surface < _carved.size() else null


## A parameter of a surface's carved material, as it is at an intensity of 1; null if that has
## none or its shader's own.
func get_carved_parameter(surface: int, parameter: String) -> Variant:
	var mat := get_carved_material(surface)
	if mat == null:
		return null
	if _ranges[surface].has(parameter):
		return _ranges[surface][parameter][1]
	return mat.get_shader_parameter(parameter)


## Changes it for all that draws the thing: a tree's or a creature's second pass, its wrap and
## its pictures far away. It lasts until the materials are made anew, which `built` tells.
func set_carved_parameter(surface: int, parameter: String, value: Variant) -> void:
	var mat := get_carved_material(surface)
	if mat == null:
		return
	if _ranges[surface].has(parameter):
		_ranges[surface][parameter][1] = value
		value = lerp(_ranges[surface][parameter][0], value, intensity)
	if surface == 0:
		_told[parameter] = value
	_set_in(mat, parameter, value)


## The plain mesh as a shape, for a body. A concave one is exact, but only for bodies that
## physics does not move.
func make_shape(concave := false) -> Shape3D:
	if mesh is BoxMesh:
		var box := BoxShape3D.new()
		box.size = mesh.size
		return box
	if mesh is SphereMesh and not mesh.is_hemisphere and is_equal_approx(mesh.height, 2.0 * mesh.radius):
		var sphere := SphereShape3D.new()
		sphere.radius = mesh.radius
		return sphere
	if mesh is CapsuleMesh:
		var capsule := CapsuleShape3D.new()
		capsule.radius = mesh.radius
		capsule.height = mesh.height
		return capsule
	if mesh is CylinderMesh and is_equal_approx(mesh.top_radius, mesh.bottom_radius):
		var cylinder := CylinderShape3D.new()
		cylinder.radius = mesh.top_radius
		cylinder.height = mesh.height
		return cylinder
	return mesh.create_trimesh_shape() if concave else mesh.create_convex_shape()


func _carve(source: Material, fitted: RayMarchPreset) -> void:
	var mat: ShaderMaterial = null
	var own := source as BaseMaterial3D
	var albedo := own.albedo_color if own != null else Color(0.7, 0.7, 0.7)
	if field == null or fitted.free_standing:
		mat = RayMarchSolid.material_for(mesh, albedo, fitted)
	elif RayMarchField.is_solid(source):
		mat = RayMarchSolid.material_for_field(field, source, fitted)
	_carved.append(mat)
	if mat == null:
		_ranges.append({})
		return
	if fitted.free_standing:
		_ranges.append({"grown": [0.0, 1.0]})
		return
	var plain := {"shell_depth": 0.0, "trap_strength": 0.0, "crease_energy": 0.0,
			"metallic": own.metallic if own != null else 0.0, "roughness": own.roughness if own != null else 1.0}
	if field == null:
		for color in ["color_surface", "color_trap_a", "color_trap_b", "color_deep"]:
			plain[color] = albedo
	else:
		plain.base_color = Color(fitted.base_color, 0.0)
		plain.tint = 0.0
		for hsv in ["trap_a_hsv", "trap_b_hsv", "deep_hsv"]:
			plain[hsv] = Vector3(0, 1, 1)
	var ranges := {"ao_strength": [0.0, 1.0]}
	for key: String in plain:
		var full: Variant = mat.get_shader_parameter(key)
		if full != null:
			ranges[key] = [plain[key], full]
	_ranges.append(ranges)


func _show_intensity() -> void:
	# Where a free-standing set has shrunk to nothing, there is no plain mesh either.
	var on := (intensity > 0.0 or preset != null and preset.free_standing) and _carved.any(func(m: ShaderMaterial) -> bool: return m != null)
	# The node's own override would hide the carved materials. It is their source.
	RenderingServer.instance_geometry_set_material_override(get_instance(), _rid_of(null if on else material_override))
	if mesh == null:
		return
	for s in mesh.get_surface_count():
		var mat := get_carved_material(s) if on else null
		if mat != null:
			for key: String in _ranges[s]:
				_set_in(mat, key, lerp(_ranges[s][key][0], _ranges[s][key][1], intensity))
		var drawn: Material = mat
		if drawn == null:
			drawn = get_active_material(s) if on else get_surface_override_material(s)
		RenderingServer.instance_set_surface_override_material(get_instance(), s, _rid_of(drawn))
	_size_simple_shadow()


## The plain mesh's shadow means nothing where that is only the room for a free-standing set.
func _shadow_mode() -> Shadows:
	if shadows == Shadows.SIMPLE:
		return Shadows.SIMPLE if has_simple_shadow() else Shadows.CHEAP
	return Shadows.CHEAP if shadows == Shadows.PLAIN and preset != null and preset.free_standing else shadows


## Whether a simple mesh casts its shadow, near and far.
func has_simple_shadow() -> bool:
	return shadows == Shadows.SIMPLE and mesh is BoxMesh and SimpleShadow.can_cast(preset) and get_carved_material() != null


func _make_simple_shadow() -> void:
	if _simple != null:
		_simple.free()
		_simple = null
	if not has_simple_shadow() or not is_inside_tree() or cast_shadow == SHADOW_CASTING_SETTING_OFF:
		return
	_simple = MeshInstance3D.new()
	_simple.mesh = SimpleShadow.mesh_of(preset)
	_simple.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_simple.layers = layers
	_simple.position.y = -0.5 * (mesh as BoxMesh).size.y
	add_child(_simple, false, Node.INTERNAL_MODE_BACK)
	_size_simple_shadow()


func _size_simple_shadow() -> void:
	if _simple != null:
		_simple.visible = intensity > 0.0
		_simple.scale = Vector3.ONE * maxf(intensity, 1e-3) * (mesh as BoxMesh).size.y / (preset as RayMarchLifePreset).hull_size.y


func _set_all(parameter: String, value: Variant) -> void:
	for mat in _carved:
		if mat != null:
			_set_in(mat, parameter, value)


## A tree or a living thing has a second pass, which needs all that the first is told.
func _set_in(mat: ShaderMaterial, parameter: String, value: Variant) -> void:
	mat.set_shader_parameter(parameter, value)
	if mat.next_pass is ShaderMaterial:
		(mat.next_pass as ShaderMaterial).set_shader_parameter(parameter, value)
	if _wrap != null:
		_wrap.tell(parameter, value)
	if _first != null:
		_first.tell(parameter, value)
	if _impostors != null:
		_impostors.tell(self, parameter, value)


func _make_collider() -> void:
	_drop_collider()
	if not collider or mesh == null or not is_inside_tree() or Engine.is_editor_hint():
		return
	var parent := get_parent() as CollisionObject3D
	var shape := CollisionShape3D.new()
	if (preset is RayMarchTreePreset or preset is RayMarchLifePreset) and mesh is BoxMesh:
		var trunk := CylinderShape3D.new()
		var of_trunk: Vector2 = preset.trunk_of(mesh)
		if of_trunk.x <= 0.0:
			# Leaves and arms can be walked through.
			shape.free()
			return
		trunk.radius = of_trunk.x
		trunk.height = of_trunk.y
		shape.shape = trunk
		shape.position.y = 0.5 * (of_trunk.y - mesh.size.y)
	else:
		shape.shape = make_shape(not parent is RigidBody3D and not parent is CharacterBody3D)
	if parent != null:
		shape.transform = transform * shape.transform
		_collision = shape
		# The parent may still be adding its children.
		parent.add_child.call_deferred(shape)
		return
	var body := AnimatableBody3D.new()
	# This node moves it.
	body.sync_to_physics = false
	body.collision_layer = collision_layer
	body.add_child(shape)
	_collision = body
	add_child(body, false, Node.INTERNAL_MODE_BACK)


func _join_impostors(fitted: RayMarchLifePreset) -> void:
	var carved := get_carved_material()
	if _impostors != null or not is_inside_tree() or not impostor or carved == null:
		return
	_impostors = RayMarchImpostors.of(get_viewport())
	_impostors.join(self, fitted)
	# What it has been told since.
	for key: String in ["drift_own_seed", "grown", "life_speed", "life_moment", "open_near", "open_far", "open_least", "open_most"]:
		var value: Variant = carved.get_shader_parameter(key)
		if value != null:
			_impostors.tell(self, key, value)
	for key: String in _told:
		_impostors.tell(self, key, _told[key])


func _leave_impostors() -> void:
	if is_instance_valid(_impostors):
		_impostors.leave(self)
	_impostors = null


func _drop_collider() -> void:
	if is_instance_valid(_collision):
		_collision.queue_free()
	_collision = null


func _queue_build() -> void:
	if is_inside_tree() and not _queued:
		_queued = true
		_build_queued.call_deferred()


func _build_queued() -> void:
	if _queued and is_inside_tree():
		build()


## Builds again when a resource says that it changed, instead of when `before` does.
func _follow(before: Resource, now: Resource) -> void:
	if before == now:
		return
	if before != null and before.changed.is_connected(_queue_build):
		before.changed.disconnect(_queue_build)
	if now != null and not now.changed.is_connected(_queue_build):
		now.changed.connect(_queue_build)


func _preset_hash() -> int:
	if preset == null or not Engine.is_editor_hint():
		return 0
	var values := []
	for p in preset.get_property_list():
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			values.append(preset.get(p.name))
	return values.hash()


static func _rid_of(material: Material) -> RID:
	return material.get_rid() if material != null else RID()
