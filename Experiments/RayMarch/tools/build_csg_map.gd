extends SceneTree
## Builds the map of the CSG prefabs, Scenes/Experiments/RayMarchCsg/Citadel/. It overwrites
## changes made to the scene in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_csg_map.gd

const OUT := "res://Scenes/Experiments/RayMarchCsg/Citadel"
const PREFABS := "res://Experiments/RayMarch/prefabs"
## Its environment and sun are Blockout's, so that the two scenes can be compared.
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
## [prefab, place, degrees round y]
const PLACES := [
	["arch", Vector3(0, 0, 22), 0], ["arch", Vector3(0, 0, -34), 0],
	["tower", Vector3(-10, 0, 22), 0], ["tower", Vector3(10, 0, 22), 0],
	["tower", Vector3(-24, 0, -26), 40], ["tower", Vector3(26, 0, -24), -50],
	["hall", Vector3(-20, 0, 0), 0],
	["dome", Vector3(0, 0, -14), 0],
	["bridge", Vector3(17, 0, 0), 90],
	["stairs", Vector3(17, 0, 13.4), 180], ["stairs", Vector3(17, 0, -13.4), 0],
]

var _root: Node3D


func _init() -> void:
	_root = Node3D.new()
	_root.name = "Citadel"
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		var node := blockout.get_node(title).duplicate()
		_add(_root, node)
	blockout.free()

	var size := BoxMesh.new()
	size.size = Vector3(2000, 1, 2000)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = size
	ground.position.y = -0.5
	ground.material_override = RayMarchSolid.material_for(size, Color(0.62, 0.62, 0.6), load("res://Experiments/RayMarch/presets/paving.tres"))
	_add(_root, ground)

	var prefabs := Node3D.new()
	prefabs.name = "Prefabs"
	_add(_root, prefabs)
	for place in PLACES:
		var packed: PackedScene = load("%s/%s/%s.tscn" % [PREFABS, place[0], place[0]])
		var node := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
		node.position = place[1]
		node.rotation_degrees.y = place[2]
		_add(prefabs, node)

	_shot("Shot_A_Gate", Vector3(5, 1.9, 38), Vector3(-1.5, 5.5, 18), 65)
	_shot("Shot_B_Hall", Vector3(-17.6, 1.75, 9.2), Vector3(-21, 3.0, -6), 75)
	_shot("Shot_C_Aerial", Vector3(38, 34, 46), Vector3(-1, 0, -2), 50)
	_shot("Shot_D_Bridge", Vector3(6.0, 1.9, 7.5), Vector3(17, 2.3, -2.5), 70)
	_shot("Shot_E_Dome", Vector3(0.5, 1.8, -4.8), Vector3(0, 3.4, -14), 75)
	# Through the gate, the hall and the dome, over the bridge, and back towards the hall.
	_bench([Vector3(0, 3, 42), Vector3(0, 2.2, 24), Vector3(-5, 2.6, 15), Vector3(-14, 2.6, 15), Vector3(-17.7, 2.2, 8),
			Vector3(-17.7, 2.2, -5), Vector3(-15, 2.4, -14), Vector3(-7, 2.0, -14), Vector3(0, 2.6, -11.8), Vector3(7, 2.0, -14),
			Vector3(13, 3.5, -19), Vector3(17, 5, -13), Vector3(17, 4.8, 5), Vector3(13, 7, 13),
			Vector3(3, 9.5, 15), Vector3(-7, 10.5, 11)], 24.0)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, OUT.path_join("Citadel.tscn"))
	_root.free()
	print("build_csg_map: ", "wrote %s" % OUT if err == OK else "error %d" % err)
	quit(0 if err == OK else 1)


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
