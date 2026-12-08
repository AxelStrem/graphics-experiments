extends SceneTree
## Parity check of the impostor shader against train.py: renders every mesh's impostor
## unshaded, with an orthographic camera, from the 4 held-out views of its net.json, and
## compares each with the network's own output there, ref_NNNN.png. A difference beyond
## a few levels in 255 means the shader and the PyTorch model disagree.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- [--only a,b] [--root <weights root>] [--sheet <dir>] [--no-conservative] [--no-prepass]
##
## Each view is rendered twice: with the impostor at the identity, and moved, turned and
## scaled with the camera following, which must give the same picture. --sheet writes,
## per mesh, the reference beside the render and their difference (x8) as a PNG.
## --no-conservative draws the impostors without render_mode depth_behind, and --no-prepass
## out of the depth prepass (render_mode depth_prepass_disabled, the node's default; this
## tool draws them in it unless given the flag). A --root of network variants
## (weights_variants/<variant>) is drawn with each net's variant shader; one with an extra
## input is checked with it at 0, as train.py rendered its references.

const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
# Levels in 255 a covered pixel may differ by: float noise and the 8-bit round trip.
const MAX_LEVELS := 4
# Share of pixels whose coverage may differ: those whose alpha logit is within float
# noise of 0 fall either way.
const MAX_COVERAGE_MISMATCH := 0.002
# A net whose activation rounds (the quant variant) jumps a step wherever a pre-activation
# is within float noise of one, so a few pixels may differ by a whole step: for it, the
# share of covered pixels beyond MAX_LEVELS is what may not exceed this: 1%, as train.py's
# export check allows of the rays it tries.
const MAX_STEP_PIXELS := 0.01

var _root_dir := NeuralImpostorScript.WEIGHTS_ROOT
var _only: PackedStringArray = []
var _sheet_dir := ""
var _failures := 0
var _conservative := true
var _prepass := true


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var value := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--only":
				_only = value.split(",", false); i += 1
			"--root":
				_root_dir = value; i += 1
			"--sheet":
				_sheet_dir = value; i += 1
			"--no-conservative":
				_conservative = false
			"--no-prepass":
				_prepass = false
		i += 1
	_run.call_deferred()


func _run() -> void:
	var transforms := [
		Transform3D.IDENTITY,
		Transform3D(Basis(Vector3(1, 2, 3).normalized(), 0.7).scaled(Vector3.ONE * 1.7), Vector3(3, -1, 2)),
	]
	print("check_parity: mesh, view, transform: max / mean levels over covered pixels, coverage mismatch")
	for name in DirAccess.get_directories_at(_root_dir):
		if not _only.is_empty() and not _only.has(name):
			continue
		var dir := _root_dir.path_join(name)
		if not FileAccess.file_exists(dir.path_join("net.json")):
			continue
		await _check_mesh(name, dir, transforms)
	print("check_parity: %s" % ("all match" if _failures == 0 else "%d views differ" % _failures))
	quit(1 if _failures > 0 else 0)


func _check_mesh(name: String, dir: String, transforms: Array) -> void:
	var net := NeuralImpostorScript.load_net(dir)
	if net.is_empty():
		_failures += 1
		return
	var size := int(net.ref_views[0].size)
	var vp := SubViewport.new()
	vp.size = Vector2i(size, size)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var imp: MeshInstance3D = NeuralImpostorScript.new()
	imp.unshaded = true
	imp.conservative_depth = _conservative
	imp.depth_prepass = _prepass
	imp.weights_dir = dir
	vp.add_child(imp)
	if int(net.get("extra", 0)) != 0:
		# ref_NNNN.png is the network with its extra input at 0 (train/variants.py).
		(imp.material_override as ShaderMaterial).set_shader_parameter("extra_gain", 0.0)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	vp.add_child(cam)
	cam.make_current()

	var c := Vector3(net.center[0], net.center[1], net.center[2])
	var r := float(net.radius)
	var sheet_rows: Array[Image] = []
	for view in net.ref_views:
		var ref := Image.load_from_file(ProjectSettings.globalize_path(dir.path_join(view.file)))
		ref.convert(Image.FORMAT_RGBA8)
		var right := Vector3(view.right[0], view.right[1], view.right[2])
		var up := Vector3(view.up[0], view.up[1], view.up[2])
		var d := Vector3(view.d[0], view.d[1], view.d[2])
		# The camera looks along -d from outside the sphere: its x is right, y up, z d.
		var cam_local := Transform3D(Basis(right, up, d), c + d * 3.0 * r)
		for k in transforms.size():
			var xf: Transform3D = transforms[k]
			var s := xf.basis.get_scale().x
			imp.transform = xf
			cam.transform = xf * cam_local
			cam.size = 2.0 * r * s
			cam.near = 0.1 * r * s
			cam.far = 6.0 * r * s
			for f in 3:
				await RenderingServer.frame_post_draw
			var got := vp.get_texture().get_image()
			got.convert(Image.FORMAT_RGBA8)
			var stats := _compare(ref, got)
			var levels_ok: bool = stats.max <= MAX_LEVELS
			if net.get("activation", "") == "quant":
				levels_ok = stats.over <= MAX_STEP_PIXELS
			var ok: bool = levels_ok and stats.mismatch <= MAX_COVERAGE_MISMATCH
			if not ok:
				_failures += 1
			print("  %s %s %s: %d / %.3f levels, %.4f%% coverage, %.3f%% beyond %d levels%s" % [
				name, view.file.get_basename(), "identity" if k == 0 else "moved",
				stats.max, stats.mean, stats.mismatch * 100.0, stats.over * 100.0, MAX_LEVELS,
				"" if ok else "  <- DIFFERS"])
			if k == 0 and _sheet_dir != "":
				sheet_rows.append(_sheet_row(ref, got))
	vp.queue_free()
	if _sheet_dir != "" and not sheet_rows.is_empty():
		var w := sheet_rows[0].get_width()
		var h := sheet_rows[0].get_height()
		var sheet := Image.create_empty(w, h * sheet_rows.size(), false, Image.FORMAT_RGBA8)
		for k in sheet_rows.size():
			sheet.blit_rect(sheet_rows[k], Rect2i(0, 0, w, h), Vector2i(0, k * h))
		var out := ProjectSettings.globalize_path(_sheet_dir)
		DirAccess.make_dir_recursive_absolute(out)
		sheet.save_png(out.path_join(name + ".png"))


func _compare(ref: Image, got: Image) -> Dictionary:
	var max_levels := 0
	var total := 0.0
	var covered := 0
	var mismatch := 0
	var over := 0
	var w := ref.get_width()
	var h := ref.get_height()
	for y in h:
		for x in w:
			# train.py renders the whole square, but the shader discards every ray outside
			# the bounding sphere, the disc inscribed in it here; a net may predict a floater
			# in the corners (the 32-wide trunk does), which no impostor ever draws.
			var u := 2.0 * (x + 0.5) / w - 1.0
			var v := 2.0 * (y + 0.5) / h - 1.0
			if u * u + v * v >= 1.0:
				continue
			var a := ref.get_pixel(x, y)
			var b := got.get_pixel(x, y)
			var ca := a.a > 0.5
			var cb := b.a > 0.5
			if ca != cb:
				mismatch += 1
				continue
			if not ca:
				continue
			var m := maxi(maxi(absi(a.r8 - b.r8), absi(a.g8 - b.g8)), absi(a.b8 - b.b8))
			max_levels = maxi(max_levels, m)
			if m > MAX_LEVELS:
				over += 1
			total += m
			covered += 1
	return {
		"max": max_levels,
		"over": over / float(maxi(covered, 1)),
		"mean": total / maxi(covered, 1),
		"mismatch": float(mismatch) / (ref.get_width() * ref.get_height()),
	}


# Reference, render (both over grey) and their difference x8, side by side.
func _sheet_row(ref: Image, got: Image) -> Image:
	var w := ref.get_width()
	var h := ref.get_height()
	var row := Image.create_empty(w * 3, h, false, Image.FORMAT_RGBA8)
	var grey := Color(0.5, 0.5, 0.5)
	for y in h:
		for x in w:
			var a := ref.get_pixel(x, y)
			var b := got.get_pixel(x, y)
			var a_on := grey.lerp(Color(a.r, a.g, a.b), 1.0 if a.a > 0.5 else 0.0)
			var b_on := grey.lerp(Color(b.r, b.g, b.b), 1.0 if b.a > 0.5 else 0.0)
			row.set_pixel(x, y, a_on)
			row.set_pixel(w + x, y, b_on)
			var diff := Color(absf(a_on.r - b_on.r), absf(a_on.g - b_on.g), absf(a_on.b - b_on.b)) * 8.0
			row.set_pixel(2 * w + x, y, Color(minf(diff.r, 1), minf(diff.g, 1), minf(diff.b, 1)))
	return row
