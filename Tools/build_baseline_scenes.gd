extends SceneTree
## Builds the baseline test scenes in res://Scenes/Baseline/ from the asset pack.
##
##   godot --headless --path . -s res://Tools/build_baseline_scenes.gd [-- Name ...]
##
## With no names it builds every scene. The scenes it writes are ordinary scenes: open
## and edit them in the editor. Running this script again OVERWRITES those edits, so once
## a scene has been worked on by hand, change it in the editor and not here. It is kept so
## the scenes can be rebuilt from scratch and so their layout is written down as code.
##
## Every scene is self-contained: it has its own WorldEnvironment, sun, still cameras
## (Shot_*) and benchmark path (BenchPath), and references only the read-only asset
## library (Prefabs/, Meshes/, Materials/, Textures/, Shaders/, addons/) and files in its
## own folder.

const OUT := "res://Scenes/Baseline"
const SKY_MATERIAL := "res://Materials/EA_Skybox_Desert.tres"
const P := "res://Prefabs/"

var _root: Node3D


func _init() -> void:
	var wanted := OS.get_cmdline_user_args()
	var builders := {
		"DesertCamp": _desert_camp,
		"PropShowcase": _prop_showcase,
		"RuinsVista": _ruins_vista,
		"Grove": _grove,
		"Blockout": _blockout,
	}
	for name in builders:
		if wanted.is_empty() or wanted.has(name):
			print("build: %s" % name)
			(builders[name] as Callable).call()
			_save(name)
	quit()


# --- Scenes ---

## The pack's own demo scene, taken over whole: dense, 18 point lights, grass scatter,
## haze. The heavy benchmark.
func _desert_camp() -> void:
	var packed: PackedScene = load("res://Scenes/DemoScene.tscn")
	_root = packed.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	_root.name = "DesertCamp"
	# The demo camera becomes the first shot, so the pack's intended view is kept.
	var demo_cam := _root.get_node("DemoCamera") as Camera3D
	demo_cam.name = "Shot_A_Demo"
	demo_cam.current = false
	_shot("Shot_B_Camp", _on_ground(-9, -7, 2.2), _on_ground(4, 6, 1.0), 60)
	_shot("Shot_C_Aerial", Vector3(26, 22, 34), _on_ground(2, 4, 0.0), 55)
	_shot("Shot_D_Ground", _on_ground(9, 12, 0.45), _on_ground(3, 5, 1.2), 70)
	var loop: Array = []
	for i in 10:
		var a := TAU * i / 10.0
		# An uneven loop round the camp, low on the near side and higher on the far one.
		var r := 22.0 + 6.0 * sin(a * 2.0)
		loop.append(_on_ground(3 + cos(a) * r, 5 + sin(a) * r, 3.0 + 3.0 * (1.0 + sin(a))))
	loop.append(loop[0])
	_bench(loop, 30.0, true, _on_ground(3, 5, 1.0))


## Hero props spaced out on flat ground in neutral light: the per-object scene.
func _prop_showcase() -> void:
	_new_root("PropShowcase")
	_environment({"fog": false, "ambient": Color(0.62, 0.66, 0.72), "ambient_energy": 0.6})
	_sun(Vector3(-42, 35, 0), 1.3)
	_ground_plane(2000.0, Color(0.80, 0.70, 0.55))

	var props := _node3d("Props")
	# Small props in a front row, large ones behind, a building as the backdrop: every
	# object stands clear of the others, so each can be looked at (or replaced) alone.
	_prefab(props, P + "Prop/Barrel/EA04_Prop_Barrel_01a.tscn", Vector3(-6.5, 0, 0), 20.0)
	_prefab(props, P + "Animal/Bird/EA04_Animal_Bird_01a.tscn", Vector3(-6.5, 1.06, 0), 60.0, 1.5)
	_prefab(props, P + "Prop/Skull/EA04_Prop_Skull_01a.tscn", Vector3(-3.8, 0, 0.5), -30.0)
	_prefab(props, P + "Prop/Fireplace/EA04_Prop_Fireplace_01a.tscn", Vector3(-1.0, 0.21, 0.5), 0.0)
	_prefab(props, P + "Prop/cauldron/EA04_Prop_cauldron_01a.tscn", Vector3(-1.0, 0.75, 0.5), 15.0)
	_prefab(props, P + "Env/Plants/EA04_Env_Plants_Cactus_01c.tscn", Vector3(11.0, 0, -3.0), 40.0)
	_prefab(props, P + "Env/Rocks/EA04_Env_Rocks_Gray_01b.tscn", Vector3(5.0, 0, 0.5), 10.0)
	_prefab(props, P + "Env/Trunk/EA04_Env_Trunk_and_Stone.tscn", Vector3(2.5, 0.4, 1.0), -60.0)
	_prefab(props, P + "Wehicule/Raft/EA04_Wehicule_Raft_01a.tscn", Vector3(-7.5, 0, -7), 120.0)
	_prefab(props, P + "Wehicule/bus/Cucumber_bus_01a.tscn", Vector3(0.0, 0, -8), -25.0)
	_prefab(props, P + "Prop/Flag/EA04_Prop_washing_Comp.tscn", Vector3(7.5, 0, -7), -10.0)
	_prefab(props, P + "Bld/EA04_Bld_Tower_Main_01a.tscn", Vector3(2, 0, -22), 15.0)

	var center := Vector3(0, 1.2, -4)
	_shot("Shot_A_Overview", Vector3(3, 9, 19), center + Vector3(0, 1.5, 0), 55)
	_shot("Shot_B_Raft", Vector3(-3.0, 2.0, -2.0), Vector3(-7.5, 0.9, -7), 50)
	_shot("Shot_C_Bus", Vector3(5.5, 1.7, -2.5), Vector3(0, 1.8, -8), 55)
	_shot("Shot_D_Low", Vector3(1.0, 0.35, 5.0), Vector3(0, 2.5, -12), 65)
	_orbit_bench(center, 16.0, 4.0, 24.0)


## A ruined fort on rocky desert with clouds, seen from near to very far.
func _ruins_vista() -> void:
	_new_root("RuinsVista")
	_environment({"fog": true, "fog_density": 0.0018, "ambient": Color(0.55, 0.6, 0.7), "ambient_energy": 0.5})
	_sun(Vector3(-35, 35, 0), 1.45)
	_ground_plane(1600.0, Color(0.84, 0.74, 0.58))

	var ground := _node3d("Ground")
	# Far dunes and mesas all round, as in the pack's demo: the big terrain tile scaled
	# up and kept far enough out that its cliffs stand on the horizon.
	_prefab(ground, P + "Env/Ground/EA04_Env_Terrain_Desert_01a.tscn", Vector3(-40, -4, -380), 0.0, 6.0)
	_prefab(ground, P + "Env/Ground/EA04_Env_Terrain_Desert_01a.tscn", Vector3(380, -6, 20), 90.0, 6.0)
	_prefab(ground, P + "Env/Ground/EA04_Env_Terrain_Rock_Desert_01a.tscn", Vector3(-360, -6, 80), 200.0, 5.0)
	_prefab(ground, P + "Env/Ground/EA04_Env_Terrain_Rock_Desert_01a.tscn", Vector3(120, -6, 420), 120.0, 5.0)
	for t in [
		["Env/Ground/EA04_Env_Terrain_Rock_Desert_01b.tscn", Vector3(-24, 0, 4), 0.0],
		["Env/Ground/EA04_Env_Terrain_Rock_Desert_01c.tscn", Vector3(24, 0, -14), 90.0],
		["Env/Ground/EA04_Env_Terrain_Desert_01b.tscn", Vector3(26, 0, 18), 45.0],
		["Env/Ground/EA04_Env_Terrain_Desert_01c.tscn", Vector3(-12, 0, 30), 140.0],
		["Env/Ground/EA04_Env_Terrain_Dune_01a.tscn", Vector3(-40, 0, -30), 30.0],
		["Env/Ground/EA04_Env_Terrain_Dune_01a.tscn", Vector3(48, 0, 34), 160.0],
		["Env/Ground/EA04_Env_Terrain_Dune_01a.tscn", Vector3(-70, 0, 40), 260.0],
		["Env/Ground/EA04_Env_Terrain_Rock_Desert_01d.tscn", Vector3(60, 0, -50), 10.0],
	]:
		_prefab(ground, P + t[0], t[1], t[2], 1.0)

	var fort := _node3d("Fort")
	_prefab(fort, P + "Bld/EA04_Bld_Tower_Main_02a.tscn", Vector3(0, 0, -8), 0.0)
	_prefab(fort, P + "Bld/EA04_Bld_Tower_Main_01a.tscn", Vector3(-17, 0, 4), 35.0)
	_prefab(fort, P + "Bld/EA04_Bld_Tower_Main_01b.tscn", Vector3(17, 0, 5), -25.0)
	_prefab(fort, P + "Bld/EA04_Bld_Wall_Straight_01c.tscn", Vector3(-9.0, 0, -1), -20.0)
	_prefab(fort, P + "Bld/EA04_Bld_Wall_Straight_01d.tscn", Vector3(9.0, 0, -1), 20.0)
	_prefab(fort, P + "Bld/EA04_Bld_Wall_Straight_01a.tscn", Vector3(-21, 0, 15), 80.0)
	_prefab(fort, P + "Bld/EA04_Bld_Wall_Straight_01e.tscn", Vector3(21, 0, 16), -80.0)
	_prefab(fort, P + "Bld/EA04_Bld_Wall_Straight_01b.tscn", Vector3(-50, 0, -60), 15.0)
	_prefab(fort, P + "Bld/EA04_Bld_Tower_Main_01b.tscn", Vector3(70, 0, -110), 60.0)

	var rocks := _node3d("Rocks")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var rock_kinds := [
		"Env/Rocks/EA04_Env_Rocks_Gray_01a.tscn", "Env/Rocks/EA04_Env_Rocks_Gray_01c.tscn",
		"Env/Rocks/EA04_Env_Rocks_Sand_01a.tscn", "Env/Rocks/EA04_Env_Rocks_Sand_01c.tscn",
		"Env/Rocks/EA04_Env_Rocks_Gray_01d.tscn", "Env/Stone/EA04_Env_Stone_Gray_01a.tscn",
		"Env/Plants/EA04_Env_Plants_Cactus_Dry_01b.tscn", "Env/Plants/EA04_Env_Plants_Cactus_01b.tscn",
	]
	# Scattered outward from the fort, so there is detail at every distance; the gate
	# side (+z, where the cameras are) is left open near the fort.
	var placed := 0
	while placed < 90:
		var dist := 22.0 + pow(rng.randf(), 1.5) * 220.0
		var ang := rng.randf() * TAU
		var pos := Vector3(cos(ang) * dist, 0, sin(ang) * dist)
		if pos.z > 0 and absf(pos.x) < 14 and pos.z < 60:
			continue
		pos.y = _ground_y(pos.x, pos.z)
		_prefab(rocks, P + rock_kinds[rng.randi() % rock_kinds.size()], pos, rng.randf() * 360.0, rng.randf_range(0.8, 2.2))
		placed += 1

	var sky := _node3d("Sky")
	_prefab(sky, P + "Env/Cloud/EA04_Env_Cloud_Ring_01a.tscn", Vector3(0, 90, -40), 0.0, 9.0)
	for c in [[Vector3(-80, 55, -160), 8.0], [Vector3(110, 65, -120), 10.0], [Vector3(-170, 60, 40), 9.0], [Vector3(40, 70, -260), 12.0]]:
		_prefab(sky, P + "Env/Cloud/EA04_Env_Cloud_01b.tscn", c[0], 0.0, c[1])

	_shot("Shot_A_Wide", Vector3(40, 7, 95), Vector3(0, 9, -10), 45)
	_shot("Shot_B_Gate", Vector3(3, 1.7, 26), Vector3(0, 7, -8), 70)
	_shot("Shot_C_Aerial", Vector3(-80, 55, 100), Vector3(0, 0, -10), 45)
	_shot("Shot_D_Horizon", Vector3(-14, 18, -4), Vector3(-80, 6, -260), 55)
	_bench([
		Vector3(160, 35, 200), Vector3(80, 16, 110), Vector3(25, 6, 50), Vector3(3, 3, 22),
		Vector3(-6, 9, 8), Vector3(-30, 16, -24), Vector3(-90, 30, -80),
	], 25.0, false)


## Procedural trees (baked from EZ-Tree) among cacti, grass and rocks: alpha-cut foliage
## and thin geometry.
func _grove() -> void:
	_new_root("Grove")
	_environment({"fog": true, "fog_density": 0.006, "ambient": Color(0.55, 0.62, 0.6), "ambient_energy": 0.55})
	_sun(Vector3(-40, -60, 0), 1.35)
	_ground_plane(2000.0, Color(0.70, 0.62, 0.45))

	var meshes := _bake_trees()
	var trees := _node3d("Trees")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var placed: Array[Vector3] = []
	var attempts := 0
	while placed.size() < 22 and attempts < 2000:
		attempts += 1
		var pos := Vector3(rng.randf_range(-36, 36), 0, rng.randf_range(-36, 36))
		# Keep a clearing in the middle and the trees apart.
		if pos.length() < 7.0:
			continue
		var ok := true
		for q in placed:
			if q.distance_to(pos) < 7.5:
				ok = false
				break
		if not ok:
			continue
		placed.append(pos)
		var mi := MeshInstance3D.new()
		mi.name = "Tree%02d" % placed.size()
		mi.mesh = meshes[rng.randi() % meshes.size()]
		mi.position = pos
		mi.rotation.y = rng.randf() * TAU
		mi.scale = Vector3.ONE * rng.randf_range(0.6, 0.95)
		_add(trees, mi)

	var under := _node3d("Undergrowth")
	var kinds := [
		"Env/Plants/EA04_Env_Plants_Grass_01b.tscn", "Env/Plants/EA04_Env_Plants_Grass_Dry_01c.tscn",
		"Env/Plants/EA04_Env_Plants_Grass_01a.tscn", "Env/Plants/EA04_Env_Plants_Cactus_01a.tscn",
		"Env/Rocks/EA04_Env_Rocks_Gray_01d.tscn", "Env/Stone/EA04_Env_Stone_Gray_01b.tscn",
		"Env/Roots/EA04_Env_Tree_Root_01c.tscn", "Env/Trunk/EA04_Env_Tree_Trunk_01b.tscn",
	]
	for i in 260:
		var pos := Vector3(rng.randf_range(-40, 40), 0, rng.randf_range(-40, 40))
		var k: String = kinds[rng.randi() % kinds.size()]
		var s := rng.randf_range(0.8, 1.6) if k.contains("Grass") else rng.randf_range(0.7, 1.2)
		_prefab(under, P + k, pos, rng.randf() * 360.0, s)
	# A small camp in the clearing gives the eye a centre.
	_prefab(under, P + "Prop/Fireplace/EA04_Prop_Fireplace_01a.tscn", Vector3(0, 0.2, 0), 0.0)
	_prefab(under, P + "Env/Trunk/EA04_Env_Tree_Trunk_01a.tscn", Vector3(2.2, 0.25, 0.5), 80.0)
	_prefab(under, P + "Prop/Barrel/EA04_Prop_Barrel_01a.tscn", Vector3(-2.4, 0, 1.2), 30.0)

	_shot("Shot_A_Clearing", Vector3(5, 1.7, 6.5), Vector3(-1, 1.0, -1), 60)
	_shot("Shot_B_Canopy", Vector3(-3, 1.2, -4), Vector3(-14, 9, -18), 70)
	_shot("Shot_C_Aerial", Vector3(40, 30, 44), Vector3(0, 0, 0), 50)
	_shot("Shot_D_Edge", Vector3(52, 3, 8), Vector3(0, 4, 0), 45)
	_bench([
		Vector3(44, 4, 30), Vector3(18, 2.5, 14), Vector3(4, 2, 3), Vector3(-12, 2.5, -8),
		Vector3(-24, 3, 10), Vector3(-10, 6, 26), Vector3(20, 8, 32), Vector3(44, 4, 30),
	], 25.0, true)


## A rough untextured blockout of primitives: the case the experiments should make
## stylish on their own.
func _blockout() -> void:
	_new_root("Blockout")
	_environment({"fog": false, "ambient": Color(0.6, 0.62, 0.66), "ambient_energy": 0.6})
	_sun(Vector3(-50, -30, 0), 1.25)

	var grey := _mat(Color(0.72, 0.72, 0.72))
	var dark := _mat(Color(0.42, 0.44, 0.47))
	var warm := _mat(Color(0.85, 0.55, 0.35))
	var green := _mat(Color(0.40, 0.62, 0.38))
	var blue := _mat(Color(0.35, 0.5, 0.78))

	var ground := _box("Ground", Vector3(2000, 1, 2000), Vector3(0, -0.5, 0), _mat(Color(0.62, 0.62, 0.6)))
	_add(_root, ground)

	var blocks := _node3d("Blocks")
	# Buildings: boxes of different heights along two streets.
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for row in [-1, 1]:
		for i in 7:
			var h := rng.randf_range(3.0, 14.0)
			var w := rng.randf_range(4.0, 7.0)
			var d := rng.randf_range(4.0, 7.0)
			var pos := Vector3(-27 + i * 9.0, h * 0.5, row * 12.0 + rng.randf_range(-1.5, 1.5))
			_add(blocks, _box("Building%d%s" % [i, "N" if row < 0 else "S"], Vector3(w, h, d), pos, grey if i % 3 else dark))
	# A plaza with a stepped plinth, a ramp, columns and round shapes.
	_add(blocks, _box("Plinth1", Vector3(10, 0.5, 10), Vector3(0, 0.25, 0), dark))
	_add(blocks, _box("Plinth2", Vector3(7, 0.5, 7), Vector3(0, 0.75, 0), grey))
	_add(blocks, _mesh_node("Sphere", _sphere(1.6), Vector3(0, 2.6, 0), warm))
	for i in 4:
		var a := TAU * i / 4.0 + PI / 4.0
		_add(blocks, _mesh_node("Column%d" % i, _cylinder(0.4, 6.0), Vector3(cos(a) * 4.2, 3.0, sin(a) * 4.2), grey))
	var ramp := _mesh_node("Ramp", _prism(Vector3(4, 2, 8)), Vector3(-14, 1.0, 0), dark)
	ramp.rotation_degrees = Vector3(0, 90, 0)
	_add(blocks, ramp)
	_add(blocks, _box("RampTop", Vector3(6, 2, 6), Vector3(-21, 1.0, 0), grey))
	var torus := _mesh_node("Torus", _torus(1.2, 2.0), Vector3(14, 2.0, 0), blue)
	torus.rotation_degrees = Vector3(90, 0, 0)
	_add(blocks, torus)
	_add(blocks, _box("Arch1", Vector3(1, 5, 1), Vector3(22, 2.5, -2.5), dark))
	_add(blocks, _box("Arch2", Vector3(1, 5, 1), Vector3(22, 2.5, 2.5), dark))
	_add(blocks, _box("ArchTop", Vector3(1.4, 1, 6.2), Vector3(22, 5.5, 0), dark))
	# "Trees" and "people": cones on cylinders, capsules.
	var props := _node3d("Props")
	for i in 12:
		var pos := Vector3(rng.randf_range(-34, 34), 0, rng.randf_range(-30, 30))
		if absf(pos.z) < 18 and absf(pos.z) > 6:
			continue
		_add(props, _mesh_node("Trunk%d" % i, _cylinder(0.25, 2.0), pos + Vector3(0, 1, 0), warm))
		_add(props, _mesh_node("Crown%d" % i, _cone(1.4, 3.5), pos + Vector3(0, 3.6, 0), green))
	for i in 8:
		var pos := Vector3(rng.randf_range(-8, 8), 0.9, rng.randf_range(-8, 8))
		if pos.length() < 5.5:
			pos = pos.normalized() * 6.0 + Vector3(0, 0.9, 0)
		_add(props, _mesh_node("Person%d" % i, _capsule(0.35, 1.8), pos, blue if i % 2 else warm))

	_shot("Shot_A_Plaza", Vector3(13, 4, 5), Vector3(0, 1.5, 0), 55)
	_shot("Shot_B_Street", Vector3(-34, 1.7, -4), Vector3(10, 4, -2), 65)
	_shot("Shot_C_Aerial", Vector3(40, 40, 48), Vector3(0, 0, 0), 45)
	_shot("Shot_D_Arch", Vector3(30, 1.6, 6), Vector3(18, 2.5, -1), 60)
	_bench([
		Vector3(-40, 3, 0), Vector3(-20, 4, -4), Vector3(-6, 2.5, -6), Vector3(10, 3, -4),
		Vector3(26, 2, 0), Vector3(30, 8, 20), Vector3(0, 18, 30), Vector3(-30, 10, 20), Vector3(-40, 3, 0),
	], 20.0, true)


# --- Building blocks ---

func _new_root(name: String) -> void:
	_root = Node3D.new()
	_root.name = name


func _add(parent: Node, node: Node) -> Node:
	parent.add_child(node)
	node.owner = _root
	return node


func _node3d(name: String) -> Node3D:
	var n := Node3D.new()
	n.name = name
	_add(_root, n)
	return n


func _prefab(parent: Node, path: String, pos: Vector3, rot_y: float, scale: float = 1.0) -> Node3D:
	var packed: PackedScene = load(path)
	var inst := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	inst.position = pos
	inst.rotation_degrees.y = rot_y
	inst.scale = Vector3.ONE * scale
	parent.add_child(inst, true)
	# Only the instance root is owned by the scene: the prefab's insides stay the prefab's,
	# so the saved scene references it rather than copying it.
	inst.owner = _root
	return inst


## A point `height` above the ground at (x, z).
func _on_ground(x: float, z: float, height: float) -> Vector3:
	return Vector3(x, _ground_y(x, z) + height, z)


var _ground_tris: PackedVector3Array = []
var _ground_for: Node = null


## The height of the ground at (x, z): the highest triangle under that point among the
## scene's terrain prefabs (Prefabs/Env/Ground/) and its "Ground" mesh. Done on the mesh
## itself, because the pack's prefabs carry no colliders to raycast against.
func _ground_y(x: float, z: float) -> float:
	if _ground_for != _root:
		_ground_for = _root
		_ground_tris = []
		for node in _root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh == null or not (mi.name == "Ground" or _in_terrain_prefab(mi)):
				continue
			var xf := _to_root(mi)
			for v in mi.mesh.get_faces():
				_ground_tris.append(xf * v)
	var best := -INF
	var from := Vector3(x, 10000.0, z)
	for i in range(0, _ground_tris.size(), 3):
		var hit = Geometry3D.ray_intersects_triangle(from, Vector3.DOWN, _ground_tris[i], _ground_tris[i + 1], _ground_tris[i + 2])
		if hit != null and hit.y > best:
			best = hit.y
	return best if best > -INF else 0.0


func _in_terrain_prefab(n: Node) -> bool:
	while n != null and n != _root:
		if n.scene_file_path.contains("/Env/Ground/"):
			return true
		n = n.get_parent()
	return false


## The transform from a node to the scene root, worked out by hand: the scene being built
## is not in the tree, so global_transform is not available.
func _to_root(n: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	while n != null and n != _root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


func _environment(o: Dictionary) -> void:
	var sky := Sky.new()
	sky.sky_material = load(SKY_MATERIAL)
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = o.get("ambient", Color(0.6, 0.64, 0.7))
	env.ambient_light_energy = o.get("ambient_energy", 0.5)
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.85
	env.tonemap_white = 3.29
	env.ssao_enabled = true
	env.ssao_radius = 2.0
	env.ssao_intensity = 1.2
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 0.8
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.3
	if o.get("fog", false):
		env.fog_enabled = true
		env.fog_light_color = Color(0.93, 0.885, 0.79)
		env.fog_light_energy = 0.3
		env.fog_sun_scatter = 0.19
		env.fog_density = o.get("fog_density", 0.0035)
		env.fog_aerial_perspective = 0.25
		env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	_add(_root, we)


func _sun(rot_deg: Vector3, energy: float) -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = rot_deg
	sun.light_color = Color(1, 0.945, 0.855)
	sun.light_energy = energy
	sun.light_angular_distance = 1.3
	sun.shadow_enabled = true
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 2.5
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_max_distance = 200.0
	_add(_root, sun)


func _ground_plane(size: float, color: Color) -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	_add(_root, _mesh_node("Ground", plane, Vector3.ZERO, _mat(color)))


func _shot(name: String, pos: Vector3, target: Vector3, fov: float) -> void:
	var cam := Camera3D.new()
	cam.name = name
	cam.fov = fov
	cam.near = 0.1
	cam.far = 1500.0
	_add(_root, cam)
	cam.transform = Transform3D(Basis.looking_at(target - pos, Vector3.UP), pos)


## A benchmark flythrough: a smooth path through the points, followed for `seconds`.
func _bench(points: Array, seconds: float, closed: bool, look_target: Variant = null) -> void:
	var curve := Curve3D.new()
	for p in points:
		curve.add_point(p)
	# Catmull-Rom style handles, so the camera moves smoothly through every point.
	var n := curve.point_count
	for i in n:
		var prev: Vector3 = points[(i - 1 + n) % n] if (closed or i > 0) else points[i]
		var next: Vector3 = points[(i + 1) % n] if (closed or i < n - 1) else points[i]
		var tangent := (next - prev) / 6.0
		curve.set_point_in(i, -tangent)
		curve.set_point_out(i, tangent)
	_bench_from_curve(curve, seconds, look_target)


func _orbit_bench(center: Vector3, radius: float, height: float, seconds: float) -> void:
	var curve := Curve3D.new()
	var steps := 16
	for i in steps + 1:
		var a := TAU * i / steps
		curve.add_point(center + Vector3(cos(a) * radius, height, sin(a) * radius))
	for i in steps + 1:
		var a := TAU * i / steps
		# Tangent of a circle, scaled for a cubic Bezier approximation of each arc.
		var t := Vector3(-sin(a), 0, cos(a)) * radius * (4.0 / 3.0) * tan(PI / (2 * steps))
		curve.set_point_in(i, -t)
		curve.set_point_out(i, t)
	_bench_from_curve(curve, seconds, center)


func _bench_from_curve(curve: Curve3D, seconds: float, look_target: Variant) -> void:
	var path := Path3D.new()
	path.name = "BenchPath"
	path.curve = curve
	path.set_meta("bench_seconds", seconds)
	if look_target != null:
		path.set_meta("look_target", look_target)
	_add(_root, path)
	var follow := PathFollow3D.new()
	follow.name = "Follow"
	follow.rotation_mode = PathFollow3D.ROTATION_ORIENTED
	follow.loop = false
	_add(path, follow)
	var cam := Camera3D.new()
	cam.name = "BenchCamera"
	cam.fov = 60.0
	cam.near = 0.1
	cam.far = 1500.0
	_add(follow, cam)


func _bake_trees() -> Array[ArrayMesh]:
	var dir := OUT.path_join("Grove/Trees")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var result: Array[ArrayMesh] = []
	# Deciduous trees only: the add-on's EVERGREEN type tapers its last section to radius 0,
	# which turns its gnarliness into infinity and the tree into NaNs. Variety comes from
	# the seed and a few shape parameters instead.
	var specs := [
		{"seed": 1101},
		{"seed": 1202},
		{"seed": 1303, "branch_length": PackedFloat32Array([12.0, 2.2, 2.4, 1.4]), "branch_angle": PackedFloat32Array([0, 38, 45, 32])},
		{"seed": 1404, "branch_length": PackedFloat32Array([6.5, 3.6, 3.0, 1.79]), "branch_angle": PackedFloat32Array([0, 70, 60, 32])},
		{"seed": 1505, "branch_levels": 2, "branch_length": PackedFloat32Array([4.0, 2.4, 1.6, 1.0]), "leaf_count": 30},
	]
	for spec in specs:
		var tree := EZTree.new()
		for key in spec:
			if key != "seed":
				tree.set(key, spec[key])
		tree.rng_seed = spec["seed"]
		tree.generate()
		var mesh: ArrayMesh = tree.get_tree_mesh()
		_fix_addon_paths(mesh)
		var path := dir.path_join("tree_%d.res" % spec["seed"])
		var err := ResourceSaver.save(mesh, path)
		if err != OK:
			push_error("build: cannot save %s (error %d)" % [path, err])
		tree.free()
		result.append(load(path))
	return result


## The add-on loads its shader and textures through a lower-case path that only resolves on
## a case-insensitive file system. The baked meshes reference them by their real path, so
## the scenes also open where case matters.
func _fix_addon_paths(mesh: ArrayMesh) -> void:
	for s in mesh.get_surface_count():
		var mat := mesh.surface_get_material(s)
		if mat is ShaderMaterial:
			var sm := mat as ShaderMaterial
			sm.shader = load(_real_addon_path(sm.shader.resource_path))
			var tex: Texture2D = sm.get_shader_parameter("albedo_texture")
			if tex:
				sm.set_shader_parameter("albedo_texture", load(_real_addon_path(tex.resource_path)))
		elif mat is StandardMaterial3D:
			var std := mat as StandardMaterial3D
			for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_ROUGHNESS]:
				var tex := std.get_texture(slot)
				if tex:
					std.set_texture(slot, load(_real_addon_path(tex.resource_path)))


func _real_addon_path(path: String) -> String:
	return path.replace("res://addons/ez-tree-godot-port/", "res://addons/EZ-Tree-Godot-Port/")


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	return m


func _mesh_node(name: String, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	return mi


func _box(name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mesh_node(name, m, pos, mat)


func _sphere(r: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	return m


func _cylinder(r: float, h: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r
	m.height = h
	return m


func _cone(r: float, h: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = 0.0
	m.bottom_radius = r
	m.height = h
	return m


func _capsule(r: float, h: float) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = h
	return m


func _prism(size: Vector3) -> PrismMesh:
	var m := PrismMesh.new()
	m.size = size
	m.left_to_right = 1.0
	return m


func _torus(inner: float, outer: float) -> TorusMesh:
	var m := TorusMesh.new()
	m.inner_radius = inner
	m.outer_radius = outer
	return m


func _save(name: String) -> void:
	var dir := OUT.path_join(name)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, dir.path_join(name + ".tscn"))
	if err != OK:
		push_error("build: cannot save %s (error %d)" % [name, err])
	_root.free()
	_root = null
	_ground_for = null
