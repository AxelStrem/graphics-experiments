@tool
class_name RayMarchSolid
extends RefCounted
## Makes the ray marching material of a primitive mesh, or of any mesh with a baked
## RayMarchField: picks the shader of its solid and of the preset's fold family, and fits
## the preset to the mesh's size.

const SHADERS := "res://Experiments/RayMarch/shaders"
const FAMILIES: PackedStringArray = ["menger", "kaleido", "boxsphere", "bulb", "julia", "kleinian", "path", "seahorse", "uneven", "spiral", "chain"]
## What free_material() has shaders for, as tools/gen_shaders.py writes them.
const FREE_HULLS: PackedStringArray = ["box", "sphere"]
const SOLIDS: PackedStringArray = ["box", "sphere", "cone", "torus", "capsule", "prism"]
## The shell goes at most this far into a solid, as a part of its smallest half-size, so
## that thin solids keep a core.
const MAX_SHELL := 0.6
## MAX_LEVELS in sdf_folds.gdshaderinc: how many levels the uneven folds have numbers for.
const MAX_LEVELS := 12


## The mesh as [solid name, the shader's `solid`, half its bounding box], or [] if the
## shaders have no solid for it.
static func describe(mesh: Mesh) -> Array:
	if mesh is BoxMesh:
		var h: Vector3 = mesh.size * 0.5
		return ["box", Vector4(h.x, h.y, h.z, 0.0), h]
	if mesh is SphereMesh and not mesh.is_hemisphere and is_equal_approx(mesh.height, 2.0 * mesh.radius):
		return ["sphere", Vector4(mesh.radius, 0, 0, 0), Vector3.ONE * mesh.radius]
	if mesh is CylinderMesh and mesh.cap_top and mesh.cap_bottom:
		var r := maxf(mesh.top_radius, mesh.bottom_radius)
		return ["cone", Vector4(mesh.height * 0.5, mesh.bottom_radius, mesh.top_radius, 0), Vector3(r, mesh.height * 0.5, r)]
	if mesh is TorusMesh:
		var outer := maxf(mesh.inner_radius, mesh.outer_radius)
		var tube := absf(mesh.outer_radius - mesh.inner_radius) * 0.5
		return ["torus", Vector4(outer - tube, tube, 0, 0), Vector3(outer, tube, outer)]
	if mesh is CapsuleMesh:
		return ["capsule", Vector4(mesh.radius, mesh.height * 0.5 - mesh.radius, 0, 0), Vector3(mesh.radius, mesh.height * 0.5, mesh.radius)]
	if mesh is PrismMesh:
		var h: Vector3 = mesh.size * 0.5
		return ["prism", Vector4(h.x, h.y, h.z, (mesh.left_to_right - 0.5) * mesh.size.x), h]
	return []


## The material, or null if the shaders have no solid for the mesh.
static func material_for(mesh: Mesh, albedo: Color, preset: RayMarchPreset) -> ShaderMaterial:
	if preset is RayMarchTreePreset or preset is RayMarchLifePreset:
		return preset.material_for(mesh)
	if preset.free_standing:
		return free_material(mesh, albedo, preset)
	var s := describe(mesh)
	if s.is_empty():
		return null
	var look := params_for(mesh, albedo, preset)
	_add_drift(look, preset, Vector2(s[2].x, s[2].z).length() if s[0] in ["box", "prism"] else s[2].x)
	var mat := _material(s[0], look, preset)
	mat.set_shader_parameter("solid", s[1])
	return mat


## The material of a set that stands free in a box or sphere; null for other meshes.
static func free_material(mesh: Mesh, albedo: Color, preset: RayMarchPreset) -> ShaderMaterial:
	var s := describe(mesh)
	if s.is_empty() or not s[0] in FREE_HULLS:
		return null
	var half: Vector3 = s[2]
	var size := minf(half.x, minf(half.y, half.z))
	var look := _params(mesh, s[0], half, size, albedo, preset)
	for of_a_wall in ["mapping", "cell_shift", "sectors", "mirror_folds", "mirror_normal", "mapping_bound", "shell_depth"]:
		look.erase(of_a_wall)
	look.solid = s[1]
	look.glow_palette = preset.glow_palette
	if preset.family == RayMarchPreset.Family.PATH:
		if preset.path == null:
			return null
		# The path's longest side is 2, with room for the tube.
		var room := Vector3.ONE * preset.path_radius
		var fits := half / (preset.path.solid_box.size * 0.5 + room)
		size = minf(fits.x, minf(fits.y, fits.z))
		# Out at the back of the tube, which is too thin to tell its own shadow from.
		look.shadow_push = 2.2 * preset.path_radius * size
	if preset.path != null:
		look.path_distance = preset.path.distance
		look.path_place = preset.path.color
		look.path_from = preset.path.box.position
		look.path_size = preset.path.box.size
		look.path_texel = preset.path.texel
		look.path_radius = preset.path_radius
		look.path_most = preset.path.thickest if preset.path.thickest > 0.0 else 1.1 * preset.path.texel
		look.path_near = preset.path.texel + (preset.path_blend if preset.family != RayMarchPreset.Family.PATH else 0.0)
		look.line_phase = preset.line_phase
		look.run_count = preset.run_count
		look.run_length = preset.run_length
		look.run_speed = preset.run_rate / 60.0
	look.cell = Vector3.ONE * size
	if preset.drifts():
		for same: String in ["drift_distance", "drift_near", "drift_seed", "drift_speed", "drift_limit", "drift_axis", "drift_offset", "drift_phase"]:
			look[same] = preset.get(same)
		look.drift_rotation = deg_to_rad(preset.drift_rotation)
	if preset.core_blend > 0.0:
		look.core_center = preset.core_center * size
		look.core_half = preset.core_half * size
		look.core_round = preset.core_round * size
		look.core_blend = preset.core_blend * size
	var with := ""
	if preset.skin != null:
		var skin := preset.skin
		with = "_" + FAMILIES[skin.family]
		look.skin_cell = skin.cell
		look.skin_depth = skin.shell_depth
		look.skin_iterations = float(skin.iterations)
		look.skin_scale = skin.fold_scale
		look.skin_offset = skin.fold_offset
		look.skin_rotation = Basis.from_euler(skin.fold_rotation * (PI / 180.0))
		look.skin_min_radius2 = skin.min_radius * skin.min_radius
	elif preset.path != null and preset.family != RayMarchPreset.Family.PATH:
		with = "_path"
		for same: String in ["path_scale", "path_blend", "path_channel", "path_phase"]:
			look[same] = preset.get(same)
		look.path_push = 2.2 * preset.path_radius * preset.path_scale * size
	elif preset.warp_height > 0.0 or preset.flow_time != 0.0:
		with = "_flow" if preset.flow_time != 0.0 else "_warp"
		var random := RandomNumberGenerator.new()
		random.seed = preset.warp_seed
		if preset.flow_time != 0.0:
			look.flow_time = preset.flow_time
		else:
			look.warp_height = preset.warp_height
		look.warp_waves = preset.warp_waves
		look.warp_phase = Vector3(random.randf(), random.randf(), random.randf()) * TAU
		look.warp_speed = preset.warp_rate * TAU / 60.0
	# The hull's slope says nothing of the set's.
	look.detail_grazing = 0.0
	# With fewer iterations a set is larger, and would shade all of the one that is seen.
	look.shadow_iterations = float(preset.iterations)
	look.shadow_steps = 64
	var path := "%s/free_%s_%s%s.gdshader" % [SHADERS, s[0], FAMILIES[preset.family], with]
	if not ResourceLoader.exists(path):
		push_error("RayMarchSolid: no shader %s: add it to tools/gen_shaders.py" % path)
		return null
	var mat := ShaderMaterial.new()
	mat.shader = load(path)
	look.max_steps = preset.max_steps
	look.relaxation = preset.relaxation
	for key: String in look:
		mat.set_shader_parameter(key, look[key])
	return mat


## The preset's drift, for a solid that reaches `radius` from its y axis. Not for a prefab.
static func _add_drift(look: Dictionary, preset: RayMarchPreset, radius: float) -> void:
	if not preset.drifts():
		return
	look.drift_radius = radius
	# The sun's rays enter the hull elsewhere than the eye's, so they find a slightly different
	# shape: without this, it speckles what the eye sees with its shadow.
	look.shadow_push = minf(0.15, 0.25 * look.shell_depth)
	for same: String in ["drift_distance", "drift_near", "drift_noise", "drift_noise_size", "drift_noise_speed", "drift_seed",
			"drift_speed", "drift_limit", "drift_axis", "drift_offset", "drift_bend", "drift_bend_size", "drift_phase",
			"drift_glow_rate", "drift_glow", "glow_palette", "cell_variety", "cells_whole", "cells_missing"]:
		look[same] = preset.get(same)
	look.drift_rotation = deg_to_rad(preset.drift_rotation)
	look.drift_twist = deg_to_rad(preset.drift_twist)


## The material of one surface of a mesh with a baked field. Its colours come from `source`,
## the surface's own material. The preset's cell and shell_depth are best made smaller for a
## small mesh; the shell is kept to a part of how deep the mesh is.
static func material_for_field(field: RayMarchField, source: Material, preset: RayMarchPreset) -> ShaderMaterial:
	var look := _params(null, "mesh", field.solid_box.size * 0.5, field.inside, Color.WHITE, preset)
	for made_in_the_shader in ["color_surface", "color_trap_a", "color_trap_b", "color_deep"]:
		look.erase(made_in_the_shader)
	look.trap_a_hsv = preset.trap_a_hsv
	look.trap_b_hsv = preset.trap_b_hsv
	look.deep_hsv = preset.deep_hsv
	look.tint = preset.tint
	look.base_color = preset.base_color
	if source is BaseMaterial3D:
		if source.albedo_texture != null:
			look.surface_texture = source.albedo_texture
		look.surface_tint = source.albedo_color
		if preset.metallic == 0.0:
			look.metallic = source.metallic
			look.roughness = source.roughness
	look.field_distance = field.distance
	look.field_color = field.color
	look.field_from = field.box.position
	look.field_size = field.box.size
	look.field_texel = field.texel
	look.field_middle = field.solid_box.get_center()
	look.hull_margin = field.texel
	_add_drift(look, preset, Vector2(field.solid_box.size.x, field.solid_box.size.z).length() * 0.5)
	var mat := _material("mesh", look, preset)
	# Between its texels the field can change a little faster than a distance does.
	mat.set_shader_parameter("relaxation", minf(preset.relaxation, 0.9))
	return mat


static func _material(kind: String, look: Dictionary, preset: RayMarchPreset) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	var with := "_drift" if look.has("drift_distance") else "_mapped" if look.has("mapping") else ""
	mat.shader = load("%s/%s_%s%s.gdshader" % [SHADERS, kind, FAMILIES[preset.family], with])
	for key: String in look:
		mat.set_shader_parameter(key, look[key])
	mat.set_shader_parameter("carve_fractal", preset.carve_fractal)
	mat.set_shader_parameter("max_steps", preset.max_steps)
	mat.set_shader_parameter("relaxation", preset.relaxation)
	return mat


## The shader parameters of the preset fitted to the mesh: its cells, folds and colours. A
## prefab's shader has them once for each group.
static func params_for(mesh: Mesh, albedo: Color, preset: RayMarchPreset) -> Dictionary:
	var s := describe(mesh)
	var half: Vector3 = s[2]
	return _params(mesh, s[0], half, minf(half.x, minf(half.y, half.z)), albedo, preset)


## `depth` is how far the solid's deepest point is from its surface.
static func _params(mesh: Mesh, kind: String, half: Vector3, depth: float, albedo: Color, preset: RayMarchPreset) -> Dictionary:
	var params := _fit(mesh, kind, half, preset)
	albedo = albedo.lerp(Color(preset.base_color, albedo.a), preset.base_color.a)
	params.shell_depth = minf(preset.shell_depth, depth * MAX_SHELL)
	params.iterations = float(preset.iterations)
	params.fold_scale = preset.fold_scale
	params.fold_offset = preset.fold_offset
	params.fold_rotation = Basis.from_euler(preset.fold_rotation * (PI / 180.0))
	params.fold_min_radius2 = preset.min_radius * preset.min_radius
	if preset.family >= RayMarchPreset.Family.BULB:
		params.set_zoom = preset.set_zoom
	_add_uneven(params, preset)
	params.color_surface = albedo
	params.color_trap_a = _shifted(albedo, preset.trap_a_hsv, preset.tint)
	params.color_trap_b = _shifted(albedo, preset.trap_b_hsv, preset.tint)
	params.color_deep = _shifted(albedo, preset.deep_hsv, preset.tint)
	params.trap_strength = preset.trap_strength
	params.metallic = preset.metallic
	params.roughness = preset.roughness
	params.color_mode = preset.color_mode
	if preset.color_mode != RayMarchPreset.ColorMode.TRAPS:
		params.palette_mid = preset.palette_mid
		params.palette_swing = preset.palette_swing
		params.palette_rate = preset.palette_rate
		params.palette_phase = preset.palette_phase
	if preset.crease_energy > 0.0:
		params.crease_color = preset.crease_color
		params.crease_energy = preset.crease_energy
	if preset.spin_speed != 0.0:
		params.spin_speed = deg_to_rad(preset.spin_speed)
		params.spin_axis = preset.spin_axis
	if preset.breathe_rate != 0.0:
		params.breathe_speed = preset.breathe_rate * TAU / 60.0
		params.breathe_amount = preset.breathe_amount
	return params


## What only the sets without symmetry have.
static func _add_uneven(params: Dictionary, preset: RayMarchPreset) -> void:
	match preset.family:
		RayMarchPreset.Family.SEAHORSE:
			params.stack_path = Vector4(preset.stack_path.x, preset.stack_path.y, preset.stack_bend.x, preset.stack_bend.y)
			params.stack_height = preset.stack_height
			params.stack_round = preset.stack_round
			params.stack_foot = preset.stack_foot
			params.stack_tip = preset.stack_tip
		RayMarchPreset.Family.UNEVEN:
			var random := RandomNumberGenerator.new()
			random.seed = preset.level_seed
			var kinds: PackedInt32Array = []
			var turns: Array[Basis] = []
			var shifts: PackedVector3Array = []
			for i in MAX_LEVELS:
				kinds.append(preset.level_kinds[i % preset.level_kinds.size()] if preset.level_kinds else 0)
				var axis := Vector3(random.randfn(), random.randfn(), random.randfn())
				turns.append(Basis((axis + Vector3(0, 1e-3, 0)).normalized(), random.randf_range(0.4, 1.0) * PI * preset.level_variety))
				shifts.append(Vector3(random.randf_range(-1, 1), random.randf_range(-1, 1), random.randf_range(-1, 1)) * 0.6 * preset.level_variety)
			params.level_kind = kinds
			params.level_turn = turns
			params.level_shift = shifts
			params.level_power = preset.level_power
		RayMarchPreset.Family.SPIRAL:
			params.spiral_stem = preset.spiral_stem
			params.spiral_variety = preset.level_variety
			params.spiral_whole = preset.spiral_whole
			params.spiral_seed = fposmod(preset.level_seed * 0.137, 1.0)
		RayMarchPreset.Family.CHAIN:
			params.chain_ball = Vector4(preset.chain_center.x, preset.chain_center.y, preset.chain_center.z, preset.chain_radius)


## The mapping's shader parameters: the cells sized so that a whole number fits between its
## mirrors, and shifted so that the solid's surface lies on a cell's face.
static func _fit(mesh: Mesh, kind: String, half: Vector3, preset: RayMarchPreset) -> Dictionary:
	var target := minf(preset.cell, minf(half.x, minf(half.y, half.z)))
	var mapping := preset.mapping
	if mapping == RayMarchPreset.Mapping.SURFACE and (kind in ["torus", "prism", "mesh"]
			or kind == "cone" and not is_equal_approx(mesh.top_radius, mesh.bottom_radius)):
		mapping = RayMarchPreset.Mapping.GRID
	var reach := maxf(half.x, half.z)
	var angle := PI / preset.sectors
	# Half a wedge's width at the surface: a box's face is flat, the others are round.
	var wedge := reach * (tan(angle) if kind == "box" and preset.sectors > 2 else sin(angle))
	var fit := {}
	if mapping != RayMarchPreset.Mapping.GRID:
		# Only the _mapped shaders have it.
		fit.mapping = mapping
	match mapping:
		RayMarchPreset.Mapping.WEDGES:
			var c := _whole(wedge, target)
			var up := _whole(half.y, c)
			fit.cell = Vector3(c, up, c)
			fit.cell_shift = Vector3(_on_face(reach, c), _on_face(half.y, up), 0.0)
			fit.sectors = float(preset.sectors)
		RayMarchPreset.Mapping.POLYHEDRAL:
			reach = maxf(reach, half.y)
			var c := _whole(reach * _mirror_width(preset.mirrors), target)
			fit.cell = Vector3.ONE * c
			fit.cell_shift = Vector3(0.0, 0.0, _on_face(reach, c))
			_add_mirrors(fit, preset.mirrors)
		RayMarchPreset.Mapping.SURFACE:
			fit.cell = Vector3.ONE * target
			# A box's coordinates all count from its faces.
			fit.cell_shift = Vector3.ONE
			match kind:
				"sphere":
					var width := _mirror_width(preset.mirrors)
					fit.cell = Vector3.ONE * _whole(reach * width, target)
					fit.cell_shift = Vector3(0.0, 0.0, 1.0)
					fit.mapping_bound = 1.0 / sqrt(1.0 + width)
					_add_mirrors(fit, preset.mirrors)
				"cone":
					fit.cell = Vector3.ONE * _whole(wedge, target)
					fit.cell_shift = Vector3(0.0, 1.0, 1.0)
					fit.mapping_bound = 1.0 / sqrt(1.0 + sin(angle))
					fit.sectors = float(preset.sectors)
				"capsule":
					var c := _whole(wedge, target)
					fit.cell = Vector3(c, _whole(half.y, c), c)
					fit.cell_shift = Vector3(0.0, _on_face(half.y, fit.cell.y), 1.0)
					# At the round ends the height and the distance are the same direction.
					fit.mapping_bound = sqrt(0.5)
					fit.sectors = float(preset.sectors)
		_:
			var c := Vector3(_whole(half.x, target), _whole(half.y, target), _whole(half.z, target))
			fit.cell = c
			fit.cell_shift = Vector3(_on_face(half.x, c.x), _on_face(half.y, c.y), _on_face(half.z, c.z))
	return fit


## The size nearest `target` that goes into `length` a whole number of times.
static func _whole(length: float, target: float) -> float:
	return length / maxi(1, roundi(length / target))


## The shift of the cells that puts one's face at `at`. For a whole number of cells it is 0
## (the solid's centre is a cell's centre) or 1 (it is the face between two).
static func _on_face(at: float, c: float) -> float:
	var shift := fposmod(1.0 - at / c, 2.0)
	return 0.0 if is_zero_approx(shift) or is_equal_approx(shift, 2.0) else shift


## The third mirror of a polyhedron's; the first two are x = 0 and y = 0.
static func _mirror_normal(mirrors: int) -> Vector3:
	var c := cos(PI / mirrors)
	return Vector3(-0.5, -c, sqrt(0.75 - c * c))


static func _add_mirrors(fit: Dictionary, mirrors: int) -> void:
	fit.mirror_folds = mirrors
	fit.mirror_normal = _mirror_normal(mirrors)


## How far from the axis, on the unit sphere, the piece between the three mirrors reaches.
static func _mirror_width(mirrors: int) -> float:
	var n := _mirror_normal(mirrors)
	return maxf(n.z / Vector2(n.z, 0.5).length(), n.z / Vector2(n.z, -n.y).length())


static func _shifted(c: Color, hsv: Vector3, tint: float) -> Color:
	return Color.from_hsv(fposmod(c.h + hsv.x, 1.0), clampf((c.s + tint) * hsv.y, 0.0, 1.0), clampf(c.v * hsv.z, 0.0, 1.0))
