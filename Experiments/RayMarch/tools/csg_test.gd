extends "res://Experiments/RayMarch/tools/raymarch_test.gd"
## Looks at and times the CSG prefabs and their map, as raymarch_test.gd does the single
## solids. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/csg_test.gd -- <mode> [--out <dir>] [--seconds <n>] [--floor <ms>]
##
## Modes (default --out res://Screenshots/raymarch_csg):
##   sheet     every prefab without its fractals, and below that with them: prefabs.png
##   overstep  how many pixels of the map's shots change when the steps are a quarter as
##             long, and pictures of those: overstep_<shot>.png, _short.png and _off.png
##   steps     the step count of each shot as a heat map: steps_<shot>.png
##   closeup   the camera 25 cm from the gate's wall: closeup.png
##   bench     GPU ms of the map: plain meshes, the uncarved solids marched, as saved, and as
##             saved with the plain meshes' shadows: csg_bench.json. Timed in quiet bursts,
##             see raymarch_test.gd; --floor is the plain map's own GPU ms.

const MAP := "res://Scenes/Experiments/RayMarchCsg/Citadel/Citadel.tscn"
const PREFABS := "res://Experiments/RayMarch/prefabs"
const SHOTS: PackedStringArray = ["Shot_A_Gate", "Shot_B_Hall", "Shot_C_Aerial", "Shot_D_Bridge", "Shot_E_Dome", "Shot_Closeup"]
const TILE := Vector2i(640, 440)


func _initialize() -> void:
	_out = "res://Screenshots/raymarch_csg"
	super()


func _run() -> void:
	await process_frame
	match _mode:
		"sheet":
			await _prefab_sheet()
		"overstep":
			await _map_overstep()
		"steps":
			var vp := _viewport(FULL)
			_set_all(_map(vp), "debug_view", 1)
			await _each_shot(vp, "steps_%s.png")
		"closeup":
			var vp := _viewport(FULL)
			(_map(vp).get_node("Shot_Closeup") as Camera3D).make_current()
			await _shot(vp, "closeup.png")
		"bench":
			await _map_bench()
		_:
			printerr("csg_test: no mode %s" % _mode)
			quit(2)
			return
	quit(0)


func _map(vp: SubViewport) -> Node:
	var scene := (load(MAP) as PackedScene).instantiate()
	# Copies of the materials, which the views share otherwise.
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		mi.material_override = mi.material_override.duplicate()
	vp.add_child(scene)
	var cam := Camera3D.new()
	cam.name = "Shot_Closeup"
	cam.fov = 60.0
	cam.near = 0.02
	scene.add_child(cam)
	cam.position = Vector3(2.9, 1.7, 23.45)
	cam.look_at(cam.position + Vector3(0.35, 0.1, -1.0))
	return scene


func _each_shot(vp: SubViewport, file: String) -> void:
	for s in SHOTS:
		(vp.get_child(0).get_node(s) as Camera3D).make_current()
		await _shot(vp, file % s.trim_prefix("Shot_"))


## Every solid whole, and still marched: no levels at all, nor a shell to show the cells in.
func _uncarve(under: Node) -> void:
	for m: ShaderMaterial in _materials(under):
		for u in m.shader.get_shader_uniform_list():
			if u.name == "iterations" or u.name.ends_with("_iterations") and u.name != "shadow_iterations":
				m.set_shader_parameter(u.name, 0.0)
			elif u.name.ends_with("shell_depth"):
				m.set_shader_parameter(u.name, 1e-4)


func _prefab_sheet() -> void:
	var vp := _viewport(TILE)
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	scene.get_node("Blocks").free()
	scene.get_node("Props").free()
	var cam := Camera3D.new()
	cam.fov = 32.0
	scene.add_child(cam)
	cam.make_current()
	var titles := DirAccess.get_directories_at(PREFABS)
	var sheet := Image.create_empty(TILE.x * 3, TILE.y * 2 * ceili(titles.size() / 3.0), false, Image.FORMAT_RGB8)
	for i in titles.size():
		var node := (load("%s/%s/%s.tscn" % [PREFABS, titles[i], titles[i]]) as PackedScene).instantiate() as Node3D
		scene.add_child(node)
		var mi := node.get_node("Hull") as MeshInstance3D
		var box := mi.get_aabb()
		var carved := mi.material_override
		var from := Vector3(-0.6, 0.45, -1.0) if titles[i] == "stairs" else Vector3(0.6, 0.4, 1.0)
		cam.position = box.get_center() + from.normalized() * box.size.length() * 1.75
		cam.look_at(box.get_center())
		for row in 2:
			mi.material_override = carved.duplicate()
			if row == 0:
				_uncarve(node)
			for f in 8:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, TILE), Vector2i(i % 3, i / 3 * 2 + row) * TILE)
		node.free()
	sheet.save_png(ProjectSettings.globalize_path(_out).path_join("prefabs.png"))
	print("csg_test: prefabs.png: ", ", ".join(titles))


func _map_overstep() -> void:
	var vp := _viewport(Vector2i(960, 540))
	var scene := _map(vp)
	# Still, and without the shadows' own cap on steps.
	for m: ShaderMaterial in _materials(scene):
		m.set_shader_parameter("shadow_steps", 1000)
		for u in m.shader.get_shader_uniform_list():
			if u.name.contains("speed"):
				m.set_shader_parameter(u.name, 0.0)
	var got := {}
	for short in [false, true]:
		if short:
			for m: ShaderMaterial in _materials(scene):
				m.set_shader_parameter("relaxation", 0.25 * float(m.get_shader_parameter("relaxation")))
				m.set_shader_parameter("max_steps", 1000)
		for s in SHOTS:
			(scene.get_node(s) as Camera3D).make_current()
			for f in 8:
				await RenderingServer.frame_post_draw
			got[[s, short]] = vp.get_texture().get_image()
	for s in SHOTS:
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
		print("csg_test: overstep %-14s %5d pixels off, %.2f%%" % [s, off, 100.0 * off / (a.get_width() * a.get_height())])


func _map_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var views := []
	for c in ["plain", "uncarved", "saved", "saved_shadow_mesh"]:
		var vp := _viewport(FULL)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var scene := _map(vp)
		match c:
			"plain":
				for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
					var color: Variant = mi.material_override.get_shader_parameter("g0_color_surface")
					var mat := StandardMaterial3D.new()
					mat.albedo_color = color if color != null else Color(0.62, 0.62, 0.6)
					mat.roughness = 0.9
					mi.material_override = mat
			"uncarved":
				_uncarve(scene)
			"saved_shadow_mesh":
				_set_all(scene, "shadow_mode", 2)
		views.append([c, vp, scene])
	await _time_views(views, SHOTS, "csg_bench.json")
