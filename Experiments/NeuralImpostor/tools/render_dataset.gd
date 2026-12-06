extends SceneTree
## Renders the training dataset of the neural impostors: every unique mesh of the given
## scenes, seen from many directions, as albedo, object-space normal, depth and coverage.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralImpostor/tools/render_dataset.gd -- <scene.tscn ...> [options]
##
## Options (all optional):
##   --out <dir>          where the dataset goes (default res://Experiments/NeuralImpostor/data)
##   --views <n>          training directions per mesh, on a Fibonacci sphere (default 512)
##   --val <n>            held-out random directions per mesh (default 32)
##   --size <n>           square image size in pixels (default 256)
##   --under <A,B>        only meshes below nodes of these names (e.g. Props)
##   --exclude <A,B>      skip meshes of nodes of these names (e.g. Ground)
##   --only <a,b>         only these meshes, by their dataset name
##   --trees <dir>        render the neural splat nodes instead (see below), for each mesh
##                        with a <dir>/<mesh_name>/tree.json
##   --node-views <n>     with --trees: training directions per node (default 256)
##   --node-val <n>       with --trees: held-out directions per node (default 16)
##   --node-size <n>      with --trees: image size per node (default 192)
##
## Per mesh, <out>/<mesh_name>/ holds, for view NNNN:
##   albedo_NNNN.png   RGBA8, sRGB: the mesh's own materials drawn unshaded; alpha is
##                     coverage (0 or 1, no anti-aliasing).
##   normal_NNNN.exr   RGB half float: the unit object-space normal, raw (not remapped).
##   depth_NNNN.exr    R half float (G and B the same): dot(pos - center, d) / radius, the
##                     signed distance of the surface from the plane through the centre
##                     perpendicular to d, positive towards the camera. Pixels the mesh
##                     does not cover hold 0 in both EXRs.
##   views.json        the object frame (center, radius), the image size, the mesh and its
##                     materials, and per view: index, split ("train" or "val"), d (unit
##                     vector from the object towards the camera), right and up (the
##                     camera's axes, all in object space).
##
## The camera is orthographic and frames the bounding sphere exactly, so the pixel in
## column i, row j (from the top) of a W x W image is the ray with direction -d through
##   p = center + radius * (u * right + v * up),  u = 2 (i + 0.5) / W - 1,  v = 1 - 2 (j + 0.5) / W
## and its surface point is p + radius * depth * d.
##
## With --trees (Experiments/NeuralSplat/tools/build_tree.py writes the trees), each node
## of a mesh's tree but the root (whose views are the mesh's own dataset) gets its own
## views, in <out>/<mesh_name>/node_NN/ (default out: res://Experiments/NeuralSplat/data).
## They are framed on the node's sphere (its tree.json `frame`), and `center` and `radius`
## in their views.json are that sphere's, so everything above holds with them. The whole
## mesh is drawn and the camera stands outside all of it, so the first surface a pixel
## hits may be another node's; depth can then lie outside [-1, 1].

const DEFAULT_OUT := "res://Experiments/NeuralImpostor/data"
const DATA_SHADER := "res://Experiments/NeuralImpostor/tools/impostor_data.gdshader"
# Each pass has its own render layer, so one world holds all three copies of the mesh.
const LAYER_ALBEDO := 1 << 1
const LAYER_NORMAL := 1 << 2
const LAYER_DEPTH := 1 << 3

var _scenes: PackedStringArray = []
var _out_dir := DEFAULT_OUT
var _views := 512
var _val := 32
var _size := 256
var _under: PackedStringArray = []
var _exclude: PackedStringArray = []
var _only: PackedStringArray = []
var _trees_dir := ""
var _out_given := false
var _node_views := 256
var _node_val := 16
var _node_size := 192

var _shader_back: Shader
var _shader_both: Shader
var _errors := 0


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
				_out_dir = value; _out_given = true; i += 1
			"--views":
				_views = value.to_int(); i += 1
			"--val":
				_val = value.to_int(); i += 1
			"--size":
				_size = value.to_int(); i += 1
			"--under":
				_under = value.split(",", false); i += 1
			"--exclude":
				_exclude = value.split(",", false); i += 1
			"--only":
				_only = value.split(",", false); i += 1
			"--trees":
				_trees_dir = value; i += 1
			"--node-views":
				_node_views = value.to_int(); i += 1
			"--node-val":
				_node_val = value.to_int(); i += 1
			"--node-size":
				_node_size = value.to_int(); i += 1
			_:
				_scenes.append(a)
		i += 1


func _run() -> void:
	if _scenes.is_empty():
		printerr("render_dataset: give at least one scene")
		quit(1)
		return
	_shader_back = load(DATA_SHADER)
	# The same shader without back-face culling, for double-sided materials.
	_shader_both = Shader.new()
	_shader_both.code = _shader_back.code.replace("cull_back", "cull_disabled")

	var meshes := _collect_meshes()
	if _trees_dir != "":
		await _run_trees(meshes)
		return
	var out_abs := ProjectSettings.globalize_path(_out_dir)
	DirAccess.make_dir_recursive_absolute(out_abs)
	print("render_dataset: %d meshes, %d + %d views at %d px -> %s" % [meshes.size(), _views, _val, _size, out_abs])

	var started := Time.get_ticks_msec()
	for entry in meshes:
		if not _only.is_empty() and not _only.has(entry.name):
			continue
		var t := Time.get_ticks_msec()
		await _render_mesh(entry, out_abs.path_join(entry.name))
		print("  %s: %.1f s" % [entry.name, (Time.get_ticks_msec() - t) / 1000.0])
	print("render_dataset: done in %.1f s, %d errors" % [(Time.get_ticks_msec() - started) / 1000.0, _errors])
	quit(1 if _errors > 0 else 0)


## The --trees mode: every node but the root of each mesh's splat tree, framed on its
## own sphere.
func _run_trees(meshes: Array) -> void:
	var out_dir := _out_dir if _out_given else "res://Experiments/NeuralSplat/data"
	var out_abs := ProjectSettings.globalize_path(out_dir)
	print("render_dataset: splat nodes, %d + %d views at %d px -> %s" % [_node_views, _node_val, _node_size, out_abs])
	var started := Time.get_ticks_msec()
	var done := 0
	for entry in meshes:
		if not _only.is_empty() and not _only.has(entry.name):
			continue
		var tree_path: String = _trees_dir.path_join(entry.name).path_join("tree.json")
		if not FileAccess.file_exists(tree_path):
			continue
		var tree = JSON.parse_string(FileAccess.get_file_as_string(tree_path))
		if not tree is Dictionary:
			printerr("render_dataset: cannot read %s" % tree_path)
			_errors += 1
			continue
		var t := Time.get_ticks_msec()
		var mesh_c := _to_vec(tree.center)
		var mesh_r := float(tree.radius)
		for node: Dictionary in tree.nodes:
			if int(node.parent) < 0:
				continue
			var c := _to_vec(node.frame.center)
			var r := float(node.frame.radius)
			# The camera stands outside the whole mesh, so other parts can hide this one.
			var reach := c.distance_to(mesh_c) + mesh_r
			var cam_dist := r + reach
			var extra := {
				"node": int(node.id),
				"level": int(node.level),
				"tree": tree_path,
				"mesh_center": tree.center,
				"mesh_radius": mesh_r,
			}
			await _render_mesh(entry, out_abs.path_join(entry.name).path_join("node_%02d" % int(node.id)), [c, r],
					{"views": _node_views, "val": _node_val, "size": _node_size,
					"cam_dist": cam_dist, "near": 0.5 * r, "far": cam_dist + reach, "meta": extra})
			done += 1
		print("  %s: %d nodes, %.1f s" % [entry.name, tree.nodes.size() - 1, (Time.get_ticks_msec() - t) / 1000.0])
	print("render_dataset: %d nodes done in %.1f s, %d errors" % [done, (Time.get_ticks_msec() - started) / 1000.0, _errors])
	quit(1 if _errors > 0 else 0)


func _to_vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


## Finds every unique mesh of the scenes, with the materials its first instance draws it
## with. Instances of one prefab share their Mesh resource, so they come out once.
func _collect_meshes() -> Array:
	var by_mesh := {}
	var result := []
	var used_names := {}
	for scene_path in _scenes:
		var packed := load(scene_path) as PackedScene
		if packed == null:
			printerr("render_dataset: cannot load %s" % scene_path)
			_errors += 1
			continue
		var root := packed.instantiate()
		for node in root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh == null or not _wanted(mi, root):
				continue
			if by_mesh.has(mi.mesh):
				by_mesh[mi.mesh].nodes.append("%s:%s" % [scene_path, root.get_path_to(mi)])
				continue
			var materials := []
			for s in mi.mesh.get_surface_count():
				var m: Material = mi.material_override
				if m == null:
					m = mi.get_surface_override_material(s)
				if m == null:
					m = mi.mesh.surface_get_material(s)
				materials.append(m)
			var base := mi.mesh.resource_name if mi.mesh.resource_name != "" else String(mi.name)
			base = base.validate_filename().replace(" ", "_")
			var name := base
			var n := 2
			while used_names.has(name):
				name = "%s_%d" % [base, n]; n += 1
			used_names[name] = true
			var entry := {
				"name": name, "mesh": mi.mesh, "materials": materials,
				"nodes": ["%s:%s" % [scene_path, root.get_path_to(mi)]],
			}
			by_mesh[mi.mesh] = entry
			result.append(entry)
		root.free()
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


## The centre of the mesh's AABB and the distance of its farthest vertex from it.
func _object_frame(mesh: Mesh) -> Array:
	var aabb := mesh.get_aabb()
	var c := aabb.get_center()
	var r := 0.0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			r = maxf(r, v.distance_to(c))
	if r <= 0.0:
		r = aabb.size.length() * 0.5
	# A little margin, so the silhouette never touches the image border.
	return [c, r * 1.02]


func _directions(n_views: int, n_val: int) -> Array:
	var dirs := []
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n_views:
		var z := 1.0 - 2.0 * (i + 0.5) / n_views
		var ring := sqrt(maxf(0.0, 1.0 - z * z))
		var phi := golden * i
		dirs.append(Vector3(ring * cos(phi), z, ring * sin(phi)))
	# Held-out directions: uniform on the sphere, the same for every mesh and every run.
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for i in n_val:
		var z := rng.randf_range(-1.0, 1.0)
		var phi := rng.randf_range(0.0, TAU)
		var ring := sqrt(1.0 - z * z)
		dirs.append(Vector3(ring * cos(phi), z, ring * sin(phi)))
	return dirs


func _make_viewport(world: World3D, hdr: bool, layer: int, size: int) -> Array:
	var vp := SubViewport.new()
	vp.size = Vector2i(size, size)
	vp.world_3d = world
	vp.transparent_bg = true
	vp.use_hdr_2d = hdr
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.scaling_3d_scale = 1.0
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if not hdr:
		vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.cull_mask = layer
	vp.add_child(cam)
	cam.current = true
	root.add_child(vp)
	return [vp, cam]


## The override material of one surface for a data pass: the data shader, with the
## source material's culling and alpha cut so the silhouette matches the albedo pass.
func _data_material(source: Material, mode: int, c: Vector3, r: float) -> ShaderMaterial:
	var double_sided := false
	var use_alpha := false
	var cutoff := 0.5
	var tex: Texture2D = null
	var color := Color.WHITE
	var uv_scale := Vector3.ONE
	var uv_offset := Vector3.ZERO
	if source is BaseMaterial3D:
		var m := source as BaseMaterial3D
		double_sided = m.cull_mode == BaseMaterial3D.CULL_DISABLED
		if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			use_alpha = true
			if m.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
				cutoff = m.alpha_scissor_threshold
		tex = m.albedo_texture
		color = m.albedo_color
		uv_scale = m.uv1_scale
		uv_offset = m.uv1_offset
	elif source is ShaderMaterial:
		# Custom shaders: take the usual parameter names when they are there, and draw
		# both sides, since their culling cannot be read.
		var m := source as ShaderMaterial
		double_sided = true
		var t = m.get_shader_parameter("albedo_texture")
		if t is Texture2D:
			tex = t
		var cut = m.get_shader_parameter("alpha_cutoff")
		if cut != null:
			use_alpha = true
			cutoff = float(cut)
		var col = m.get_shader_parameter("base_color")
		if col is Color:
			color = col
	var mat := ShaderMaterial.new()
	mat.shader = _shader_both if double_sided else _shader_back
	mat.set_shader_parameter("mode", mode)
	mat.set_shader_parameter("center", c)
	mat.set_shader_parameter("radius", r)
	mat.set_shader_parameter("use_alpha", use_alpha)
	mat.set_shader_parameter("alpha_cutoff", cutoff)
	if tex != null:
		mat.set_shader_parameter("albedo_texture", tex)
	mat.set_shader_parameter("albedo_color", color)
	mat.set_shader_parameter("uv1_scale", uv_scale)
	mat.set_shader_parameter("uv1_offset", uv_offset)
	return mat


## Renders the mesh's views into `dir`. By default they are framed on its own bounding
## sphere; `frame` ([centre, radius]) and `opts` (views, val, size, cam_dist, near, far,
## and meta: more entries for views.json) frame a splat node instead.
func _render_mesh(entry: Dictionary, dir: String, frame: Array = [], opts: Dictionary = {}) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var mesh: Mesh = entry.mesh
	if frame.is_empty():
		frame = _object_frame(mesh)
	var c: Vector3 = frame[0]
	var r: float = frame[1]
	var n_views: int = opts.get("views", _views)
	var n_val: int = opts.get("val", _val)
	var size: int = opts.get("size", _size)
	var cam_dist: float = opts.get("cam_dist", 2.0 * r)
	var near: float = opts.get("near", 0.5 * r)
	var far: float = opts.get("far", 3.5 * r)

	var world := World3D.new()
	var passes := [
		_make_viewport(world, false, LAYER_ALBEDO, size),
		_make_viewport(world, true, LAYER_NORMAL, size),
		_make_viewport(world, true, LAYER_DEPTH, size),
	]
	var holder := Node3D.new()
	passes[0][0].add_child(holder)

	var albedo_mi := MeshInstance3D.new()
	albedo_mi.mesh = mesh
	albedo_mi.layers = LAYER_ALBEDO
	albedo_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for s in mesh.get_surface_count():
		albedo_mi.set_surface_override_material(s, entry.materials[s])
	holder.add_child(albedo_mi)

	var data_materials := []  # one list of surface materials per data pass
	for mode in 2:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.layers = LAYER_NORMAL if mode == 0 else LAYER_DEPTH
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mats := []
		for s in mesh.get_surface_count():
			var mat := _data_material(entry.materials[s], mode, c, r)
			mi.set_surface_override_material(s, mat)
			mats.append(mat)
		data_materials.append(mats)
		holder.add_child(mi)

	var views := []
	var dirs := _directions(n_views, n_val)
	for i in dirs.size():
		var d: Vector3 = dirs[i]
		var up := Vector3.UP if absf(d.y) < 0.99 else Vector3.BACK
		var xform := Transform3D.IDENTITY.translated(c + d * cam_dist).looking_at(c, up)
		for p in passes:
			var cam: Camera3D = p[1]
			cam.size = 2.0 * r
			cam.near = near
			cam.far = far
			cam.global_transform = xform
		for mats in data_materials:
			for mat: ShaderMaterial in mats:
				mat.set_shader_parameter("view_dir", d)
		await RenderingServer.frame_post_draw
		# One more frame, so the camera moves and uniforms set above are certainly in it.
		await RenderingServer.frame_post_draw

		var tag := "%04d" % i
		_save(passes[0][0].get_texture().get_image(), dir.path_join("albedo_%s.png" % tag), false)
		_save(passes[1][0].get_texture().get_image(), dir.path_join("normal_%s.exr" % tag), true)
		_save(passes[2][0].get_texture().get_image(), dir.path_join("depth_%s.exr" % tag), true)
		views.append({
			"index": i,
			"split": "train" if i < n_views else "val",
			"d": [d.x, d.y, d.z],
			"right": _vec(xform.basis.x),
			"up": _vec(xform.basis.y),
		})

	var meta := {
		"mesh_name": entry.name,
		"mesh": mesh.resource_path,
		"nodes": entry.nodes,
		"materials": entry.materials.map(func(m): return m.resource_path if m != null else ""),
		"center": _vec(c),
		"radius": r,
		"size": size,
		"train_views": n_views,
		"val_views": n_val,
		"normal": "object-space unit normal, raw, in normal_NNNN.exr RGB; 0 where not covered",
		"depth": "dot(pos - center, d) / radius in depth_NNNN.exr R; 0 where not covered",
		"albedo": "albedo_NNNN.png sRGB, unshaded; alpha = coverage",
		"pixel_ray": "p = center + radius * (u * right + v * up), u = 2 (i + 0.5) / size - 1, v = 1 - 2 (j + 0.5) / size; direction -d",
		"views": views,
	}
	meta.merge(opts.get("meta", {}))
	var f := FileAccess.open(dir.path_join("views.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(meta, "\t"))
	f.close()

	for p in passes:
		p[0].queue_free()
	await process_frame


func _save(image: Image, path: String, exr: bool) -> void:
	var err := image.save_exr(path, false) if exr else image.save_png(path)
	if err != OK:
		printerr("render_dataset: cannot write %s (%s)" % [path, error_string(err)])
		_errors += 1


func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]
