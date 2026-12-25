extends SceneTree
## Checks FractalObject, looks at it and times it. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/object_test.gd -- <mode> [--out <dir>] [--seconds <n>]
##
## Modes (default --out res://Screenshots/raymarch_object):
##   check      what the node promises of its materials, collider and signals; fails if any
##              does not hold
##   intensity  a box, a torus and a carved model from plain to carved: intensity.png
##   meet       plain bars through a carved box and before it, each shading the other: meet.png
##   motion     the demo from a still camera for 2 s, <out>/still/, and walking up to the
##              column that carves itself, <out>/walk/: frames for motion.py. Needs Godot's
##              --fixed-fps 60
##   bench      GPU ms of the demo's shots with the objects as they are, as plain meshes, and
##              hidden: the fastest frame of many short bursts taken in turn, which is the one
##              least disturbed by other programs: object_bench.json

const DEMO := "res://Scenes/Experiments/RayMarchObject/RuinsVista/RuinsVista.tscn"
const ViewScaling := preload("res://Tools/view_scaling.gd")
const PRESETS := "res://Experiments/RayMarch/presets"
const SIZE := Vector2i(1920, 1080)

var _out := "res://Screenshots/raymarch_object"
var _seconds := 40.0
var _failed := 0


func _initialize() -> void:
	var mode := "check"
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1].trim_suffix("/"); i += 1
			"--seconds":
				_seconds = float(args[i + 1]); i += 1
			_:
				mode = args[i]
		i += 1
	_out = ProjectSettings.globalize_path(_out)
	if mode != "check":
		DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	match mode:
		"check":
			await _check()
		"intensity":
			await _intensity()
		"meet":
			await _meet()
		"motion":
			await _motion()
		"bench":
			await _bench()
		_:
			printerr("object_test: no mode %s" % mode)
			_failed = 1
	quit(1 if _failed else 0)


func _view(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


func _picture(vp: SubViewport, frames := 6) -> Image:
	for f in frames:
		await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()


func _holds(what: String, yes: bool) -> void:
	print("object_test: %s  %s" % ["ok    " if yes else "FAILED", what])
	_failed += int(not yes)


## A lit stage with a camera 4 m before its middle.
func _stage(size: Vector2i) -> SubViewport:
	var vp := _view(size)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.5, 0.6, 0.7)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.65, 0.7)
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.shadow_enabled = true
	vp.add_child(sun)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 4)
	cam.fov = 40.0
	vp.add_child(cam)
	return vp


func _object(mesh: Mesh, preset: String) -> FractalObject:
	var o := FractalObject.new()
	if mesh is PrimitiveMesh:
		var own := StandardMaterial3D.new()
		own.albedo_color = Color(0.7, 0.45, 0.3)
		mesh.material = own
	o.mesh = mesh
	o.preset = load("%s/%s.tres" % [PRESETS, preset])
	o.cell = 0.5
	o.shell_depth = 0.25
	return o


## How much two pictures differ: the mean over the pixels, of 255.
func _off(a: Image, b: Image) -> float:
	return a.compute_image_metrics(b, false).mean


## The brightness of a picture's middle.
func _middle(of: Image) -> float:
	var size := of.get_size() / 4
	var part := of.get_region(Rect2i(size + size / 2, size))
	var sum := 0.0
	for y in size.y:
		for x in size.x:
			sum += part.get_pixel(x, y).get_luminance()
	return sum / (size.x * size.y)


func _check() -> void:
	var vp := _stage(Vector2i(320, 320))
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 1.6
	var plain := MeshInstance3D.new()
	plain.mesh = box
	plain.rotation_degrees = Vector3(20, 30, 0)
	vp.add_child(plain)
	var o := _object(box, "menger")
	o.rotation_degrees = plain.rotation_degrees
	var plain_picture := await _picture(vp)
	plain.hide()
	vp.add_child(o)
	var carved := await _picture(vp)
	_holds("it is carved as soon as it is in the tree", _off(carved, plain_picture) > 3.0)
	_holds("its properties keep the mesh's own material", o.get_active_material(0) == box.material and o.get_surface_override_material(0) == null)
	o.intensity = 0.0
	_holds("intensity 0 is the plain mesh, exactly", _off(await _picture(vp), plain_picture) == 0.0)
	o.intensity = 0.004
	var low := _off(await _picture(vp), plain_picture)
	_holds("and just above it, nearly (%.2f of 255)" % low, low < 1.5)
	o.intensity = 1.0
	_holds("back at 1 it is as before", _off(await _picture(vp), carved) == 0.0)

	var red := StandardMaterial3D.new()
	red.albedo_color = Color.RED
	o.material_override = red
	o.build()
	_holds("a material_override is its colour, not a cover", o.get_carved_material().get_shader_parameter("color_surface").is_equal_approx(Color.RED)
			and _off(await _picture(vp), carved) > 1.0)
	o.material_override = null

	var before := o.get_carved_material()
	o.mesh = SphereMesh.new()
	await process_frame
	_holds("a new mesh gets a new material", o.get_carved_material() != before and o.get_carved_material().shader.resource_path.contains("sphere"))
	before = o.get_carved_material()
	(o.mesh as SphereMesh).radius = 0.8
	(o.mesh as SphereMesh).height = 1.6
	await process_frame
	_holds("so does a mesh that changed", o.get_carved_material() != before and is_equal_approx(o.get_carved_material().get_shader_parameter("solid").x, 0.8))
	var own_preset := o.preset.duplicate() as RayMarchPreset
	o.preset = own_preset
	await process_frame
	before = o.get_carved_material()
	own_preset.iterations = 2
	own_preset.emit_changed()
	await process_frame
	_holds("and a preset that says it changed", o.get_carved_material() != before and o.get_carved_material().get_shader_parameter("iterations") == 2.0)
	o.preset = load(PRESETS + "/overgrown.tres")
	o.pattern_seed = 0.2
	var one := await _picture(vp)
	o.pattern_seed = 0.7
	_holds("the seed makes one object differ from another", _off(await _picture(vp), one) > 1.0)

	# Overgrown drifts with place, by its seed: moving must not change it. The camera goes along.
	one = await _picture(vp)
	var cam := vp.get_camera_3d()
	o.position += Vector3(7, 0, 3)
	cam.position += Vector3(7, 0, 3)
	var moved := _off(await _picture(vp), one)
	_holds("moving it leaves its pattern alone (%.2f of 255)" % moved, moved < 0.5)
	o.position -= Vector3(7, 0, 3)
	cam.position -= Vector3(7, 0, 3)
	o.preset = load(PRESETS + "/menger.tres")
	one = await _picture(vp)
	o.scale = Vector3.ONE * 3.0
	cam.position *= 3.0
	var scaled := _off(await _picture(vp), one)
	_holds("scaled evenly, it looks the same from as much farther (%.2f of 255)" % scaled, scaled < 1.5)
	o.scale = Vector3.ONE
	cam.position /= 3.0

	# A slab between it and the sun, seen by the shadow map alone. It should darken the carved
	# solid about as much as the plain one.
	var slab := MeshInstance3D.new()
	slab.mesh = BoxMesh.new()
	slab.mesh.size = Vector3(1.5, 0.1, 1.5)
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	slab.position = Vector3(0.44, 0.64, 0.63) * 1.6
	vp.add_child(slab)
	var kept: Array[float] = []
	for how in [1.0, 0.0]:
		o.intensity = how
		slab.show()
		var shaded := _middle(await _picture(vp))
		slab.hide()
		kept.append(shaded / _middle(await _picture(vp)))
	slab.free()
	o.intensity = 1.0
	_holds("another mesh's shadow falls on it, leaving %.0f%% of its light, and %.0f%% of the plain mesh's" % [kept[0] * 100.0, kept[1] * 100.0],
			kept[0] < 0.9 and absf(kept[0] - kept[1]) < 0.15)
	ViewScaling.tell_shaders(vp, "fsr2", 0.5)
	var told: float = o.get_carved_material().get_shader_parameter("view_scale")
	ViewScaling.tell_shaders(vp, "fsr1", 0.5)
	_holds("the menu's U key reaches it", told == 0.5 and o.get_carved_material().get_shader_parameter("view_scale") == 1.0)
	var twin := o.duplicate() as FractalObject
	vp.add_child(twin)
	_holds("a copy has a material of its own", twin.get_carved_material() != null and twin.get_carved_material() != o.get_carved_material())
	twin.free()
	var packed := PackedScene.new()
	packed.pack(o)
	_holds("a saved scene has none of the carved materials", not range(packed.get_state().get_node_property_count(0)).any(
			func(p: int) -> bool: return packed.get_state().get_node_property_value(0, p) is ShaderMaterial))
	var prop := (load("res://Prefabs/Prop/Skull/EA04_Prop_Skull_01a.tscn") as PackedScene).instantiate()
	o.mesh = (prop.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	await process_frame
	_holds("a mesh without a formula or a field stays plain, and says so", o.get_carved_material() == null and o._get_configuration_warnings().size() == 1)
	o.field = RayMarchField.of(o.mesh)
	await process_frame
	_holds("with its field it is carved", o.get_carved_material() != null and o._get_configuration_warnings().is_empty())
	prop.free()
	vp.free()
	await _check_colliders()
	print("object_test: %d failed" % _failed)


func _check_colliders() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var alone := _object(BoxMesh.new(), "menger")
	alone.collider = true
	world.add_child(alone)
	await physics_frame
	await physics_frame
	var space := world.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(Vector3(0, 5, 0), Vector3(0, -5, 0))
	var hit := space.intersect_ray(ray)
	_holds("on its own it has a body", not hit.is_empty() and is_equal_approx(hit.position.y, 0.5))
	alone.position.y = 1.0
	await physics_frame
	await physics_frame
	hit = space.intersect_ray(ray)
	_holds("which moves with it", not hit.is_empty() and is_equal_approx(hit.position.y, 1.5))
	var ball := RigidBody3D.new()
	var o := _object(SphereMesh.new(), "menger")
	o.collider = true
	ball.add_child(o)
	ball.position = Vector3(0, 4, 0)
	world.add_child(ball)
	for f in 120:
		await physics_frame
	_holds("under a RigidBody3D it is that body's shape, which lands on the other (at %.2f m)" % ball.position.y,
			ball.get_shape_owners().size() == 1 and absf(ball.position.y - 2.0) < 0.05)
	o.free()
	await process_frame
	await process_frame
	_holds("and goes when the object does", ball.get_shape_owners().is_empty())
	world.free()

	var demo := (load(DEMO) as PackedScene).instantiate()
	root.add_child(demo)
	var pushed := demo.get_node("Fractals/PushMe") as RigidBody3D
	for f in 180:
		await physics_frame
	var rest := pushed.position
	_holds("the demo's box has landed (at %.2f m)" % rest.y, absf(rest.y - 0.6) < 0.05)
	var walker := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	walker.add_child(shape)
	walker.position = Vector3(rest.x, 1.05, rest.z + 3.0)
	demo.add_child(walker)
	for f in 120:
		walker.velocity = Vector3(0, 0, -2)
		walker.move_and_slide()
		await physics_frame
	_holds("a walker pushes it (%.2f m)" % (rest.z - pushed.position.z), rest.z - pushed.position.z > 0.3)
	demo.free()


func _meet() -> void:
	var vp := _stage(Vector2i(960, 720))
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 1.4
	var o := _object(box, "menger")
	o.cell = 0.7
	o.shell_depth = 0.35
	o.rotation_degrees = Vector3(15, 30, 0)
	vp.add_child(o)
	var ground := MeshInstance3D.new()
	ground.mesh = PlaneMesh.new()
	ground.mesh.size = Vector2(20, 20)
	ground.position.y = -1.0
	vp.add_child(ground)
	for at: Array in [[Vector3(0, 0.1, 0), Vector3(0, 0, 80)], [Vector3(0.66, 0.45, 1.04), Vector3(0, 0, 60)]]:
		var bar := MeshInstance3D.new()
		var rod := CylinderMesh.new()
		rod.top_radius = 0.1
		rod.bottom_radius = 0.1
		rod.height = 2.6
		bar.mesh = rod
		bar.position = at[0]
		bar.rotation_degrees = at[1]
		vp.add_child(bar)
	(await _picture(vp, 20)).save_png(_out.path_join("meet.png"))
	print("object_test: meet.png")


func _intensity() -> void:
	const TILE := Vector2i(320, 300)
	const STEPS := [0.0, 0.1, 0.25, 0.5, 0.75, 1.0]
	var skull := (load("res://Prefabs/Prop/Skull/EA04_Prop_Skull_01a.tscn") as PackedScene).instantiate()
	var skull_mesh := (skull.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	skull.free()
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 1.5
	var torus := TorusMesh.new()
	torus.inner_radius = 0.45
	torus.outer_radius = 1.2
	var sheet := Image.create_empty(TILE.x * STEPS.size(), TILE.y * 3, false, Image.FORMAT_RGB8)
	var vp := _stage(TILE)
	var row := 0
	for what: Array in [[box, "menger"], [torus, "ember"], [skull_mesh, "mandelbox_coral"]]:
		var o := _object(what[0], what[1])
		if row == 2:
			o.field = RayMarchField.of(o.mesh)
			o.cell = 0.15
			o.shell_depth = 0.04
			var bounds := o.mesh.get_aabb()
			o.scale = Vector3.ONE * 2.2 / bounds.get_longest_axis_size()
			o.position = -(Basis.from_euler(Vector3(0.4, 0.6, 0)) * bounds.get_center()) * o.scale.x
		o.rotation = Vector3(0.4, 0.6, 0)
		vp.add_child(o)
		for i in STEPS.size():
			o.intensity = STEPS[i]
			var got := await _picture(vp)
			got.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(got, Rect2i(Vector2i.ZERO, TILE), Vector2i(i, row) * TILE)
		o.free()
		row += 1
	sheet.save_png(_out.path_join("intensity.png"))
	print("object_test: intensity.png")


func _motion() -> void:
	var vp := _view(Vector2i(960, 540))
	var demo := (load(DEMO) as PackedScene).instantiate()
	vp.add_child(demo)
	var cam := demo.get_node("Shot_E_Fractals") as Camera3D
	cam.make_current()
	for walk in [false, true]:
		var folder := _out.path_join("walk" if walk else "still")
		DirAccess.make_dir_recursive_absolute(folder)
		var from := Vector3(1.5, 1.7, 28)
		var to := Vector3(4.2, 1.7, 17.5)
		var frames := 150 if walk else 120
		for i in frames:
			if walk:
				cam.position = from.lerp(to, i / float(frames - 1))
				cam.look_at(Vector3(5.2, 1.9, 15))
			await RenderingServer.frame_post_draw
			vp.get_texture().get_image().save_png(folder.path_join("%04d.png" % i))
	print("object_test: still/ and walk/ in %s" % _out)


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var vp := _view(SIZE)
	var demo := (load(DEMO) as PackedScene).instantiate()
	vp.add_child(demo)
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	# Let the box land, and every shader compile.
	for f in 240:
		await RenderingServer.frame_post_draw
	demo.process_mode = Node.PROCESS_MODE_DISABLED
	var objects: Array[FractalObject] = []
	for mi in demo.find_children("*", "MeshInstance3D", true, false):
		if mi is FractalObject:
			objects.append(mi)
	const SHOTS := ["Shot_A_Wide", "Shot_B_Gate", "Shot_C_Aerial", "Shot_E_Fractals", "Shot_F_Skull", "Shot_G_Near"]
	const CASES := ["hidden", "plain", "carved"]
	var least := {}
	for c in CASES:
		least[c] = {}
		for s in SHOTS:
			least[c][s] = INF
	var rounds := 0
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < _seconds * 1000.0:
		for s: String in SHOTS:
			(demo.get_node(s) as Camera3D).make_current()
			for c: String in CASES:
				for o in objects:
					o.visible = c != "hidden"
					o.intensity = float(c == "carved")
				for f in 9:
					await RenderingServer.frame_post_draw
					if f >= 4:
						least[c][s] = minf(least[c][s], RenderingServer.viewport_get_measured_render_time_gpu(rid))
		rounds += 1
	for c in CASES:
		for s in SHOTS:
			least[c][s] = snappedf(least[c][s], 0.01)
		print("object_test: %-7s " % c, least[c])
	print("object_test: %d rounds" % rounds)
	var f := FileAccess.open(_out.path_join("object_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(), "size": "%dx%d" % [SIZE.x, SIZE.y],
			"measured": "the fastest frame of %d bursts of 5, on a busy GPU" % rounds, "gpu_ms": least}, "\t") + "\n")
