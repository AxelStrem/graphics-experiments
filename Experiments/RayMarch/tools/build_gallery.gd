extends SceneTree
## Builds the two galleries of fractal sets that stand free, Scenes/Experiments/RayMarchGallery/
## and, of those without symmetry, Scenes/Experiments/RayMarchUneven/. It overwrites changes made
## to the scenes in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_gallery.gd

const SCENES := "res://Scenes/Experiments"
const PRESETS := "res://Experiments/RayMarch/presets"
## Its environment and sun are Blockout's, but the sun shines down the way in.
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
## By folder: the pairs along the way, left and right, [preset, title, hull], and the giant's
## preset at the end. A box hull is given by its size, a sphere by its diameter.
const GALLERIES := {
"RayMarchGallery": ["bulb_near", [
	[["bulb", "Mandelbulb", 3.2], ["julia", "Julia set", 3.4]],
	[["bulb_writhe", "Mandelbulb, writhing", 3.2], ["julia_morph", "Julia set, morphing", 3.2]],
	[["coral", "Pseudo-Kleinian coral", 3.2], ["sponge", "Pseudo-Kleinian sponge", 3.2]],
	[["lorenz_lines", "Lorenz attractor, three broken lines", Vector3(3.2, 3.2, 3.2)], ["aizawa_lines", "Aizawa attractor, three broken lines", Vector3(3.2, 3.2, 3.2)]],
	[["halvorsen_lines", "Halvorsen attractor, lit", Vector3(3.2, 3.2, 3.2)], ["thomas_lines", "Thomas attractor, lit", Vector3(3.2, 3.2, 3.2)]],
	[["dadras_lines", "Dadras attractor", Vector3(3.2, 3.2, 3.2)], ["wings_lines", "Four-wing attractor, lit", Vector3(3.2, 3.2, 3.2)]],
	[["lorenz_carved", "Lorenz attractor carved by a Menger sponge", Vector3(3.2, 3.2, 3.2)], ["thomas_carved", "Thomas attractor, carved and lit inside", Vector3(3.2, 3.2, 3.2)]],
	[["julia_halvorsen", "Julia set melting into an attractor", Vector3(3.2, 3.2, 3.2)], ["bulb_aizawa", "Mandelbulb with a channel for an attractor", Vector3(3.2, 3.2, 3.2)]],
	[["julia_flow", "Julia set carried along by an attractor", 3.4], ["bulb_flow", "Mandelbulb carried along, moving", 3.4]],
	[["bulb_carved", "Mandelbulb carved by a Menger sponge", 3.2], ["julia_carved", "Julia set carved by a Mandelbox", 3.4]],
	[["bulb_ember", "Mandelbulb, glowing", 3.2], ["julia_grown", "Julia set melting into a block", Vector3(3.2, 3.2, 3.2)]],
]],
"RayMarchUneven": ["seahorse_shell", [
	[["seahorse", "Julia sets of the seahorse valley, stacked", 3.4], ["seahorse_twist", "Stacked Julia sets, turning", 3.4]],
	[["chain", "Chain of circles and spirals", 3.2], ["chain_bent", "Chain of circles, bent", 3.2]],
	[["uneven_crag", "Folds, each level turned its own way", 3.4], ["uneven_growth", "Mandelbulb and Mandelbox levels, mixed", 3.4]],
	[["spiral_curls", "Spirals along a spiral", 3.4], ["spiral_pearls", "Pearls along a spiral", 3.4]],
	[["julia_bent", "Julia set in bent space, moving", 3.4], ["bulb_bent", "Mandelbulb in bent space", 3.4]],
	[["uneven_reef", "Mirrors and folds, mixed", 3.4], ["seahorse_beads", "Stacked Julia sets, beads that split", 3.4]],
]],
}
const APART := 7.0
const ASIDE := 4.2
const PLINTH := Vector3(2.4, 0.8, 2.4)

var _root: Node3D


func _init() -> void:
	var failed := false
	for folder: String in GALLERIES:
		var err := _build(SCENES.path_join(folder).path_join("Gallery"), GALLERIES[folder][0], GALLERIES[folder][1])
		failed = failed or err != OK
	quit(1 if failed else 0)


func _build(out: String, giant: String, pairs: Array) -> Error:
	_root = Node3D.new()
	_root.name = "Gallery"
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		_add(_root, blockout.get_node(title).duplicate())
	blockout.free()
	(_root.get_node("Sun") as Node3D).rotation_degrees = Vector3(-38, 32, 0)

	var size := BoxMesh.new()
	size.size = Vector3(2000, 1, 2000)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = size
	ground.position.y = -0.5
	ground.material_override = RayMarchSolid.material_for(size, Color(0.62, 0.62, 0.6), load(PRESETS + "/paving.tres"))
	_add(_root, ground)

	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.36, 0.35, 0.34)
	stone.roughness = 0.9
	var plinth := BoxMesh.new()
	plinth.size = PLINTH
	plinth.material = stone
	for i in pairs.size():
		for side in 2:
			var what: Array = pairs[i][side]
			var at := Vector3(ASIDE * (side * 2 - 1), 0, -APART * i)
			var stand := MeshInstance3D.new()
			stand.name = "Plinth_" + what[0]
			stand.mesh = plinth
			stand.position = at + Vector3.UP * PLINTH.y * 0.5
			_add(_root, stand)
			var high: float = what[2].y if what[2] is Vector3 else what[2]
			# The one that melts into a block stands on it; the others float.
			var lift := 0.86 * high * 0.5 if what[0] == "julia_grown" else high * 0.5 + 0.12
			_object(what[0], what[2], at + Vector3.UP * (PLINTH.y + lift))
			_sign(what[1], at + Vector3(-PLINTH.x * 0.5 * (side * 2 - 1) - 0.02 * (side * 2 - 1), PLINTH.y * 0.6, 0), -90.0 if side else 90.0)
	var end := -APART * pairs.size() - 14.0
	_object(giant, 15.0, Vector3(0, 6.8, end))

	_shot("Shot_A_Entry", Vector3(0.6, 1.8, 8.5), Vector3(-0.3, 2.0, -12), 70)
	_shot("Shot_B_Bulb", Vector3(-1.2, 1.9, 2.6), Vector3(-4.2, 2.4, 0), 65)
	_shot("Shot_C_Paths", Vector3(0, 1.8, -15.5), Vector3(0.4, 2.2, -26), 75)
	# A gallery of more than seven pairs is this much longer.
	var longer := maxf(APART * (pairs.size() - 7), 0.0)
	var combined := -29.5 - minf(longer, APART)
	_shot("Shot_D_Combined", Vector3(0.2, 1.8, combined), Vector3(-0.2, 2.2, combined - 10.5), 75)
	if longer > 0.0:
		_shot("Shot_G_Carried", Vector3(-0.2, 1.8, combined - 2.0 * APART), Vector3(0.2, 2.2, combined - 2.0 * APART - 10.5), 75)
	_shot("Shot_E_Giant", Vector3(0, 1.8, end + 16.0), Vector3(0, 6.0, end), 70)
	_shot("Shot_F_Aerial", Vector3(22 + longer * 0.1, 17 + longer * 0.2, 10), Vector3(0, 0, -24 - longer * 0.35), 55)
	# Down the middle, looking from side to side, and up to the giant.
	var way: Array[Vector3] = [Vector3(0, 2.2, 10), Vector3(0.8, 2.0, 2), Vector3(-0.8, 2.0, -6), Vector3(0.8, 2.0, -14), Vector3(-0.8, 2.0, -22),
			Vector3(0.8, 2.0, -30), Vector3(-0.8, 2.0, -38)]
	while way[-1].z - 12.0 > -46.0 - longer:
		way.append(Vector3(-way[-1].x, 2.0, way[-1].z - 8.0))
	way.append_array([Vector3(0, 2.4, -46.0 - longer), Vector3(0, 3.5, end + 12.0)])
	_bench(way, 24.0 + longer / 2.4)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, out.path_join("Gallery.tscn"))
	_root.free()
	print("build_gallery: ", "wrote %s" % out if err == OK else "error %d" % err)
	return err


func _object(preset: String, hull: Variant, at: Vector3) -> void:
	var o := FractalObject.new()
	o.name = preset.to_pascal_case()
	if hull is Vector3:
		var box := BoxMesh.new()
		box.size = hull
		o.mesh = box
	else:
		var ball := SphereMesh.new()
		ball.radius = hull * 0.5
		ball.height = hull
		o.mesh = ball
	o.preset = load("%s/%s.tres" % [PRESETS, preset])
	o.position = at
	o.collider = true
	_add(_root, o)


func _sign(text: String, at: Vector3, degrees: float) -> void:
	var sign_of := Label3D.new()
	sign_of.name = "Sign"
	sign_of.text = text
	sign_of.font_size = 48
	sign_of.pixel_size = 0.0035
	sign_of.width = 640
	sign_of.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sign_of.position = at
	sign_of.rotation_degrees.y = degrees
	_add(_root, sign_of)


func _add(parent: Node, node: Node) -> void:
	parent.add_child(node, true)
	node.owner = _root


func _shot(title: String, from: Vector3, to: Vector3, fov: float) -> void:
	var cam := Camera3D.new()
	cam.name = title
	cam.fov = fov
	cam.near = 0.1
	cam.far = 1500.0
	cam.transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	_add(_root, cam)


## A flythrough, smooth through every point, as Tools/build_baseline_scenes.gd makes.
func _bench(points: Array[Vector3], seconds: float) -> void:
	var curve := Curve3D.new()
	var n := points.size()
	for i in n:
		var tangent := (points[mini(i + 1, n - 1)] - points[maxi(i - 1, 0)]) / 6.0
		curve.add_point(points[i], -tangent, tangent)
	var path := Path3D.new()
	path.name = "BenchPath"
	path.curve = curve
	path.set_meta("bench_seconds", seconds)
	_add(_root, path)
	var follow := PathFollow3D.new()
	follow.name = "Follow"
	follow.rotation_mode = PathFollow3D.ROTATION_ORIENTED
	follow.loop = false
	path.add_child(follow)
	follow.owner = _root
	var cam := Camera3D.new()
	cam.name = "BenchCamera"
	cam.fov = 60.0
	cam.near = 0.1
	cam.far = 1500.0
	follow.add_child(cam)
	cam.owner = _root
