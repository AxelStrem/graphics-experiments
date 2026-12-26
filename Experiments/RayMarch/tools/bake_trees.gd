extends SceneTree
## Bakes the distance field of the marched trees' presets, fields/<preset>.res, and sets it in
## them. The march crosses open space on it, instead of asking the folds. Run it again after a
## change to a tree's shape: its branches, leaves or box. Colours and wind do not matter. Run
## windowed:
##
##   godot --path . -s res://Experiments/RayMarch/tools/bake_trees.gd -- [--only tree_broad,tree_fir] [--trees 3] [--texel 0.09]

const PRESETS := "res://Experiments/RayMarch/presets"
const FIELDS := "res://Experiments/RayMarch/fields"
const SHADER := "res://Experiments/RayMarch/tools/bake_tree_%s.gdshader"

var _only: PackedStringArray = []
var _trees := 3
var _texel := 0.09


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		match args[i]:
			"--only":
				_only = args[i + 1].split(",", false)
			"--trees":
				_trees = int(args[i + 1])
			"--texel":
				_texel = float(args[i + 1])
	await process_frame
	var failed := 0
	for f in DirAccess.get_files_at(PRESETS):
		var preset := load(PRESETS.path_join(f)) as RayMarchTreePreset
		if preset != null and (_only.is_empty() or f.get_basename() in _only):
			failed += int(await _bake(preset, f.get_basename()) != OK)
	quit(1 if failed else 0)


func _bake(preset: RayMarchTreePreset, title: String) -> Error:
	# The box is an even number of texels in width, for the trunk to be in the middle.
	var grid := Vector3i((preset.hull_size / _texel).ceil())
	var columns := ceili(sqrt(grid.y))
	var size := Vector2i(columns * grid.x, ceili(float(grid.y) / columns) * grid.z)
	var slices: Array[Image] = []
	for which in _trees:
		var first := await _draw(preset, size, {"tree_number": which, "grid": Vector3(grid), "columns": float(columns)})
		var second := await _draw(preset, size, {"tree_number": which, "grid": Vector3(grid), "columns": float(columns),
				"second_pass": true, "first_pass": ImageTexture.create_from_image(first)})
		second.convert(Image.FORMAT_R8)
		# One slice of the texture is one z: gather its rows from the slices of one height.
		for z in grid.z:
			var slice: Image
			if which == 0:
				slice = Image.create_empty(grid.x, grid.y * _trees, false, Image.FORMAT_R8)
				slices.append(slice)
			else:
				slice = slices[z]
			for y in grid.y:
				slice.blit_rect(second, Rect2i((y % columns) * grid.x, (y / columns) * grid.z + z, grid.x, 1), Vector2i(0, which * grid.y + y))
	var field := ImageTexture3D.new()
	field.create(Image.FORMAT_R8, grid.x, grid.y * _trees, grid.z, false, slices)
	var path := "%s/%s.res" % [FIELDS, title]
	var err := ResourceSaver.save(field, path, ResourceSaver.FLAG_COMPRESS)
	if err == OK:
		field.take_over_path(path)
		preset.field = field
		preset.field_trees = _trees
		preset.field_texel = _texel
		err = ResourceSaver.save(preset)
	print("bake_trees: %s: %d trees of %v, %d KB, %s" % [title, _trees, grid, FileAccess.get_file_as_bytes(path).size() / 1024, error_string(err)])
	return err


func _draw(preset: RayMarchTreePreset, size: Vector2i, parameters: Dictionary) -> Image:
	var vp := SubViewport.new()
	vp.size = size
	# Numbers as they are, not colours of 256 steps.
	vp.use_hdr_2d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER % (RayMarchTreePreset.Kind.keys()[preset.kind] as String).to_lower())
	for key in RayMarchTreePreset.SAME:
		mat.set_shader_parameter(key, preset.get(key))
	mat.set_shader_parameter("crown_balls", preset.balls())
	mat.set_shader_parameter("texel", _texel)
	for key: String in parameters:
		mat.set_shader_parameter(key, parameters[key])
	var rect := ColorRect.new()
	rect.size = size
	rect.material = mat
	vp.add_child(rect)
	root.add_child(vp)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.free()
	return img
