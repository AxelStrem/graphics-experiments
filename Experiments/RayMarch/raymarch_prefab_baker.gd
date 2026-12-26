@tool
class_name RayMarchPrefabBaker
extends RefCounted
## Makes what a RayMarchPrefab needs to be drawn: its shader's code, the material's
## parameters, and the mesh that is its hull.
##
## The shader is written for the prefab, with every solid a line of its own, because a loop
## over a list of them in uniforms took 1.6 times as long (2.4 times without a fractal).
## Sizes, places and coefficients are uniforms, which cost no more than fixed numbers, so
## only another list of solids, preset family or kind of mirrors needs new code.

const DIR := "res://Experiments/RayMarch"
const LEVEL := ["x", "y", "z", "w"]
## How far a solid may reach out of the hull: a round one always does, between its facets.
const OUTSIDE := 0.03

# --- The shader ---


static func shader_code(prefab: RayMarchPrefab, title: String) -> String:
	var uniforms := PackedStringArray(["uniform float hull_margin = 0.01;"])
	var functions := PackedStringArray()
	var vertex := PackedStringArray()
	var join := PackedStringArray()
	var exits := PackedStringArray()
	var all := range(prefab.groups.size())
	if prefab.blend > 0.0:
		uniforms.append("uniform float blend = 0.5;")
	for j in prefab.cutters.size():
		var id := "cut%d" % j
		_solid_code(id, prefab.cutters[j], uniforms)
		join.append("float c%d = %s;" % [j, _call(id, prefab.cutters[j])])
	for i in prefab.groups.size():
		_group_code(i, prefab.groups[i], uniforms, functions, vertex, exits)
		join.append("float s%d = g%d_solid(p);" % [i, i])
		for j in prefab.cutters.size():
			join.append("s%d = %s;" % [i, _smooth("max", "s%d" % i, "-c%d" % j, "cut%d" % j, prefab.cutters[j].smoothness)])
	var nearest := "s0"
	for i in range(1, all.size()):
		nearest = "smooth_min(%s, s%d, blend)" % [nearest, i] if prefab.blend > 0.0 else "min(%s, s%d)" % [nearest, i]
	join.append("ds = %s;" % nearest)
	# On the way through the hull's margin the uncarved distance is a bound too, and cheap.
	join.append("if (ds > near) {\n\t\treturn ds;\n\t}")
	join.append("float d = 1e9;")
	join.append("float best = 1e9;")
	join.append("vec4 t;")
	for i in all:
		# A carved group is never nearer than its solid, so its folds can often be left out.
		join.append("if (s%d < d%s) {" % [i, " + blend" if prefab.blend > 0.0 else ""])
		join.append("\tfloat e = g%d_carved(p, s%d, levels.%s, t);" % [i, i, LEVEL[i]])
		join.append("\tif (e < best) {")
		join.append("\t\tbest = e; group = %d; group_ds = s%d; trap = t;" % [i, i])
		join.append("\t}")
		join.append("\td = %s;" % ("smooth_min(d, e, blend)" if prefab.blend > 0.0 and i > 0 else "min(d, e)"))
		join.append("}")
	join.append("return d;")

	var per_group := func(form: String) -> PackedStringArray:
		var out := PackedStringArray()
		for i in RayMarchPrefab.MAX_GROUPS:
			out.append(form.replace("%", "g%d" % i) if i < all.size() else "0.0")
		return out
	var folded := func(form: String, f: String) -> String:
		var out := form.replace("%", "g0")
		for i in range(1, all.size()):
			out = "%s(%s, %s)" % [f, out, form.replace("%", "g%d" % i)]
		return out
	var code := "// %s, written by tools/gen_prefabs.gd from its RayMarchPrefab.\n" % title
	code += "shader_type spatial;\nrender_mode depth_prepass_disabled, depth_behind;\n\n#define PREFAB\n"
	for file in ["sdf_solids", "sdf_mappings", "sdf_folds", "raymarch_look"]:
		code += "#include \"%s/%s.gdshaderinc\"\n" % [DIR, file]
	code += "\n// Each group's levels.\n#define LEVELS vec4\n#define PREFAB_VERTEX %s\n\n" % (" ".join(vertex) if vertex.size() else ";")
	code += "\n".join(uniforms) + "\n\n" + "\n".join(functions)
	code += "// The carved groups put together, and which of them is nearest. Farther than `near` from\n// the solids it is their uncarved distance.\n"
	code += "float joined(vec3 p, LEVELS levels, float near, out float ds, out int group, out float group_ds, out vec4 trap) {\n"
	code += "\tgroup = 0;\n\tgroup_ds = 0.0;\n\ttrap = vec4(1.0);\n\t" + "\n\t".join(join) + "\n}\n\n"
	code += "float carved_distance(vec3 p, LEVELS levels, float eps, out float ds, out vec4 trap) {\n\tint group;\n\tfloat group_ds;\n"
	code += "\treturn joined(p, levels, max(4.0 * eps, 0.02), ds, group, group_ds, trap);\n}\n\n"
	code += "float carved(vec3 p, LEVELS levels) {\n\tfloat ds;\n\tint group;\n\tfloat group_ds;\n\tvec4 trap;\n"
	code += "\treturn joined(p, levels, 1e9, ds, group, group_ds, trap);\n}\n\n"
	code += "float least_cell() {\n\treturn %s;\n}\n\n" % folded.call("%_least_cell()", "min")
	code += "float whole_shell() {\n\treturn %s;\n}\n\n" % folded.call("%_shell_depth", "max")
	code += "LEVELS levels_for(float footprint) {\n\treturn vec4(%s);\n}\n\n" % ", ".join(per_group.call("levels_shown(footprint, 2.0 * %_least_cell(), %_fold_scale, %_iterations)"))
	code += "LEVELS levels_at_most(float most) {\n\treturn min(vec4(%s), vec4(most));\n}\n\n" % ", ".join(per_group.call("%_iterations"))
	code += "float cell_exit(vec3 p, vec3 rd) {\n\tfloat far = 1e9;\n%s\treturn far;\n}\n\n" % "".join(exits)
	code += "Look look_at(vec3 p, LEVELS levels, inout float ds, inout vec4 trap) {\n\tint group;\n\tfloat whole;\n"
	code += "\tjoined(p, levels, 1e9, whole, group, ds, trap);\n"
	for i in range(all.size() - 1, 0, -1):
		code += "\tif (group == %d) {\n\t\treturn g%d_look(levels.%s);\n\t}\n" % [i, i, LEVEL[i]]
	code += "\treturn g0_look(levels.x);\n}\n\n#include \"%s/raymarch_body.gdshaderinc\"\n" % DIR
	return code


static func _group_code(i: int, group: RayMarchGroup, uniforms: PackedStringArray, functions: PackedStringArray, vertex: PackedStringArray, exits: PackedStringArray) -> void:
	var g := "g%d" % i
	var preset := _preset_of(group)
	for j in group.solids.size():
		_solid_code("%s_s%d" % [g, j], group.solids[j], uniforms)
	for u in ["float shell_depth", "float iterations", "vec3 cell", "vec3 cell_shift", "float fold_scale", "vec3 fold_offset",
			"mat3 fold_rotation", "vec3 color_surface : source_color", "vec3 color_deep : source_color",
			"vec3 color_trap_a : source_color", "vec3 color_trap_b : source_color", "float trap_strength", "int color_mode",
			"vec3 palette_mid", "vec3 palette_swing", "vec3 palette_rate", "vec3 palette_phase",
			"vec3 crease_color : source_color", "float crease_energy", "float metallic", "float roughness"]:
		uniforms.append("uniform %s;" % u.replace(" ", " %s_" % g).replace(" %s_: %s_" % [g, g], " : "))
	var rotation := g + "_fold_rotation"
	var offset := g + "_fold_offset"
	# The names hold "speed" for Tools/capture, which stops what moves by that.
	if preset.spin_speed != 0.0:
		uniforms.append("uniform float %s_spin_speed;\nuniform vec3 %s_spin_axis;\nvarying flat mat3 %s_now_rotation;" % [g, g, g])
		vertex.append("%s_now_rotation = turn(%s_spin_axis, TIME * %s_spin_speed) * %s;" % [g, g, g, rotation])
		rotation = g + "_now_rotation"
	if preset.breathe_rate != 0.0:
		uniforms.append("uniform float %s_breathe_speed;\nuniform vec3 %s_breathe_amount;\nvarying flat vec3 %s_now_offset;" % [g, g, g])
		vertex.append("%s_now_offset = %s + %s_breathe_amount * sin(TIME * %s_breathe_speed);" % [g, offset, g, g])
		offset = g + "_now_offset"

	var body := PackedStringArray(["float d = %s;" % _call(g + "_s0", group.solids[0])])
	for j in range(1, group.solids.size()):
		var s := group.solids[j]
		var id := "%s_s%d" % [g, j]
		var e := _call(id, s)
		if s.operation == RayMarchCsgSolid.Operation.UNION:
			body.append("d = %s;" % _smooth("min", "d", e, id, s.smoothness))
		else:
			body.append("d = %s;" % _smooth("max", "d", ("-" if s.operation == RayMarchCsgSolid.Operation.SUBTRACTION else "") + e, id, s.smoothness))
	functions.append("float %s_solid(vec3 p) {\n\t%s\n\treturn d;\n}\n" % [g, "\n\t".join(body)])
	functions.append("float %s_least_cell() {\n\treturn min(%s_cell.x, min(%s_cell.y, %s_cell.z));\n}\n" % [g, g, g, g])

	var mapped := "q"
	var into := "mirrored_cells"
	match preset.mapping:
		RayMarchPreset.Mapping.REPEAT:
			into = "repeated_cells"
			exits.append("\tfar = min(far, repeated_cell_exit(%s_in_cell(p), %s, %s_cell));\n" % [g, _turned(g + "_s0", group.solids[0], "rd"), g])
		RayMarchPreset.Mapping.WEDGES:
			uniforms.append("uniform float %s_sectors;" % g)
			mapped = "fold_wedges(q, %s_sectors)" % g
		RayMarchPreset.Mapping.POLYHEDRAL:
			uniforms.append("uniform int %s_mirror_folds;\nuniform vec3 %s_mirror_normal;" % [g, g])
			mapped = "fold_polyhedral(q, %s_mirror_folds, %s_mirror_normal)" % [g, g]
	functions.append("vec3 %s_in_cell(vec3 p) {\n\tvec3 q = %s;\n\treturn %s(%s / %s_cell + %s_cell_shift);\n}\n" % [g, _local(g + "_s0", group.solids[0]), into, mapped, g, g])

	var family: String = RayMarchSolid.FAMILIES[preset.family]
	var extra := ""
	if preset.family == RayMarchPreset.Family.BOXSPHERE:
		uniforms.append("uniform float %s_fold_min_radius2;" % g)
		extra = ", %s_fold_min_radius2" % g
	functions.append(("float %s_carved(vec3 p, float ds, float levels, out vec4 trap) {\n"
			+ "\tfloat df = %sfold_%s(%s_in_cell(p), levels, %s_fold_scale, %s, %s%s, trap) * %s_least_cell();\n"
			+ "\treturn max(ds, min(df, ds + %s_shell_depth));\n}\n") % [g, "-" if preset.carve_fractal else "", family, g, g, offset, rotation, extra, g, g])
	functions.append(("Look %s_look(float levels) {\n\treturn Look(%s,\n\t\t\t%s_least_cell(), levels);\n}\n") % [g, ", ".join(["color_surface",
			"color_deep", "color_trap_a", "color_trap_b", "trap_strength", "color_mode", "palette_mid", "palette_swing", "palette_rate",
			"palette_phase", "crease_color", "crease_energy", "metallic", "roughness", "shell_depth"].map(func(n: String) -> String: return g + "_" + n)), g])


static func _solid_code(id: String, s: RayMarchCsgSolid, uniforms: PackedStringArray) -> void:
	uniforms.append("uniform vec4 %s_size;\nuniform vec3 %s_at;" % [id, id])
	if s.rotation_degrees != Vector3.ZERO:
		uniforms.append("uniform mat3 %s_turn;" % id)
	if s.has_copies():
		uniforms.append("uniform vec3 %s_copies;\nuniform vec3 %s_spacing;" % [id, id])
	if s.smoothness > 0.0:
		uniforms.append("uniform float %s_round;" % id)


static func _call(id: String, s: RayMarchCsgSolid) -> String:
	return "sd_%s(%s, %s_size)" % [RayMarchSolid.describe(s.mesh)[0], _local(id, s), id]


## The point p in a solid's own space, and in its nearest copy.
static func _local(id: String, s: RayMarchCsgSolid) -> String:
	var q := "p - %s_at" % id
	if s.has_copies():
		q = "nearest_copy(%s, %s_copies, %s_spacing)" % [q, id, id]
	return "%s_turn * (%s)" % [id, q] if s.rotation_degrees != Vector3.ZERO else q


static func _turned(id: String, s: RayMarchCsgSolid, direction: String) -> String:
	return "%s_turn * %s" % [id, direction] if s.rotation_degrees != Vector3.ZERO else direction


static func _smooth(f: String, a: String, b: String, id: String, smoothness: float) -> String:
	return "smooth_%s(%s, %s, %s_round)" % [f, a, b, id] if smoothness > 0.0 else "%s(%s, %s)" % [f, a, b]


## The group's preset. MAPPING_SURFACE has code for single solids only: a group gets GRID.
static func _preset_of(group: RayMarchGroup) -> RayMarchPreset:
	if group.preset.family >= RayMarchPreset.Family.BULB:
		push_error("RayMarchPrefabBaker: a prefab takes the three families of folds only, not %s" % group.preset.resource_path)
		return RayMarchPreset.new()
	if group.preset.mapping != RayMarchPreset.Mapping.SURFACE:
		return group.preset
	var p := group.preset.duplicate() as RayMarchPreset
	p.mapping = RayMarchPreset.Mapping.GRID
	return p


# --- The material ---


static func set_params(mat: ShaderMaterial, prefab: RayMarchPrefab, hull_margin: float) -> void:
	mat.set_shader_parameter("hull_margin", hull_margin)
	if prefab.blend > 0.0:
		mat.set_shader_parameter("blend", prefab.blend)
	var steps := 0
	var relaxation := 1.0
	for j in prefab.cutters.size():
		_set_solid(mat, "cut%d" % j, prefab.cutters[j])
	for i in prefab.groups.size():
		var group := prefab.groups[i]
		var preset := _preset_of(group)
		for j in group.solids.size():
			_set_solid(mat, "g%d_s%d" % [i, j], group.solids[j])
		var params := RayMarchSolid.params_for(group.solids[0].mesh, group.albedo, preset)
		if group.shell_depth > 0.0:
			params.shell_depth = group.shell_depth
		params.erase("mapping")
		for key: String in params:
			mat.set_shader_parameter("g%d_%s" % [i, key], params[key])
		steps = maxi(steps, preset.max_steps)
		# One for all: a step may end in any of the groups.
		relaxation = minf(relaxation, preset.relaxation)
	mat.set_shader_parameter("max_steps", steps)
	mat.set_shader_parameter("relaxation", relaxation)


static func _set_solid(mat: ShaderMaterial, id: String, s: RayMarchCsgSolid) -> void:
	mat.set_shader_parameter(id + "_size", RayMarchSolid.describe(s.mesh)[1])
	mat.set_shader_parameter(id + "_at", s.position)
	if s.rotation_degrees != Vector3.ZERO:
		mat.set_shader_parameter(id + "_turn", s.basis().inverse())
	if s.has_copies():
		mat.set_shader_parameter(id + "_copies", Vector3(s.copies))
		mat.set_shader_parameter(id + "_spacing", s.safe_spacing())
	if s.smoothness > 0.0:
		mat.set_shader_parameter(id + "_round", s.smoothness)


# --- The hull ---


## The hull and the collider, [ArrayMesh, ConcavePolygonShape3D], joined by Godot's own CSG
## nodes. Takes frames: the nodes join their meshes only in the tree.
static func bake(prefab: RayMarchPrefab, tree: SceneTree) -> Array:
	var hull := _csg(prefab, true)
	# The collider leaves the bulges out: a floor grown by them stops the walker at its edge.
	var collider := _csg(prefab, false)
	tree.root.add_child(hull)
	tree.root.add_child(collider)
	await tree.process_frame
	await tree.process_frame
	var out := [hull.bake_static_mesh(), collider.bake_collision_shape()]
	hull.free()
	collider.free()
	return out


## The prefab as CSG nodes. Smooth unions bulge out of the solids they join, so with `grow`
## those are made larger, and what is cut from them smaller, by as much.
static func _csg(prefab: RayMarchPrefab, grow: bool) -> CSGCombiner3D:
	var root := CSGCombiner3D.new()
	for group in prefab.groups:
		var node := CSGCombiner3D.new()
		root.add_child(node)
		for j in group.solids.size():
			var s := group.solids[j]
			# From the smooth unions this solid is in, its own and those after it.
			var bulge := prefab.blend * 0.25
			for m in range(maxi(j, 1), group.solids.size()):
				if group.solids[m].operation == RayMarchCsgSolid.Operation.UNION:
					bulge += group.solids[m].smoothness * 0.25
			var op := s.operation if j > 0 else RayMarchCsgSolid.Operation.UNION
			_add_to_hull(node, s, op, bulge if grow else 0.0)
		for cutter in prefab.cutters:
			_add_to_hull(node, cutter, RayMarchCsgSolid.Operation.SUBTRACTION, prefab.blend * 0.25 if grow else 0.0)
	return root


static func _add_to_hull(node: CSGCombiner3D, s: RayMarchCsgSolid, op: RayMarchCsgSolid.Operation, bulge: float) -> void:
	var mesh := _grown(s.mesh, -bulge if op == RayMarchCsgSolid.Operation.SUBTRACTION else bulge)
	if mesh == null:
		return
	# The copies are one solid, whatever is done with it.
	var copies := CSGCombiner3D.new()
	copies.operation = [CSGShape3D.OPERATION_UNION, CSGShape3D.OPERATION_SUBTRACTION, CSGShape3D.OPERATION_INTERSECTION][op]
	node.add_child(copies)
	for place in s.places():
		var one := CSGMesh3D.new()
		one.mesh = mesh
		one.transform = place
		copies.add_child(one)


## The mesh with every face moved out by `by`; null if nothing is left of it.
static func _grown(mesh: PrimitiveMesh, by: float) -> PrimitiveMesh:
	if is_zero_approx(by):
		return mesh
	var m := mesh.duplicate() as PrimitiveMesh
	if m is BoxMesh:
		m.size += Vector3.ONE * 2.0 * by
		return m if m.size[m.size.min_axis_index()] > 0.0 else null
	if m is SphereMesh:
		m.radius += by
		m.height += 2.0 * by
		return m if m.radius > 0.0 else null
	if m is CapsuleMesh:
		if m.radius + by <= 0.0:
			return null
		m.height += 2.0 * by
		m.radius += by
		return m
	if m is TorusMesh:
		var tube := absf(m.outer_radius - m.inner_radius) * 0.5
		if tube + by <= 0.0:
			return null
		m.outer_radius += by
		m.inner_radius -= by
		return m
	if m is CylinderMesh:
		# The wall's own normal, for a cone; it meets the caps, moved too, farther out.
		var out := Vector2(m.height, m.bottom_radius - m.top_radius).normalized()
		m.bottom_radius += (by + out.y * by) / out.x
		m.top_radius += (by - out.y * by) / out.x
		m.height += 2.0 * by
		return m if minf(m.height, maxf(m.bottom_radius, m.top_radius)) > 0.0 and minf(m.bottom_radius, m.top_radius) >= 0.0 else null
	push_error("RayMarchPrefabBaker: a prism cannot take part in a smooth union")
	return mesh


## How far the hull lies outside the uncarved solids at most, and how far they reach out of
## it: [margin, outside]. Measured, at points all over the mesh: it comes from the bulges
## above, from the corners of the meshes grown for them, and from the facets of round cuts.
static func measure_hull(prefab: RayMarchPrefab, hull: Mesh) -> Vector2:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var most := 0.0
	var least := 0.0
	var faces := hull.get_faces()
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var ab := faces[i + 1] - a
		var ac := faces[i + 2] - a
		var points: Array[Vector3] = [a, a + ab * 0.5, a + ac * 0.5, a + (ab + ac) * 0.5, a + (ab + ac) / 3.0]
		for k in mini(200, int(ab.cross(ac).length() * 5.0)):
			var u := rng.randf()
			var v := rng.randf()
			points.append(a + (ab * u + ac * v if u + v < 1.0 else ab * (1.0 - u) + ac * (1.0 - v)))
		for p in points:
			var d := distance(prefab, p)
			most = maxf(most, d)
			least = minf(least, d)
	return Vector2(most, -least)


# --- The same distance as the shader's, uncarved ---


static func distance(prefab: RayMarchPrefab, p: Vector3) -> float:
	var whole := INF
	for group in prefab.groups:
		var d := _solid_at(group.solids[0], p)
		for j in range(1, group.solids.size()):
			var s := group.solids[j]
			var e := _solid_at(s, p)
			match s.operation:
				RayMarchCsgSolid.Operation.UNION:
					d = _smooth_min(d, e, s.smoothness)
				RayMarchCsgSolid.Operation.SUBTRACTION:
					d = -_smooth_min(-d, e, s.smoothness)
				RayMarchCsgSolid.Operation.INTERSECTION:
					d = -_smooth_min(-d, -e, s.smoothness)
		for cutter in prefab.cutters:
			d = -_smooth_min(-d, _solid_at(cutter, p), cutter.smoothness)
		whole = _smooth_min(whole, d, prefab.blend) if whole != INF else d
	return whole


static func _smooth_min(a: float, b: float, k: float) -> float:
	if k <= 0.0:
		return minf(a, b)
	var h := maxf(k - absf(a - b), 0.0) / k
	return minf(a, b) - h * h * k * 0.25


static func _solid_at(s: RayMarchCsgSolid, p: Vector3) -> float:
	var q := p - s.position
	if s.has_copies():
		var count := Vector3(s.copies)
		var last := (count - Vector3.ONE) * 0.5
		q -= s.safe_spacing() * ((q / s.safe_spacing() + last).round().clamp(Vector3.ZERO, count - Vector3.ONE) - last)
	q = s.basis().inverse() * q
	var described := RayMarchSolid.describe(s.mesh)
	var size: Vector4 = described[1]
	match described[0]:
		"box":
			return _box_at(Vector3(q.x, q.y, q.z), Vector3(size.x, size.y, size.z))
		"sphere":
			return q.length() - size.x
		"cone":
			var c := Vector2(Vector2(q.x, q.z).length(), q.y)
			var k1 := Vector2(size.z, size.x)
			var k2 := Vector2(size.z - size.y, 2.0 * size.x)
			var ca := Vector2(c.x - minf(c.x, size.y if c.y < 0.0 else size.z), absf(c.y) - size.x)
			var cb := c - k1 + k2 * clampf((k1 - c).dot(k2) / k2.dot(k2), 0.0, 1.0)
			return (-1.0 if cb.x < 0.0 and ca.y < 0.0 else 1.0) * sqrt(minf(ca.dot(ca), cb.dot(cb)))
		"torus":
			return Vector2(Vector2(q.x, q.z).length() - size.x, q.y).length() - size.y
		"capsule":
			q.y -= clampf(q.y, -size.y, size.y)
			return q.length() - size.x
		_:
			var corners: Array[Vector2] = [Vector2(-size.x, -size.y), Vector2(size.x, -size.y), Vector2(size.w, size.y)]
			var c := Vector2(q.x, q.y)
			var near := INF
			var side := INF
			for i in 3:
				var e := corners[(i + 1) % 3] - corners[i]
				var v := c - corners[i]
				near = minf(near, (v - e * clampf(v.dot(e) / e.dot(e), 0.0, 1.0)).length())
				side = minf(side, e.cross(v))
			var w := Vector2(-near * signf(side), absf(q.z) - size.z)
			return minf(maxf(w.x, w.y), 0.0) + w.max(Vector2.ZERO).length()


static func _box_at(p: Vector3, half: Vector3) -> float:
	var q := p.abs() - half
	return q.max(Vector3.ZERO).length() + minf(maxf(q.x, maxf(q.y, q.z)), 0.0)
