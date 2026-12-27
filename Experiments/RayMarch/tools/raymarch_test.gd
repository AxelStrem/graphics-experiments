extends SceneTree
## Looks at and times the ray marched solids in Blockout. Run windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/raymarch_test.gd -- <mode> [--out <dir>] [--preset <name>] [--theme <name>] [--seconds <n>] [--floor <ms>]
##
## Modes (default --out res://Screenshots/raymarch):
##   sheet     every preset on a box, a sphere, a column, a cone, a torus, a capsule and a
##             prism, a row each: sheet.png
##   sweep     one coefficient at a time, on a box, a sphere and a column:
##             sweep_<family's preset>.png
##   kinds     the kinds of mirrors side by side: kinds.png
##   colors    the ways to colour: colors.png
##   drift     what the drift can do, one amount at a time (DRIFTS), on every solid of
##             Blockout but the ground: a row each, of Shot_A, Shot_B, and Shot_B after 1 and
##             5 m forward: drift.png. With --preset or --theme (split by commas) those
##             instead: looks.png
##   overstep  how many pixels change when the steps are a quarter as long, for every mapping
##             and preset, or for those of --preset; pictures of the worst. With --close also
##             in Blockout, along a wall 25 cm away and down the street
##   closeup   the camera nearly touching a building, per family, and the step counts:
##             closeup_<preset>.png, closeup_<preset>_steps.png
##   steps     the step count of each Shot_* camera as a heat map: steps_<shot>.png, in
##             --theme (one of apply_raymarch.gd's) if given
##   step_count  the steps a pixel of a solid takes on average, read back from that heat map,
##             in each of --theme (split by commas): a measure of cost that other programs' use
##             of the GPU cannot change. Without the shadows'
##   shadows   Shot_A, in --theme if given, in each shadow mode, and with the solids in the depth prepass (which
##             gives them SSAO): shadows_<mode>.png, prepass.png
##   motion    a second of Shot_A in --theme with the camera still, native and with FSR 2:
##             <out>/motion/<setting>/, for motion.py. Needs --fixed-fps 60 as dolly does
##   walk      the same with the camera walking forward from Shot_B at 4.5 m/s, in --theme or
##             --preset, for 4 s: <out>/walk/<name>/. --moves still for a still camera, and
##             --view fsr1_50 for one of DOLLY's settings
##   fsr1      native against FSR 1 at 3840x2160, one part of Shot_A at the picture's own pixels,
##             a row for each of --theme (default SHEET_THEMES), a column for each of
##             --settings (DOLLY's, default SHEET_SETTINGS): fsr1.png
##   dolly     frames of each of MOVES (a slow and a fast sideways move, and a solid moving
##             past a still camera), for each setting of DOLLY and supersampled 4x4 as the
##             references (with all the detail, and with native's): <out>/dolly/<move>_<setting>/. tools/shimmer.py turns them into
##             numbers. --settings <a,b> and --moves <a,b> pick some; --size <WxH> (default
##             960x540); --theme as for steps, with what animates it held still. Give it a
##             scratch --out, and Godot's own --fixed-fps 60 before the "--", as FSR 2 goes by
##             the frame time.
##   bench     GPU ms of the baseline and of every family at 4, 6 and 8 iterations, of the
##             shadow modes, and of the prepass, at three shots and the close-up:
##             raymarch_bench.json. Other programs' work on the GPU can multiply a frame's
##             time, so each case is timed in short bursts, with the plain baseline timed
##             just before and after. A burst counts only if both of those are within 20%
##             of --floor (default 1.0), the baseline's GPU ms on this machine when nothing
##             else runs; while the GPU is busy, the bench waits. It goes on until every
##             case has 3 such bursts, or for --seconds (default 100), and writes their
##             median and how many there were.
##   drift_bench  the same for the looks and themes with a drift, and what a drift of 0
##             costs: drift_bench.json
##             Where the GPU is never quiet, --busy on any of these goes round all the cases
##             for the whole of --seconds instead, and writes each one's fastest frame: the
##             one least disturbed, good for comparing the cases of one run.
##   looks_bench  the same for every named look and theme: looks_bench.json
##   upscale_bench  the same for the scene as saved: native, TAA, FSR 1 and FSR 2 at
##             1920x1080, and at 3840x2160 native, FSR 1 and FSR 2, and three other themes
##             native: upscale_bench.json. --cases <a,b> times only those.

const ViewScaling := preload("res://Tools/view_scaling.gd")
const Apply := preload("res://Experiments/RayMarch/tools/apply_raymarch.gd")
const SCENE := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const FULL := Vector2i(1920, 1080)
const FAMILY_PRESETS: PackedStringArray = ["menger", "kaleido", "mandelbox"]
# What each dolly setting changes: "detail" (detail_pixels), "grazing",
# "super" (supersampling), and "view" and "scale" as ViewScaling takes them.
const DOLLY := {
	"reference": {"detail": 1.0, "grazing": 0.0, "super": 4},
	# The same levels as "native", smooth: what is left is aliasing and ghosting.
	"smooth": {"detail": 8.0, "super": 4},
	"p1_g0": {"detail": 1.0, "grazing": 0.0},
	"p2_g0": {"grazing": 0.0},
	"native": {},
	"p2_g1": {"grazing": 1.0},
	"p4_g05": {"detail": 4.0},
	"taa": {"view": "taa"},
	"fsr2_100": {"view": "fsr2"},
	"fsr2_77": {"view": "fsr2", "scale": 0.77},
	"fsr2_67": {"view": "fsr2", "scale": 0.67},
	"fsr2_50": {"view": "fsr2", "scale": 0.5},
	# Without telling the shader of the scale: detail fades as if the picture were small.
	"fsr2_50_coarse": {"view": "fsr2", "scale": 0.5, "coarse": true},
	"fsr1_77": {"view": "fsr1", "scale": 0.77},
	"fsr1_67": {"view": "fsr1", "scale": 0.67},
	"fsr1_50": {"view": "fsr1", "scale": 0.5},
	"fsr1_40": {"view": "fsr1", "scale": 0.4},
	"fsr1_33": {"view": "fsr1", "scale": 0.33},
	# Telling the shader "told" as its view_scale under FSR 1, for finer detail than it
	# draws by itself: _mid halfway (the scale's square root), _fine all of the scale.
	"fsr1_50_mid": {"view": "fsr1", "scale": 0.5, "told": 0.71},
	"fsr1_50_fine": {"view": "fsr1", "scale": 0.5, "told": 0.5},
	"fsr1_33_mid": {"view": "fsr1", "scale": 0.33, "told": 0.57},
	"fsr1_33_fine": {"view": "fsr1", "scale": 0.33, "told": 0.33},
	# The viewport's fsr_sharpness, 0 the sharpest; the default is 0.2.
	"fsr1_50_sharpest": {"view": "fsr1", "scale": 0.5, "sharpness": 0.0},
	"fsr1_50_soft": {"view": "fsr1", "scale": 0.5, "sharpness": 1.0},
}
const SHEET_THEMES: PackedStringArray = ["stone", "glow", "kaleidoscope", "clockwork"]
const SHEET_SETTINGS: PackedStringArray = ["native", "fsr1_50", "fsr1_50_mid", "fsr1_33", "fsr1_33_mid"]
# The part of the 3840x2160 picture the sheet shows of each, pixel for pixel.
const SHEET_PART := Rect2i(1180, 900, 640, 360)
# Metres and degrees a frame. The camera moves sideways, or a "solid" does in front of it.
const MOVES := {
	"A_Plaza": {"shot": "Shot_A_Plaza", "step": 0.01},
	"B_Street": {"shot": "Shot_B_Street", "step": 0.01},
	"A_fast": {"shot": "Shot_A_Plaza", "step": 0.1},
	"A_mover": {"shot": "Shot_A_Plaza", "step": 0.04, "solid": "Blocks/Sphere", "along": Vector3.BACK, "turn": 2.0},
}
const DOLLY_FRAMES := 12
const LOOKS: PackedStringArray = ["rosette", "pinwheel", "reef", "clockwork", "breathing", "chrome", "ember", "circuit"]
const DRIFT_LOOKS: PackedStringArray = ["vertigo", "whirlpool", "overgrown", "ruins", "stained_glass", "lantern", "frenzy", "pulse"]
const DRIFT_THEMES: PackedStringArray = ["vertigo", "overgrown", "cathedral", "frenzy"]
# For `drift`: [label, base preset, what is changed].
const DRIFTS := [
	["none", "menger", {}],
	["distance turns the folds, 4 degrees a metre", "menger", {"drift_distance": 0.1, "drift_rotation": 40.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["the same, 12 degrees a metre", "menger", {"drift_distance": 0.3, "drift_rotation": 40.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["distance screws the pattern", "menger", {"drift_distance": 0.1, "drift_twist": 20.0}],
	["distance bends the pattern", "menger", {"drift_distance": 0.1, "drift_bend": 0.4}],
	["distance moves the offset", "menger", {"drift_distance": 0.1, "drift_offset": Vector3(0.3, 0.3, 0.4)}],
	["noise and seed turn the folds", "menger", {"drift_noise": 1.0, "drift_seed": 2.0, "drift_rotation": 30.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["noise and seed bend and screw", "menger", {"drift_noise": 1.0, "drift_seed": 2.0, "drift_bend": 0.5, "drift_twist": 15.0}],
	["cells whole and missing", "menger", {"cells_whole": 0.15, "cells_missing": 0.2}],
	["cells of different folds", "menger", {"cell_variety": 1.0}],
	["distance turns the folds, 4 degrees a metre", "kaleido", {"drift_distance": 0.1, "drift_rotation": 40.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["noise and seed turn the folds, 20 degrees at most", "kaleido", {"drift_noise": 1.0, "drift_seed": 6.0, "drift_limit": 1.0, "drift_rotation": 20.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["cells of different folds", "kaleido", {"cell_variety": 1.0}],
	["distance turns the folds, 4 degrees a metre", "mandelbox", {"drift_distance": 0.1, "drift_rotation": 40.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["noise and seed turn the folds", "mandelbox", {"drift_noise": 1.0, "drift_seed": 2.0, "drift_rotation": 30.0, "drift_axis": Vector3(0.3, 0.2, 1)}],
	["cells of different folds", "mandelbox", {"cell_variety": 1.0}],
]
const ALBEDO := Color(0.72, 0.6, 0.45)
# For `sweep`: a base preset of each family, and the values each coefficient takes in turn.
const SWEEP := {
	"menger": {
		"fold_scale": [2.0, 2.5, 3.0, 4.0],
		"fold_offset": [Vector3(1, 1, 0.5), Vector3(1, 0.6, 1), Vector3(0.7, 0.7, 1), Vector3(1.2, 1.2, 1)],
		"fold_rotation": [Vector3(0, 0, 15), Vector3(15, 0, 0), Vector3(20, 20, 0), Vector3(45, 0, 45)],
		"cell": [0.4, 0.8, 1.25, 2.5],
		"shell_depth": [0.1, 0.3, 0.7, 1.2],
		"mapping": [1, 2, 3, 4],
	},
	"kaleido": {
		"fold_scale": [1.5, 1.8, 2.1, 2.8],
		"fold_offset": [Vector3(1, 1, 0.3), Vector3(1, 0.5, 1), Vector3(1, 0.5, 0.2), Vector3(0.8, 0.8, 0.8)],
		"fold_rotation": [Vector3(0, 0, 15), Vector3(15, 0, 0), Vector3(0, 30, 0), Vector3(30, 30, 30)],
		"cell": [0.4, 0.8, 1.5, 2.5],
		"shell_depth": [0.1, 0.3, 0.6, 1.2],
		"mapping": [1, 2, 3, 4],
	},
	"mandelbox": {
		"fold_scale": [-2.0, -1.5, 2.2, 3.0],
		"fold_offset": [Vector3(1.5, 0, 0), Vector3(2, 0, 0), Vector3(4, 0, 0), Vector3(6, 0, 0)],
		"fold_rotation": [Vector3(0, 0, 15), Vector3(15, 0, 0), Vector3(20, 20, 0), Vector3(45, 0, 45)],
		"min_radius": [0.2, 0.35, 0.7, 0.9],
		"cell": [0.4, 0.8, 1.4, 2.5],
		"shell_depth": [0.1, 0.3, 0.6, 1.2],
		"mapping": [1, 2, 3, 4],
	},
}
# For `kinds` and `colors`: [label, base preset, what is changed].
const KINDS := [
	["A  mirrored grid", "menger", {"fold_rotation": Vector3(0, 0, 15)}],
	["B  repeated grid, no mirrors between cells", "menger", {"fold_rotation": Vector3(0, 0, 15), "mapping": 1}],
	["C  wedges round the axis", "menger", {"fold_rotation": Vector3(0, 0, 15), "mapping": 2}],
	["D  a polyhedron's mirrors", "menger", {"fold_rotation": Vector3(0, 0, 15), "mapping": 3}],
	["E  mirrored at the surface", "menger", {"fold_rotation": Vector3(0, 0, 15), "mapping": 4}],
	["F  diagonal mirrors in each level", "kaleido_twist", {}],
	["G  mirrored in a sphere", "mandelbox", {}],
	["H  a real mirror, of the sky", "menger", {"metallic": 1.0, "roughness": 0.08, "trap_strength": 0.3}],
]
const COLORS := [
	["traps, from the mesh's colour", "mandelbox", {}],
	["palette", "mandelbox", {"color_mode": 1}],
	["palette, faster", "mandelbox", {"color_mode": 1, "palette_rate": Vector3(3, 3, 3)}],
	["bands by iteration", "mandelbox", {"color_mode": 2}],
	["glowing creases", "mandelbox", {"crease_energy": 3.0}],
	["bands, glowing creases", "mandelbox", {"color_mode": 2, "crease_energy": 3.0, "crease_color": Color(0.1, 0.6, 1.0)}],
]
# The way ahead of Shot_B_Street, along the street, and how long `walk` goes along it.
const WALK := Vector3.RIGHT
const WALK_FRAMES := 240
# Frames drawn before those: standing still, then moving.
const DOLLY_STILL := 60
const DOLLY_LEAD := 20
const WARMUP_FRAMES := 4
const BURST_FRAMES := 5
# How much slower than --floor the baseline may be in a quiet moment.
const QUIET := 1.2
const QUIET_BURSTS := 3

var _mode := "sheet"
var _out := "res://Screenshots/raymarch"
var _presets: PackedStringArray = []
var _theme := "stone"
var _themes_given := false
var _cases: PackedStringArray = []
var _seconds := 100.0
var _floor := 1.0
var _size := Vector2i(960, 540)
var _dolly_names: PackedStringArray = DOLLY.keys()
var _settings_given := false
var _moves: PackedStringArray = []
var _view := "native"
var _close := false
var _busy := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--out":
				_out = args[i + 1].trim_suffix("/"); i += 1
			"--preset":
				_presets = args[i + 1].split(",", false); i += 1
			"--theme":
				_theme = args[i + 1]; _themes_given = true; i += 1
			"--seconds":
				_seconds = float(args[i + 1]); i += 1
			"--floor":
				_floor = float(args[i + 1]); i += 1
			"--settings":
				_dolly_names = args[i + 1].split(",", false); _settings_given = true; i += 1
			"--cases":
				_cases = args[i + 1].split(",", false); i += 1
			"--moves":
				_moves = args[i + 1].split(",", false); i += 1
			"--view":
				_view = args[i + 1]; i += 1
			"--busy":
				_busy = true
			"--close":
				_close = true
			"--size":
				var parts := args[i + 1].split("x")
				_size = Vector2i(int(parts[0]), int(parts[1])); i += 1
			_:
				_mode = args[i]
		i += 1
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	_run()


func _run() -> void:
	await process_frame
	match _mode:
		"sheet":
			await _sheet()
		"sweep":
			await _sweep()
		"kinds":
			await _kinds()
		"colors":
			await _colors()
		"drift":
			await _drift()
		"walk":
			await _walk()
		"drift_bench":
			await _drift_bench()
		"overstep":
			await _overstep()
		"closeup":
			await _closeup()
		"steps":
			await _steps()
		"step_count":
			await _step_count()
		"shadows":
			await _shadows()
		"motion":
			await _motion()
		"fsr1":
			await _fsr1_sheet()
		"dolly":
			await _dolly()
		"bench":
			await _bench()
		"looks_bench":
			await _looks_bench()
		"upscale_bench":
			await _upscale_bench()
		_:
			printerr("raymarch_test: no mode %s" % _mode)
			quit(2)
			return
	quit(0)


func _viewport(size: Vector2i, view := "off", scale := 1.0) -> SubViewport:
	var vp := SubViewport.new()
	ViewScaling.apply(vp, view, scale)
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


func _shot(vp: SubViewport, file: String) -> void:
	for f in 12:
		await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(ProjectSettings.globalize_path(_out).path_join(file))
	print("raymarch_test: ", file)


func _materials(under: Node) -> Array:
	var mats := []
	for mi in under.find_children("*", "MeshInstance3D", true, false):
		if mi.material_override is ShaderMaterial:
			mats.append(mi.material_override)
	return mats


func _set_all(under: Node, param: String, value: Variant) -> void:
	for m in _materials(under):
		m.set_shader_parameter(param, value)


## Blockout with fractal solids, and a camera nearly touching one of its buildings.
func _blockout(vp: SubViewport, preset := "", theme := "stone") -> Node:
	var scene := (load(SCENE) as PackedScene).instantiate()
	if preset != "none":
		Apply.apply_to(scene, preset, false, theme)
	vp.add_child(scene)
	var cam := Camera3D.new()
	cam.name = "Shot_Closeup"
	cam.fov = 60.0
	cam.near = 0.02
	scene.add_child(cam)
	# Building3N's sunlit side is at z = -10.18: 25 cm off it, looking a little along it.
	cam.position = Vector3(1.0, 1.7, -9.93)
	cam.look_at(cam.position + Vector3(0.35, 0.1, -1.0))
	return scene


func _sheet() -> void:
	var names := _presets
	if names.is_empty():
		for f in DirAccess.get_files_at(Apply.PRESETS):
			names.append(f.get_basename())
	var cone := CylinderMesh.new(); cone.top_radius = 0.0; cone.bottom_radius = 2.0; cone.height = 5.0
	var torus := TorusMesh.new(); torus.inner_radius = 1.0; torus.outer_radius = 2.4
	var capsule := CapsuleMesh.new(); capsule.radius = 1.1; capsule.height = 5.0
	var prism := PrismMesh.new(); prism.size = Vector3(4, 4, 4); prism.left_to_right = 0.8
	var panels := []
	for n in names:
		panels.append([n, load("%s/%s.tres" % [Apply.PRESETS, n])])
	await _panels("sheet.png", panels, 1, Vector2i(1920, 480), Vector3(0, 8, 26).length(), _three_solids() + ([cone, torus, capsule, prism] as Array[Mesh]))
	print("raymarch_test: rows: ", ", ".join(names))


func _three_solids() -> Array[Mesh]:
	var box := BoxMesh.new(); box.size = Vector3(4, 5, 4)
	var sphere := SphereMesh.new(); sphere.radius = 2.2; sphere.height = 4.4
	var column := CylinderMesh.new(); column.top_radius = 1.0; column.bottom_radius = 1.0; column.height = 5.0
	return [box, sphere, column]


## A row of solids on empty ground in Blockout's light: [viewport, the solids' parent, the
## picture's label].
func _stage(size: Vector2i, distance: float) -> Array:
	var vp := _viewport(size)
	var scene := (load(SCENE) as PackedScene).instantiate()
	vp.add_child(scene)
	scene.get_node("Blocks").free()
	scene.get_node("Props").free()
	var cam := Camera3D.new()
	cam.fov = 26.0
	scene.add_child(cam)
	cam.position = Vector3(0, 8, 26).normalized() * distance
	cam.look_at(Vector3(0, 2.2, 0))
	cam.make_current()
	var holder := Node3D.new()
	scene.add_child(holder)
	var label := Label.new()
	label.position = Vector2(8, 4)
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color", Color.BLACK)
	vp.add_child(label)
	return [vp, holder, label]


func _put_solids(holder: Node3D, meshes: Array[Mesh], preset: RayMarchPreset) -> void:
	for c in holder.get_children():
		c.free()
	for k in meshes.size():
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[k]
		mi.position = Vector3((k - (meshes.size() - 1) * 0.5) * 5.6, 2.5, 0)
		mi.rotation_degrees = Vector3(70 if meshes[k] is TorusMesh else 0, 30, 0)
		mi.material_override = RayMarchSolid.material_for(meshes[k], ALBEDO, preset)
		holder.add_child(mi)


## One picture of many: `panels` are [label, preset], each drawn on every one of `meshes`.
func _panels(file: String, panels: Array, columns: int, size: Vector2i, distance: float, meshes: Array[Mesh]) -> void:
	var stage := _stage(size, distance)
	var sheet := Image.create_empty(size.x * columns, size.y * ceili(panels.size() / float(columns)), false, Image.FORMAT_RGB8)
	for i in panels.size():
		stage[2].text = panels[i][0]
		_put_solids(stage[1], meshes, panels[i][1])
		for f in 6:
			await RenderingServer.frame_post_draw
		var img: Image = stage[0].get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, size), Vector2i(i % columns, i / columns) * size)
	stage[0].free()
	sheet.save_png(ProjectSettings.globalize_path(_out).path_join(file))
	print("raymarch_test: ", file)


## A preset, changed.
func _with(preset: String, changes: Dictionary) -> RayMarchPreset:
	var p := (load("%s/%s.tres" % [Apply.PRESETS, preset]) as RayMarchPreset).duplicate() as RayMarchPreset
	for key: String in changes:
		p.set(key, changes[key])
	return p


func _sweep() -> void:
	for base: String in SWEEP:
		var panels := []
		for key: String in SWEEP[base]:
			for value in SWEEP[base][key]:
				var shown = RayMarchPreset.Mapping.keys()[value].to_lower() if key == "mapping" else value
				panels.append(["%s: %s %s" % [base, key, shown], _with(base, {key: value})])
		await _panels("sweep_%s.png" % base, panels, 4, Vector2i(560, 300), 23.0, _three_solids())


func _kinds() -> void:
	var panels := []
	for k: Array in KINDS:
		panels.append([k[0], _with(k[1], k[2])])
	await _panels("kinds.png", panels, 2, Vector2i(960, 480), 21.0, _three_solids())


func _colors() -> void:
	var panels := []
	for k: Array in COLORS:
		panels.append([k[0], _with(k[1], k[2])])
	await _panels("colors.png", panels, 2, Vector2i(960, 480), 21.0, _three_solids())


## Puts a preset that is not saved on every solid of a _blockout() but the ground.
func _wear(scene: Node, preset: RayMarchPreset) -> void:
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mi.material_override is ShaderMaterial and not Apply.is_ground(mi.mesh):
			var old := mi.get_active_material(0) as ShaderMaterial
			# Trees and living forms have colours of their own, and no color_surface to hand on.
			var albedo: Variant = old.get_shader_parameter("color_surface")
			mi.material_override = RayMarchSolid.material_for(mi.mesh, ALBEDO if albedo == null else albedo, preset)


func _drift() -> void:
	# [label, theme, preset, changes]
	var rows := []
	if _theme != "stone":
		for t in _theme.split(","):
			rows.append([t, t, "", {}])
	elif _presets.size():
		for p in _presets:
			rows.append([p, "stone", p, {}])
	else:
		for d: Array in DRIFTS:
			rows.append(["%s: %s" % [d[1], d[0]], "stone", d[1], d[2]])
	var size := Vector2i(640, 360)
	var sheet := Image.create_empty(size.x * 4, size.y * rows.size(), false, Image.FORMAT_RGB8)
	for i in rows.size():
		var vp := _viewport(size)
		var scene := _blockout(vp, rows[i][2], rows[i][1])
		if not (rows[i][3] as Dictionary).is_empty():
			_wear(scene, _with(rows[i][2], rows[i][3]))
		var label := Label.new()
		label.position = Vector2(8, 4)
		label.add_theme_font_size_override("font_size", 18)
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 6)
		vp.add_child(label)
		for k in 4:
			label.text = rows[i][0] if k == 0 else ["", "", "1 m on", "5 m on"][k]
			var cam := scene.get_node("Shot_A_Plaza" if k == 0 else "Shot_B_Street") as Camera3D
			cam.make_current()
			var from := cam.position
			cam.position += WALK * [0.0, 0.0, 1.0, 5.0][k]
			for f in 8:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(img, Rect2i(Vector2i.ZERO, size), Vector2i(k, i) * size)
			cam.position = from
		vp.free()
	var file := "drift.png" if _presets.is_empty() and _theme == "stone" else "looks.png"
	sheet.save_png(ProjectSettings.globalize_path(_out).path_join(file))
	print("raymarch_test: ", file)


## Walking speed, a frame at 60 a second: 4.5 m/s.
func _walk() -> void:
	var with: Dictionary = DOLLY[_view]
	var still := _moves.has("still")
	var name_of := (_presets[0] if _presets.size() else _theme) + ("_still" if still else "") + ("" if _view == "native" else "_" + _view)
	var dir := ProjectSettings.globalize_path(_out).path_join("walk/" + name_of)
	DirAccess.make_dir_recursive_absolute(dir)
	var vp := _viewport(_size, with.get("view", "off"), with.get("scale", 1.0))
	var scene := _blockout(vp, _presets[0] if _presets.size() else "", _theme)
	var cam := scene.get_node("Shot_B_Street") as Camera3D
	cam.make_current()
	var from := cam.position
	for f in range(-20, WALK_FRAMES):
		if not still:
			cam.position = from + WALK * maxi(f, 0) * 4.5 / 60.0
		await RenderingServer.frame_post_draw
		if f >= 0:
			vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
	vp.free()
	print("raymarch_test: walk ", name_of)


## Where a march of the preset's own steps differs from one of steps so short that they
## cannot pass over anything: holes and noise from too long a step.
func _overstep() -> void:
	var tests := []
	for m: String in RayMarchPreset.Mapping:
		for base in ["menger", "kaleido", "mandelbox_coral"]:
			tests.append(["%s_%s" % [m.to_lower(), base], _with(base, {"mapping": RayMarchPreset.Mapping[m]})])
	if _presets.size():
		tests.clear()
	for f in DirAccess.get_files_at(Apply.PRESETS):
		if not f.begins_with("paving") and (_presets.is_empty() or _presets.has(f.get_basename())):
			# The two pictures are taken at different times: nothing may move by that. Only trees
			# have a wind_rate and only living forms a life_rate; the others ignore them.
			tests.append([f.get_basename(), _with(f.get_basename(), {"spin_speed": 0.0, "breathe_rate": 0.0, "drift_speed": 0.0,
					"drift_noise_speed": 0.0, "run_rate": 0.0, "wind_rate": 0.0, "life_rate": 0.0})])
	if _close:
		await _overstep_close(tests)
		return
	var stage := _stage(Vector2i(960, 480), 21.0)
	for t in tests:
		var got: Array[Image] = []
		for short in [false, true]:
			var p := t[1] as RayMarchPreset
			if short:
				p.relaxation *= 0.25
				p.max_steps = 1000
			_put_solids(stage[1], _three_solids(), p)
			# Not to compare the shadows' own cap on steps.
			_set_all(stage[1], "shadow_steps", 1000)
			for f in 6:
				await RenderingServer.frame_post_draw
			got.append(stage[0].get_texture().get_image())
		var off := _pixels_off(got)
		print("raymarch_test: overstep %-28s pixels off, box %5d sphere %5d column %5d" % [t[0], off[0], off[1], off[2]])
		if off[0] + off[1] + off[2] > 1500:
			got[0].save_png(ProjectSettings.globalize_path(_out).path_join("overstep_%s.png" % t[0]))
			got[1].save_png(ProjectSettings.globalize_path(_out).path_join("overstep_%s_short.png" % t[0]))


## How many pixels differ between two pictures, in each third of the width.
func _pixels_off(got: Array[Image]) -> PackedInt32Array:
	var off := PackedInt32Array([0, 0, 0])
	for y in got[0].get_height():
		for x in got[0].get_width():
			var a := got[0].get_pixel(x, y)
			var b := got[1].get_pixel(x, y)
			if maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > 0.12:
				off[x * 3 / got[0].get_width()] += 1
	return off


## The same in Blockout, where a drift has room to grow: every solid but the ground wears the
## preset, seen from 25 cm off a wall, along that wall, and down the street.
func _overstep_close(tests: Array) -> void:
	for t in tests:
		var vp := _viewport(Vector2i(960, 480))
		var scene := _blockout(vp, "menger")
		var shots := {"wall": scene.get_node("Shot_Closeup"), "grazing": Camera3D.new(), "street": scene.get_node("Shot_B_Street")}
		scene.add_child(shots.grazing)
		shots.grazing.near = 0.02
		shots.grazing.position = Vector3(-2.5, 1.7, -9.93)
		shots.grazing.look_at(shots.grazing.position + Vector3(1.0, 0.1, -0.12))
		var report := ""
		for s: String in shots:
			(shots[s] as Camera3D).make_current()
			var got: Array[Image] = []
			for short in [false, true]:
				var p := (t[1] as RayMarchPreset).duplicate() as RayMarchPreset
				if short:
					p.relaxation *= 0.25
					p.max_steps = 1000
				_wear(scene, p)
				_set_all(scene, "shadow_steps", 1000)
				for f in 6:
					await RenderingServer.frame_post_draw
				got.append(vp.get_texture().get_image())
			var off := _pixels_off(got)
			report += "  %s %.2f%%" % [s, 100.0 * (off[0] + off[1] + off[2]) / (960.0 * 480.0)]
			for i in 2:
				got[i].save_png(ProjectSettings.globalize_path(_out).path_join("close_%s_%s%s.png" % [t[0], s, "_short" if i else ""]))
		vp.free()
		print("raymarch_test: overstep %-16s pixels off," % t[0], report)


func _closeup() -> void:
	for p in (_presets if _presets.size() else FAMILY_PRESETS):
		var vp := _viewport(FULL)
		var scene := _blockout(vp, p)
		(scene.get_node("Shot_Closeup") as Camera3D).make_current()
		await _shot(vp, "closeup_%s.png" % p)
		_set_all(scene, "debug_view", 1)
		await _shot(vp, "closeup_%s_steps.png" % p)
		vp.free()


func _steps() -> void:
	var vp := _viewport(FULL)
	var scene := _blockout(vp, "", _theme)
	_set_all(scene, "debug_view", 1)
	for cam in scene.find_children("Shot_*", "Camera3D", false, false):
		(cam as Camera3D).make_current()
		await _shot(vp, "steps_%s.png" % String(cam.name).trim_prefix("Shot_"))


func _step_count() -> void:
	# The heat map's colours, as a picture has them.
	const SHADES := 512
	var heat: Array[Vector3] = []
	for i in SHADES:
		var x := i / float(SHADES - 1)
		var c := Color(clampf(3.0 * x - 1.0, 0, 1), clampf(2.0 - absf(4.0 * x - 2.0), 0, 1), clampf(1.5 - 3.0 * x, 0, 1)).linear_to_srgb()
		heat.append(Vector3(c.r, c.g, c.b))
	for t in _theme.split(","):
		var vp := _viewport(Vector2i(480, 270))
		var scene := _blockout(vp, "", t)
		_set_all(scene, "debug_view", 1)
		# Only the map's own light, on black: no sky, glow or tone mapping.
		var env := Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color.BLACK
		env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
		(scene.find_children("*", "WorldEnvironment")[0] as WorldEnvironment).environment = env
		vp.msaa_3d = Viewport.MSAA_DISABLED
		var report := ""
		for s in ["Shot_A_Plaza", "Shot_B_Street", "Shot_C_Aerial", "Shot_Closeup"]:
			(scene.get_node(s) as Camera3D).make_current()
			for f in 6:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			var sum := 0.0
			var n := 0
			for y in range(0, img.get_height(), 3):
				for x in range(0, img.get_width(), 3):
					var c := img.get_pixel(x, y)
					var v := Vector3(c.r, c.g, c.b)
					if v.length() < 0.1:
						continue
					var best := 0
					for i in SHADES:
						if v.distance_squared_to(heat[i]) < v.distance_squared_to(heat[best]):
							best = i
					sum += best / float(SHADES - 1) * 96.0
					n += 1
			report += "  %s %.1f" % [s.trim_prefix("Shot_"), sum / maxi(n, 1)]
		vp.free()
		print("raymarch_test: steps a pixel, %-13s" % t, report)


## The same materials in the depth prepass: their shaders without the render mode.
func _put_in_prepass(scene: Node) -> void:
	var shaders := {}
	for m in _materials(scene):
		var s: Shader = m.shader
		if not shaders.has(s):
			var c := Shader.new()
			c.code = s.code.replace("depth_prepass_disabled, ", "")
			shaders[s] = c
		m.shader = shaders[s]


func _shadows() -> void:
	var vp := _viewport(FULL)
	var scene := _blockout(vp, "", _theme)
	(scene.get_node("Shot_A_Plaza") as Camera3D).make_current()
	for mode in 3:
		_set_all(scene, "shadow_mode", mode)
		await _shot(vp, "shadows_%s.png" % ["full", "cheap", "mesh"][mode])
	_set_all(scene, "shadow_mode", 1)
	_put_in_prepass(scene)
	await _shot(vp, "prepass.png")


func _motion() -> void:
	for view in ["off", "fsr2"]:
		var dir := ProjectSettings.globalize_path(_out).path_join("motion/%s" % ("native" if view == "off" else view))
		DirAccess.make_dir_recursive_absolute(dir)
		var vp := _viewport(_size, view)
		var scene := _blockout(vp, "", _theme)
		(scene.get_node("Shot_A_Plaza") as Camera3D).make_current()
		for f in range(-DOLLY_STILL, 60):
			await RenderingServer.frame_post_draw
			if f >= 0:
				vp.get_texture().get_image().save_png(dir.path_join("%03d.png" % f))
		vp.free()
	print("raymarch_test: motion")


## Holds still what TIME moves, so that pictures taken at different times show the same.
func _freeze(scene: Node) -> void:
	for param in ["spin_speed", "breathe_speed", "drift_speed", "drift_noise_speed"]:
		_set_all(scene, param, 0.0)


## A _blockout() in a viewport drawn as one of DOLLY's settings has it: [viewport, scene].
func _as_set(with: Dictionary, size: Vector2i, theme: String) -> Array:
	var vp := _viewport(size * int(with.get("super", 1)), with.get("view", "off"), with.get("scale", 1.0))
	vp.fsr_sharpness = with.get("sharpness", vp.fsr_sharpness)
	var scene := _blockout(vp, "", theme)
	_set_all(scene, "detail_pixels", with.get("detail", 2.0))
	_set_all(scene, "detail_grazing", with.get("grazing", 0.5))
	if with.has("told"):
		_set_all(scene, "view_scale", with.told)
	elif not with.get("coarse", false):
		ViewScaling.tell_shaders(scene, with.get("view", "off"), with.get("scale", 1.0))
	_freeze(scene)
	return [vp, scene]


func _fsr1_sheet() -> void:
	var themes := _theme.split(",") if _themes_given else SHEET_THEMES
	var names := _dolly_names if _settings_given else SHEET_SETTINGS
	var size := SHEET_PART.size
	var sheet := Image.create_empty(size.x * names.size(), size.y * themes.size(), false, Image.FORMAT_RGB8)
	for row in themes.size():
		for column in names.size():
			var made := _as_set(DOLLY[names[column]], FULL * 2, themes[row])
			var vp: SubViewport = made[0]
			(made[1].get_node("Shot_A_Plaza") as Camera3D).make_current()
			for f in 8:
				await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			var part := img.get_region(SHEET_PART)
			vp.free()
			# The label is drawn by a viewport of its own, as the 3D one's size is scaled.
			var label := await _label("%s  %s" % [themes[row], names[column]])
			part.convert(Image.FORMAT_RGBA8)
			part.blend_rect(label, Rect2i(Vector2i.ZERO, label.get_size()), Vector2i.ZERO)
			part.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(part, Rect2i(Vector2i.ZERO, size), Vector2i(column, row) * size)
		print("raymarch_test: fsr1 row ", themes[row])
	sheet.save_png(ProjectSettings.globalize_path(_out).path_join("fsr1.png"))
	print("raymarch_test: fsr1.png")


## A line of outlined text on nothing, to lay over a picture.
func _label(text: String) -> Image:
	var vp := SubViewport.new()
	vp.size = Vector2i(SHEET_PART.size.x, 32)
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var label := Label.new()
	label.position = Vector2(8, 4)
	label.text = text
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	vp.add_child(label)
	for f in 3:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	vp.free()
	return img


func _dolly() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for d in _dolly_names:
		if not DOLLY.has(d):
			printerr("raymarch_test: no dolly setting %s" % d)
			return
		var with: Dictionary = DOLLY[d]
		var made := _as_set(with, _size, _theme)
		var vp: SubViewport = made[0]
		var scene: Node = made[1]
		for m in MOVES:
			if not _moves.is_empty() and not _moves.has(m):
				continue
			var move: Dictionary = MOVES[m]
			var dir := ProjectSettings.globalize_path(_out).path_join("dolly/%s_%s" % [m, d])
			DirAccess.make_dir_recursive_absolute(dir)
			var cam := scene.get_node(move.shot) as Camera3D
			cam.make_current()
			var moved: Node3D = scene.get_node(move.solid) if move.has("solid") else cam
			var from := moved.transform
			var along: Vector3 = move.get("along", cam.basis.x)
			# The temporal settings gather their history standing still, then in the move
			# itself: every step draws one frame, or they would get a still frame for free.
			# The others keep nothing from frame to frame, and need only a few to settle.
			var temporal: bool = with.get("view", "off") in ["taa", "fsr2"]
			for f in range(-DOLLY_STILL - DOLLY_LEAD if temporal else -8, DOLLY_FRAMES):
				var step := maxi(f, -DOLLY_LEAD) + 1
				moved.position = from.origin + along * step * float(move.step)
				moved.basis = from.basis.rotated(Vector3.UP, deg_to_rad(step * float(move.get("turn", 0.0))))
				await RenderingServer.frame_post_draw
				if f < 0:
					continue
				var img := vp.get_texture().get_image()
				img.convert(Image.FORMAT_RGB8)
				# Halving averages whole blocks of pixels, which one resize would not.
				while img.get_width() > _size.x:
					img.shrink_x2()
				img.save_png(dir.path_join("%02d.png" % f))
			moved.transform = from
		vp.free()
		print("raymarch_test: dolly ", d)


var _fastest := 0.0


## The median frame of a short burst, in GPU ms; its fastest in _fastest.
func _measure(vp: SubViewport) -> float:
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for f in WARMUP_FRAMES:
		await RenderingServer.frame_post_draw
	var got: PackedFloat32Array = []
	for f in BURST_FRAMES:
		await RenderingServer.frame_post_draw
		got.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	got.sort()
	_fastest = got[0]
	return got[got.size() / 2]


func _bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	# [name, preset ("" the scene's own mix), iterations (0: the preset's), shadow mode
	# (-1: no shadows cast), in the prepass]
	var cases := [["baseline", "none", 0, 1, false], ["mix", "", 0, 1, false]]
	for p in FAMILY_PRESETS:
		for n in [4, 6, 8]:
			cases.append(["%s_%d" % [p, n], p, n, 1, false])
	cases.append(["mix_shadow_none", "", 0, -1, false])
	cases.append(["mix_shadow_full", "", 0, 0, false])
	cases.append(["mix_shadow_mesh", "", 0, 2, false])
	cases.append(["mix_prepass", "", 0, 1, true])
	var shots: PackedStringArray = ["Shot_A_Plaza", "Shot_B_Street", "Shot_C_Aerial", "Shot_Closeup"]
	# Every case's scene stays loaded, and only the one being timed is drawn.
	var views := []
	for c in cases:
		var vp := _viewport(FULL)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var scene := _blockout(vp, c[1])
		if c[2] > 0:
			_set_all(scene, "iterations", float(c[2]))
		_set_all(scene, "shadow_mode", maxi(c[3], 0))
		if c[3] < 0:
			for mi in scene.find_children("*", "MeshInstance3D", true, false):
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if c[4]:
			_put_in_prepass(scene)
		views.append([c[0], vp, scene])
	await _time_views(views, shots, "raymarch_bench.json")


func _looks_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var cases := [["baseline", "none", "stone"]]
	for p in LOOKS:
		cases.append([p, p, "stone"])
	for t: String in Apply.THEMES:
		cases.append(["theme_" + t, "", t])
	var views := []
	for c in cases:
		var vp := _viewport(FULL)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		views.append([c[0], vp, _blockout(vp, c[1], c[2])])
	await _time_views(views, ["Shot_A_Plaza", "Shot_B_Street", "Shot_C_Aerial", "Shot_Closeup"], "looks_bench.json")


func _drift_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	# [name, preset, theme, what is changed]. A drift too small to see is what it costs alone.
	var cases := [["baseline", "none", "stone", {}], ["clockwork", "clockwork", "stone", {}],
			["clockwork_drift_0", "clockwork", "stone", {"drift_distance": 1e-9}],
			["theme_stone", "", "stone", {}], ["theme_glow", "", "glow", {}]]
	for t in DRIFT_THEMES:
		cases.append(["theme_" + t, "", t, {}])
	for p in DRIFT_LOOKS:
		cases.append([p, p, "stone", {}])
	if _presets.size():
		cases = cases.filter(func(c: Array) -> bool: return c[0] == "baseline" or c[0] in _presets)
	var views := []
	for c in cases:
		var vp := _viewport(FULL)
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var scene := _blockout(vp, c[1], c[2])
		if not (c[3] as Dictionary).is_empty():
			_wear(scene, _with(c[1], c[3]))
		views.append([c[0], vp, scene])
	await _time_views(views, ["Shot_A_Plaza", "Shot_B_Street", "Shot_C_Aerial", "Shot_Closeup"], "drift_bench.json")


## [name, size, ViewScaling kind, scale, theme]
func _upscale_bench() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var views := []
	var cases := [["baseline", FULL, "off", 1.0], ["native", FULL, "off", 1.0], ["taa", FULL, "taa", 1.0],
			["fsr2_100", FULL, "fsr2", 1.0], ["fsr2_77", FULL, "fsr2", 0.77], ["fsr2_67", FULL, "fsr2", 0.67],
			["fsr2_50", FULL, "fsr2", 0.5], ["fsr1_77", FULL, "fsr1", 0.77], ["fsr1_67", FULL, "fsr1", 0.67],
			["fsr1_50", FULL, "fsr1", 0.5], ["4k_native", FULL * 2, "off", 1.0],
			["4k_fsr2_67", FULL * 2, "fsr2", 0.67], ["4k_fsr2_50", FULL * 2, "fsr2", 0.5],
			["4k_fsr1_67", FULL * 2, "fsr1", 0.67], ["4k_fsr1_50", FULL * 2, "fsr1", 0.5],
			["4k_fsr1_33", FULL * 2, "fsr1", 0.33]]
	for t in ["glow", "kaleidoscope", "clockwork"]:
		cases.append(["4k_" + t, FULL * 2, "off", 1.0, t])
	# The baseline is what every burst is held against, so it is always timed.
	if _cases.size():
		cases = cases.filter(func(c: Array) -> bool: return c[0] == "baseline" or c[0] in _cases)
	for c: Array in cases:
		var vp := _viewport(c[1], c[2], c[3])
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var scene := _blockout(vp, "none" if c[0] == "baseline" else "", c[4] if c.size() > 4 else "stone")
		ViewScaling.tell_shaders(scene, c[2], c[3])
		views.append([c[0], vp, scene])
	await _time_views(views, ["Shot_A_Plaza", "Shot_B_Street", "Shot_C_Aerial", "Shot_Closeup"], "upscale_bench.json")


## The fastest frame of each case, from rounds over all of them.
func _time_busy(views: Array, shots: PackedStringArray, file: String) -> void:
	for v in views:
		await _measure(v[1])
	var least := {}
	var rounds := 0
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < _seconds * 1000.0:
		for s in shots:
			for v in views:
				(v[2].get_node(s) as Camera3D).make_current()
				await _measure(v[1])
				least[[v[0], s]] = minf(least.get([v[0], s], INF), _fastest)
		rounds += 1
	var ms := {}
	for v in views:
		var row := {}
		for s in shots:
			row[s.trim_prefix("Shot_")] = snappedf(least[[v[0], s]], 0.01)
		ms[v[0]] = row
		print("raymarch_test: %-18s" % v[0], row)
	print("raymarch_test: %d rounds" % rounds)
	var result := {"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(), "size": "%dx%d" % [FULL.x, FULL.y],
			"measured": "the fastest frame of %d bursts of %d, on a busy GPU" % [rounds, BURST_FRAMES], "gpu_ms": ms}
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "\t") + "\n")


## Times views, each [name, viewport, scene], the plain baseline first, at every shot.
func _time_views(views: Array, shots: PackedStringArray, file: String) -> void:
	if _busy:
		await _time_busy(views, shots, file)
		return
	# Compile every pipeline before anything is timed.
	for v in views:
		await _measure(v[1])
	# [case, shot] -> the times of its quiet bursts.
	var quiet := {}
	var pairs := []
	for i in QUIET_BURSTS:
		for s in shots:
			for v in views:
				quiet[[v[0], s]] = []
				pairs.append([v, s])
	var limit := _floor * QUIET
	var start := Time.get_ticks_msec()
	var shot_now := ""
	var before := INF
	var tries := 0
	while not pairs.is_empty() and Time.get_ticks_msec() - start < _seconds * 1000.0:
		var v: Array = pairs[0][0]
		var s: String = pairs[0][1]
		if s != shot_now:
			shot_now = s
			before = INF
			for w in views:
				(w[2].get_node(s) as Camera3D).make_current()
		if before > limit:
			before = await _measure(views[0][1])
			if before > limit:
				# Busy. The pause is too short for the GPU to lower its clocks.
				await create_timer(0.1).timeout
				continue
		var ms_of := await _measure(v[1])
		var after := await _measure(views[0][1])
		tries += 1
		if after <= limit:
			quiet[[v[0], s]].append(ms_of)
			pairs.pop_front()
		before = after
	print("raymarch_test: %d of %d bursts were quiet, %d cases missing, %d s" % [QUIET_BURSTS * views.size() * shots.size() - pairs.size(), tries, pairs.size(), (Time.get_ticks_msec() - start) / 1000])
	var ms := {}
	for v in views:
		var row := {}
		for s in shots:
			var got: Array = quiet[[v[0], s]]
			got.sort()
			row[s.trim_prefix("Shot_")] = {"ms": snappedf(got[got.size() / 2], 0.01) if got.size() else null,
					"spread": snappedf(got[-1] - got[0], 0.01) if got.size() else null, "quiet_bursts": got.size()}
		ms[v[0]] = row
		print("raymarch_test: %-16s" % v[0], " ".join(row.keys().map(func(s): return "%s %s +-%s (%d)" % [s, row[s].ms, row[s].spread, row[s].quiet_bursts])))
	var result := {"gpu": RenderingServer.get_video_adapter_name(), "godot": Engine.get_version_info().string,
			"driver": RenderingServer.get_current_rendering_driver_name(), "size": "%dx%d" % [FULL.x, FULL.y], "gpu_ms": ms}
	var f := FileAccess.open(ProjectSettings.globalize_path(_out).path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "\t") + "\n")
