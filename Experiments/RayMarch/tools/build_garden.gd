extends SceneTree
## Builds the garden of living things, Scenes/Experiments/RayMarchLife/Garden/: they grow from the
## ground, out of walls carved by the older fractals, and round carved columns. And the reef of those that are
## chains of rings, Scenes/Experiments/RayMarchReef/Reef/. It overwrites changes made to the scenes in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_garden.gd

const GARDEN := "res://Scenes/Experiments/RayMarchLife/Garden"
const REEF := "res://Scenes/Experiments/RayMarchReef/Reef"
const PRESETS := "res://Experiments/RayMarch/presets"
const BLOCKOUT := "res://Scenes/Baseline/Blockout/Blockout.tscn"
## What the living things grow on: [preset, mesh size (a box), or radius and height (a column),
## where its middle is, colour].
const CARVED := [
	["overgrown", Vector2(0.5, 5.0), Vector3(-2.6, 2.5, 2.0), Color(0.62, 0.58, 0.5)],
	["rosette", Vector2(0.5, 5.0), Vector3(2.6, 2.5, 2.0), Color(0.62, 0.58, 0.5)],
	["ruins", Vector3(1.2, 3.4, 9.0), Vector3(-5.2, 1.7, -7.0), Color(0.6, 0.57, 0.5)],
	["coral_wall", Vector3(1.4, 3.8, 9.0), Vector3(5.6, 1.9, -17.0), Color(0.5, 0.55, 0.6)],
	["mandelbox_coral", Vector3(1.4, 2.6, 7.0), Vector3(-6.2, 1.3, -25.5), Color(0.5, 0.45, 0.6)],
]
## [preset, where its root is, its size against the preset's, which way it grows, its seed, and for one
## with a face how far it is turned round, in degrees, to look at who comes]. The path goes between them along z.
const UP := Vector3.UP
const LIVING := [
	# The gate.
	["life_vine", Vector3(-2.6, 0, 2.0), 1.0, UP, 0.0],
	["life_vine", Vector3(2.6, 0, 2.0), 1.0, UP, 0.4],
	["life_fern", Vector3(-4.0, 0, 0.6), 1.0, UP, 0.1],
	["life_fern", Vector3(4.2, 0, 0.4), 1.15, UP, 0.3],
	# The ruined wall on the left, with what grows at its foot, out of it and on it.
	["life_fern", Vector3(-4.0, 0, -4.6), 0.8, UP, 0.5],
	["life_fern", Vector3(-4.72, 1.9, -5.6), 0.65, Vector3(1.0, 0.35, 0.0), 0.7],
	["life_tendril", Vector3(-4.72, 1.6, -8.6), 0.75, Vector3(1.0, 0.5, 0.2), 0.2],
	["life_succulent", Vector3(-5.1, 3.38, -6.9), 0.9, UP, 0.0],
	["life_succulent", Vector3(-3.7, 0, -10.6), 1.1, UP, 0.6],
	["life_fern", Vector3(-4.1, 0, -8.4), 0.6, UP, 0.9],
	# Across from it, a bed of buds.
	["life_romanesco", Vector3(3.6, -0.05, -4.2), 1.1, UP, 0.0],
	["life_buds_ember", Vector3(4.6, -0.05, -7.0), 1.1, UP, 0.0],
	["life_romanesco", Vector3(3.0, -0.05, -7.4), 0.6, UP, 0.4],
	["life_succulent", Vector3(2.4, 0, -5.8), 0.7, UP, 0.2],
	["life_fern", Vector3(5.4, 0, -4.4), 0.9, UP, 0.8],
	# Between the buds and the reef, what wears scales; it rolls up as one comes near.
	["life_dragon_tail", Vector3(4.0, 0, -10.0), 1.25, UP, 0.3],
	["life_pangolin", Vector3(-3.3, 0, -12.9), 0.9, UP, 0.0],
	# What wears fur, and moss at the wall's foot, on its side and on its top.
	["life_furball", Vector3(2.0, 0, -9.0), 0.8, UP, 0.2, 233.0],
	["life_caterpillar", Vector3(-3.3, 0, -6.9), 0.9, UP, 0.0, 217.0],
	["life_moss", Vector3(-4.35, -0.01, -6.0), 1.2, UP, 0.1],
	["life_moss", Vector3(-3.4, -0.01, -3.6), 0.9, UP, 0.6],
	["life_moss", Vector3(-4.62, 1.0, -7.2), 1.0, Vector3(1.0, 0.0, 0.0), 0.35],
	["life_moss", Vector3(-5.1, 3.39, -5.6), 1.1, UP, 0.8],
	# The pool.
	["life_lotus", Vector3(-3.2, -0.05, -15.0), 1.0, UP, 0.0],
	["life_lotus", Vector3(-4.6, -0.05, -16.6), 0.8, UP, 0.3],
	["life_lotus", Vector3(-2.9, -0.05, -17.6), 0.65, UP, 0.6],
	# The reef on the right.
	["life_anemone", Vector3(4.95, 2.1, -15.0), 0.55, Vector3(-1.0, 0.25, 0.0), 0.0],
	["life_anemone", Vector3(3.7, 0, -17.2), 0.9, UP, 0.5],
	["life_anemone", Vector3(4.95, 1.5, -19.0), 0.45, Vector3(-1.0, 0.1, 0.2), 0.8],
	["life_jelly", Vector3(1.6, 1.6, -21.0), 0.8, UP, 0.0],
	["life_jelly", Vector3(-2.4, 2.4, -24.0), 0.6, UP, 0.4],
	["life_jelly", Vector3(3.4, 2.7, -26.5), 0.7, UP, 0.7],
	# The far end, where nothing is of this world.
	["life_fern_night", Vector3(-4.6, 0, -23.4), 1.0, UP, 0.0],
	["life_fern_night", Vector3(-5.45, 1.5, -26.4), 0.7, Vector3(1.0, 0.4, 0.0), 0.5],
	["life_basilisk", Vector3(3.5, 0, -24.0), 0.85, UP, 0.0],
	["life_tendril", Vector3(3.6, 0, -29.6), 1.0, UP, 0.6],
	["life_hydra", Vector3(0, 0, -34.0), 1.25, UP, 0.0],
]
## Breathing coral: where its middle is, and its radius.
const CORAL := [[Vector3(3.4, 0.45, -12.6), 0.9], [Vector3(-2.8, 0.3, -30.4), 1.1]]

## The same for the reef. Those that are chains look to their x: turned by 180 to who comes, by 90 to the left, by -90 to the right.
const REEF_CARVED := [
	["coral_wall", Vector3(1.6, 4.2, 10.0), Vector3(-5.8, 2.0, -6.0), Color(0.5, 0.52, 0.55)],
	["reef", Vector3(1.6, 3.4, 9.0), Vector3(6.2, 1.6, -14.0), Color(0.55, 0.5, 0.45)],
	["mandelbox_coral", Vector3(1.6, 4.0, 9.0), Vector3(-6.0, 1.9, -23.0), Color(0.45, 0.42, 0.55)],
]
const REEF_LIVING := [
	# Seahorses, one of them small, with something to hold on to.
	["life_seahorse", Vector3(-2.3, 0.35, -2.4), 1.0, UP, 0.0, 150.0],
	["life_seahorse", Vector3(-3.3, 0.6, -4.2), 0.8, UP, 0.3, 175.0],
	["life_seahorse", Vector3(-2.2, 0.1, -5.3), 0.5, UP, 0.7, 20.0],
	["life_seahorse", Vector3(3.6, 0.5, -18.2), 1.1, UP, 0.5, 205.0],
	["life_tendril", Vector3(-3.6, 0, -2.9), 0.8, UP, 0.1],
	["life_tendril", Vector3(-3.2, 0, -5.8), 0.9, UP, 0.5],
	# Ammonites that swim over the sand.
	["life_ammonite", Vector3(2.9, 0.35, -4.6), 1.0, UP, 0.0, 188.0],
	["life_ammonite", Vector3(4.2, 1.5, -7.4), 0.75, UP, 0.4, 215.0],
	["life_ammonite", Vector3(2.1, 0.1, -8.0), 0.45, UP, 0.7, 40.0],
	# The colony that unrolls as one comes near.
	["life_colony", Vector3(-3.4, 0, -10.2), 1.0, UP, 0.0, 165.0],
	["life_colony", Vector3(-2.9, 0, -13.0), 0.8, UP, 0.4, 25.0],
	["life_colony", Vector3(-4.6, 0, -14.6), 1.2, UP, 0.7, 150.0],
	["life_colony", Vector3(5.4, 1.4, -12.6), 0.5, Vector3(-1.0, 0.4, 0.0), 0.2],
	["life_anemone", Vector3(5.4, 1.9, -15.6), 0.45, Vector3(-1.0, 0.2, 0.0), 0.3],
	["life_anemone", Vector3(3.4, 0, -11.2), 0.8, UP, 0.6],
	# Sea dragons, which look like weed.
	["life_sea_dragon", Vector3(3.0, 0.5, -14.4), 0.9, UP, 0.0, 212.0],
	["life_sea_dragon", Vector3(-3.2, 1.6, -18.0), 0.8, UP, 0.5, -50.0],
	# Crawlers on the sand, and one on the wall.
	["life_crawler", Vector3(-1.9, 0, -8.3), 0.6, UP, 0.0, -150.0],
	["life_crawler", Vector3(2.4, 0, -21.0), 0.9, UP, 0.5, 130.0],
	["life_crawler", Vector3(-4.95, 2.2, -21.5), 0.6, Vector3(1.0, 0.0, 0.0), 0.8, 60.0],
	["life_jelly", Vector3(1.3, 2.3, -16.5), 0.7, UP, 0.1],
	["life_jelly", Vector3(-1.6, 2.9, -26.0), 0.6, UP, 0.6],
	# The far end glows.
	["life_glowchain", Vector3(-2.6, 0, -26.6), 1.0, UP, 0.0, -90.0],
	["life_glowchain", Vector3(-3.7, 0, -28.4), 1.25, UP, 0.3, -70.0],
	["life_glowchain", Vector3(-1.2, 0, -30.2), 0.8, UP, 0.6, -120.0],
	["life_glowchain", Vector3(3.1, 0, -26.8), 1.1, UP, 0.8, 90.0],
	["life_glowchain", Vector3(2.0, 0, -29.4), 0.7, UP, 0.15, 110.0],
	["life_glowchain", Vector3(4.3, 0, -29.4), 1.4, UP, 0.45, 70.0],
	["life_colony", Vector3(0.3, 0, -33.0), 1.7, UP, 0.9, 180.0],
]
const REEF_CORAL := [[Vector3(4.4, 0.4, -1.6), 1.0], [Vector3(-4.4, 0.3, -17.6), 1.0], [Vector3(4.6, 0.3, -23.4), 1.2]]

var _root: Node3D


func _init() -> void:
	var failed := _build(GARDEN, CARVED, LIVING, CORAL, _garden) != OK
	failed = _build(REEF, REEF_CARVED, REEF_LIVING, REEF_CORAL, _reef) != OK or failed
	quit(1 if failed else 0)


## One scene, named as its folder is. `rest` adds its ground, light, shots and the walk through it.
func _build(out: String, carved: Array, living: Array, coral: Array, rest: Callable) -> Error:
	_root = Node3D.new()
	_root.name = out.get_file()
	var blockout := (load(BLOCKOUT) as PackedScene).instantiate()
	for title in ["WorldEnvironment", "Sun"]:
		_add(_root, blockout.get_node(title).duplicate())
	blockout.free()
	rest.call(false)
	for wall: Array in carved:
		var mesh: Mesh
		if wall[1] is Vector2:
			var column := CylinderMesh.new()
			column.top_radius = wall[1].x
			column.bottom_radius = wall[1].x
			column.height = wall[1].y
			mesh = column
		else:
			var box := BoxMesh.new()
			box.size = wall[1]
			mesh = box
		var stone := StandardMaterial3D.new()
		stone.albedo_color = wall[3]
		mesh.surface_set_material(0, stone)
		var o := FractalObject.new()
		o.name = "Carved" + (wall[0] as String).to_pascal_case()
		o.mesh = mesh
		o.preset = load("%s/%s.tres" % [PRESETS, wall[0]])
		o.position = wall[2]
		o.collider = true
		if wall[1] is Vector2:
			# Shallow, so that a vine has something to hold on to.
			o.cell = 0.3
			o.shell_depth = 0.12
		_add(_root, o)

	for thing: Array in living:
		var preset := load("%s/%s.tres" % [PRESETS, thing[0]]) as RayMarchLifePreset
		var o := FractalObject.new()
		o.name = (thing[0] as String).trim_prefix("life_").to_pascal_case()
		var box := BoxMesh.new()
		box.size = preset.hull_size * thing[2]
		o.mesh = box
		o.preset = preset
		o.pattern_seed = thing[4]
		var up := (thing[3] as Vector3).normalized()
		var side := Vector3.BACK if absf(up.y) < 0.99 else Vector3.RIGHT
		var x := up.cross(side).normalized()
		o.basis = Basis(x, up, x.cross(up))
		if thing.size() > 5:
			o.basis = Basis(up, deg_to_rad(thing[5])) * o.basis
		o.position = thing[1] + up * box.size.y * 0.5
		o.collider = preset.solid_part != Vector2.ZERO
		_add(_root, o)

	for lump: Array in coral:
		var ball := SphereMesh.new()
		ball.radius = lump[1]
		ball.height = 2.0 * lump[1]
		var o := FractalObject.new()
		o.name = "Coral"
		o.mesh = ball
		o.preset = load(PRESETS + "/coral_breath.tres")
		o.position = lump[0]
		o.collider = true
		_add(_root, o)

	rest.call(true)

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var packed := PackedScene.new()
	var err := packed.pack(_root)
	if err == OK:
		err = ResourceSaver.save(packed, out.path_join(out.get_file() + ".tscn"))
	_root.free()
	print("build_garden: ", "wrote %s" % out if err == OK else "error %d" % err)
	return err


## What only the garden has: its light and ground, and at the end the shots.
func _garden(shots: bool) -> void:
	if not shots:
		var sun := _root.get_node("Sun") as DirectionalLight3D
		# From the far end, a little from the right: leaves and arms show the light that goes through
		# them, and the wall on the left is lit.
		sun.rotation_degrees = Vector3(-46, 138, 0)
		# The blur of a wide sun leaves dots of light in the shadows of small things.
		sun.light_angular_distance = 0.0
		sun.directional_shadow_max_distance = 60.0
		sun.light_energy = 1.1
		_ground([Color(0.2, 0.26, 0.12), Color(0.5, 0.48, 0.3)])
		_pool()
		return
	_shot("Shot_A_Gate", Vector3(0.3, 1.7, 7.0), Vector3(-0.2, 1.5, -6), 62)
	_shot("Shot_B_Wall", Vector3(-0.6, 1.7, -3.4), Vector3(-5.0, 1.5, -8.0), 66)
	_shot("Shot_C_Buds", Vector3(0.7, 1.9, -3.2), Vector3(4.3, 0.3, -7.0), 60)
	_shot("Shot_D_Pool", Vector3(-0.6, 1.8, -12.8), Vector3(-3.8, 0.7, -17.0), 60)
	_shot("Shot_E_Reef", Vector3(0.2, 1.7, -13.2), Vector3(4.4, 1.5, -19.0), 66)
	_shot("Shot_F_Hydra", Vector3(0.2, 1.7, -26.0), Vector3(-0.2, 1.7, -34.0), 66)
	# These from their other side, which the sun is on.
	_shot("Shot_H_Tail", Vector3(1.6, 1.7, -12.0), Vector3(3.9, 1.35, -10.0), 60)
	_shot("Shot_I_Pangolin", Vector3(-1.4, 1.5, -14.4), Vector3(-3.5, 0.3, -12.9), 50)
	_shot("Shot_J_Basilisk", Vector3(1.6, 1.8, -26.6), Vector3(3.5, 0.9, -24.0), 60)
	_shot("Shot_K_Caterpillar", Vector3(-1.75, 0.75, -5.6), Vector3(-3.2, 0.3, -6.8), 50)
	_shot("Shot_L_Moss", Vector3(-2.5, 1.5, -4.4), Vector3(-4.6, 0.5, -6.8), 60)
	_shot("Shot_M_Furball", Vector3(0.7, 1.2, -7.6), Vector3(2.0, 0.4, -9.0), 50)
	_shot("Shot_G_Aerial", Vector3(10, 9, 5), Vector3(-0.8, 0, -11), 58)
	_bench([Vector3(0.3, 1.7, 8), Vector3(-0.3, 1.7, 0), Vector3(-0.8, 1.7, -7), Vector3(0.4, 1.7, -14), Vector3(-0.3, 1.7, -21), Vector3(0.1, 1.8, -28.5)], 20.0)


func _reef(shots: bool) -> void:
	if not shots:
		var sun := _root.get_node("Sun") as DirectionalLight3D
		sun.rotation_degrees = Vector3(-52, 28, 0)
		sun.light_angular_distance = 0.0
		sun.directional_shadow_max_distance = 50.0
		sun.light_color = Color(0.75, 0.95, 1.0)
		sun.light_energy = 1.7
		# Water: what is far off goes blue.
		var world := _root.get_node("WorldEnvironment") as WorldEnvironment
		world.environment = world.environment.duplicate() as Environment
		world.environment.fog_enabled = true
		world.environment.fog_light_color = Color(0.05, 0.27, 0.36)
		world.environment.fog_light_energy = 1.0
		world.environment.fog_sun_scatter = 0.0
		world.environment.fog_density = 0.045
		world.environment.fog_sky_affect = 1.0
		_ground([Color(0.42, 0.4, 0.32), Color(0.68, 0.62, 0.48)])
		return
	_shot("Shot_A_Entry", Vector3(0.4, 1.6, 4.0), Vector3(-0.2, 1.1, -8), 66)
	_shot("Shot_B_Seahorses", Vector3(-0.4, 1.3, -1.6), Vector3(-2.8, 1.1, -4.2), 60)
	_shot("Shot_C_Ammonites", Vector3(0.6, 1.3, -3.4), Vector3(3.2, 1.3, -6.2), 60)
	_shot("Shot_D_Colony", Vector3(-0.2, 1.6, -9.0), Vector3(-3.6, 1.2, -12.2), 62)
	_shot("Shot_E_SeaDragon", Vector3(0.6, 1.5, -12.2), Vector3(3.2, 1.2, -14.8), 60)
	_shot("Shot_F_Crawler", Vector3(0.6, 1.1, -19.4), Vector3(2.4, 0.2, -21.0), 55)
	_shot("Shot_G_Glow", Vector3(0.2, 1.5, -23.0), Vector3(0.1, 1.3, -31.0), 66)
	_bench([Vector3(0.4, 1.6, 5), Vector3(-0.4, 1.5, -1.5), Vector3(0.5, 1.5, -6), Vector3(-0.5, 1.6, -11), Vector3(0.6, 1.5, -16), Vector3(0.2, 1.5, -21), Vector3(0.1, 1.5, -27)], 20.0)


## `colors`: its darkest and its lightest.
func _ground(colors: Array[Color]) -> void:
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
	ramp.set_color(0, colors[0])
	ramp.set_color(1, colors[1])
	var texture := NoiseTexture2D.new()
	texture.seamless = true
	texture.noise = noise
	texture.color_ramp = ramp
	texture.generate_mipmaps = true
	moss.albedo_texture = texture
	moss.uv1_scale = Vector3(90, 90, 1)
	moss.roughness = 1.0
	size.material = moss
	_add(_root, ground)


func _pool() -> void:
	var disc := CylinderMesh.new()
	disc.top_radius = 2.4
	disc.bottom_radius = 2.4
	disc.height = 0.04
	var water := StandardMaterial3D.new()
	water.albedo_color = Color(0.03, 0.07, 0.08)
	water.roughness = 0.05
	water.metallic = 0.3
	disc.material = water
	var pool := MeshInstance3D.new()
	pool.name = "Pool"
	pool.mesh = disc
	pool.position = Vector3(-3.7, 0.0, -16.2)
	_add(_root, pool)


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
