extends SceneTree
## Converts the meshes of a scene into Gaussian splat clouds: one standard 3DGS .ply per
## unique mesh, in the mesh's own (object) space, and a manifest saying which nodes of the
## scene each file stands in for.
##
##   godot --path . -s res://Experiments/GaussianSplat/tools/mesh_to_splats.gd -- <scene.tscn> [options]
##
## Options (all optional):
##   --out <dir>        where the .ply files and manifest.json go
##                      (default res://Experiments/GaussianSplat/data/meshes/<Scene>)
##   --under <A,B>      only meshes below nodes of these names (e.g. Props)
##   --exclude <A,B>    skip meshes below nodes of these names
##   --density <n>      splats per square metre of surface (default 4000)
##   --cap <n>          at most this many splats per file; a mesh that would have more is
##                      sampled more sparsely, with larger splats (default 300000)
##   --size <f>         splat standard deviation in the surface plane, in units of the
##                      sample spacing 1/sqrt(density) (default 0.7)
##   --thin <f>         the thin axis, along the normal, as a fraction of that (default 0.1)
##   --opacity <f>      every splat's opacity (default 0.98)
##   --flat             store the plain albedo, without the baked lighting
##   --shadows          bake the sun's shadows too: drop the sun term where a ray towards
##                      the sun is blocked by any shadow-casting mesh of the scene
##   --shadow-bias <m>  how far along the face normal the ray starts (default 0.01)
##   --report           only list the meshes, their materials and areas; write nothing
##
## Each mesh is sampled area-uniformly: every triangle gets area * density samples on
## average, spread over it by a low-discrepancy sequence. Each sample becomes one flat
## Gaussian lying in the triangle's plane, sized to the sample spacing. Its colour is the
## albedo at the sample's UV (nearest texel) times the material's albedo colour, and the
## vertex colour where the material uses it. Samples a material's alpha scissor would cut
## are dropped. A ShaderMaterial is read the same way from its albedo texture, colour and
## alpha scissor uniforms (the EZ-Tree leaf shader's albedo_texture, tint, alpha_scissor).
## Other materials give a mid grey, and are listed.
##
## The splats are unlit, so lighting is baked into the colour unless --flat: the scene's
## first DirectionalLight3D as N.L with the WorldEnvironment's ambient colour, in linear
## light, with the interpolated vertex normal turned into world space. As the light depends
## on the instance's orientation, a lit mesh used at several orientations gets one file
## per orientation; a --flat mesh gets one file.
##
## With --shadows the sun term is also tested for shadow: every MeshInstance3D of the scene
## that casts shadows (not only the converted ones; the ground too) gets a trimesh
## collider, and each sample the sun faces casts a physics ray towards the sun, from
## --shadow-bias metres off its face. A hit drops the sun term, leaving the ambient. The
## light then depends on where an instance stands too, so every node gets its own file.
## Alpha-scissored meshes shadow as solid triangles.
##
## manifest.json lists, per file: the mesh, the splat count, the surface area, the density
## used, and the scene paths of the MeshInstance3Ds it stands in for. Experiments/
## GaussianSplat/tools/apply_splats.gd reads it to build the splat copy of the scene.
##
## Run windowed: a --headless run has no mesh or texture data to read. Sampling is
## deterministic: the same arguments give the same files.

const DEFAULT_OUT := "res://Experiments/GaussianSplat/data/meshes"
const SH_C0 := 0.28209479177387814
# The R2 sequence (Roberts, 2018): the plastic-number low-discrepancy sequence in 2D.
const R2_A1 := 0.7548776662466927
const R2_A2 := 0.5698402909980532
const PLY_PROPERTIES := [
	"x", "y", "z", "nx", "ny", "nz", "f_dc_0", "f_dc_1", "f_dc_2", "opacity",
	"scale_0", "scale_1", "scale_2", "rot_0", "rot_1", "rot_2", "rot_3",
]

var _scene_path := ""
var _out_dir := ""
var _under: PackedStringArray = []
var _exclude: PackedStringArray = []
var _density := 4000.0
var _cap := 300000
var _size := 0.7
var _thin := 0.1
var _opacity := 0.98
var _flat := false
var _report := false
var _shadows := false
var _shadow_bias := 0.01

var _sun_dir := Vector3.UP  # towards the light, world space
var _sun_color := Color.BLACK  # linear, times energy
var _ambient := Color.BLACK  # linear, times energy
var _images := {}  # Texture2D -> Image (RGBA8, sRGB)
var _unknown_materials := {}
var _errors := 0
var _space: PhysicsDirectSpaceState3D
var _ray: PhysicsRayQueryParameters3D
var _rays := 0
var _shadowed := 0


func _initialize() -> void:
	_parse_args(OS.get_cmdline_user_args())
	_run.call_deferred()


func _parse_args(args: PackedStringArray) -> void:
	var i := 0
	while i < args.size():
		var a := args[i]
		var value := args[i + 1] if i + 1 < args.size() else ""
		match a:
			"--out":
				_out_dir = value.trim_suffix("/"); i += 1
			"--under":
				_under = value.split(",", false); i += 1
			"--exclude":
				_exclude = value.split(",", false); i += 1
			"--density":
				_density = value.to_float(); i += 1
			"--cap":
				_cap = value.to_int(); i += 1
			"--size":
				_size = value.to_float(); i += 1
			"--thin":
				_thin = value.to_float(); i += 1
			"--opacity":
				_opacity = value.to_float(); i += 1
			"--flat":
				_flat = true
			"--report":
				_report = true
			"--shadows":
				_shadows = true
			"--shadow-bias":
				_shadow_bias = value.to_float(); i += 1
			_:
				_scene_path = a
		i += 1


func _run() -> void:
	if _scene_path == "" or _density <= 0.0 or _cap <= 0:
		printerr("usage: godot --path . -s res://Experiments/GaussianSplat/tools/mesh_to_splats.gd -- <scene.tscn> [--out <dir>] [--under A,B] [--exclude A,B] [--density n] [--cap n] [--size f] [--thin f] [--opacity f] [--flat] [--shadows] [--shadow-bias m] [--report]")
		quit(2)
		return
	var packed := load(_scene_path) as PackedScene
	if packed == null:
		printerr("mesh_to_splats: cannot load %s" % _scene_path)
		quit(1)
		return
	var root := packed.instantiate()
	var scene_name := _scene_path.get_file().get_basename()
	if _out_dir == "":
		_out_dir = DEFAULT_OUT.path_join(scene_name)
	_read_lighting(root)

	var entries := _collect(root)
	var out_abs := ProjectSettings.globalize_path(_out_dir)
	if not _report:
		DirAccess.make_dir_recursive_absolute(out_abs)
	if _shadows and not _flat and not _report:
		await _build_occluders(root)
	print("mesh_to_splats: %s, %d files, density %.0f/m2, cap %d, %s -> %s" % [
		scene_name, entries.size(), _density, _cap,
		"flat albedo" if _flat else ("lit, shadowed" if _space != null else "lit"), out_abs])

	var started := Time.get_ticks_msec()
	var manifest_entries := []
	var total := 0
	for entry in entries:
		var t := Time.get_ticks_msec()
		var result := _convert(entry)
		if result.is_empty():
			continue
		var line := "  %-36s %8d splats  %7.2f m2  %6.0f/m2" % [entry.name, result.count, result.area, result.density]
		if _report:
			print(line, "  ", ", ".join(result.materials))
			continue
		var file: String = entry.name + ".ply"
		if _write_ply(out_abs.path_join(file), result.floats, result.count) != OK:
			printerr("mesh_to_splats: cannot write %s" % file)
			_errors += 1
			continue
		print(line, "  (%.1f s)" % ((Time.get_ticks_msec() - t) / 1000.0))
		total += result.count
		manifest_entries.append({
			"file": _out_dir.path_join(file),
			"mesh": entry.mesh_name,
			"splats": result.count,
			"area": result.area,
			"density": result.density,
			"materials": result.materials,
			"nodes": entry.nodes,
		})
	root.free()
	for m in _unknown_materials:
		print("mesh_to_splats: material %s is not a BaseMaterial3D - drawn mid grey" % m)
	if not _report:
		var manifest := {
			"scene": _scene_path,
			"density": _density,
			"cap": _cap,
			"size": _size,
			"thin": _thin,
			"opacity": _opacity,
			"lit": not _flat,
			"shadows": _space != null,
			"total_splats": total,
			"entries": manifest_entries,
		}
		var f := FileAccess.open(out_abs.path_join("manifest.json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(manifest, "  "))
		f.close()
	if _space != null:
		print("mesh_to_splats: %d shadow rays, %d blocked (%.1f%% of the sunlit samples)" % [
			_rays, _shadowed, 100.0 * _shadowed / maxf(_rays, 1)])
	print("mesh_to_splats: %d splats in %.1f s, %d errors" % [total, (Time.get_ticks_msec() - started) / 1000.0, _errors])
	quit(1 if _errors > 0 else 0)


## Reads the sun and ambient light the lit colours are baked with.
func _read_lighting(root: Node) -> void:
	var suns := root.find_children("*", "DirectionalLight3D", true, false)
	if suns.is_empty():
		print("mesh_to_splats: no DirectionalLight3D - ambient light only")
	else:
		var sun := suns[0] as DirectionalLight3D
		# A directional light shines along its -Z axis; N.L wants the way towards it.
		_sun_dir = _global_transform(sun, root).basis.z.normalized()
		_sun_color = sun.light_color.srgb_to_linear() * sun.light_energy
	var envs := root.find_children("*", "WorldEnvironment", true, false)
	if not envs.is_empty() and (envs[0] as WorldEnvironment).environment != null:
		var env := (envs[0] as WorldEnvironment).environment
		if env.ambient_light_source != Environment.AMBIENT_SOURCE_COLOR:
			print("mesh_to_splats: the ambient light is not a plain colour - using ambient_light_color anyway")
		_ambient = env.ambient_light_color.srgb_to_linear() * env.ambient_light_energy


## The node's transform relative to the scene root, without needing the scene in a tree.
func _global_transform(node: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n := node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## Gives every shadow-casting mesh of the scene a trimesh collider in this SceneTree's
## world, and readies the ray query the shadow test uses. The scene itself stays out of
## the tree; only the colliders are added, at the meshes' transforms.
func _build_occluders(root: Node) -> void:
	var holder := Node3D.new()
	holder.name = "ShadowOccluders"
	get_root().add_child(holder)
	var shapes := 0
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree() \
				or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var shape := mi.mesh.create_trimesh_shape()
		if shape == null:
			continue
		var body := StaticBody3D.new()
		var col := CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		body.transform = _global_transform(mi, root)
		holder.add_child(body)
		shapes += 1
	# Let the physics server take the bodies in before querying it.
	await physics_frame
	await physics_frame
	_space = holder.get_world_3d().direct_space_state
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.hit_back_faces = true
	print("mesh_to_splats: %d shadow casters" % shapes)


## Groups the scene's MeshInstance3Ds into files: one per mesh, or with baked light one
## per mesh and orientation (with --shadows, one per node). Each entry gives the file
## name, the mesh, the materials of its first node, its transform and normal matrix
## (world space) and the node paths.
func _collect(root: Node) -> Array:
	var by_key := {}
	var result := []
	var used_names := {}
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree() or not _wanted(mi, root):
			continue
		var xform := _global_transform(mi, root)
		var basis := xform.basis
		var path := String(root.get_path_to(mi))
		var key: Variant = mi.mesh
		if _shadows and not _flat:
			key = path
		elif not _flat:
			# Orientations that light the same up to rounding share one file.
			var b := basis.orthonormalized()
			key = "%d|%s" % [mi.mesh.get_instance_id(), str([b.x.snappedf(0.01), b.y.snappedf(0.01), b.z.snappedf(0.01)])]
		if by_key.has(key):
			by_key[key].nodes.append(path)
			continue
		var materials := []
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.material_override
			if m == null:
				m = mi.get_surface_override_material(s)
			if m == null:
				m = mi.mesh.surface_get_material(s)
			materials.append(m)
		var mesh_name := mi.mesh.resource_name if mi.mesh.resource_name != "" else String(mi.name)
		var base := mesh_name.validate_filename().replace(" ", "_")
		var name := base
		var n := 2
		while used_names.has(name):
			name = "%s_%d" % [base, n]; n += 1
		used_names[name] = true
		var entry := {
			"name": name, "mesh_name": mesh_name, "mesh": mi.mesh, "materials": materials,
			"xform": xform, "normal_basis": basis.inverse().transposed(), "nodes": [path],
		}
		by_key[key] = entry
		result.append(entry)
	return result


func _wanted(mi: MeshInstance3D, root: Node) -> bool:
	var node: Node = mi
	var under_ok := _under.is_empty()
	while node != null and node != root:
		if _exclude.has(String(node.name)):
			return false
		if _under.has(String(node.name)):
			under_ok = true
		node = node.get_parent()
	return under_ok


## What a material gives a sample: albedo colour (linear), texture, vertex colour use and
## alpha scissor threshold (-1 for none).
func _material_info(m: Material) -> Dictionary:
	var info := {"color": Color(0.5, 0.5, 0.5).srgb_to_linear(), "image": null, "vertex_color": false, "scissor": -1.0, "name": "none"}
	if m == null:
		return info
	info.name = m.resource_name if m.resource_name != "" else m.resource_path.get_file()
	if m is ShaderMaterial and _shader_material_info(m as ShaderMaterial, info):
		return info
	if not m is BaseMaterial3D:
		_unknown_materials[info.name] = true
		return info
	var bm := m as BaseMaterial3D
	info.color = bm.albedo_color.srgb_to_linear()
	info.color.a = bm.albedo_color.a
	info.vertex_color = bm.vertex_color_use_as_albedo
	if bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		info.scissor = bm.alpha_scissor_threshold
	if bm.albedo_texture != null:
		info.image = _image_of(bm.albedo_texture)
	return info


## Fills info from a ShaderMaterial whose shader has albedo-like uniforms: a texture
## (albedo_texture or texture_albedo), a colour (tint or albedo) and an alpha scissor
## threshold (alpha_scissor or alpha_scissor_threshold) - the EZ-Tree leaf shader has the
## first of each, a converted StandardMaterial3D the second. Returns false when the shader
## has none of them, so the material is drawn grey and listed.
func _shader_material_info(sm: ShaderMaterial, info: Dictionary) -> bool:
	if sm.shader == null:
		return false
	var uniforms := {}
	for u in sm.shader.get_shader_uniform_list():
		uniforms[u.name] = true
	var tex_name := _first_of(uniforms, ["albedo_texture", "texture_albedo"])
	var color_name := _first_of(uniforms, ["tint", "albedo"])
	var scissor_name := _first_of(uniforms, ["alpha_scissor", "alpha_scissor_threshold"])
	if tex_name == "" and color_name == "" and scissor_name == "":
		return false
	# A parameter never set on the material reads null; the shader then uses its own
	# default, which RenderingServer knows.
	var rid := sm.shader.get_rid()
	if color_name != "":
		var c = _shader_param(sm, rid, color_name)
		if c is Color:
			# A source_color uniform holds sRGB, as BaseMaterial3D's albedo_color does.
			info.color = c.srgb_to_linear()
			info.color.a = c.a
		else:
			info.color = Color(1, 1, 1, 1)
	else:
		info.color = Color(1, 1, 1, 1)
	if scissor_name != "":
		var s = _shader_param(sm, rid, scissor_name)
		info.scissor = float(s) if s != null else 0.5
	if tex_name != "":
		var t = _shader_param(sm, rid, tex_name)
		if t is Texture2D:
			info.image = _image_of(t)
	return true


func _first_of(uniforms: Dictionary, names: Array) -> String:
	for n in names:
		if uniforms.has(n):
			return n
	return ""


func _shader_param(sm: ShaderMaterial, rid: RID, name: String) -> Variant:
	var v = sm.get_shader_parameter(name)
	if v == null:
		v = RenderingServer.shader_get_parameter_default(rid, name)
	return v


func _image_of(tex: Texture2D) -> Image:
	if _images.has(tex):
		return _images[tex]
	var img := tex.get_image()
	if img == null and tex.resource_path != "":
		# No texture data from the renderer (a headless run): read the source file.
		img = Image.load_from_file(ProjectSettings.globalize_path(tex.resource_path))
	if img == null:
		printerr("mesh_to_splats: cannot read texture %s" % tex.resource_path)
		_errors += 1
	else:
		if img.is_compressed():
			img.decompress()
		img.convert(Image.FORMAT_RGBA8)
	_images[tex] = img
	return img


## Samples one entry's mesh. Returns {floats: the PLY rows, count, area, density,
## materials}, or {} when the mesh has no surface data.
func _convert(entry: Dictionary) -> Dictionary:
	var mesh: Mesh = entry.mesh
	# First pass: the triangles and their areas, over all surfaces.
	var surfaces := []
	var area := 0.0
	for s in mesh.get_surface_count():
		# Only an ArrayMesh says its primitive type; the PrimitiveMesh shapes (boxes,
		# capsules, tori: Blockout's) are all triangles but PointMesh.
		var triangles: bool = mesh.surface_get_primitive_type(s) == Mesh.PRIMITIVE_TRIANGLES if mesh is ArrayMesh 				else not mesh is PointMesh
		if not triangles:
			continue
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if indices.is_empty():
			indices.resize(verts.size())
			for i in verts.size():
				indices[i] = i
		var areas := PackedFloat32Array()
		areas.resize(indices.size() / 3)
		for t in areas.size():
			var a := verts[indices[t * 3]]
			var b := verts[indices[t * 3 + 1]]
			var c := verts[indices[t * 3 + 2]]
			areas[t] = 0.5 * (b - a).cross(c - a).length()
			area += areas[t]
		surfaces.append({"arrays": arrays, "indices": indices, "areas": areas, "material": _material_info(entry.materials[s])})
	if surfaces.is_empty():
		printerr("mesh_to_splats: %s has no triangle data (a --headless run?)" % entry.name)
		_errors += 1
		return {}
	var materials: PackedStringArray = []
	for s in surfaces:
		materials.append(s.material.name)
	var density := minf(_density, _cap / maxf(area, 1e-9))
	if _report:
		return {"floats": PackedFloat32Array(), "count": roundi(area * density), "area": area, "density": density, "materials": materials}

	var spacing := 1.0 / sqrt(density)
	var sigma := spacing * _size
	var log_plane := log(sigma)
	var log_thin := log(sigma * _thin)
	var opacity_logit := log(_opacity / (1.0 - _opacity))
	var normal_basis: Basis = entry.normal_basis
	var xform: Transform3D = entry.xform
	var ray_length := 1000.0
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(entry.name)
	var rows := PackedFloat32Array()
	rows.resize(ceili(area * density * 1.05 + 64) * PLY_PROPERTIES.size())
	var count := 0
	for surf in surfaces:
		var arrays: Array = surf.arrays
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var indices: PackedInt32Array = surf.indices
		var areas: PackedFloat32Array = surf.areas
		var mat: Dictionary = surf.material
		var img: Image = mat.image
		var use_vc: bool = mat.vertex_color and not colors.is_empty()
		for t in areas.size():
			var n_samples := int(floorf(areas[t] * density + rng.randf()))
			if n_samples == 0:
				continue
			var i0 := indices[t * 3]
			var i1 := indices[t * 3 + 1]
			var i2 := indices[t * 3 + 2]
			var a := verts[i0]
			var e1 := verts[i1] - a
			var e2 := verts[i2] - a
			var face_n := e1.cross(e2).normalized()
			if face_n == Vector3.ZERO:
				continue
			var face_nw := (normal_basis * face_n).normalized()
			# Flat along the face: the splat's z axis (its thin one) turned onto the normal.
			var rot := Quaternion(Vector3.BACK, face_n) if face_n.dot(Vector3.BACK) > -0.999 else Quaternion(Vector3.UP, PI)
			var off_u := rng.randf()
			var off_v := rng.randf()
			for k in n_samples:
				var u := fposmod(off_u + R2_A1 * (k + 1), 1.0)
				var v := fposmod(off_v + R2_A2 * (k + 1), 1.0)
				if u + v > 1.0:
					# Fold the square's far half onto the triangle.
					u = 1.0 - u
					v = 1.0 - v
				var w := 1.0 - u - v
				var albedo: Color = mat.color
				if img != null and not uvs.is_empty():
					var uv := uvs[i0] * w + uvs[i1] * u + uvs[i2] * v
					var px := clampi(int(fposmod(uv.x, 1.0) * img.get_width()), 0, img.get_width() - 1)
					var py := clampi(int(fposmod(uv.y, 1.0) * img.get_height()), 0, img.get_height() - 1)
					var texel := img.get_pixel(px, py)
					var a_tex := texel.a
					texel = texel.srgb_to_linear()
					albedo = Color(albedo.r * texel.r, albedo.g * texel.g, albedo.b * texel.b, albedo.a * a_tex)
				if use_vc:
					var vc := (colors[i0] * w + colors[i1] * u + colors[i2] * v).srgb_to_linear()
					albedo = Color(albedo.r * vc.r, albedo.g * vc.g, albedo.b * vc.b, albedo.a)
				if mat.scissor >= 0.0 and albedo.a < mat.scissor:
					continue
				var n := face_n
				if not normals.is_empty():
					var nn := normals[i0] * w + normals[i1] * u + normals[i2] * v
					if nn.length_squared() > 1e-12:
						n = nn.normalized()
				var col := albedo
				var p := a + e1 * u + e2 * v
				if not _flat:
					var nw := (normal_basis * n).normalized()
					var n_dot_l := maxf(nw.dot(_sun_dir), 0.0)
					if n_dot_l > 0.0 and _space != null:
						# Start off the face itself, so the ray does not hit its own triangle.
						var wp := xform * p + face_nw * _shadow_bias
						_ray.from = wp
						_ray.to = wp + _sun_dir * ray_length
						_rays += 1
						if not _space.intersect_ray(_ray).is_empty():
							n_dot_l = 0.0
							_shadowed += 1
					var light := _ambient + _sun_color * n_dot_l
					col = Color(albedo.r * light.r, albedo.g * light.g, albedo.b * light.b)
				# The SH colour is sRGB, as in 3DGS (GDGS linearises it when compositing).
				col = col.linear_to_srgb()
				var o := count * PLY_PROPERTIES.size()
				if o + PLY_PROPERTIES.size() > rows.size():
					rows.resize(rows.size() * 2)
				rows[o] = p.x; rows[o + 1] = p.y; rows[o + 2] = p.z
				rows[o + 3] = n.x; rows[o + 4] = n.y; rows[o + 5] = n.z
				rows[o + 6] = (col.r - 0.5) / SH_C0
				rows[o + 7] = (col.g - 0.5) / SH_C0
				rows[o + 8] = (col.b - 0.5) / SH_C0
				rows[o + 9] = opacity_logit
				rows[o + 10] = log_plane; rows[o + 11] = log_plane; rows[o + 12] = log_thin
				# 3DGS stores the quaternion w first.
				rows[o + 13] = rot.w; rows[o + 14] = rot.x; rows[o + 15] = rot.y; rows[o + 16] = rot.z
				count += 1
	rows.resize(count * PLY_PROPERTIES.size())
	return {"floats": rows, "count": count, "area": area, "density": density, "materials": materials}


## Writes a binary little-endian 3DGS .ply.
func _write_ply(path: String, rows: PackedFloat32Array, count: int) -> Error:
	var header := "ply\nformat binary_little_endian 1.0\nelement vertex %d\n" % count
	for p in PLY_PROPERTIES:
		header += "property float %s\n" % p
	header += "end_header\n"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.big_endian = false
	f.store_buffer(header.to_ascii_buffer())
	f.store_buffer(rows.to_byte_array())
	f.close()
	return OK
