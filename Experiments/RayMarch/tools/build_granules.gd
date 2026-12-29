extends SceneTree
## Builds the comparison of granules with marching, Scenes/Experiments/RayMarchGranules/Comparison/: each form twice in the same
## place, for granule_compare.gd to divide. And in the same way Scenes/Experiments/RayMarchReliefs/Comparison/, forms without a relief
## on their skin and with one (life_relief.gdshaderinc). It overwrites changes made to the scenes in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_granules.gd
##
## The walls' tiles are files beside the scene, made for a distance of 0.4 m. To make them anew, before this:
##
##   godot --path . -s res://Experiments/RayMarch/tools/granule_test.gd -- bake --preset bulb_wall --at 0,1 --away 0.4
##   godot --path . -s res://Experiments/RayMarch/tools/granule_test.gd -- bake --preset kaleido --away 0.4

const OUT := "res://Scenes/Experiments/RayMarchGranules/Comparison"
const OUT_RELIEFS := "res://Scenes/Experiments/RayMarchReliefs/Comparison"
const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
const WALL := Vector3(4, 3, 4)
## [preset, x of its place, what is looked at from its middle's place on the ground, from which direction, and from how far].
const STATIONS := [
	["life_pine_cone", -25.1, Vector3(0.055, 0.67, 0.383), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_allium", -21.8, Vector3(0.059, 0.651, 0.394), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_sunflower", -18.5, Vector3(-0.069, 0.386, 0.207), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_broccoli", -15.2, Vector3(0.025, 0.582, 0.386), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_cauliflower", -11.9, Vector3(0.037, 0.473, 0.416), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_romanesco", -8.5, Vector3(-0.045, 0.367, 0.365), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["life_buds_ember", -5.0, Vector3(-0.068, 0.213, 0.36), Vector3(0.35, 0.45, 0.85), [0.4, 0.1]],
	["bulb_wall", 1.5, Vector3(-0.85, 0.85, 1.75), Vector3(0.1, 0.15, 0.9), [0.4, 1.4]],
	["kaleido", 8.0, Vector3(-0.75, 0.95, 2.0), Vector3(0.1, 0.25, 0.9), [0.4, 1.4]],
]
## The same, and what relief it has, how steep and how dark. Petals have veins of their own, which are to stay.
const RELIEFS := [
	["life_lotus", -2.6, Vector3(-0.008, 0.665, 0.344), Vector3(0.35, 0.45, 0.85), [0.4, 0.1], RayMarchLifePreset.Relief.BUDS, 0.35, 0.3],
	["life_succulent", 0.0, Vector3(-0.005, 0.394, 0.301), Vector3(0.35, 0.45, 0.85), [0.4, 0.1], RayMarchLifePreset.Relief.CRACKS, 0.5, 0.4],
	["life_anemone", 3.0, Vector3(-0.189, 0.582, 0.24), Vector3(0.35, 0.45, 0.85), [0.4, 0.1], RayMarchLifePreset.Relief.BUDS, 1.0, 0.6],
]

var _root: Node3D


func _init() -> void:
	var ways: PackedStringArray = ["marched", "granules"]
	var err := _build(OUT, STATIONS, ways, Vector3(-7.4, 4.6, 20.5), Vector3(-7.4, 0.8, 0.0), 36.0)
	if err == OK:
		ways = ["as it is", "with a relief"]
		err = _build(OUT_RELIEFS, RELIEFS, ways, Vector3(0.2, 1.7, 4.4), Vector3(0.2, 0.6, 0.0), 14.0)
	quit(0 if err == OK else 1)


func _build(out: String, stations: Array, ways: PackedStringArray, from: Vector3, to_all: Vector3, seconds: float) -> Error:
	_root = Node3D.new()
	_root.name = out.get_file()
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		_add(_root, blockout.get_node(title).duplicate())
	blockout.free()
	var sun := _root.get_node("Sun") as DirectionalLight3D
	sun.rotation_degrees = Vector3(-38, 24, 0)
	# The blur of a wide sun leaves dots of light in the shadows of small things.
	sun.light_angular_distance = 0.0
	sun.directional_shadow_max_distance = 40.0
	var plane := PlaneMesh.new()
	plane.size = Vector2(400, 400)
	var plain := StandardMaterial3D.new()
	plain.albedo_color = Color(0.42, 0.42, 0.4)
	plain.roughness = 1.0
	plane.material = plain
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = plane
	_add(_root, ground)

	_shot("Shot_A_All", from, to_all)
	# All from afar first: the keys 1 to 9 and 0 go to the first ten shots, so to each form.
	var letter := "B".unicode_at(0)
	var walk: Array[Vector3] = []
	for station: Array in stations:
		_station(station)
		var short := (station[0] as String).trim_prefix("life_").to_pascal_case()
		var to := Vector3(station[1], 0, 0) + (station[2] as Vector3)
		var way := (station[3] as Vector3).normalized()
		for i in 2:
			var away: float = station[4][i]
			_shot("Shot_%s_%s_%dcm" % [char(letter + i * stations.size()), short, roundi(away * 100)], to + way * away, to)
		letter += 1
		walk.append(to + way * 0.7)
	_bench(walk, seconds)

	var compare := Node.new()
	compare.name = "Compare"
	compare.set_script(load("res://Experiments/RayMarch/granule_compare.gd"))
	compare.set("ways", ways)
	_add(_root, compare)

	var packed := PackedScene.new()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, out.path_join(out.get_file() + ".tscn"))
	_root.free()
	print("build_granules: ", "wrote %s" % out if err == OK else "error %d" % err)
	return err


func _station(station: Array) -> void:
	var preset := load("%s/%s.tres" % [PRESETS, station[0]]) as RayMarchPreset
	var node := Node3D.new()
	node.name = (station[0] as String).trim_prefix("life_").to_pascal_case()
	node.position.x = station[1]
	node.add_to_group(&"granule_station", true)
	_add(_root, node)
	var box := BoxMesh.new()
	var living := preset is RayMarchLifePreset
	box.size = (preset as RayMarchLifePreset).hull_size if living else WALL
	var relieved: RayMarchLifePreset = null
	if station.size() > 5:
		# Wide open however near one is: the anemone is shy.
		preset = preset.duplicate()
		preset.open_near = 0.0
		preset.open_far = 0.0
		relieved = preset.duplicate()
		relieved.relief = station[5]
		relieved.relief_steep = station[6]
		relieved.relief_dark = station[7]
	for title: String in ["Marched", "Granules"]:
		var o := FractalObject.new()
		o.name = title
		o.mesh = box
		o.preset = preset
		o.position.y = 0.5 * box.size.y
		# One body is enough for both.
		o.collider = title == "Marched"
		if title == "Granules":
			if relieved != null:
				o.preset = relieved
			elif living:
				o.granules = true
			else:
				o.set_meta("patch", load("%s/%s_patch.res" % [OUT, station[0]]))
		_add(node, o)


func _add(parent: Node, node: Node) -> void:
	parent.add_child(node, true)
	node.owner = _root


func _shot(title: String, from: Vector3, to: Vector3) -> void:
	var cam := Camera3D.new()
	cam.name = title
	cam.fov = 60.0
	cam.near = 0.02
	cam.far = 1000.0
	cam.transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	_add(_root, cam)


## Past the stations, close, from one to the next.
func _bench(points: Array[Vector3], seconds: float) -> void:
	var curve := Curve3D.new()
	for point in points:
		curve.add_point(point, Vector3(-0.8, 0, 0), Vector3(0.8, 0, 0))
	var path := Path3D.new()
	path.name = "BenchPath"
	path.curve = curve
	path.set_meta("bench_seconds", seconds)
	_add(_root, path)
	var follow := PathFollow3D.new()
	follow.name = "Follow"
	follow.rotation_mode = PathFollow3D.ROTATION_NONE
	follow.loop = false
	_add(path, follow)
	var cam := Camera3D.new()
	cam.name = "BenchCamera"
	cam.fov = 60.0
	cam.near = 0.02
	cam.far = 1000.0
	cam.rotation = Basis.looking_at(-(STATIONS[0][3] as Vector3), Vector3.UP).get_euler()
	_add(follow, cam)
