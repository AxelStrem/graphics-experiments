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
	var target := minf(preset.cell, least)
	# A whole number of cells along each axis. With an odd number the solid's centre is a
	# cell's centre, with an even one it is the face between two.
	var cell := Vector3.ZERO
	var shift := Vector3.ZERO
	for a in 3:
		var n := maxi(1, roundi(half[a] / target))
		cell[a] = half[a] / n
		shift[a] = 0.0 if n % 2 == 1 else 1.0
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/%s_%s.gdshader" % [SHADERS, s[0], FAMILIES[preset.family]])
	mat.set_shader_parameter("solid", s[1])
	mat.set_shader_parameter("cell", cell)
	mat.set_shader_parameter("cell_shift", shift)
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
	return mat


static func _shifted(c: Color, hsv: Vector3, tint: float) -> Color:
	return Color.from_hsv(fposmod(c.h + hsv.x, 1.0), clampf((c.s + tint) * hsv.y, 0.0, 1.0), clampf(c.v * hsv.z, 0.0, 1.0))
