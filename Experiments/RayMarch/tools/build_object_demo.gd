extends SceneTree
## Builds the demo of FractalObject in an ordinary scene: a copy of RuinsVista with a few of
## them before the gate, and nothing of the scene itself changed. It overwrites changes made
## to the scene in the editor.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/build_object_demo.gd

const CopyScene := preload("res://Tools/copy_scene.gd")
const Apply := preload("res://Experiments/RayMarch/tools/apply_raymarch.gd")
const SOURCE := "res://Scenes/Baseline/RuinsVista"
const OUT := "res://Scenes/Experiments/RayMarchObject/RuinsVista"
const PRESETS := "res://Experiments/RayMarch/presets"
const EXAMPLE := "res://Experiments/RayMarch/example"
const SKULL := "res://Prefabs/Prop/Skull/EA04_Prop_Skull_01a.tscn"

var _root: Node
var _objects: Node3D


func _init() -> void:
	var file := OUT.path_join("RuinsVista.tscn")
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(OUT))
	if CopyScene.copy_folder(SOURCE, OUT) != OK:
		quit(1)
		return
	_root = (ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate()
	_objects = Node3D.new()
	_objects.name = "Fractals"
	_add(_root, _objects)

	# The scene's ground has no collider of its own, for the box to land on.
	var floor_body := StaticBody3D.new()
	floor_body.name = "GroundBody"
	_add(_root.get_node("Ground"), floor_body)
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = WorldBoundaryShape3D.new()
	_add(floor_body, floor_shape)

	var floating := Node3D.new()
	floating.name = "Floating"
	floating.set_script(load(EXAMPLE + "/turn_and_float.gd"))
	floating.degrees_a_second = Vector3(25, 40, 0)
	floating.position = Vector3(-1.6, 3.0, 17)
	_add(_objects, floating)
	var torus := TorusMesh.new()
	torus.inner_radius = 0.6
	torus.outer_radius = 1.5
	_object(floating, "Fractal", torus, Color(0.4, 0.4, 0.4), "ember", 0.4, 0.15)

	var falling := RigidBody3D.new()
	falling.name = "PushMe"
	falling.set_script(load(EXAMPLE + "/push_when_touched.gd"))
	falling.mass = 20.0
	falling.position = Vector3(1.6, 3.0, 19.5)
	falling.rotation_degrees = Vector3(10, 25, 35)
	_add(_objects, falling)
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 1.2
	_object(falling, "Fractal", box, Color(0.65, 0.3, 0.22), "menger", 0.6, 0.3)

	var column := CylinderMesh.new()
	column.top_radius = 0.7
	column.bottom_radius = 0.7
	column.height = 4.0
	var near := _object(_objects, "CarvedWhenNear", column, Color(0.84, 0.74, 0.58), "kaleido", 0.45, 0.3, load(EXAMPLE + "/carve_when_near.gd"))
	near.position = Vector3(5.2, 2.0, 15)

	# Three of one preset, by their seeds, sunk into the ground.
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	for i in 3:
		var o := _object(_objects, "Overgrown%d" % (i + 1), ball, Color(0.6, 0.55, 0.45), "overgrown", 0.5, 0.3)
		o.pattern_seed = [0.1, 0.45, 0.8][i]
		o.position = Vector3(-5.8 + 1.5 * i, [0.4, 0.75, 0.3][i], 13.6 - 0.5 * i)
		o.scale = Vector3.ONE * [1.0, 1.3, 0.8][i]

	# A model: the script goes on the mesh inside it, which keeps its own material.
	var skull := (load(SKULL) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	skull.name = "Skull"
	skull.position = Vector3(-6.0, 0.0, 19.5)
	skull.rotation_degrees.y = 60.0
	skull.scale = Vector3.ONE * 3.0
	_add(_objects, skull)
	for mi: MeshInstance3D in skull.find_children("*", "MeshInstance3D", true, false):
		var field := RayMarchField.of(mi.mesh)
		mi.set_script(load("res://Experiments/RayMarch/fractal_object.gd"))
		mi.preset = load(PRESETS + "/mandelbox_coral.tres")
		mi.field = field
		mi.cell = 0.15
		mi.shell_depth = 0.04
		var up := mi.owner
		while up != null and up != _root:
			_root.set_editable_instance(up, true)
			up = up.owner

	_shot("Shot_E_Fractals", Vector3(2.4, 1.9, 24.5), Vector3(-0.9, 1.7, 16), 65)
	_shot("Shot_F_Skull", Vector3(-2.6, 1.7, 23.2), Vector3(-5.6, 1.0, 18), 60)
	_shot("Shot_G_Near", Vector3(3.2, 1.7, 18.4), Vector3(4.9, 1.9, 15), 65)

	var packed := PackedScene.new()
	var err := packed.pack(_root)
	_root.free()
	if err == OK:
		err = ResourceSaver.save(packed, file)
	if err == OK:
		Apply.drop_inner_references(file)
	print("build_object_demo: ", "wrote %s" % file if err == OK else "error %d" % err)
	quit(0 if err == OK else 1)


func _object(parent: Node, title: String, mesh: PrimitiveMesh, color: Color, preset: String, cell: float, shell: float, script: Script = null) -> FractalObject:
	var o: FractalObject = script.new() if script != null else FractalObject.new()
	o.name = title
	var own := StandardMaterial3D.new()
	own.albedo_color = color
	own.roughness = 0.9
	mesh.material = own
	o.mesh = mesh
	o.preset = load("%s/%s.tres" % [PRESETS, preset])
	o.cell = cell
	o.shell_depth = shell
	o.collider = true
	_add(parent, o)
	return o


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
