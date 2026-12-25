extends SceneTree
## Makes the scenes of the ray marched CSG prefabs (RayMarchPrefab).
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/gen_prefabs.gd -- [--only a,b] [--define]
##
## For each prefabs/<name>/<name>.tres it writes, beside it, the shader, the hull's mesh and
## collider, and <name>.tscn: a StaticBody3D to put in a map. Run it again after changing the
## .tres or a preset. --define writes the .tres of tools/prefab_library.gd's prefabs first,
## over any changes made to them in the editor.

const Library := preload("res://Experiments/RayMarch/tools/prefab_library.gd")
const OUT := "res://Experiments/RayMarch/prefabs"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--only")
	var only := args[at + 1].split(",", false) if at >= 0 else PackedStringArray()
	var errors := 0
	if args.has("--define"):
		var library := Library.all()
		for title: String in library:
			if only.is_empty() or title in only:
				DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.path_join(title)))
				errors += int(ResourceSaver.save(library[title], "%s/%s/%s.tres" % [OUT, title, title]) != OK)
	for title in DirAccess.get_directories_at(OUT):
		if only.is_empty() or title in only:
			errors += int(not await _make(title))
	quit(1 if errors > 0 else 0)


func _make(title: String) -> bool:
	var base := "%s/%s/%s" % [OUT, title, title]
	var prefab := ResourceLoader.load(base + ".tres", "", ResourceLoader.CACHE_MODE_REPLACE) as RayMarchPrefab
	if prefab == null or prefab.groups.is_empty() or prefab.groups.size() > RayMarchPrefab.MAX_GROUPS:
		printerr("gen_prefabs: %s.tres is not a RayMarchPrefab of 1 to %d groups" % [base, RayMarchPrefab.MAX_GROUPS])
		return false
	var file := FileAccess.open(base + ".gdshader", FileAccess.WRITE)
	file.store_string(RayMarchPrefabBaker.shader_code(prefab, title))
	file.close()

	var baked := await RayMarchPrefabBaker.bake(prefab, self)
	var hull := baked[0] as ArrayMesh
	if hull == null or hull.get_surface_count() == 0:
		printerr("gen_prefabs: %s has no hull" % title)
		return false
	var off := RayMarchPrefabBaker.measure_hull(prefab, hull)
	var ok := off.y <= RayMarchPrefabBaker.OUTSIDE
	if not ok:
		printerr("gen_prefabs: %s reaches %.3f m out of its hull, and will look cut off" % [title, off.y])
	var err := ResourceSaver.save(hull, base + "_hull.res", ResourceSaver.FLAG_COMPRESS)
	err = maxi(err, ResourceSaver.save(baked[1], base + "_collider.res", ResourceSaver.FLAG_COMPRESS))

	var body := StaticBody3D.new()
	body.name = title.to_pascal_case()
	var mi := MeshInstance3D.new()
	mi.name = "Hull"
	mi.mesh = load(base + "_hull.res")
	var mat := ShaderMaterial.new()
	mat.shader = load(base + ".gdshader")
	# A little more than was measured, which was only at some points.
	RayMarchPrefabBaker.set_params(mat, prefab, off.x * 1.1 + 0.001)
	mi.material_override = mat
	_add(body, mi)
	_add(body, _collision("Collision", load(base + "_collider.res"), Transform3D.IDENTITY))
	for s in prefab.collider_only:
		for place in s.places():
			_add(body, _collision("Ramp", s.mesh.create_convex_shape(), place))
	var packed := PackedScene.new()
	packed.pack(body)
	body.free()
	err = maxi(err, ResourceSaver.save(packed, base + ".tscn"))
	print("gen_prefabs: %-7s %d groups, hull of %d triangles, up to %.3f m outside the solids, which reach %.3f m out of it" % [
			title, prefab.groups.size(), hull.get_faces().size() / 3, off.x, off.y])
	return ok and err == OK


func _collision(title: String, shape: Shape3D, at: Transform3D) -> CollisionShape3D:
	var c := CollisionShape3D.new()
	c.name = title
	c.shape = shape
	c.transform = at
	return c


func _add(body: Node, node: Node) -> void:
	body.add_child(node, true)
	node.owner = body
