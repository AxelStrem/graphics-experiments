extends SceneTree
## Builds a gorge whose floor and slopes are covered by forms with granules, Scenes/Experiments/RayMarchGranuleGorge/Gorge/, so that
## most of the screen is drawn by them. It overwrites changes made to the scene in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_granule_gorge.gd
##
## It fails if the walk along the path comes into the box of any of them: a camera in a box has all of it marched, however little is seen.

const OUT := "res://Scenes/Experiments/RayMarchGranuleGorge/Gorge"
const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
## Where the path begins and ends along z, and half its width.
const FROM := 5.0
const TO := -36.0
const PATH := 1.5
const EYE := 1.7
## How far the slopes go to the sides.
const WIDE := 9.0
## What grows together, from the entrance on: [preset, how much of it] among the large ones, and among the small.
const GROUPS := [
	[[["life_cauliflower", 3.0], ["life_romanesco", 2.0]], [["life_romanesco", 3.0], ["life_allium", 1.0]]],
	[[["life_broccoli", 4.0], ["life_romanesco", 1.0]], [["life_allium", 1.0], ["life_cauliflower", 2.0], ["life_romanesco", 1.0]]],
	[[["life_sunflower", 3.0], ["life_broccoli", 1.0]], [["life_sunflower", 2.0], ["life_allium", 1.0]]],
	[[["life_pine_cone", 2.0], ["life_romanesco", 2.0]], [["life_pine_cone", 2.0], ["life_cauliflower", 1.0]]],
	[[["life_buds_ember", 3.0], ["life_cauliflower", 2.0], ["life_allium", 2.0]], [["life_buds_ember", 2.0], ["life_allium", 1.0]]],
]
## How deep each stands in the ground, against its size: what is under its parts is bare, or empty.
const SUNK := {"life_cauliflower": 0.1, "life_broccoli": 0.3, "life_romanesco": 0.06, "life_buds_ember": 0.06, "life_sunflower": 0.12,
		"life_allium": 0.12, "life_pine_cone": 0.1}
## What paves the path, for each group, and how high it is, against its size.
const PAVING := [["life_romanesco", "life_cauliflower"], ["life_romanesco", "life_cauliflower"], ["life_buds_ember", "life_romanesco"],
		["life_cauliflower", "life_buds_ember"], ["life_buds_ember"]]
const TOPS := {"life_cauliflower": 0.68, "life_romanesco": 0.68, "life_buds_ember": 0.42}
## How far that stands out of the ground, in metres.
const PAVED := 0.4
## Smooth things with a relief on their skin, beside the path: [preset, z, which side, size, relief, how steep, how dark].
const SMOOTH := [
	["life_succulent", -3.6, 1.0, 1.1, RayMarchLifePreset.Relief.CRACKS, 0.5, 0.4],
	["life_lotus", -17.6, -1.0, 1.0, RayMarchLifePreset.Relief.BUDS, 0.35, 0.3],
]
## Each form in so many tints and shapes.
const VARIANTS := 3

var _root: Node3D
var _random := RandomNumberGenerator.new()
var _bumps := FastNoiseLite.new()
var _variants := {}
## Of those that stand already: x and z, and how much room each takes.
var _placed: Array[Vector3] = []


func _init() -> void:
	_random.seed = 11
	_bumps.seed = 4
	_bumps.frequency = 0.09
	_root = Node3D.new()
	_root.name = "Gorge"
	_light()
	_ground()
	for thing: Array in SMOOTH:
		_smooth(thing)
	_cover(2.1, 2.9, 0.74, 0, WIDE, 400)
	_cover(1.1, 1.6, 0.74, 0, 5.0, 90)
	_cover(0.5, 0.8, 0.8, 1, 3.6, 45)
	_pave(1.0, 1.6, 0.7, 3.0, 130)

	var points: Array[Vector3] = []
	for z: float in [4.0, -3.0, -10.0, -17.0, -24.0, -31.0]:
		points.append(_on_path(z))
	_shot("Shot_A_Entrance", _on_path(4.0), _on_path(-7.0) + Vector3(0, -0.6, 0), 65)
	_shot("Shot_B_Broccoli", _on_path(-5.5), _on_path(-13.0) + Vector3(-2.5, 0.0, 0), 65)
	_shot("Shot_C_Sunflowers", _on_path(-13.0), _on_path(-20.0) + Vector3(2.5, 0.0, 0), 65)
	_shot("Shot_D_Cones", _on_path(-20.5), _on_path(-28.0) + Vector3(-1.5, -0.2, 0), 65)
	_shot("Shot_E_End", _on_path(-28.0), _on_path(-37.0) + Vector3(0, 0.3, 0), 65)
	_near_shots()
	_shot("Shot_H_Above", Vector3(9, 13, 9), Vector3(0, 0.5, -13), 60)
	_bench(points, 20.0)
	var switch := Node.new()
	switch.name = "GranuleSwitch"
	switch.set_script(load("res://Experiments/RayMarch/granule_switch.gd"))
	_add(_root, switch)

	var err := FAILED if _in_boxes(points) else OK
	if err == OK:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
		var packed := PackedScene.new()
		err = packed.pack(_root)
		if err == OK:
			err = ResourceSaver.save(packed, OUT.path_join("Gorge.tscn"))
	_root.free()
	print("build_granule_gorge: ", "wrote %s with %d things" % [OUT, _placed.size()] if err == OK else "error %d" % err)
	quit(0 if err == OK else 1)


func _light() -> void:
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		_add(_root, blockout.get_node(title).duplicate())
	blockout.free()
	var sun := _root.get_node("Sun") as DirectionalLight3D
	# Over the right slope, so that one side is lit and the other's heads lay their shadows on the path.
	sun.rotation_degrees = Vector3(-50, 38, 0)
	# The blur of a wide sun leaves dots of light in the shadows of small things.
	sun.light_angular_distance = 0.0
	sun.directional_shadow_max_distance = 45.0
	var world := _root.get_node("WorldEnvironment") as WorldEnvironment
	world.environment = world.environment.duplicate() as Environment
	world.environment.fog_enabled = true
	world.environment.fog_light_color = Color(0.62, 0.72, 0.8)
	world.environment.fog_density = 0.008
	world.environment.fog_sky_affect = 0.0


## The path's middle bends, so that the far end is not seen from the entrance.
func _path_x(z: float) -> float:
	return 3.4 * sin(z * 0.16)


func _on_path(z: float) -> Vector3:
	return Vector3(_path_x(z), EYE, z)


func _high(x: float, z: float) -> float:
	# Across the path, not along x.
	var bend := 3.4 * 0.16 * cos(z * 0.16)
	var off := absf(x - _path_x(z)) / sqrt(1.0 + bend * bend)
	var up := maxf(off - PATH - 0.4, 0.0)
	# The end is closed.
	up = Vector2(up, maxf(TO + 2.5 - z, 0.0)).length()
	return minf(0.85 * up, 5.5 + 0.12 * up) + 0.35 * _bumps.get_noise_2d(x, z) * minf(up, 1.0)


func _up_at(x: float, z: float) -> Vector3:
	return Vector3(_high(x - 0.4, z) - _high(x + 0.4, z), 0.8, _high(x, z - 0.4) - _high(x, z + 0.4)).normalized()


func _ground() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var across := 72
	var along := 116
	for j in along + 1:
		for i in across + 1:
			var x := -18.0 + 36.0 * i / across
			var z := 12.0 - 58.0 * j / along
			st.add_vertex(Vector3(x, _high(x, z), z))
	for j in along:
		for i in across:
			var a := j * (across + 1) + i
			var b := a + across + 1
			for n: int in [a, b, a + 1, a + 1, b, b + 1]:
				st.add_index(n)
	st.generate_normals()
	var soil := StandardMaterial3D.new()
	var noise := FastNoiseLite.new()
	noise.frequency = 0.012
	noise.fractal_octaves = 5
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.1, 0.16, 0.05))
	ramp.set_color(1, Color(0.3, 0.34, 0.13))
	var texture := NoiseTexture2D.new()
	texture.seamless = true
	texture.noise = noise
	texture.color_ramp = ramp
	texture.generate_mipmaps = true
	soil.albedo_texture = texture
	soil.uv1_triplanar = true
	soil.uv1_world_triplanar = true
	soil.uv1_scale = Vector3.ONE * 0.2
	soil.roughness = 1.0
	st.set_material(soil)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = st.commit()
	_add(_root, ground)


## Puts down as many as find room, up to `count`, not farther than `wide` from the path, `least` to `most` times the preset's size. `apart` is how near two may stand, against their widths.
func _cover(least: float, most: float, apart: float, which: int, wide: float, count: int) -> void:
	for n in 6000:
		if count == 0:
			return
		var z := _random.randf_range(TO - 6.0, FROM + 3.0)
		var x := _path_x(z) + _random.randf_range(-wide, wide)
		var far := clampf((FROM - z) / (FROM - TO), 0.0, 0.999)
		# The groups' borders are not straight across.
		var group: Array = GROUPS[int(clampf(far + 0.06 * _bumps.get_noise_2d(x * 3.0, z * 3.0 + 50.0), 0.0, 0.999) * GROUPS.size())]
		var title := _choose(group[which])
		var preset := load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset
		var size := _random.randf_range(least, most)
		# Seen from above, a head fills about two thirds of its box.
		var room := 0.36 * maxf(preset.hull_size.x, preset.hull_size.z) * size
		if _placed.any(func(o: Vector3) -> bool: return Vector2(o.x - x, o.y - z).length() < (o.z + room) * apart):
			continue
		var up := _up_at(x, z).lerp(Vector3.UP, 0.45).normalized()
		var box := preset.hull_size * size
		var turn := _random.randf_range(0.0, TAU)
		if title == "life_sunflower":
			# Its face, which leans to its z, to the path.
			turn = (PI / 2 if x < _path_x(z) else -PI / 2) + _random.randf_range(-0.5, 0.5)
		var place := Transform3D(_standing(up) * Basis(Vector3.UP, turn), Vector3(x, _high(x, z), z) + up * (0.5 * box.y - SUNK[title] * size))
		if _is_in_way(place, box):
			continue
		count -= 1
		_placed.append(Vector3(x, z, room))
		_thing(title, _variant(title, _random.randi() % VARIANTS), box, place)


## Between those, heads that stand deep in the ground, for a walker to look over.
func _pave(least: float, most: float, apart: float, wide: float, count: int) -> void:
	for n in 6000:
		if count == 0:
			return
		var z := _random.randf_range(TO - 3.0, FROM + 1.0)
		var x := _path_x(z) + _random.randf_range(-wide, wide)
		var kinds: Array = PAVING[int(clampf((FROM - z) / (FROM - TO), 0.0, 0.999) * GROUPS.size())]
		var title: String = kinds[_random.randi() % kinds.size()]
		var preset := load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset
		var size := _random.randf_range(least, most)
		var high := PAVED * _random.randf_range(0.7, 1.1)
		# What is in the ground is not seen: less room than above.
		var room := 0.28 * preset.hull_size.x * size
		if _placed.any(func(o: Vector3) -> bool: return Vector2(o.x - x, o.y - z).length() < (o.z + room) * apart):
			continue
		var box := preset.hull_size * size
		var place := Transform3D(Basis(Vector3.UP, _random.randf_range(0.0, TAU)), Vector3(x, _high(x, z) + high - TOPS[title] * size + 0.5 * box.y, z))
		if _is_in_way(place, box, 1.0):
			continue
		count -= 1
		_placed.append(Vector3(x, z, room))
		_thing(title, _variant(title, _random.randi() % VARIANTS), box, place).collider = false


func _standing(up: Vector3) -> Basis:
	var x := up.cross(Vector3.BACK).normalized()
	return Basis(x, up, x.cross(up))


## Whether the box is within half the path's width of anywhere a walker's head may be.
func _is_in_way(place: Transform3D, box: Vector3, reach := PATH - 0.35) -> bool:
	var back := place.affine_inverse()
	var half := 0.5 * box
	var z := FROM + 1.0
	while z >= TO:
		var p := back * _on_path(z)
		if p.distance_to(p.clamp(-half, half)) < reach:
			return true
		z -= 0.25
	return false


func _in_boxes(points: Array[Vector3]) -> bool:
	var curve := _curve(points)
	for o in _root.find_children("*", "FractalObject", true, false):
		var box := ((o as FractalObject).mesh as BoxMesh).size
		for p in curve.get_baked_points():
			var own := (o as FractalObject).transform.affine_inverse() * p
			if own.distance_to(own.clamp(-0.5 * box, 0.5 * box)) < 0.3:
				printerr("build_granule_gorge: the walk comes into %s at %s" % [o.name, p])
				return true
	return false


## The preset with other colours and another seed: the picture of its parts goes by neither, so all variants share one.
func _variant(title: String, n: int) -> RayMarchLifePreset:
	if not _variants.has(title):
		var all: Array[RayMarchLifePreset] = []
		for i in VARIANTS:
			var preset := (load("%s/%s.tres" % [PRESETS, title]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
			preset.resource_name = "%s_%d" % [title, i]
			preset.life_seed += 7 * i
			var hue := [0.0, 0.035, -0.04][i] as float
			var light := [1.0, 0.82, 1.1][i] as float
			for key: String in ["body_color", "body_tip_color", "leaf_other_color", "leaf_color", "leaf_tip_color"]:
				var c: Color = preset.get(key)
				preset.set(key, Color.from_hsv(fposmod(c.h + hue, 1.0), minf(c.s * [1.0, 1.15, 0.95][i], 1.0), minf(c.v * light, 1.0)))
			all.append(preset)
		_variants[title] = all
	return _variants[title][n]


func _thing(title: String, preset: RayMarchLifePreset, box: Vector3, place: Transform3D) -> FractalObject:
	var o := FractalObject.new()
	o.name = title.trim_prefix("life_").to_pascal_case()
	var mesh := BoxMesh.new()
	mesh.size = box
	o.mesh = mesh
	o.preset = preset
	o.transform = place
	o.pattern_seed = snappedf(_random.randf(), 0.01)
	o.granules = preset.can_have_granules()
	o.impostor = true
	o.shadows = FractalObject.Shadows.SIMPLE
	# Small ones can be stepped over.
	o.collider = box.y > 1.4
	_add(_root, o)
	return o


func _smooth(thing: Array) -> void:
	var preset := (load("%s/%s.tres" % [PRESETS, thing[0]]) as RayMarchLifePreset).duplicate() as RayMarchLifePreset
	preset.relief = thing[4]
	preset.relief_steep = thing[5]
	preset.relief_dark = thing[6]
	var box := preset.hull_size * (thing[3] as float)
	var z: float = thing[1]
	var x: float = _path_x(z) + thing[2] * (PATH + 0.55 * box.x)
	_placed.append(Vector3(x, z, 0.5 * box.x))
	_thing(thing[0], preset, box, Transform3D(Basis(), Vector3(x, _high(x, z) + 0.5 * box.y - 0.05, z)))


## From 40 cm before the parts of a large one, the way the granules were compared.
func _near_shots() -> void:
	for near: Array in [["Shot_F_Near", "Cauliflower", 0.4], ["Shot_G_NearFlowers", "Sunflower", 0.5]]:
		var best: FractalObject = null
		for o: FractalObject in _root.find_children("%s*" % near[1], "FractalObject", true, false):
			var off := absf(o.position.x - _path_x(o.position.z))
			if o.position.z < 2.0 and o.position.z > -30.0 and o.preset.hull_size.y * 2.0 < (o.mesh as BoxMesh).size.y and (best == null or off < absf(best.position.x - _path_x(best.position.z))):
				best = o
		var size: float = (best.mesh as BoxMesh).size.y / best.preset.hull_size.y
		var preset := best.preset as RayMarchLifePreset
		var middle: Vector3 = best.transform * (preset.head_middle * size + Vector3.DOWN * 0.5 * (best.mesh as BoxMesh).size.y)
		var way: Vector3 = (_on_path(best.position.z) - middle).normalized()
		var out_to: float = (preset.dome_radius + 0.17 if preset.head_body == RayMarchLifePreset.Body.DOME else 0.25) * size
		_shot(near[0], middle + way * (out_to + near[2]), middle, 60)


func _choose(kinds: Array) -> String:
	var sum := 0.0
	for kind: Array in kinds:
		sum += kind[1]
	var at := _random.randf() * sum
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


## Smooth through every point, as Tools/build_baseline_scenes.gd makes it.
func _curve(points: Array[Vector3]) -> Curve3D:
	var curve := Curve3D.new()
	var n := points.size()
	for i in n:
		var tangent := (points[mini(i + 1, n - 1)] - points[maxi(i - 1, 0)]) / 6.0
		curve.add_point(points[i], -tangent, tangent)
	return curve


func _bench(points: Array[Vector3], seconds: float) -> void:
	var path := Path3D.new()
	path.name = "BenchPath"
	path.curve = _curve(points)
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
