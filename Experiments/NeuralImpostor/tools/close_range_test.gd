extends SceneTree
## The impostor up close: the barrel seen from above at distances falling from 3 radii
## to inside its bounding sphere (1.03 radii and nearer use the near-plane quad, 0.9 and
## 0.6 are inside the sphere), with a box half in front of it, rendered with depth_behind
## (left) and without (right). Writes a sheet, one distance a row. Run windowed:
##   godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/close_range_test.gd -- <out.png>

const NI := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
const SIZE := Vector2i(480, 270)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("close_range_test: give the output PNG path")
		quit(1)
		return
	var out: String = args[0]
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.3, 0.4, 0.6)
	vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.6, 0.0)
	sun.shadow_enabled = true
	vp.add_child(sun)
	var imp: MeshInstance3D = NI.new()
	imp.weights_dir = NI.WEIGHTS_ROOT.path_join("EA04_Prop_Barrel_01a_EA04_Prop_Barrel_01a")
	vp.add_child(imp)
	var c := Vector3(imp.net.center[0], imp.net.center[1], imp.net.center[2])
	var r := float(imp.net.radius)
	# A box half in front of the impostor, so early-Z has something to reject against.
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	(box.mesh as BoxMesh).size = Vector3(0.3, 0.3, 0.3) * r
	vp.add_child(box)
	var cam := Camera3D.new()
	cam.near = 0.05
	vp.add_child(cam)
	cam.make_current()
	var dists := [3.0, 1.6, 1.15, 1.03, 0.9, 0.6]
	var sheet := Image.create_empty(SIZE.x * 2, SIZE.y * dists.size(), false, Image.FORMAT_RGBA8)
	var dir := Vector3(0.25, 1.0, 0.35).normalized()
	for k in dists.size():
		cam.position = c + dir * r * float(dists[k])
		cam.look_at(c + Vector3(0.15, 0.0, 0.0) * r, Vector3.UP)
		box.position = c + dir * r * 0.75 * float(dists[k]) + Vector3(-0.25, -0.1, 0.0) * r
		for side in 2:
			imp.conservative_depth = side == 0
			for f in 6:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGBA8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, SIZE), Vector2i(side * SIZE.x, k * SIZE.y))
	sheet.save_png(out)
	print("close_range_test: wrote ", out, " r=", r)
	quit()
