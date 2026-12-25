extends "res://Experiments/RayMarch/tools/raymarch_test.gd"
## Looks at and times the carved models of PropShowcase, as raymarch_test.gd does the solids.
## Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/mesh_test.gd -- <mode> [--out <dir>] [--only <mesh>,<mesh>] [--preset <name>] [--fields <dir>] [--seconds <n>] [--floor <ms>]
##
## Modes (default --out res://Screenshots/raymarch_mesh):
##   sheet     every model plain, its field alone (nothing carved), carved, and with the
##             vertices of a finely cut mesh pushed in instead: props.png. --only picks
##             models, --rows of those four, --tile the size of each picture in pixels, and
##             --preset gives them all one preset
##   fields    models carved by fields of 48, 64 and 96 texels, baked into <--fields>/48 and
##             so on by bake_fields.gd: fields.png
##   overstep  how many pixels of the shots change when the steps are a quarter as long, and
##             pictures of those: overstep_<shot>.png, _short.png and _off.png
##   steps     the step count of each shot as a heat map: steps_<shot>.png
##   closeup   the camera 25 cm from the tower's wall: closeup.png
##   motion    a second of a slow sideways move past the small props: motion/. Give it a
##             scratch --out and Godot's own --fixed-fps 60 before the "--", for motion.py
##   bench     GPU ms of the scene: plain, the fields marched but not carved, as saved, as
##             saved with the plain meshes' shadows, and with vertices pushed in, of a
##             coarse and a finely cut mesh:
##             mesh_bench.json. Timed in quiet bursts, see raymarch_test.gd; --floor is the
##             plain scene's own GPU ms.

const PROP_SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const PROP_SHOTS: PackedStringArray = ["Shot_A_Overview", "Shot_B_Raft", "Shot_C_Bus", "Shot_D_Low", "Shot_Closeup"]
## The longest edge of the finely cut mesh, as a part of the model's longest side; and of a
## coarser one, to compare its cost.
const FINE := 1.0 / 160.0
const COARSE := 1.0 / 60.0

var _only_props: PackedStringArray = []
var _triangles := 0
var _fields_dir := ""
var _tile := Vector2i(400, 400)
var _rows: PackedStringArray = ["plain", "uncarved", "carved", "vertex"]


func _initialize() -> void:
	_out = "res://Screenshots/raymarch_mesh"
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		if args[i] == "--only":
			_only_props = args[i + 1].split(",", false)
		elif args[i] == "--fields":
			_fields_dir = args[i + 1].trim_suffix("/")
		elif args[i] == "--tile":
			_tile = Vector2i.ONE * int(args[i + 1])
		elif args[i] == "--rows":
			_rows = args[i + 1].split(",", false)
	# The first bare word is the mode; the parent would take the last.
	var mode := args[0] if args.size() else ""
	super()
	_mode = mode


func _run() -> void:
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	match _mode:
		"sheet":
			await _prop_sheet()
		"fields":
			await _field_sheet()
		"overstep":
			await _props_overstep()
		"steps":
			var vp := _viewport(FULL)
			var scene := _props(vp, "carved")
			_set_all(scene, "debug_view", 1)
			for s in PROP_SHOTS:
				(scene.get_node(s) as Camera3D).make_current()
				await _shot(vp, "steps_%s.png" % s.trim_prefix("Shot_"))
		"closeup":
			var vp := _viewport(FULL)
			(_props(vp, "carved").get_node("Shot_Closeup") as Camera3D).make_current()
			await _shot(vp, "closeup.png")
		"motion":
			await _props_motion()
		"bench":
			await _props_bench()
		_:
			printerr("mesh_test: no mode %s" % _mode)
			quit(2)
			return
	quit(0)


## The surfaces' materials, where the solids have one for the whole mesh.
func _materials(under: Node) -> Array:
	var mats := []
	for mi: MeshInstance3D in under.find_children("*", "MeshInstance3D", true, false):
		for s in mi.get_surface_override_material_count():
			if mi.get_surface_override_material(s) is ShaderMaterial:
				mats.append(mi.get_surface_override_material(s))
	return mats


## PropShowcase, "plain", "uncarved", "carved", "vertex" or "vertex_coarse", with a camera near the tower.
func _props(vp: SubViewport, how: String) -> Node:
	var scene := (load(PROP_SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		_make(mi, how)
	var cam := Camera3D.new()
	cam.name = "Shot_Closeup"
	cam.fov = 60.0
	cam.near = 0.02
	scene.add_child(cam)
	# Where a level line from the front meets the tower's wall, and 25 cm back from there.
	var wall := _wall(scene.find_child("EA04_Bld_Tower_Main_01a", true, false), Vector3(2.0, 1.7, 0.0))
	cam.position = wall + Vector3(0, 0, 0.25)
	cam.look_at(cam.position + Vector3(0.35, 0.1, -1.0))
	return scene


func _wall(prop: Node, from: Vector3) -> Vector3:
	var best := Vector3(from.x, from.y, -INF)
	for mi: MeshInstance3D in prop.find_children("*", "MeshInstance3D", true, false) + ([prop] if prop is MeshInstance3D else []):
		var faces := mi.mesh.get_faces()
		for k in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.ray_intersects_triangle(from, Vector3.FORWARD, mi.global_transform * faces[k],
					mi.global_transform * faces[k + 1], mi.global_transform * faces[k + 2])
			if hit != null and hit.z > best.z:
				best = hit
	return best


func _make(mi: MeshInstance3D, how: String, field: RayMarchField = null) -> void:
	if how == "plain" or not Apply.carve_model(mi, _presets[0] if _presets.size() else "", field):
		return
	match how:
		"uncarved":
			for s in mi.get_surface_override_material_count():
				var m := mi.get_surface_override_material(s) as ShaderMaterial
				if m != null:
					m.set_shader_parameter("iterations", 0.0)
					m.set_shader_parameter("shell_depth", 1e-4)
		"vertex", "vertex_coarse":
			var mats := []
			for s in mi.mesh.get_surface_count():
				mats.append(mi.get_active_material(s))
				if mats[s] is ShaderMaterial:
					var path: String = mats[s].shader.resource_path
					mats[s].shader = load(path.replace("_mapped", "").replace(".gdshader", "_vertex.gdshader"))
			mi.mesh = _finer(mi.mesh, FINE if how == "vertex" else COARSE)
			for s in mats.size():
				mi.set_surface_override_material(s, mats[s])


## The mesh with every edge halved until it is short enough. Which edges are cut depends on
## nothing but the edge, so the two triangles at one always agree and no gap opens.
func _finer(mesh: Mesh, edge: float) -> ArrayMesh:
	var longest := pow(mesh.get_aabb().get_longest_axis_size() * edge, 2.0)
	var fine := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var u: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var todo: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var done := PackedInt32Array()
		var middles := {}
		while todo.size():
			var next := PackedInt32Array()
			for k in range(0, todo.size(), 3):
				var t := [todo[k], todo[k + 1], todo[k + 2]]
				var m := [-1, -1, -1]
				var cuts := 0
				for e in 3:
					var a: int = t[e]
					var b: int = t[(e + 1) % 3]
					if v[a].distance_squared_to(v[b]) <= longest:
						continue
					cuts += 1
					var key := Vector2i(mini(a, b), maxi(a, b))
					if not middles.has(key):
						middles[key] = v.size()
						v.append((v[a] + v[b]) * 0.5)
						n.append((n[a] + n[b]).normalized())
						u.append((u[a] + u[b]) * 0.5)
					m[e] = middles[key]
				if cuts == 0:
					done.append_array(t)
				elif cuts == 3:
					next.append_array([t[0], m[0], m[2], m[0], t[1], m[1], m[2], m[1], t[2], m[0], m[1], m[2]])
				else:
					# Turn it so that the first edge is cut and, of two, the second as well.
					while not (m[0] >= 0 and (cuts == 1 or m[1] >= 0)):
						t = [t[1], t[2], t[0]]
						m = [m[1], m[2], m[0]]
					next.append_array([m[0], t[1], m[1] if cuts == 2 else t[2]])
					if cuts == 2:
						next.append_array([t[0], m[0], m[1], t[0], m[1], t[2]])
					else:
						next.append_array([t[0], m[0], t[2]])
			todo = next
		var out := []
		out.resize(Mesh.ARRAY_MAX)
		out[Mesh.ARRAY_VERTEX] = v
		out[Mesh.ARRAY_NORMAL] = n
		out[Mesh.ARRAY_TEX_UV] = u
		out[Mesh.ARRAY_INDEX] = done
		fine.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		fine.surface_set_material(s, mesh.surface_get_material(s))
		_triangles += done.size() / 3
	return fine


## The models one by one before a camera: each call of `each` gets [title, instance maker].
func _tiles(file: String, titles: PackedStringArray, rows: Array, draw: Callable) -> void:
	var vp := _viewport(_tile)
	var scene := (load(PROP_SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	var sources := {}
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		sources[RayMarchField.name_of(mi.mesh)] = mi.duplicate()
	scene.get_node("Props").free()
	var cam := Camera3D.new()
	cam.fov = 28.0
	scene.add_child(cam)
	cam.make_current()
	var sheet := Image.create_empty(_tile.x * titles.size(), _tile.y * rows.size(), false, Image.FORMAT_RGB8)
	for i in titles.size():
		for row in rows.size():
			var mi: MeshInstance3D = sources[titles[i]].duplicate()
			scene.add_child(mi)
			mi.transform = Transform3D.IDENTITY
			draw.call(mi, rows[row])
			var box := mi.mesh.get_aabb()
			mi.position.y = -minf(box.position.y, 0.0)
			var middle := mi.position + box.get_center()
			cam.position = middle + Vector3(0.6, 0.45, 1.0).normalized() * box.size.length() * 2.1
			cam.look_at(middle)
			for f in 8:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, _tile), Vector2i(i, row) * _tile)
			mi.free()
	for t in sources:
		sources[t].free()
	vp.free()
	sheet.save_png(ProjectSettings.globalize_path(_out).path_join(file))
	print("mesh_test: %s, from the left: %s" % [file, ", ".join(titles)])


func _titles() -> PackedStringArray:
	return _only_props if _only_props.size() else PackedStringArray(Apply.PROPS.keys())


func _prop_sheet() -> void:
	await _tiles("props.png", _titles(), _rows, _make)


func _field_sheet() -> void:
	var titles := _only_props if _only_props.size() else PackedStringArray(["EA04_Prop_Barrel_01a", "EA04_Prop_Skull_01a",
			"EA04_Prop_cauldron_01a", "EA04_Env_Tree_Trunk_01b", "EA04_Wehicule_Raft_01a", "EA04_Bld_Tower_Main_01a"])
	await _tiles("fields.png", titles, ["48", "64", "96"], func(mi: MeshInstance3D, texels: String) -> void:
		_make(mi, "carved", load("%s/%s/%s.tres" % [_fields_dir, texels, RayMarchField.name_of(mi.mesh)])))


func _props_overstep() -> void:
	var vp := _viewport(Vector2i(960, 540))
	var scene := _props(vp, "carved")
	# Not to compare the shadows' own cap on steps.
	_set_all(scene, "shadow_steps", 1000)
	var got := {}
	for short in [false, true]:
		if short:
			for m: ShaderMaterial in _materials(scene):
				m.set_shader_parameter("relaxation", 0.25 * float(m.get_shader_parameter("relaxation")))
				m.set_shader_parameter("max_steps", 1000)
		for s in PROP_SHOTS:
			(scene.get_node(s) as Camera3D).make_current()
			for f in 8:
				await RenderingServer.frame_post_draw
			got[[s, short]] = vp.get_texture().get_image()
	for s in PROP_SHOTS:
		var a: Image = got[[s, false]]
		var b: Image = got[[s, true]]
		var marks := Image.create_empty(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8)
		var off := 0
		for y in a.get_height():
			for x in a.get_width():
				var p := a.get_pixel(x, y)
				var q := b.get_pixel(x, y)
				if maxf(absf(p.r - q.r), maxf(absf(p.g - q.g), absf(p.b - q.b))) > 0.12:
					off += 1
					marks.set_pixel(x, y, Color.WHITE)
		var base := ProjectSettings.globalize_path(_out).path_join("overstep_" + s.trim_prefix("Shot_"))
		a.save_png(base + ".png")
		b.save_png(base + "_short.png")
		marks.save_png(base + "_off.png")
		print("mesh_test: overstep %-16s %5d pixels off, %.2f%%" % [s, off, 100.0 * off / (a.get_width() * a.get_height())])


func _props_motion() -> void:
	var dir := ProjectSettings.globalize_path(_out).path_join("motion")
	DirAccess.make_dir_recursive_absolute(dir)
	var vp := _viewport(_size)
	var scene := _props(vp, "carved")
	var cam := scene.get_node("Shot_D_Low") as Camera3D
	cam.make_current()
	var from := cam.position
	for f in range(-8, 60):
		cam.position = from + cam.basis.x * maxi(f, 0) * 0.02
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	print("mesh_test: motion")


func _props_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var views := []
	for c in ["plain", "uncarved", "carved", "carved_shadow_mesh", "vertex_coarse", "vertex"]:
		_triangles = 0
		var vp := _viewport(FULL)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var scene := _props(vp, c.trim_suffix("_shadow_mesh"))
		if c.ends_with("_shadow_mesh"):
			_set_all(scene, "shadow_mode", 2)
		if _triangles > 0:
			print("mesh_test: %s: the models cut into %d triangles" % [c, _triangles])
		views.append([c, vp, scene])
	await _time_views(views, PROP_SHOTS, "mesh_bench.json")
