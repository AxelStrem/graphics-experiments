extends SceneTree
## Bakes meshes into the distance and colour fields that the ray marching shaders carve
## (RayMarchField), on the GPU. Run windowed, --headless has none:
##
##   godot --path . -s res://Experiments/RayMarch/tools/bake_fields.gd -- [--mesh <file> | --only <mesh>,<mesh>] [--texels <n>] [--out <dir>]
##
## --mesh takes any mesh of the project: a mesh's own file (.tres, .res, .obj), or a model or
## scene (.glb, .gltf, .fbx, .blend, .tscn), of which it bakes every mesh. The field is called
## as the file, with the node's name after it if there are several meshes. --texels is the
## number of texels along the mesh's longest side, 64 if not given.
##
## Without --mesh, the meshes of MESHES, those of PropShowcase that are thick enough, each with
## its number of texels along its longest side, into Experiments/RayMarch/fields/. For each it
## prints the field's size, how far the interpolated field is from the exact distance at
## random points near the surface, and how much of the surface it misses because the solid is
## too thin there.
##
## What is inside is told by the winding number, so meshes with holes and of several parts
## will do. The faces buried in another part are left out of the distance, or the inside of
## a barrel made of staves would be full of surfaces.

const BakeShader := preload("res://Experiments/RayMarch/tools/bake_field.glsl")
const SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const MESHES := {
	"EA04_Prop_Barrel_01a": 96,
	"EA04_Animal_Bird_01a": 64,
	"EA04_Prop_Skull_01a": 64,
	"EA04_Prop_Fireplace_01a": 64,
	"EA04_Prop_cauldron_01a": 64,
	"EA04_Env_Plants_Cactus_01c": 64,
	"EA04_Env_Rocks_Gray_01b": 64,
	"EA04_Env_Tree_Trunk_01b": 96,
	"EA04_Env_Stone_Gray_01a": 64,
	"EA04_Wehicule_Raft_01a": 96,
	"EA04_Bld_Tower_Main_01a": 96,
}
## Texels round the mesh on each side.
const PADDING := 2
## Triangles met by one dispatch, all its points together: small enough not to stall the
## desktop, nor to run into the driver's time limit.
const WORK := 400_000_000

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var only: PackedStringArray = []
	var file := ""
	var out := RayMarchField.DIR
	var texels := 0
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--mesh":
				file = args[i + 1]; i += 1
			"--texels":
				texels = int(args[i + 1]); i += 1
			"--out":
				out = args[i + 1].trim_suffix("/"); i += 1
			_:
				printerr("usage: godot --path . -s res://Experiments/RayMarch/tools/bake_fields.gd -- [--mesh <file> | --only <mesh>,<mesh>] [--texels <n>] [--out <dir>]")
				quit(2)
				return
		i += 1
	if file == "" and not ResourceLoader.exists(SCENE):
		printerr("bake_fields: say which mesh to bake, with --mesh <file>")
		quit(2)
		return
	_rd = RenderingServer.create_local_rendering_device()
	if _rd == null:
		printerr("bake_fields: no rendering device; run it without --headless")
		quit(1)
		return
	_shader = _rd.shader_create_from_spirv(BakeShader.get_spirv())
	_pipeline = _rd.compute_pipeline_create(_shader)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var errors := _bake_file(file, texels if texels > 0 else 64, out) if file != "" else _bake_table(only, texels, out)
	_rd.free_rid(_pipeline)
	_rd.free_rid(_shader)
	_rd.free()
	quit(1 if errors else 0)


## Bakes the meshes of a file; returns how many could not be.
func _bake_file(file: String, texels: int, out: String) -> int:
	var from := load(file) if ResourceLoader.exists(file) else null
	var holder: Node = null
	if from is Mesh:
		holder = MeshInstance3D.new()
		holder.mesh = from
	elif from is PackedScene:
		holder = from.instantiate()
	else:
		printerr("bake_fields: %s is no mesh, model or scene of this project (a new file has to be imported first)" % file)
		return 1
	var nodes := holder.find_children("*", "MeshInstance3D", true, false)
	if holder is MeshInstance3D:
		nodes.push_front(holder)
	var meshes := {}
	for mi: MeshInstance3D in nodes:
		if mi.mesh != null and not meshes.has(mi.mesh):
			meshes[mi.mesh] = mi
	var base := file.get_file().get_basename()
	var errors := 0
	var titles := {}
	for mi: MeshInstance3D in meshes.values():
		var title := base if meshes.size() == 1 else "%s_%s" % [base, String(mi.name).validate_filename()]
		if titles.has(title):
			title += "_%d" % titles.size()
		titles[title] = true
		if _bake(mi, title, texels, out) != OK:
			errors += 1
	if meshes.is_empty():
		printerr("bake_fields: no mesh in %s" % file)
		errors += 1
	holder.free()
	return errors


## Bakes the meshes of MESHES, or `only` those; returns how many could not be.
func _bake_table(only: PackedStringArray, texels: int, out: String) -> int:
	var errors := 0
	var scene := (load(SCENE) as PackedScene).instantiate()
	var done := {}
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var title := RayMarchField.name_of(mi.mesh)
		if done.has(title) or not (title in only if only.size() else MESHES.has(title)):
			continue
		done[title] = true
		if _bake(mi, title, texels if texels > 0 else MESHES.get(title, 64), out) != OK:
			errors += 1
	scene.free()
	for title in (only if only.size() else PackedStringArray(MESHES.keys())):
		if not done.has(title):
			printerr("bake_fields: no mesh %s in %s" % [title, SCENE])
			errors += 1
	return errors


func _bake(mi: MeshInstance3D, title: String, texels: int, out: String) -> Error:
	var start := Time.get_ticks_msec()
	# Three of each to a triangle: corners, texture coordinates; and one surface.
	var corners := PackedVector3Array()
	var uvs := PackedVector2Array()
	var surfaces := PackedInt32Array()
	var images: Array[Image] = []
	var tints: Array[Color] = []
	for s in mi.mesh.get_surface_count():
		var mat := mi.get_active_material(s)
		var image: Image = null
		if mat is BaseMaterial3D and mat.albedo_texture != null:
			image = mat.albedo_texture.get_image()
			if image.is_compressed():
				image.decompress()
		images.append(image)
		tints.append(mat.albedo_color.srgb_to_linear() if mat is BaseMaterial3D else Color.WHITE)
		if not RayMarchField.is_solid(mat):
			continue
		var arrays := mi.mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index = arrays[Mesh.ARRAY_INDEX]
		if index == null or index.is_empty():
			index = PackedInt32Array(range(v.size()))
		for k in index:
			corners.append(v[k])
			uvs.append(arrays[Mesh.ARRAY_TEX_UV][k] if arrays[Mesh.ARRAY_TEX_UV] != null else Vector2.ZERO)
		for k in index.size() / 3:
			surfaces.append(s)

	if corners.is_empty():
		printerr("bake_fields: %s has no opaque surface" % title)
		return ERR_INVALID_DATA
	var solid := AABB(corners[0], Vector3.ZERO)
	for c in corners:
		solid = solid.expand(c)
	var texel := solid.get_longest_axis_size() / texels
	var size := Vector3i((solid.size / texel).ceil()) + Vector3i.ONE * 2 * PADDING
	var box := AABB(solid.get_center() - Vector3(size) * texel * 0.5, Vector3(size) * texel)

	var pieces := _exposed(corners, uvs, surfaces, texel)
	var piece_corners: PackedVector3Array = pieces[0]
	var texture_at: PackedVector2Array = pieces[1]
	var piece_surface: PackedInt32Array = pieces[2]
	var total := size.x * size.y * size.z
	var got := _run(1, corners, piece_corners, PackedVector3Array(), total, box.position + Vector3.ONE * texel * 0.5, texel, size)

	var values := PackedFloat32Array()
	values.resize(total)
	var colors := PackedByteArray()
	colors.resize(total * 3)
	var inside := 0.0
	for i in total:
		var d := got[i * 4]
		values[i] = d
		inside = maxf(inside, -d)
		var k := int(got[i * 4 + 1])
		var image := images[piece_surface[k]]
		var c := Color.WHITE
		if image != null:
			var a := texture_at[k * 3]
			var uv := a + (texture_at[k * 3 + 1] - a) * got[i * 4 + 2] + (texture_at[k * 3 + 2] - a) * got[i * 4 + 3]
			c = image.get_pixel(posmod(int(floorf(uv.x * image.get_width())), image.get_width()),
					posmod(int(floorf(uv.y * image.get_height())), image.get_height()))
		c = (c.srgb_to_linear() * tints[piece_surface[k]]).linear_to_srgb()
		colors[i * 3] = c.r8
		colors[i * 3 + 1] = c.g8
		colors[i * 3 + 2] = c.b8

	var field := RayMarchField.new()
	field.box = box
	field.texel = texel
	field.solid_box = solid
	field.inside = inside
	var base := out.path_join(title)
	field.distance = _texture(values.to_byte_array(), Image.FORMAT_RF, 4, size, base + "_distance.res")
	field.color = _texture(colors, Image.FORMAT_RGB8, 3, size, base + "_color.res")
	var err := ResourceSaver.save(field, base + ".tres")
	if err != OK:
		printerr("bake_fields: cannot save %s.tres (error %d)" % [base, err])
		return err
	var bytes := 0
	for file in ["_distance.res", "_color.res"]:
		bytes += FileAccess.get_file_as_bytes(base + file).size()
	print("bake_fields: %-27s %dx%dx%d texels of %.1f cm, %d of %d triangles exposed as %d pieces, %.0f cm deep, %d kB, %.1f s" % [title,
			size.x, size.y, size.z, texel * 100.0, pieces[3], surfaces.size(), piece_surface.size(), inside * 100.0,
			bytes / 1024, (Time.get_ticks_msec() - start) / 1000.0])
	_check(corners, piece_corners, values, box, size, texel)
	return OK


## The triangles that bound the solid, without those (or pieces of them) buried in another
## part of it: [corners, texture coordinates, surface, how many whole triangles they came from].
func _exposed(corners: PackedVector3Array, uvs: PackedVector2Array, surfaces: PackedInt32Array, texel: float) -> Array:
	var kept := [PackedVector3Array(), PackedVector2Array(), PackedInt32Array(), 0]
	var from := {}
	# [corners, uvs, surface, number of the triangle it was cut from]
	var now := []
	for k in surfaces.size():
		now.append([corners.slice(k * 3, k * 3 + 3), uvs.slice(k * 3, k * 3 + 3), surfaces[k], k])
	while not now.is_empty():
		# Points all over each triangle, a texel or so apart, just outside it.
		var points := PackedVector3Array()
		var counts := PackedInt32Array()
		for t in now:
			var v: PackedVector3Array = t[0]
			var normal := -(v[1] - v[0]).cross(v[2] - v[0]).normalized()
			var longest := maxf(v[0].distance_to(v[1]), maxf(v[1].distance_to(v[2]), v[2].distance_to(v[0])))
			var n := clampi(ceili(longest / texel), 1, 12)
			for a in n:
				for b in n - a:
					var w := Vector2(a + 1.0 / 3.0, b + 1.0 / 3.0) / n
					points.append(v[0] + (v[1] - v[0]) * w.x + (v[2] - v[0]) * w.y + normal * texel * 0.02)
			counts.append(n * (n + 1) / 2)
		var winding := _run(0, corners, corners, points, points.size())
		var next := []
		var at := 0
		for i in now.size():
			var t: Array = now[i]
			var out := 0
			for p in counts[i]:
				out += int(winding[(at + p) * 4] <= 0.5)
			at += counts[i]
			var v: PackedVector3Array = t[0]
			var longest := maxf(v[0].distance_to(v[1]), maxf(v[1].distance_to(v[2]), v[2].distance_to(v[0])))
			if out == counts[i] and longest <= 12.0 * texel or out > 0 and longest <= texel:
				kept[0].append_array(v)
				kept[1].append_array(t[1])
				kept[2].append(t[2])
				from[t[3]] = true
			elif out > 0 or longest > 12.0 * texel:
				# In part, or too large to tell: cut it in four.
				var u: PackedVector2Array = t[1]
				var m := [(v[0] + v[1]) * 0.5, (v[1] + v[2]) * 0.5, (v[2] + v[0]) * 0.5]
				var n := [(u[0] + u[1]) * 0.5, (u[1] + u[2]) * 0.5, (u[2] + u[0]) * 0.5]
				next.append([PackedVector3Array([v[0], m[0], m[2]]), PackedVector2Array([u[0], n[0], n[2]]), t[2], t[3]])
				next.append([PackedVector3Array([m[0], v[1], m[1]]), PackedVector2Array([n[0], u[1], n[1]]), t[2], t[3]])
				next.append([PackedVector3Array([m[2], m[1], v[2]]), PackedVector2Array([n[2], n[1], u[2]]), t[2], t[3]])
				next.append([PackedVector3Array([m[0], m[1], m[2]]), PackedVector2Array([n[0], n[1], n[2]]), t[2], t[3]])
		now = next
	kept[3] = from.size()
	return kept


## The shader's job `mode` (see there) for `count` points or texels: 4 floats for each.
func _run(mode: int, whole: PackedVector3Array, pieces: PackedVector3Array, points: PackedVector3Array, count: int,
		origin := Vector3.ZERO, texel := 1.0, size := Vector3i.ONE) -> PackedFloat32Array:
	var buffers: Array[RID] = [_buffer(whole), _buffer(pieces), _buffer(points if points.size() else PackedVector3Array([Vector3.ZERO])),
			_rd.storage_buffer_create(count * 16)]
	var uniforms: Array[RDUniform] = []
	for i in buffers.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = i
		u.add_id(buffers[i])
		uniforms.append(u)
	var set_rid := _rd.uniform_set_create(uniforms, _shader, 0)
	var triangles := whole.size() / 3 + (pieces.size() / 3 if mode == 1 else 0)
	var batch := clampi(WORK / triangles / 64, 1, 60000) * 64
	for first in range(0, count, batch):
		var push := PackedFloat32Array([origin.x, origin.y, origin.z, texel]).to_byte_array()
		push.append_array(PackedInt32Array([size.x, size.y, size.z, 0, mode, first, mini(batch, count - first),
				whole.size() / 3, pieces.size() / 3, 0, 0, 0]).to_byte_array())
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, set_rid, 0)
		_rd.compute_list_set_push_constant(list, push, push.size())
		_rd.compute_list_dispatch(list, ceili(mini(batch, count - first) / 64.0), 1, 1)
		_rd.compute_list_end()
		_rd.submit()
		_rd.sync()
	var got := _rd.buffer_get_data(buffers[3]).to_float32_array()
	_rd.free_rid(set_rid)
	for b in buffers:
		_rd.free_rid(b)
	return got


func _buffer(points: PackedVector3Array) -> RID:
	var data := PackedFloat32Array()
	data.resize(points.size() * 4)
	for i in points.size():
		data[i * 4] = points[i].x
		data[i * 4 + 1] = points[i].y
		data[i * 4 + 2] = points[i].z
	var bytes := data.to_byte_array()
	return _rd.storage_buffer_create(bytes.size(), bytes)


func _texture(bytes: PackedByteArray, format: Image.Format, texel_bytes: int, size: Vector3i, path: String) -> Texture3D:
	var slice := size.x * size.y * texel_bytes
	var images: Array[Image] = []
	for z in size.z:
		var image := Image.create_from_data(size.x, size.y, false, format, bytes.slice(z * slice, (z + 1) * slice))
		if format == Image.FORMAT_RF:
			image.convert(Image.FORMAT_RH)
		images.append(image)
	var texture := ImageTexture3D.new()
	texture.create(images[0].get_format(), size.x, size.y, size.z, false, images)
	var err := ResourceSaver.save(texture, path, ResourceSaver.FLAG_COMPRESS)
	if err != OK:
		printerr("bake_fields: cannot save %s (error %d)" % [path, err])
	texture.take_over_path(path)
	return texture


## Compares the field, as the shader will read it, with the exact distance at random points
## within two texels of the surface; and counts the surface with no inside behind it.
func _check(corners: PackedVector3Array, pieces: PackedVector3Array, values: PackedFloat32Array, box: AABB, size: Vector3i, texel: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var areas := PackedFloat32Array()
	for k in pieces.size() / 3:
		areas.append((pieces[k * 3 + 1] - pieces[k * 3]).cross(pieces[k * 3 + 2] - pieces[k * 3]).length())
	var points := PackedVector3Array()
	var missed := 0
	for i in 4000:
		var k := rng.rand_weighted(areas) * 3
		var w := Vector2(rng.randf(), rng.randf())
		if w.x + w.y > 1.0:
			w = Vector2.ONE - w
		var normal := -(pieces[k + 1] - pieces[k]).cross(pieces[k + 2] - pieces[k]).normalized()
		var p := pieces[k] + (pieces[k + 1] - pieces[k]) * w.x + (pieces[k + 2] - pieces[k]) * w.y
		points.append(p + normal * rng.randf_range(-2.0, 2.0) * texel)
		var deepest := INF
		for j in 9:
			deepest = minf(deepest, _sample(values, box, size, texel, p - normal * j * 0.25 * texel))
		missed += int(deepest > 0.0)
	# One dispatch per point would be slow: a grid of one texel each cannot be had, so the
	# exact distance comes from the processor, and the sign from the winding numbers.
	var winding := _run(0, corners, corners, points, points.size())
	var errors := PackedFloat32Array()
	for i in range(0, points.size(), 40):
		var best := INF
		for k in range(0, pieces.size(), 3):
			best = minf(best, _distance2(points[i], pieces[k], pieces[k + 1], pieces[k + 2]))
		var exact := sqrt(best) * (-1.0 if winding[i * 4] > 0.5 else 1.0)
		errors.append(absf(_sample(values, box, size, texel, points[i]) - exact) / texel)
	errors.sort()
	print("bake_fields:     error in texels: median %.2f, 95%% %.2f, worst %.2f; too thin for the field: %.1f%% of the surface" % [
			errors[errors.size() / 2], errors[int(errors.size() * 0.95)], errors[-1], missed / 40.0])


func _sample(values: PackedFloat32Array, box: AABB, size: Vector3i, texel: float, p: Vector3) -> float:
	var q := ((p - box.position) / texel - Vector3.ONE * 0.5).clamp(Vector3.ZERO, Vector3(size) - Vector3.ONE * 1.001)
	var i := Vector3i(q)
	var f := q - Vector3(i)
	var at := i.x + size.x * (i.y + size.y * i.z)
	var row := size.x * size.y
	return lerpf(
			lerpf(lerpf(values[at], values[at + 1], f.x), lerpf(values[at + size.x], values[at + size.x + 1], f.x), f.y),
			lerpf(lerpf(values[at + row], values[at + row + 1], f.x), lerpf(values[at + row + size.x], values[at + row + size.x + 1], f.x), f.y), f.z)


static func _distance2(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var n := (b - a).cross(c - a)
	if n.length_squared() > 0.0 and (b - a).cross(p - a).dot(n) >= 0.0 and (c - b).cross(p - b).dot(n) >= 0.0 and (a - c).cross(p - c).dot(n) >= 0.0:
		return pow((p - a).dot(n), 2.0) / n.length_squared()
	var best := INF
	for e: Array in [[a, b], [b, c], [c, a]]:
		best = minf(best, p.distance_squared_to(Geometry3D.get_closest_point_to_segment(p, e[0], e[1])))
	return best
