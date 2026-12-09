extends SceneTree
## Captures the network variants' gallery (README, "Network variants"): each look - a
## trained variant of train/variants.py, a render-only one, or the base net - drawn as the
## impostor of a PropShowcase prop, in that scene's light, from the same shots.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/NeuralImpostor/tools/variant_gallery.gd -- [--props a,b] [--looks a,b] [--out <dir>]
##
## Per prop and look, --out (default res://Experiments/NeuralImpostor/data/_gallery, which
## git ignores) gets <prop>/<look>.png, a row of SHOTS frames: four cameras around the
## prop, one from above and one close. Looks that move with time (extra_time, extra_world,
## warp) also get <prop>/<look>_time.png, TIME_FRAMES frames from the first camera, a
## second and a half apart. The row "mesh" is the prop itself. tools/variant_sheet.py
## puts them together, labelled, into Screenshots/neural_impostor_variants/.
##
## Besides the table below, a look "vnet_<config>" draws the vertex/pixel split's nets of
## weights_vnet/<config>/ (README, "Vertex/pixel split"), and "w32" the 32-wide nets; give
## them with --looks. "vnet_<config>@<n>" draws that config's nets on a grid of n cells
## instead of the one they were trained on (NeuralImpostor.grid_cells). --vnet-root takes
## the vnet configs from another root, as weights_vnet_sweep/ (the barrel's sweep).
## For a config with offsets (o1), "~<gain>" draws them times that gain
## (NeuralImpostor.offset_gain; "vnet_n16_k8_o1~2"), and "+grid" draws the grid's cells
## over the impostor, so the bending shows ("vnet_n16_k8_o1~1+grid"). The suffixes go in
## the order @, ~, +.
##
## Every impostor is drawn with the occupancy test off, so a variant may draw where the
## mesh has nothing: that is part of its look.

const NeuralImpostorScript := preload("res://Experiments/NeuralImpostor/neural_impostor.gd")
const SCENE := "res://Scenes/Baseline/PropShowcase/PropShowcase.tscn"
const FRAME := Vector2i(400, 300)
const SHOTS := 6
const TIME_FRAMES := 6
const TIME_STEP_S := 1.5
const BASE := "res://Experiments/NeuralImpostor/weights"
const VARIANTS := "res://Experiments/NeuralImpostor/weights_variants"
const VNET := "res://Experiments/NeuralImpostor/weights_vnet"

## look -> [weights root, shader variant ("" = net.json's), shader parameters, moves with time]
var LOOKS := {
	"base": [BASE, "", {}, false],
	"silu": [VARIANTS + "/silu", "", {}, false],
	"abs": [VARIANTS + "/abs", "", {}, false],
	"tri": [VARIANTS + "/tri", "", {}, false],
	"quant": [VARIANTS + "/quant", "", {}, false],
	"sine": [VARIANTS + "/sine", "", {}, false],
	"hifreq": [VARIANTS + "/hifreq", "", {}, false],
	"lofreq": [VARIANTS + "/lofreq", "", {}, false],
	"viewfreq": [VARIANTS + "/viewfreq", "", {}, false],
	"twoplane": [VARIANTS + "/twoplane", "", {}, false],
	"spherical": [VARIANTS + "/spherical", "", {}, false],
	"tiny": [VARIANTS + "/tiny", "", {}, false],
	"extra_time": [VARIANTS + "/extra", "", {"extra_source": 0}, true],
	"extra_world": [VARIANTS + "/extra", "", {"extra_source": 2}, true],
	"warp": [BASE, "warp", {}, true],
	"rquant": [BASE, "rquant", {}, false],
	"w32": ["res://Experiments/NeuralImpostor/weights_w32", "", {}, false],
}

var _props: PackedStringArray = ["EA04_Prop_Barrel_01a", "EA04_Prop_Skull_01a", "EA04_Animal_Bird_01a"]
var _looks: PackedStringArray = []
var _out := "res://Experiments/NeuralImpostor/data/_gallery"
var _vnet_root := VNET
var _errors := 0


func _initialize() -> void:
	_looks = PackedStringArray(LOOKS.keys())
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var value := args[i + 1] if i + 1 < args.size() else ""
		match args[i]:
			"--props":
				_props = value.split(",", false); i += 1
			"--looks":
				_looks = value.split(",", false); i += 1
			"--out":
				_out = value; i += 1
			"--vnet-root":
				_vnet_root = value.trim_suffix("/"); i += 1
			_:
				printerr("variant_gallery: unknown argument %s" % args[i])
				_errors += 1
		i += 1
	_run.call_deferred()


func _run() -> void:
	for prop_name in _props:
		await _capture_prop(prop_name)
	print("variant_gallery: %s" % ("done" if _errors == 0 else "%d errors" % _errors))
	quit(1 if _errors > 0 else 0)


func _capture_prop(prop_name: String) -> void:
	var vp := SubViewport.new()
	vp.size = FRAME
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	var props := scene.get_node("Props")
	var prop := props.get_node_or_null(prop_name) as Node3D
	if prop == null:
		printerr("variant_gallery: PropShowcase has no prop %s" % prop_name)
		_errors += 1
		vp.queue_free()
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
	var target := Vector3(0.0, (b[0] as Vector3).y, 0.0)

	# The orbit's warm light beside PropShowcase's sun, as impostor_test.gd orbit has it.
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

	var dir := ProjectSettings.globalize_path(_out).path_join(prop_name)
	DirAccess.make_dir_recursive_absolute(dir)
	await _save_row(vp, cam, target, r, dir.path_join("mesh.png"))

	var meshes := prop.find_children("*", "MeshInstance3D", true, false)
	for look in _looks:
		if look.begins_with("vnet_") and not LOOKS.has(look):
			var config := look.trim_prefix("vnet_").get_slice("+", 0).get_slice("~", 0).get_slice("@", 0)
			LOOKS[look] = [_vnet_root.path_join(config), "", {}, false]
		if not LOOKS.has(look):
			printerr("variant_gallery: unknown look %s" % look)
			_errors += 1
			continue
		var spec: Array = LOOKS[look]
		var imps := []
		for node in meshes:
			var mi := node as MeshInstance3D
			var wdir := NeuralImpostorScript.weights_dir_for(mi.mesh, spec[0])
			if wdir == "":
				printerr("variant_gallery: no %s weights for %s" % [look, mi.name])
				_errors += 1
				continue
			var imp: MeshInstance3D = NeuralImpostorScript.new()
			imp.variant = spec[1]
			var mods := look.get_slice("+", 0)
			if mods.contains("@"):
				imp.grid_cells = int(mods.get_slice("~", 0).get_slice("@", 1))
			if mods.contains("~"):
				imp.offset_gain = float(mods.get_slice("~", 1))
			imp.weights_dir = wdir
			scene.add_child(imp)
			imp.global_transform = mi.global_transform
			var mat := imp.material_override as ShaderMaterial
			if mat == null:
				_errors += 1
				imp.free()
				continue
			# Materials are shared by folder: set every parameter, the defaults included.
			mat.set_shader_parameter("use_occupancy", false)
			if look.begins_with("vnet_"):
				mat.set_shader_parameter("grid_lines", 0.8 if look.ends_with("+grid") else 0.0)
			for k in spec[2]:
				mat.set_shader_parameter(k, spec[2][k])
			imps.append(imp)
		if imps.is_empty():
			continue
		prop.visible = false
		await _save_row(vp, cam, target, r, dir.path_join(look + ".png"))
		if spec[3]:
			await _save_time(vp, cam, target, r, dir.path_join(look + "_time.png"))
		for imp in imps:
			imp.free()
		prop.visible = true
		print("variant_gallery: %s %s" % [prop_name, look])
	vp.queue_free()


func _shot(cam: Camera3D, target: Vector3, r: float, k: int) -> void:
	var dist := 2.3 * r
	var el := deg_to_rad(18.0)
	var az := 0.6 + TAU * k / 4.0
	if k == 4:
		el = deg_to_rad(60.0)
	elif k == 5:
		dist = 1.35 * r
		el = deg_to_rad(10.0)
		az = 0.2
	cam.position = target + dist * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
	cam.look_at(target, Vector3.UP)


func _save_row(vp: SubViewport, cam: Camera3D, target: Vector3, r: float, path: String) -> void:
	var row := Image.create_empty(FRAME.x * SHOTS, FRAME.y, false, Image.FORMAT_RGBA8)
	for k in SHOTS:
		_shot(cam, target, r, k)
		# The first frames of a new material may still be compiling its pipeline.
		for f in (12 if k == 0 else 4):
			await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		row.blit_rect(img, Rect2i(Vector2i.ZERO, FRAME), Vector2i(k * FRAME.x, 0))
	row.save_png(path)


func _save_time(vp: SubViewport, cam: Camera3D, target: Vector3, r: float, path: String) -> void:
	var row := Image.create_empty(FRAME.x * TIME_FRAMES, FRAME.y, false, Image.FORMAT_RGBA8)
	_shot(cam, target, r, 0)
	for k in TIME_FRAMES:
		var start := Time.get_ticks_msec()
		while Time.get_ticks_msec() - start < int(TIME_STEP_S * 1000.0):
			await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		row.blit_rect(img, Rect2i(Vector2i.ZERO, FRAME), Vector2i(k * FRAME.x, 0))
	row.save_png(path)


## The world-space bounding sphere [centre, radius] of the meshes under a node.
func _bounds(under: Node) -> Array:
	var box := AABB()
	var first := true
	for node in under.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var bb := mi.global_transform * mi.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	return [box.get_center(), box.size.length() * 0.5]
