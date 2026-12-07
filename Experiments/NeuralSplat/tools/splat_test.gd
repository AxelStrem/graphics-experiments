extends SceneTree
## Looks at the neural splats in PropShowcase's light, follows their refinement as the
## camera nears, and times them.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- orbit [--prop <name>] [--out <dir>]
##   godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- dolly [--prop <name>] [--frames 96] [--out <dir>]
##   godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- bench [--prop <name>[,<name>...]] [--no-prepass] [--root <dir>] [--out <dir>]
##   godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- seams [--prop <name>[,<name>...]] [--out <dir>]
##
## --prop is a prop of PropShowcase (default EA04_Prop_Barrel_01a); --out defaults to
## res://Screenshots/neural_splat. --root <dir> reads the splats' weights folders from
## there instead of NeuralSplat.WEIGHTS_ROOT (a res:// path or an absolute one), to
## compare trainings without replacing the committed ones.
##
## orbit: PropShowcase's ground, sky and sun, the prop with its splats beside it (the real
## mesh on the left) and a shadowed point light, from an orbit of 36 cameras: 24 low, 12
## high. Writes orbit_<prop>.png (a contact sheet), orbit_<prop>_close.png and
## orbit_<prop>_close_levels.png (one 1920x1080 frame, shaded and with debug_level), and
## orbit_<prop>_overlay.png (the mesh and the splats in the same place, from 4 cameras).
##
## dolly: the splats alone in the prop's place, at 1920x1080, from a camera moving on a
## straight line from far away (the root at 40% of split_px) to just off the mesh's
## surface, at log-spaced distances. Writes dolly_<prop>.png and dolly_<prop>_levels.png
## (every frame, shaded and with debug_level, row by row) and dolly_<prop>.json: per
## frame the distance, the nodes drawn per level, and the mean change from the frame
## before, in levels of 255, of the splats and of the real mesh drawn in their place. A
## pop shows as a change of the splats well above the mesh's at a frame where the cut
## changes. dolly_<prop>_pairs.png shows the splats beside the mesh at four points
## along the way (PAIR_FRAMES), at 960x540.
##
## bench: GPU time at 1920x1080, vsync off, of each prop filling the screen (its bounding
## sphere just fills the view's height, 75 degree fov): an empty frame, the real mesh,
## its neural impostor, and its splats with the cut forced to each level, with the
## automatic cut, and with it casting no shadow; and each level again with the occupancy
## test off (splat_L<n>_no_occupancy_ms, tools/build_occupancy.py), where the mesh has
## one; and where it has early-out networks (train/train_earlyout.py), each level with
## them on, with the occupancy test and without (splat_L<n>_early_ms,
## splat_L<n>_early_no_occupancy_ms). Writes splat_bench.json. --no-prepass turns
## Godot's depth prepass off for the run (rendering/driver/depth_prepass/enable): the
## splat shader writes DEPTH, so with the prepass on its network runs in both the
## prepass and the colour pass.
##
## seams: the cracks between sibling splats. The prop alone, with no sky or ground, from 12
## cameras (6 with its bounding sphere filling 80% of a 640x360 view's height, 6 at 40% of
## that distance): the mesh drawn
## as a flat mask, then the splats unshaded with the cut forced to each level, for each
## coverage_bias in SEAM_BIASES. A crack is a pixel the splats leave empty inside the
## mesh's mask shrunk by 2 pixels, so that the silhouette's own error does not count. The
## root ignores coverage_bias, so its rows are the same for every bias.
## Writes seams.json (per prop, level and bias: cracks, as a share of the shrunk mask, and
## extra, the pixels covered outside the mesh's mask, as a share of the mask) and
## seams_<prop>.png: the deepest level from the first close camera, a row per bias, cracks
## in red.

const NeuralSplatScript := preload("res://Experiments/NeuralSplat/neural_splat.gd")
const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
const SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const FRAME := Vector2i(640, 360)
const FULL := Vector2i(1920, 1080)
const THUMB := Vector2i(320, 180)
# Where along the dolly (0 far, 1 near) dolly_<prop>_pairs.png shows the splats (left)
# beside the mesh (right), at half of 1920x1080.
const PAIR_FRAMES := [0.45, 0.7, 0.85, 0.95]
const SEAM_SIZE := Vector2i(640, 360)
const SEAM_BIASES := [0.0, 1.0, 2.0, 4.0]
const WARMUP_S := 1.0
const MEASURE_S := 3.0

var _mode := ""
var _props: PackedStringArray = ["EA04_Prop_Barrel_01a"]
var _out := "res://Screenshots/neural_splat"
var _root := NeuralSplatScript.WEIGHTS_ROOT
var _frames := 96
var _no_prepass := false
var _errors := 0
var _seam_results := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var value := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--prop":
				_props = value.split(",", false); i += 1
			"--out":
				_out = value; i += 1
			"--root":
				_root = value; i += 1
			"--frames":
				_frames = int(value); i += 1
			"--no-prepass":
				# Before any material's pipeline is built, which reads it once: the opaque
				# colour pass then tests and writes depth itself, so a shader that writes
				# DEPTH runs once per fragment instead of in both passes.
				ProjectSettings.set_setting("rendering/driver/depth_prepass/enable", false)
				_no_prepass = true
			_:
				_mode = args[i]
		i += 1
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	match _mode:
		"orbit":
			for p in _props:
				await _orbit(p)
		"dolly":
			for p in _props:
				await _dolly(p)
		"bench":
			await _bench()
		"seams":
			for p in _props:
				await _seams(p)
		_:
			printerr("splat_test: give orbit, dolly, bench or seams")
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


## PropShowcase in a viewport with only one prop, at the origin, and no cameras of its
## own; returns [scene, prop], or [] if the prop is not there.
func _scene_with(vp: SubViewport, prop_name: String) -> Array:
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	var props := scene.get_node("Props")
	var prop := props.get_node_or_null(prop_name) as Node3D
	if prop == null:
		printerr("splat_test: PropShowcase has no prop %s" % prop_name)
		_errors += 1
		return []
	for c in props.get_children():
		if c != prop:
			c.free()
	for c in scene.get_children():
		if c is Camera3D or c is Path3D:
			c.free()
	prop.position = Vector3(0.0, prop.position.y, 0.0)
	return [scene, prop]


## NeuralSplats for every MeshInstance3D under `under` that has trained splats, at the
## same transform moved by `offset`; returns them.
func _add_splats(under: Node, parent: Node, offset: Vector3) -> Array:
	var made := []
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var dir := NeuralSplatScript.weights_dir_for(mi.mesh, _root)
		if dir == "":
			push_warning("splat_test: no splats for %s" % mi.name)
			continue
		var splat: Node3D = NeuralSplatScript.new()
		splat.weights_dir = dir
		parent.add_child(splat)
		splat.global_transform = Transform3D(mi.global_basis, mi.global_position + offset)
		made.append(splat)
	return made


func _add_impostors(under: Node, parent: Node) -> Array:
	var made := []
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var dir := NeuralImpostorScript.weights_dir_for(mi.mesh)
		if dir == "":
			continue
		var imp: MeshInstance3D = NeuralImpostorScript.new()
		imp.weights_dir = dir
		parent.add_child(imp)
		imp.global_transform = mi.global_transform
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


func _set_all(nodes: Array, prop: String, value) -> void:
	for n in nodes:
		n.set(prop, value)


func _cuts(splats: Array) -> Array:
	var total := []
	for s in splats:
		var c: Array = s.drawn_per_level()
		if total.is_empty():
			total = c.duplicate()
		else:
			for i in mini(c.size(), total.size()):
				total[i] += c[i]
	return total


func _frames_drawn(n: int) -> void:
	for f in n:
		await RenderingServer.frame_post_draw


func _sheet(frames: Array[Image], cols: int, path: String) -> void:
	var size := frames[0].get_size()
	var sheet := Image.create_empty(size.x * cols, size.y * ceili(frames.size() / float(cols)), false, frames[0].get_format())
	for k in frames.size():
		sheet.blit_rect(frames[k], Rect2i(Vector2i.ZERO, size), Vector2i(k % cols * size.x, k / cols * size.y))
	sheet.save_png(path)


# --- orbit ----------------------------------------------------------------------------

func _orbit(prop_name: String) -> void:
	var vp := _viewport(FRAME)
	var sp := _scene_with(vp, prop_name)
	if sp.is_empty():
		return
	var scene: Node = sp[0]
	var prop: Node3D = sp[1]
	var b := _bounds(prop)
	var r: float = b[1]
	var gap := 2.0 * r + 0.3
	prop.position.x -= gap * 0.5
	var splats := _add_splats(prop, scene, Vector3(gap, 0.0, 0.0))
	if splats.is_empty():
		_errors += 1
		return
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
		await _frames_drawn(4)
		frames.append(vp.get_texture().get_image())
	var base := ProjectSettings.globalize_path(_out).path_join("orbit_%s" % prop_name)
	_sheet(frames, 6, base + ".png")

	vp.size = FULL
	cam.position = target + 0.6 * dist * Vector3(sin(0.5) * cos(0.3), sin(0.3), cos(0.5) * cos(0.3))
	cam.look_at(target, Vector3.UP)
	await _frames_drawn(6)
	vp.get_texture().get_image().save_png(base + "_close.png")
	print("splat_test: close view draws %s nodes per level" % [_cuts(splats)])
	_set_all(splats, "debug_level", true)
	await _frames_drawn(6)
	vp.get_texture().get_image().save_png(base + "_close_levels.png")
	_set_all(splats, "debug_level", false)

	# The splats in the mesh's own place, from 4 cameras: the mesh (left) and the splats
	# (right), for size, ground contact and shadows.
	vp.size = FULL / 2
	for s in splats:
		s.position.x -= gap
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
			_set_all(splats, "visible", side == 1)
			await _frames_drawn(4)
			overlay.blit_rect(vp.get_texture().get_image(), Rect2i(0, 0, pair_w, pair_h), Vector2i(side * pair_w, k * pair_h))
	overlay.save_png(base + "_overlay.png")
	vp.queue_free()
	print("splat_test: wrote %s.png, _close.png, _close_levels.png and _overlay.png" % base)


# --- dolly ----------------------------------------------------------------------------

func _dolly(prop_name: String) -> void:
	var vp := _viewport(FULL)
	var sp := _scene_with(vp, prop_name)
	if sp.is_empty():
		return
	var scene: Node = sp[0]
	var prop: Node3D = sp[1]
	var b := _bounds(prop)
	var c0: Vector3 = b[0]
	var splats := _add_splats(prop, scene, Vector3.ZERO)
	if splats.is_empty():
		_errors += 1
		return
	var cam := Camera3D.new()
	cam.near = 0.02
	scene.add_child(cam)
	cam.make_current()
	var dir := Vector3(0.6, 0.35, 1.0).normalized()

	# Far: the root splat of the largest mesh at 40% of split_px. Near: 4% of the radius
	# off the surface, on the line to the centre.
	var root_r := 0.0
	for s in splats:
		var n: Dictionary = s.tree.nodes[0]
		var sc: float = s.global_basis.get_scale().x
		root_r = maxf(root_r, float(s.tree.k) * maxf(maxf(n.s[0], n.s[1]), n.s[2]) * sc)
	var split_px: float = splats[0].split_px
	var tan_half := tan(deg_to_rad(cam.fov) * 0.5)
	var far := root_r * FULL.y / (0.4 * split_px * tan_half)
	var hit := _surface_distance(prop, c0, dir)
	var near := hit + 0.04 * float(b[1])
	print("splat_test: dolly %s from %.2f to %.2f (surface at %.2f)" % [prop_name, far, near, hit])

	var shaded: Array[Image] = []
	var levels: Array[Image] = []
	var log := []
	var prev_splat: Image
	var prev_mesh: Image
	var pairs := Image.create_empty(FULL.x, FULL.y / 2 * PAIR_FRAMES.size(), false, Image.FORMAT_RGBA8)
	for k in _frames:
		var t := float(k) / float(_frames - 1)
		var dist := far * pow(near / far, t)
		cam.position = c0 + dir * dist
		cam.look_at(c0, Vector3.UP)
		prop.visible = false
		_set_all(splats, "visible", true)
		_set_all(splats, "debug_level", false)
		await _frames_drawn(3)
		var img := vp.get_texture().get_image()
		var cut := _cuts(splats)
		_set_all(splats, "debug_level", true)
		await _frames_drawn(3)
		var lev := vp.get_texture().get_image()
		_set_all(splats, "visible", false)
		prop.visible = true
		await _frames_drawn(3)
		var mesh_img := vp.get_texture().get_image()
		var pair_at := -1
		for q in PAIR_FRAMES.size():
			if k == int(round(PAIR_FRAMES[q] * (_frames - 1))):
				pair_at = q
		if pair_at >= 0:
			var half := FULL / 2
			var a := img.duplicate() as Image
			var m := mesh_img.duplicate() as Image
			a.resize(half.x, half.y, Image.INTERPOLATE_BILINEAR)
			m.resize(half.x, half.y, Image.INTERPOLATE_BILINEAR)
			a.convert(Image.FORMAT_RGBA8)
			m.convert(Image.FORMAT_RGBA8)
			pairs.blit_rect(a, Rect2i(Vector2i.ZERO, half), Vector2i(0, pair_at * half.y))
			pairs.blit_rect(m, Rect2i(Vector2i.ZERO, half), Vector2i(half.x, pair_at * half.y))
		img.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_BILINEAR)
		lev.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_BILINEAR)
		mesh_img.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_BILINEAR)
		var entry := {"frame": k, "distance": dist, "drawn_per_level": cut,
				"fading": _fading(splats)}
		if prev_splat != null:
			entry["splat_change"] = _mean_diff(prev_splat, img)
			entry["mesh_change"] = _mean_diff(prev_mesh, mesh_img)
		log.append(entry)
		print("  %2d  %6.2f  %s%s  %s" % [k, dist, cut, " fading" if entry.fading else "",
				"" if prev_splat == null else "change %.2f (mesh %.2f)" % [entry.splat_change, entry.mesh_change]])
		prev_splat = img
		prev_mesh = mesh_img
		shaded.append(img)
		levels.append(lev)
	var base := ProjectSettings.globalize_path(_out).path_join("dolly_%s" % prop_name)
	_sheet(shaded, 8, base + ".png")
	_sheet(levels, 8, base + "_levels.png")
	pairs.save_png(base + "_pairs.png")
	var f := FileAccess.open(base + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"prop": prop_name, "size": "%dx%d" % [FULL.x, FULL.y], "fov": cam.fov,
			"split_px": split_px, "fade_band": splats[0].fade_band, "frames": log}, "\t"))
	f.close()
	vp.queue_free()
	print("splat_test: wrote %s.png, _levels.png and .json" % base)


## Whether any splat draws a node over only part of the dither's range.
func _fading(splats: Array) -> bool:
	for s in splats:
		for r in s.drawn().values():
			if r != Vector2(0.0, 1.0):
				return true
	return false


## How far from `centre`, towards `dir`, the mesh's outermost surface is.
func _surface_distance(under: Node, centre: Vector3, dir: Vector3) -> float:
	var best := 0.0
	var reach := 4.0 * float(_bounds(under)[1])
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var tm := mi.mesh.generate_triangle_mesh()
		var inv := mi.global_transform.affine_inverse()
		# From outside, towards the centre: the first hit is the outermost surface.
		var from := inv * (centre + dir * reach)
		var to := inv * centre
		var res := tm.intersect_ray(from, (to - from).normalized())
		if not res.is_empty():
			best = maxf(best, (mi.global_transform * (res.position as Vector3) - centre).length())
	return best


func _mean_diff(a: Image, b: Image) -> float:
	var da := a.get_data()
	var db := b.get_data()
	var step := 4 if a.get_format() == Image.FORMAT_RGBA8 else 3
	var total := 0
	for i in range(0, da.size(), step):
		total += absi(da[i] - db[i]) + absi(da[i + 1] - db[i + 1]) + absi(da[i + 2] - db[i + 2])
	return total / (3.0 * da.size() / step)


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


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var result := {"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"size": "%dx%d" % [FULL.x, FULL.y], "depth_prepass": not _no_prepass}
	for prop_name in _props:
		var vp := _viewport(FULL)
		var sp := _scene_with(vp, prop_name)
		if sp.is_empty():
			continue
		var scene: Node = sp[0]
		var prop: Node3D = sp[1]
		var b := _bounds(prop)
		var cam := Camera3D.new()
		scene.add_child(cam)
		cam.make_current()
		var c0: Vector3 = b[0]
		cam.position = c0 + Vector3(0.6, 0.35, 1.0).normalized() * float(b[1]) / sin(deg_to_rad(37.5))
		cam.look_at(c0, Vector3.UP)
		var splats := _add_splats(prop, scene, Vector3.ZERO)
		var imps := _add_impostors(prop, scene)
		var fs := {}
		_set_all(splats, "visible", false)
		_set_all(imps, "visible", false)
		prop.visible = false
		fs["empty_ms"] = await _measure(vp)
		prop.visible = true
		fs["mesh_ms"] = await _measure(vp)
		prop.visible = false
		if not imps.is_empty():
			_set_all(imps, "visible", true)
			fs["impostor_ms"] = await _measure(vp)
			_set_all(imps, "visible", false)
		_set_all(splats, "visible", true)
		var levels := int(splats[0].tree.levels) if not splats.is_empty() else 0
		for level in levels:
			_set_all(splats, "force_level", level)
			fs["splat_L%d_ms" % level] = await _measure(vp)
		if not splats.is_empty() and splats[0].tree.has("occupancy"):
			_set_all(splats, "use_occupancy", false)
			for level in levels:
				_set_all(splats, "force_level", level)
				fs["splat_L%d_no_occupancy_ms" % level] = await _measure(vp)
			_set_all(splats, "use_occupancy", true)
		if not splats.is_empty() and splats[0].tree.has("early"):
			_set_all(splats, "use_early_out", true)
			for occ in [true, false] if splats[0].tree.has("occupancy") else [false]:
				_set_all(splats, "use_occupancy", occ)
				for level in levels:
					_set_all(splats, "force_level", level)
					fs["splat_L%d_early%s_ms" % [level, "" if occ else "_no_occupancy"]] = await _measure(vp)
			_set_all(splats, "use_early_out", false)
			_set_all(splats, "use_occupancy", true)
		_set_all(splats, "force_level", -1)
		await _frames_drawn(2)
		fs["auto_cut"] = _cuts(splats)
		fs["splat_auto_ms"] = await _measure(vp)
		vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(_out).path_join("bench_%s.png" % prop_name))
		_set_all(splats, "cast_shadow", GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		fs["splat_auto_no_shadow_ms"] = await _measure(vp)
		result["fullscreen_%s" % prop_name] = fs
		print("splat_test: fullscreen %s: %s" % [prop_name, JSON.stringify(fs)])
		vp.queue_free()
		await _frames_drawn(2)
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join("splat_bench.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "\t"))
	f.close()


# --- seams ----------------------------------------------------------------------------

func _seams(prop_name: String) -> void:
	var vp := _viewport(SEAM_SIZE)
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	var sp := _scene_with(vp, prop_name)
	if sp.is_empty():
		return
	var scene: Node = sp[0]
	var prop: Node3D = sp[1]
	# The prop alone: no sky, ground or lights to cover the background.
	for c in scene.get_children():
		if c.name != "Props":
			c.free()
	var mask_mat := StandardMaterial3D.new()
	mask_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var meshes := prop.find_children("*", "MeshInstance3D", true, false)
	var splats := _add_splats(prop, scene, Vector3.ZERO)
	if splats.is_empty():
		_errors += 1
		return
	_set_all(splats, "unshaded", true)
	var levels := int(splats[0].tree.levels)
	var b := _bounds(prop)
	var c0: Vector3 = b[0]
	var cam := Camera3D.new()
	cam.near = 0.02
	scene.add_child(cam)
	cam.make_current()
	var dist := float(b[1]) / (0.8 * tan(deg_to_rad(cam.fov) * 0.5))

	# Per bias and level: crack pixels and shrunk-mask pixels over every view.
	var cracks := {}
	var extra := {}
	var inner := 0
	var covered := 0
	var rows: Array[Image] = []
	for k in 12:
		var az := 0.4 + TAU * k / 6.0
		var el := deg_to_rad(20.0 if k % 2 == 0 else 50.0)
		# The first 6 frame the whole prop, the last 6 come in to 40% of that distance.
		var at := dist * (1.0 if k < 6 else 0.4)
		cam.position = c0 + at * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
		cam.look_at(c0, Vector3.UP)
		for mi in meshes:
			mi.material_override = mask_mat
			mi.visible = true
		_set_all(splats, "visible", false)
		await _frames_drawn(3)
		var mask := _alpha_mask(vp.get_texture().get_image())
		var shrunk := _erode(mask, SEAM_SIZE.x, SEAM_SIZE.y, 2)
		for i in mask.size():
			inner += shrunk[i]
			covered += mask[i]
		for mi in meshes:
			mi.visible = false
		_set_all(splats, "visible", true)
		for bias in SEAM_BIASES:
			_set_all(splats, "coverage_bias", bias)
			for level in levels:
				_set_all(splats, "force_level", level)
				await _frames_drawn(3)
				var img := vp.get_texture().get_image()
				var got := _alpha_mask(img)
				var n := 0
				var e := 0
				for i in got.size():
					if shrunk[i] == 1 and got[i] == 0:
						n += 1
					elif got[i] == 1 and mask[i] == 0:
						e += 1
				var key := "L%d bias %.1f" % [level, bias]
				cracks[key] = cracks.get(key, 0) + n
				extra[key] = extra.get(key, 0) + e
				if k == 6 and level == levels - 1:
					rows.append(_paint_cracks(img, shrunk, got))
	var res := {}
	for key in cracks:
		res[key] = {"cracks": snappedf(float(cracks[key]) / maxi(inner, 1), 1e-5),
				"extra": snappedf(float(extra[key]) / maxi(covered, 1), 1e-5)}
	_seam_results[prop_name] = res
	print("splat_test: seams %s: %s" % [prop_name, JSON.stringify(res)])
	_sheet(rows, 1, ProjectSettings.globalize_path(_out).path_join("seams_%s.png" % prop_name))
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join("seams.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"size": "%dx%d" % [SEAM_SIZE.x, SEAM_SIZE.y], "shrink_px": 2,
			"note": "cracks: share of the mesh's mask, shrunk by 2 px, that the splats leave empty; extra: pixels the splats cover outside the mesh's mask, as a share of the mask",
			"props": _seam_results}, "	"))
	f.close()
	vp.queue_free()


func _alpha_mask(img: Image) -> PackedByteArray:
	img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data()
	var out := PackedByteArray()
	out.resize(data.size() / 4)
	for i in out.size():
		out[i] = 1 if data[i * 4 + 3] > 127 else 0
	return out


## The mask shrunk by r pixels: a pixel stays only if every pixel within r of it (a square)
## is set. Two passes of a running count, rows then columns.
func _erode(mask: PackedByteArray, w: int, h: int, r: int) -> PackedByteArray:
	var tmp := PackedByteArray()
	tmp.resize(mask.size())
	for y in h:
		for x in w:
			var ok := 1
			for dx in range(-r, r + 1):
				var xx := x + dx
				if xx < 0 or xx >= w or mask[y * w + xx] == 0:
					ok = 0
					break
			tmp[y * w + x] = ok
	var out := PackedByteArray()
	out.resize(mask.size())
	for y in h:
		for x in w:
			var ok := 1
			for dy in range(-r, r + 1):
				var yy := y + dy
				if yy < 0 or yy >= h or tmp[yy * w + x] == 0:
					ok = 0
					break
			out[y * w + x] = ok
	return out


func _paint_cracks(img: Image, shrunk: PackedByteArray, got: PackedByteArray) -> Image:
	var out := Image.create_empty(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8)
	out.fill(Color(0.35, 0.35, 0.35))
	var w := img.get_width()
	for i in got.size():
		var x := i % w
		var y := i / w
		if shrunk[i] == 1 and got[i] == 0:
			out.set_pixel(x, y, Color(1, 0, 0))
		elif got[i] == 1:
			var c := img.get_pixel(x, y)
			out.set_pixel(x, y, Color(c.r, c.g, c.b))
	return out
