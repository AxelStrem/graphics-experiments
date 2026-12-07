extends SceneTree
## Parity check of the neural splat shader against train_splats.py: renders every node of
## every mesh alone, unshaded, with an orthographic camera, from the reference views of
## its tree.json, and compares each with the network's own output there,
## ref_NN_VVVV.png. A difference beyond a few levels in 255 means the shader and the
## PyTorch model disagree.
##
## The occupancy test (tools/build_occupancy.py) is off by default: it may cut rays where
## the network draws what the node's part lacks, which the references keep. --occupancy
## turns it on, and then a coverage mismatch is reported, not failed on: it is the share
## of the network's coverage the texture cuts (colour must still match where both cover).
##
## --early turns on the early-out networks (train/train_earlyout.py): they keep nearly
## every ray the network covers (train_earlyout.py's --recall), so the coverage mismatch
## must stay within MAX_COVERAGE_MISMATCH, and is failed on unless --occupancy is on too.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralSplat/tools/check_parity.gd -- [--only a,b] [--root <weights root>] [--sheet] [--occupancy] [--early] [--out <dir>]
##
## Each view is rendered twice: with the splat at the identity, and moved, turned and
## scaled with the camera following, which must give the same picture. Writes
## parity.json (every view's figures) to --out (default res://Screenshots/neural_splat);
## --sheet also writes parity_<mesh>.png there, a row per node: the reference beside the
## render and their difference (x8), for its first view.

const NeuralSplatScript := preload("res://Experiments/NeuralSplat/neural_splat.gd")
# Levels in 255 a covered pixel may differ by: float noise and the 8-bit round trip.
const MAX_LEVELS := 4
# Share of pixels whose coverage may differ: those whose alpha logit is within float
# noise of 0, or whose ray grazes the splat's rim, fall either way.
const MAX_COVERAGE_MISMATCH := 0.002

var _root_dir := NeuralSplatScript.WEIGHTS_ROOT
var _only: PackedStringArray = []
var _out := "res://Screenshots/neural_splat"
var _sheet := false
var _occupancy := false
var _early := false
var _failures := 0
var _views := 0
var _results := {}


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
			"--out":
				_out = value; i += 1
			"--sheet":
				_sheet = true
			"--occupancy":
				_occupancy = true
			"--early":
				_early = true
		i += 1
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	var transforms := [
		Transform3D.IDENTITY,
		Transform3D(Basis(Vector3(1, 2, 3).normalized(), 0.7).scaled(Vector3.ONE * 1.7), Vector3(3, -1, 2)),
	]
	print("check_parity: mesh, node, view, transform: max / mean levels over covered pixels, coverage mismatch")
	for name in DirAccess.get_directories_at(_root_dir):
		if not _only.is_empty() and not _only.has(name):
			continue
		var dir := _root_dir.path_join(name)
		if not FileAccess.file_exists(dir.path_join("tree.json")):
			continue
		await _check_mesh(name, dir, transforms)
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join("parity.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"views": _views, "failures": _failures, "occupancy": _occupancy, "early": _early, "max_levels": MAX_LEVELS,
			"max_coverage_mismatch": MAX_COVERAGE_MISMATCH, "meshes": _results}, "\t"))
	f.close()
	print("check_parity: %d views, %s" % [_views, "all match" if _failures == 0 else "%d differ" % _failures])
	quit(1 if _failures > 0 else 0)


func _check_mesh(name: String, dir: String, transforms: Array) -> void:
	var tree := NeuralSplatScript.load_tree(dir)
	if tree.is_empty():
		_failures += 1
		return
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var splat: Node3D = NeuralSplatScript.new()
	splat.unshaded = true
	# The network's own coverage threshold, as train_splats.py drew the references.
	splat.coverage_bias = 0.0
	splat.use_occupancy = _occupancy
	splat.use_early_out = _early
	splat.weights_dir = dir
	splat.solo_node = 0
	vp.add_child(splat)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	vp.add_child(cam)
	cam.make_current()

	var mesh_res := {}
	var worst := 0
	var sheet_rows: Array[Image] = []
	for node in tree.nodes:
		splat.solo_node = int(node.id)
		splat.update_cut()
		for view in node.get("ref_views", []):
			var ref := Image.load_from_file(ProjectSettings.globalize_path(dir.path_join(view.file)))
			ref.convert(Image.FORMAT_RGBA8)
			var size := int(view.size)
			vp.size = Vector2i(size, size)
			var c := Vector3(view.center[0], view.center[1], view.center[2])
			var r := float(view.radius)
			var right := Vector3(view.right[0], view.right[1], view.right[2])
			var up := Vector3(view.up[0], view.up[1], view.up[2])
			var d := Vector3(view.d[0], view.d[1], view.d[2])
			# The camera looks along -d from outside the view's sphere: x right, y up, z d.
			var cam_local := Transform3D(Basis(right, up, d), c + d * 3.0 * r)
			for k in transforms.size():
				var xf: Transform3D = transforms[k]
				var s := xf.basis.get_scale().x
				splat.transform = xf
				cam.transform = xf * cam_local
				cam.size = 2.0 * r * s
				cam.near = 0.1 * r * s
				cam.far = 6.0 * r * s
				for f in 3:
					await RenderingServer.frame_post_draw
				var got := vp.get_texture().get_image()
				got.convert(Image.FORMAT_RGBA8)
				var stats := _compare(ref, got)
				var ok: bool = stats.max <= MAX_LEVELS and (_occupancy or stats.mismatch <= MAX_COVERAGE_MISMATCH)
				_views += 1
				if not ok:
					_failures += 1
				worst = maxi(worst, stats.max)
				var tag := "%s %s" % [view.file.get_basename(), "identity" if k == 0 else "moved"]
				mesh_res[tag] = stats
				print("  %s %s: %d / %.3f levels, %.4f%% coverage%s" % [
					name, tag, stats.max, stats.mean, stats.mismatch * 100.0, "" if ok else "  <- DIFFERS"])
				if k == 0 and _sheet and view == node.ref_views[0]:
					sheet_rows.append(_sheet_row(ref, got))
	vp.queue_free()
	_results[name] = mesh_res
	print("check_parity: %s worst %d levels" % [name, worst])
	if _sheet and not sheet_rows.is_empty():
		var w := 0
		var h := 0
		for row in sheet_rows:
			w = maxi(w, row.get_width())
			h += row.get_height()
		var sheet := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
		var y := 0
		for row in sheet_rows:
			sheet.blit_rect(row, Rect2i(Vector2i.ZERO, row.get_size()), Vector2i(0, y))
			y += row.get_height()
		sheet.save_png(ProjectSettings.globalize_path(_out).path_join("parity_%s.png" % name))


func _compare(ref: Image, got: Image) -> Dictionary:
	var a := ref.get_data()
	var b := got.get_data()
	var max_levels := 0
	var total := 0.0
	var covered := 0
	var mismatch := 0
	for i in range(0, a.size(), 4):
		var ca := a[i + 3] > 127
		var cb := b[i + 3] > 127
		if ca != cb:
			mismatch += 1
			continue
		if not ca:
			continue
		var m := maxi(maxi(absi(a[i] - b[i]), absi(a[i + 1] - b[i + 1])), absi(a[i + 2] - b[i + 2]))
		max_levels = maxi(max_levels, m)
		total += m
		covered += 1
	return {
		"max": max_levels,
		"mean": total / maxi(covered, 1),
		"mismatch": float(mismatch) / (a.size() / 4),
		"covered": covered,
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
