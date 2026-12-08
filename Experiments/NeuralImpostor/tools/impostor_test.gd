extends SceneTree
## Looks at the neural impostors in PropShowcase's light and times them.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- orbit [--prop <name>] [--out <dir>] [--no-occupancy] [--weights <root>] [--no-conservative] [--impostor-no-prepass] [--no-prepass]
##   godot --path . -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench [--out <dir>] [--weights <root>] [--no-prepass]
##
## --weights takes the impostors' networks from another weights root than
## NeuralImpostor.WEIGHTS_ROOT, for example res://Experiments/NeuralImpostor/weights_w32
## for the 32-wide nets. Give such a run its own --out, as both modes write fixed names.
## --no-conservative draws the impostors without render_mode depth_behind
## (NeuralImpostor.conservative_depth). --no-prepass turns Godot's depth prepass off for
## the run (rendering/driver/depth_prepass/enable): the impostor's network then runs once
## per covered pixel instead of twice. --impostor-no-prepass leaves only the impostors out
## of the prepass (NeuralImpostor.depth_prepass, render_mode depth_prepass_disabled), the
## rest of the scene keeping it. Unlike the node, whose default is out, this tool draws
## the impostors in the prepass unless given that flag, so its times compare with earlier
## runs; bench times both either way. depth_behind only works on Vulkan, so bench with
## --rendering-driver vulkan; the project's Windows driver is D3D12.
##
## orbit: PropShowcase's ground, sky and sun, one prop (default EA04_Prop_Barrel_01a) with
## its impostor beside it (the real mesh on the left) and a shadowed point light, seen
## from an orbit of 36 cameras: 24 low, 12 high. Writes orbit_<prop>.png (a contact
## sheet, row by row) and orbit_<prop>_close.png (one 1920x1080 frame) to --out
## (default res://Screenshots/neural_impostor). --no-occupancy runs the network on every
## ray inside the sphere, for comparing with the occupancy test on (build_occupancy.py).
##
## bench: GPU time at 1920x1080, vsync off, of (a) one impostor filling the screen
## against the real mesh in its place and an empty frame, and (b) PropShowcase from its
## Shot_* cameras with every prop as itself and as impostors. Each impostor case is also
## timed casting no shadow, with the occupancy test off, without depth_behind and out of
## the depth prepass. Writes shader_bench.json, bench_fullscreen.png, and each Shot_* with
## the impostors in and out of the prepass, propshowcase_<shot>.png and
## propshowcase_<shot>_no_prepass.png, to compare their SSAO.

const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
const SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const FRAME := Vector2i(640, 360)
const FULL := Vector2i(1920, 1080)
const WARMUP_S := 1.0
const MEASURE_S := 3.0

var _mode := ""
var _prop := "EA04_Prop_Barrel_01a"
var _out := "res://Screenshots/neural_impostor"
var _errors := 0
var _occupancy := true
var _weights_root := NeuralImpostorScript.WEIGHTS_ROOT
var _conservative := true
var _prepass := true
var _imp_prepass := true


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var value := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--prop":
				_prop = value; i += 1
			"--out":
				_out = value; i += 1
			"--no-occupancy":
				_occupancy = false
			"--weights":
				_weights_root = value.trim_suffix("/"); i += 1
			"--no-conservative":
				_conservative = false
			"--impostor-no-prepass":
				_imp_prepass = false
			"--no-prepass":
				_prepass = false
				# Read when the viewport's render buffers are made, so before any scene.
				ProjectSettings.set_setting("rendering/driver/depth_prepass/enable", false)
			_:
				_mode = args[i]
		i += 1
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	match _mode:
		"orbit":
			await _orbit()
		"bench":
			await _bench()
		_:
			printerr("impostor_test: give orbit or bench")
			_errors += 1
	quit(1 if _errors > 0 else 0)


# --- scene set-up ---------------------------------------------------------------------

func _viewport(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


## Impostors for every MeshInstance3D under `under` that has trained weights, at the same
## transform moved by `offset`; returns them. With hide_source, the meshes are hidden.
func _add_impostors(under: Node, parent: Node, offset: Vector3, hide_source: bool) -> Array:
	var made := []
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi is NeuralImpostorScript:
			continue
		var dir := NeuralImpostorScript.weights_dir_for(mi.mesh, _weights_root)
		if dir == "":
			push_warning("impostor_test: no weights for %s" % mi.name)
			continue
		var imp: MeshInstance3D = NeuralImpostorScript.new()
		imp.conservative_depth = _conservative
		# The node's default is out of the prepass; see --impostor-no-prepass.
		imp.depth_prepass = _imp_prepass
		imp.weights_dir = dir
		parent.add_child(imp)
		imp.global_transform = Transform3D(mi.global_basis, mi.global_position + offset)
		if hide_source:
			mi.visible = false
		made.append(imp)
	return made


## The world-space bounding sphere [centre, radius] of the meshes under a node.
func _bounds(under: Node) -> Array:
	var box := AABB()
	var first := true
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var b := mi.global_transform * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return [box.get_center(), box.size.length() * 0.5]


# --- orbit ----------------------------------------------------------------------------

func _orbit() -> void:
	var vp := _viewport(FRAME)
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	var props := scene.get_node("Props")
	var prop := props.get_node_or_null(_prop) as Node3D
	if prop == null:
		printerr("impostor_test: PropShowcase has no prop %s" % _prop)
		_errors += 1
		return
	for c in props.get_children():
		if c != prop:
			c.free()
	for c in scene.get_children():
		if c is Camera3D or c is Path3D:
			c.free()
	prop.position = Vector3(0.0, prop.position.y, 0.0)
	var b := _bounds(prop)
	var r: float = b[1]
	var gap := 2.0 * r + 0.3
	prop.position.x -= gap * 0.5
	var imps := _add_impostors(prop, scene, Vector3(gap, 0.0, 0.0), false)
	if imps.is_empty():
		_errors += 1
		return
	_set_occupancy(imps, _occupancy)
	var target := Vector3(0.0, (b[0] as Vector3).y, 0.0)

	var omni := OmniLight3D.new()
	omni.light_color = Color(1.0, 0.55, 0.3)
	omni.light_energy = 3.0
	omni.omni_range = 4.0 * r + 2.0
	omni.shadow_enabled = true
	scene.add_child(omni)
	omni.position = target + Vector3(0.0, 0.6 * r, 1.6 * r)

	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.make_current()
	var dist := 1.3 * gap + 1.2 * r

	var frames: Array[Image] = []
	for k in 36:
		var low := k < 24
		var az := TAU * (k if low else k - 24) / (24.0 if low else 12.0)
		var el := deg_to_rad(15.0 if low else 55.0)
		cam.position = target + dist * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
		cam.look_at(target, Vector3.UP)
		for f in 4:
			await RenderingServer.frame_post_draw
		frames.append(vp.get_texture().get_image())
	var cols := 6
	var sheet := Image.create_empty(FRAME.x * cols, FRAME.y * ceili(frames.size() / float(cols)), false, frames[0].get_format())
	for k in frames.size():
		sheet.blit_rect(frames[k], Rect2i(Vector2i.ZERO, FRAME), Vector2i(k % cols * FRAME.x, k / cols * FRAME.y))
	var base := ProjectSettings.globalize_path(_out).path_join("orbit_%s" % _prop)
	sheet.save_png(base + ".png")

	vp.size = FULL
	cam.position = target + 0.6 * dist * Vector3(sin(0.5) * cos(0.3), sin(0.3), cos(0.5) * cos(0.3))
	cam.look_at(target, Vector3.UP)
	for f in 6:
		await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(base + "_close.png")

	# The impostor in the mesh's own place, from 4 cameras: the mesh (left) and the
	# impostor (right), for size, ground contact and shadows.
	vp.size = FULL / 2
	for imp in imps:
		imp.position.x -= gap
	var pair_w := FULL.x / 2
	var pair_h := FULL.y / 2
	var overlay := Image.create_empty(FULL.x, pair_h * 4, false, frames[0].get_format())
	var mesh_target := target - Vector3(gap * 0.5, 0.0, 0.0)
	for k in 4:
		var az := 0.6 + TAU * k / 4.0
		var el := deg_to_rad(25.0 if k % 2 == 0 else 50.0)
		cam.position = mesh_target + 3.2 * r * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
		cam.look_at(mesh_target, Vector3.UP)
		for side in 2:
			prop.visible = side == 0
			for imp in imps:
				imp.visible = side == 1
			for f in 4:
				await RenderingServer.frame_post_draw
			overlay.blit_rect(vp.get_texture().get_image(), Rect2i(0, 0, pair_w, pair_h), Vector2i(side * pair_w, k * pair_h))
	overlay.save_png(base + "_overlay.png")
	print("impostor_test: wrote %s.png, %s_close.png and %s_overlay.png" % [base, base, base])


# --- bench ----------------------------------------------------------------------------

func _measure(vp: SubViewport) -> float:
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < int(WARMUP_S * 1e6):
		await RenderingServer.frame_post_draw
	var samples: PackedFloat32Array = []
	start = Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < int(MEASURE_S * 1e6):
		await RenderingServer.frame_post_draw
		samples.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	RenderingServer.viewport_set_measure_render_time(rid, false)
	samples.sort()
	# The median: robust to the odd frame that waits on something else.
	return samples[samples.size() / 2]


func _set_shadows(imps: Array, on: bool) -> void:
	for imp in imps:
		imp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var result := {"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string, "size": "%dx%d" % [FULL.x, FULL.y], "weights": _weights_root, "driver": RenderingServer.get_current_rendering_driver_name(), "depth_prepass": _prepass, "impostor_depth_prepass": _imp_prepass}

	# (a) One impostor filling the screen, under PropShowcase's sun.
	var vp := _viewport(FULL)
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	var props := scene.get_node("Props")
	var prop := props.get_node(_prop) as Node3D
	for c in props.get_children():
		if c != prop:
			c.free()
	var b := _bounds(prop)
	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.make_current()
	# The bounding sphere just fills the screen's height at this distance (75 degree fov).
	var c0: Vector3 = b[0]
	cam.position = c0 + Vector3(0.6, 0.35, 1.0).normalized() * float(b[1]) / sin(deg_to_rad(37.5))
	cam.look_at(c0, Vector3.UP)
	var imps := _add_impostors(prop, scene, Vector3.ZERO, false)
	var fs := {}
	for imp in imps:
		imp.visible = false
	prop.visible = false
	fs["empty_ms"] = await _measure(vp)
	prop.visible = true
	fs["mesh_ms"] = await _measure(vp)
	prop.visible = false
	for imp in imps:
		imp.visible = true
	fs["impostor_ms"] = await _measure(vp)
	_set_shadows(imps, false)
	fs["impostor_no_shadow_ms"] = await _measure(vp)
	_set_shadows(imps, true)
	_set_occupancy(imps, false)
	fs["impostor_no_occupancy_ms"] = await _measure(vp)
	_set_occupancy(imps, true)
	_set_conservative(imps, false)
	fs["impostor_no_conservative_ms"] = await _measure(vp)
	_set_conservative(imps, true)
	_set_prepass(imps, false)
	fs["impostor_no_prepass_ms"] = await _measure(vp)
	_set_prepass(imps, true)
	vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(_out).path_join("bench_fullscreen.png"))
	fs["impostor_minus_empty_ms"] = fs.impostor_ms - fs.empty_ms
	result["fullscreen_%s" % _prop] = fs
	print("impostor_test: fullscreen %s: empty %.2f ms, mesh %.2f ms, impostor %.2f ms (%.2f ms casting no shadow, %.2f ms without occupancy, %.2f ms without depth_behind, %.2f ms out of the prepass)" % [_prop, fs.empty_ms, fs.mesh_ms, fs.impostor_ms, fs.impostor_no_shadow_ms, fs.impostor_no_occupancy_ms, fs.impostor_no_conservative_ms, fs.impostor_no_prepass_ms])
	vp.queue_free()

	# (b) PropShowcase, every prop as itself and as impostors.
	vp = _viewport(FULL)
	scene = (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	props = scene.get_node("Props")
	var shots := {}
	var cams := []
	for c in scene.get_children():
		if c is Camera3D and String(c.name).begins_with("Shot_"):
			cams.append(c)
	imps = _add_impostors(props, scene, Vector3.ZERO, false)
	for cm in cams:
		(cm as Camera3D).make_current()
		for imp in imps:
			imp.visible = false
		props.visible = true
		var mesh_ms := await _measure(vp)
		props.visible = false
		for imp in imps:
			imp.visible = true
		var imp_ms := await _measure(vp)
		_set_shadows(imps, false)
		var flat_ms := await _measure(vp)
		_set_shadows(imps, true)
		_set_occupancy(imps, false)
		var full_ms := await _measure(vp)
		_set_occupancy(imps, true)
		_set_conservative(imps, false)
		var nocd_ms := await _measure(vp)
		_set_conservative(imps, true)
		var shot := ProjectSettings.globalize_path(_out).path_join("propshowcase_%s" % cm.name)
		# The last frame drawn was without depth_behind: draw a few with it first.
		for f in 4:
			await RenderingServer.frame_post_draw
		vp.get_texture().get_image().save_png(shot + ".png")
		_set_prepass(imps, false)
		var nopp_ms := await _measure(vp)
		vp.get_texture().get_image().save_png(shot + "_no_prepass.png")
		_set_prepass(imps, true)
		shots[String(cm.name)] = {"mesh_ms": mesh_ms, "impostor_ms": imp_ms, "impostor_no_shadow_ms": flat_ms, "impostor_no_occupancy_ms": full_ms, "impostor_no_conservative_ms": nocd_ms, "impostor_no_prepass_ms": nopp_ms}
		print("impostor_test: PropShowcase %s: meshes %.2f ms, %d impostors %.2f ms (%.2f ms casting no shadow, %.2f ms without occupancy, %.2f ms without depth_behind, %.2f ms out of the prepass)" % [cm.name, mesh_ms, imps.size(), imp_ms, flat_ms, full_ms, nocd_ms, nopp_ms])
	result["propshowcase"] = {"impostors": imps.size(), "shots": shots}

	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join("shader_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "\t"))
	f.close()


## Turns the occupancy test on or off in the impostors' materials (shared by every
## impostor of a mesh); on only where the material has an occupancy texture.
func _set_occupancy(imps: Array, on: bool) -> void:
	for imp in imps:
		var mat := (imp as MeshInstance3D).material_override as ShaderMaterial
		mat.set_shader_parameter("use_occupancy", on and mat.get_shader_parameter("occupancy") != null)


## Switches the impostors between their shader with and without depth_behind. Each
## setting has its own shared material, so a switch back finds the first one as it was.
## With --no-conservative the run's "on" is off too, and both cases time the same.
func _set_conservative(imps: Array, on: bool) -> void:
	for imp in imps:
		imp.conservative_depth = on and _conservative


## Switches the impostors in and out of the depth prepass (NeuralImpostor.depth_prepass),
## each setting with its own shared material, as _set_conservative does. With
## --impostor-no-prepass the run's "on" is off too, and with --no-prepass there is no
## prepass to leave: either way both cases time the same.
func _set_prepass(imps: Array, on: bool) -> void:
	for imp in imps:
		imp.depth_prepass = on and _imp_prepass
