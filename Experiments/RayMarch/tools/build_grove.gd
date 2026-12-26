extends SceneTree
## Builds the grove of marched trees, Scenes/Experiments/RayMarchTrees/Grove/. It overwrites
## changes made to the scene in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_grove.gd

const OUT := "res://Scenes/Experiments/RayMarchTrees/Grove"
const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
## [preset, where, which of the preset's trees, its height against the preset's]. The path goes
## between them along z, and ends at the strange one.
const TREES := [
	["tree_broad", Vector2(-5.2, -2), 0, 1.0],
	["tree_fir", Vector2(5.0, -4), 0, 0.9],
	["tree_autumn", Vector2(6.8, -13), 1, 0.95],
	["tree_fir", Vector2(-6.4, -11.5), 1, 1.1],
	["tree_fir", Vector2(-9.8, -16), 2, 0.8],
	["tree_bare", Vector2(-5.0, -20), 0, 0.95],
	["tree_fir", Vector2(5.2, -22.5), 2, 1.05],
	["tree_broad", Vector2(8.5, -29), 2, 1.05],
	["tree_autumn", Vector2(-9.0, -30), 0, 1.0],
	["tree_strange", Vector2(0, -41), 0, 1.0],
	["tree_fir", Vector2(-13.5, -41), 0, 1.15],
	["tree_fir", Vector2(13.5, -42), 1, 1.0],
]

var _root: Node3D


func _init() -> void:
	_root = Node3D.new()
	_root.name = "Grove"
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		_add(_root, blockout.get_node(title).duplicate())
	blockout.free()
	# From the left and a little behind the trees: their leaves show the light that goes through.
	(_root.get_node("Sun") as Node3D).rotation_degrees = Vector3(-36, -112, 0)

	var size := PlaneMesh.new()
	size.size = Vector2(600, 600)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = size
	var moss := StandardMaterial3D.new()
	var noise := FastNoiseLite.new()
	noise.frequency = 0.012
	noise.fractal_octaves = 5
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.15, 0.17, 0.07))
	ramp.set_color(1, Color(0.36, 0.33, 0.17))
	var texture := NoiseTexture2D.new()
	texture.seamless = true
	texture.noise = noise
	texture.color_ramp = ramp
	texture.generate_mipmaps = true
	moss.albedo_texture = texture
	moss.uv1_scale = Vector3(70, 70, 1)
	moss.roughness = 1.0
	size.material = moss
	_add(_root, ground)

	var random := RandomNumberGenerator.new()
	random.seed = 5
	for tree: Array in TREES:
		var preset := load("%s/%s.tres" % [PRESETS, tree[0]]) as RayMarchTreePreset
		var o := FractalObject.new()
		o.name = (tree[0] as String).to_pascal_case()
		var box := BoxMesh.new()
		box.size = preset.hull_size * tree[3]
		o.mesh = box
		o.preset = preset
		o.pattern_seed = (tree[2] + 0.5) / preset.field_trees
		o.position = Vector3(tree[1].x, box.size.y * 0.5, tree[1].y)
		o.rotation.y = random.randf() * TAU
		o.collider = true
		_add(_root, o)

	_shot("Shot_A_Entry", Vector3(0.4, 1.7, 9.0), Vector3(-0.4, 3.4, -10), 65)
	_shot("Shot_B_Crown", Vector3(-3.4, 1.6, 0.6), Vector3(-5.6, 6.2, -4.0), 75)
	_shot("Shot_C_Middle", Vector3(0.6, 1.7, -14.0), Vector3(-1.0, 3.8, -30), 70)
	_shot("Shot_D_Strange", Vector3(1.0, 1.7, -30.5), Vector3(0, 4.6, -41), 65)
	_shot("Shot_E_Aerial", Vector3(24, 15, 8), Vector3(0, 3, -20), 55)
	_bench([Vector3(0.4, 1.8, 10), Vector3(-1.2, 1.8, 2), Vector3(0.6, 1.8, -7), Vector3(0.2, 1.9, -15), Vector3(-0.8, 1.9, -23), Vector3(0.6, 2.2, -32)], 20.0)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, OUT.path_join("Grove.tscn"))
	_root.free()
	print("build_grove: ", "wrote %s" % OUT if err == OK else "error %d" % err)
	quit(0 if err == OK else 1)


func _add(parent: Node, node: Node) -> void:
	parent.add_child(node, true)
	node.owner = _root


func _shot(title: String, from: Vector3, to: Vector3, fov: float) -> void:
	var cam := Camera3D.new()
	cam.name = title
	cam.fov = fov
	cam.near = 0.05
	cam.far = 1500.0
	cam.transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	_add(_root, cam)


## A walk down the path, smooth through every point, as Tools/build_baseline_scenes.gd makes.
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
	cam.fov = 65.0
	cam.near = 0.05
	cam.far = 1500.0
	# Up into the crowns a little.
	cam.rotation_degrees.x = 10.0
	follow.add_child(cam)
	cam.owner = _root
