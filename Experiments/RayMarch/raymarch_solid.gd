@tool
class_name RayMarchSolid
extends RefCounted
## Makes the ray marching material of a primitive mesh: picks the shader of its solid and
## of the preset's fold family, and fits the preset to the mesh's size.

const SHADERS := "res://Experiments/RayMarch/shaders"
const FAMILIES: PackedStringArray = ["menger", "kaleido", "boxsphere"]
const SOLIDS: PackedStringArray = ["box", "sphere", "cone", "torus", "capsule", "prism"]
## The shell goes at most this far into a solid, as a part of its smallest half-size, so
## that thin solids keep a core.
const MAX_SHELL := 0.6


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
	var s := describe(mesh)
	if s.is_empty():
		return null
	var half: Vector3 = s[2]
	var least := minf(half.x, minf(half.y, half.z))
	var fit := _fit(mesh, s[0], half, preset)
	albedo = albedo.lerp(Color(preset.base_color, albedo.a), preset.base_color.a)
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/%s_%s%s.gdshader" % [SHADERS, s[0], FAMILIES[preset.family], "_mapped" if fit.has("mapping") else ""])
	mat.set_shader_parameter("solid", s[1])
	for key: String in fit:
		mat.set_shader_parameter(key, fit[key])
	mat.set_shader_parameter("shell_depth", minf(preset.shell_depth, least * MAX_SHELL))
	mat.set_shader_parameter("carve_fractal", preset.carve_fractal)
	mat.set_shader_parameter("iterations", float(preset.iterations))
	mat.set_shader_parameter("max_steps", preset.max_steps)
	mat.set_shader_parameter("relaxation", preset.relaxation)
	mat.set_shader_parameter("fold_scale", preset.fold_scale)
	mat.set_shader_parameter("fold_offset", preset.fold_offset)
	mat.set_shader_parameter("fold_rotation", Basis.from_euler(preset.fold_rotation * (PI / 180.0)))
	mat.set_shader_parameter("fold_min_radius2", preset.min_radius * preset.min_radius)
	mat.set_shader_parameter("color_surface", albedo)
	mat.set_shader_parameter("color_trap_a", _shifted(albedo, preset.trap_a_hsv, preset.tint))
	mat.set_shader_parameter("color_trap_b", _shifted(albedo, preset.trap_b_hsv, preset.tint))
	mat.set_shader_parameter("color_deep", _shifted(albedo, preset.deep_hsv, preset.tint))
	mat.set_shader_parameter("trap_strength", preset.trap_strength)
	mat.set_shader_parameter("metallic", preset.metallic)
	mat.set_shader_parameter("roughness", preset.roughness)
	mat.set_shader_parameter("color_mode", preset.color_mode)
	if preset.color_mode != RayMarchPreset.ColorMode.TRAPS:
		mat.set_shader_parameter("palette_mid", preset.palette_mid)
		mat.set_shader_parameter("palette_swing", preset.palette_swing)
		mat.set_shader_parameter("palette_rate", preset.palette_rate)
		mat.set_shader_parameter("palette_phase", preset.palette_phase)
	if preset.crease_energy > 0.0:
		mat.set_shader_parameter("crease_color", preset.crease_color)
		mat.set_shader_parameter("crease_energy", preset.crease_energy)
	if preset.spin_speed != 0.0:
		mat.set_shader_parameter("spin_speed", deg_to_rad(preset.spin_speed))
		mat.set_shader_parameter("spin_axis", preset.spin_axis)
	if preset.breathe_rate != 0.0:
		mat.set_shader_parameter("breathe_speed", preset.breathe_rate * TAU / 60.0)
		mat.set_shader_parameter("breathe_amount", preset.breathe_amount)
	return mat


## The mapping's shader parameters: the cells sized so that a whole number fits between its
## mirrors, and shifted so that the solid's surface lies on a cell's face.
static func _fit(mesh: Mesh, kind: String, half: Vector3, preset: RayMarchPreset) -> Dictionary:
	var target := minf(preset.cell, minf(half.x, minf(half.y, half.z)))
	var mapping := preset.mapping
	if mapping == RayMarchPreset.Mapping.SURFACE and (kind in ["torus", "prism"]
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
