extends SceneTree
## Builds the meadow of living things, Scenes/Experiments/RayMarchMeadow/Meadow/: hundreds of them, most far
## away and shown as impostors (raymarch_impostors.gd). It overwrites changes made to the scene in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_meadow.gd

const OUT := "res://Scenes/Experiments/RayMarchMeadow/Meadow"
const GARDEN := "res://Scenes/Experiments/RayMarchLife/Garden/Garden.tscn"
const PRESETS := "res://Experiments/RayMarch/presets"
const COUNT := 280
## Cushions of moss between them.
const MOSS := 60
## How far to the sides and along z they go, and how wide the path between them is.
const WIDE := 42.0
const FROM := 4.0
const TO := -92.0
const PATH := 1.6
## What grows together: [preset, how much of it].
const PATCHES := [
	[["life_fern", 5.0], ["life_romanesco", 2.0], ["life_succulent", 2.0]],
	[["life_lotus", 4.0], ["life_tendril", 2.0], ["life_fern", 1.0]],
	[["life_anemone", 4.0], ["life_buds_ember", 2.0], ["life_dragon_tail", 1.0]],
	[["life_fern_night", 4.0], ["life_hydra", 1.0], ["life_basilisk", 1.0], ["life_jelly", 2.0]],
]

var _root: Node3D


func _init() -> void:
	_root = Node3D.new()
	_root.name = "Meadow"
	var garden := (load(GARDEN) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun", "Ground"]:
		_add(_root, garden.get_node(title).duplicate())
	garden.free()
	(_root.get_node("Sun") as DirectionalLight3D).directional_shadow_max_distance = 90.0

	var random := RandomNumberGenerator.new()
	random.seed = 7
	var patches := FastNoiseLite.new()
	patches.seed = 3
	patches.frequency = 0.03
	var placed: Array[Vector3] = []
	var tries := 0
	while placed.size() < COUNT + MOSS and tries < 100000:
		tries += 1
		var at := Vector3(random.randf_range(-WIDE, WIDE), 0.0, random.randf_range(TO, FROM))
		if absf(at.x - _path_x(at.z)) < PATH + 0.9:
			continue
		var of := clampf(patches.get_noise_2d(at.x, at.z) * 1.4 + 0.5, 0.0, 0.999) * PATCHES.size()
		var kinds: Array = PATCHES[int(of)]
		# The moss last, so that the others stand where they would without it.
		var preset_name := _choose(kinds, random) if placed.size() < COUNT else "life_moss"
		var preset := load("%s/%s.tres" % [PRESETS, preset_name]) as RayMarchLifePreset
		var size := random.randf_range(0.65, 1.2)
		var room := 0.38 * maxf(preset.hull_size.x, preset.hull_size.z) * size
		# z holds how much room each takes.
		if placed.any(func(o: Vector3) -> bool: return Vector2(o.x, o.y).distance_to(Vector2(at.x, at.z)) < o.z + room):
			continue
		placed.append(Vector3(at.x, at.z, room))
		var o := FractalObject.new()
		o.name = preset_name.trim_prefix("life_").to_pascal_case()
		var box := BoxMesh.new()
		box.size = preset.hull_size * size
		o.mesh = box
		o.preset = preset
		o.pattern_seed = snappedf(random.randf(), 0.01)
		o.impostor = true
		o.rotation.y = random.randf_range(0.0, TAU)
		o.position = at + Vector3(0, box.size.y * 0.5 + (random.randf_range(0.3, 1.6) if preset_name == "life_jelly" else 0.0), 0)
		_add(_root, o)

	_shot("Shot_A_In", Vector3(_path_x(6.0), 1.7, 6.0), Vector3(_path_x(-20.0), 0.6, -20), 65)
	_shot("Shot_B_Middle", Vector3(_path_x(-30.0), 1.7, -30), Vector3(-14, 0.4, -58), 65)
	_shot("Shot_C_Back", Vector3(_path_x(-60.0), 1.7, -60), Vector3(8, 0.5, -30), 65)
	_shot("Shot_D_Low", Vector3(_path_x(-44.0), 0.6, -44), Vector3(10, 0.6, -70), 50)
	_shot("Shot_E_Above", Vector3(24, 16, 14), Vector3(-2, 0, -34), 55)
	var points: Array[Vector3] = []
	for z: float in [8.0, -8.0, -24.0, -40.0, -56.0, -72.0]:
		points.append(Vector3(_path_x(z), 1.7, z))
	_bench(points, 25.0)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, OUT.path_join("Meadow.tscn"))
	_root.free()
	print("build_meadow: ", "wrote %s with %d things" % [OUT, placed.size()] if err == OK else "error %d" % err)
	quit(0 if err == OK else 1)


func _path_x(z: float) -> float:
	return 3.5 * sin(z * 0.07)


func _choose(kinds: Array, random: RandomNumberGenerator) -> String:
	var sum := 0.0
	for kind: Array in kinds:
		sum += kind[1]
	var at := random.randf() * sum
	for kind: Array in kinds:
		at -= kind[1]
		if at <= 0.0:
			return kind[0]
	return kinds[0][0]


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
	follow.add_child(cam)
	cam.owner = _root
