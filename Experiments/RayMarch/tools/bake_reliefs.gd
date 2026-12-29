extends SceneTree
## Draws the reliefs that a RayMarchLifePreset can have on its skin (life_relief.gdshaderinc), into reliefs/: pores, buds and cracks, each a
## picture that repeats. It holds the height from 0 to 1, the slope to both sides, and how open a place is.
##
##   godot --headless --path . -s res://Experiments/RayMarch/tools/bake_reliefs.gd [-- --preview <dir>]
##
## All of them are made of scattered points: how far a place is from the nearest and from the next.

const OUT := "res://Experiments/RayMarch/reliefs"
const SIZE := 256
## As life_relief.gdshaderinc has it.
const DEEP := 0.04


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var preview := args[args.find("--preview") + 1] if "--preview" in args else ""
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var failed := 0
	for title: String in ["pores", "buds", "cracks"]:
		var high := _soft(call("_" + title), 1)
		var least := Array(high).min() as float
		var most := Array(high).max() as float
		for i in high.size():
			high[i] = (high[i] - least) / (most - least)
		var round_it := _soft(high, 6)
		var beside := _soft(high, 2)
		var img := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBAH)
		for y in SIZE:
			for x in SIZE:
				var h := high[y * SIZE + x]
				var slope := Vector2(high[y * SIZE + (x + 1) % SIZE] - high[y * SIZE + posmod(x - 1, SIZE)],
						high[(y + 1) % SIZE * SIZE + x] - high[posmod(y - 1, SIZE) * SIZE + x]) * 0.5 * SIZE * DEEP
				# Darker the lower it lies among what is round it.
				var open := 1.0 - 1.6 * maxf(round_it[y * SIZE + x] - h, 0.0) - 0.8 * maxf(beside[y * SIZE + x] - h, 0.0)
				img.set_pixel(x, y, Color(h, slope.x, slope.y, clampf(open, 0.0, 1.0)))
		if preview != "":
			var seen := img.duplicate() as Image
			seen.convert(Image.FORMAT_L8)
			seen.save_png(preview.path_join(title + ".png"))
		img.generate_mipmaps()
		var err := ResourceSaver.save(ImageTexture.create_from_image(img), "%s/%s.res" % [OUT, title], ResourceSaver.FLAG_COMPRESS)
		print("bake_reliefs: %s, error %d" % [title, err])
		failed += int(err != OK)
	quit(mini(failed, 1))


## For each texel how far the nearest of count x count scattered points is, and the next, in cells, and a random number of the nearest.
func _cells(count: int, own_seed: int, uneven := 0.8) -> PackedVector3Array:
	var random := RandomNumberGenerator.new()
	random.seed = own_seed
	var points: Array[Vector3] = []
	for i in count * count:
		points.append(Vector3(0.5 + uneven * (random.randf() - 0.5), 0.5 + uneven * (random.randf() - 0.5), random.randf()))
	var got := PackedVector3Array()
	for y in SIZE:
		for x in SIZE:
			var place := Vector2(x, y) * count / SIZE
			var cell := Vector2i(place)
			var near := Vector3(99, 99, 0)
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var beside := cell + Vector2i(dx, dy)
					var point := points[posmod(beside.y, count) * count + posmod(beside.x, count)]
					var away := place.distance_to(Vector2(beside) + Vector2(point.x, point.y))
					if away < near.x:
						near = Vector3(away, near.x, point.z)
					elif away < near.y:
						near.y = away
			got.append(near)
	return got


## Its mean with the `wide` texels to each side, over the edges, twice.
func _soft(of: PackedFloat32Array, wide: int) -> PackedFloat32Array:
	for turn in 4:
		var got := PackedFloat32Array()
		got.resize(of.size())
		var step := Vector2i(1, 0) if turn % 2 == 0 else Vector2i(0, 1)
		for y in SIZE:
			for x in SIZE:
				var sum := 0.0
				for k in range(-wide, wide + 1):
					sum += of[posmod(y + k * step.y, SIZE) * SIZE + posmod(x + k * step.x, SIZE)]
				got[y * SIZE + x] = sum / (2 * wide + 1)
		of = got
	return of


func _pores() -> PackedFloat32Array:
	var large := _cells(9, 3)
	var small := _cells(25, 4)
	var got := PackedFloat32Array()
	for i in large.size():
		var wide := 0.18 + 0.2 * large[i].z
		var rim := exp(-pow((large[i].x - wide - 0.1) / 0.1, 2.0))
		got.append(0.3 * rim + 0.6 * smoothstep(0.5 * wide, wide, large[i].x) + 0.1 * sqrt(maxf(1.0 - small[i].x * small[i].x, 0.0)))
	return got


func _buds() -> PackedFloat32Array:
	var large := _cells(8, 11, 0.6)
	var small := _cells(32, 12, 0.6)
	var got := PackedFloat32Array()
	for i in large.size():
		var dome := sqrt(1.0 - pow(1.0 - clampf((large[i].y - large[i].x) / 0.75, 0.0, 1.0), 2.0))
		got.append(dome * (0.85 * (0.75 + 0.25 * large[i].z) + 0.15 * (1.0 - pow(minf(small[i].x, 1.0), 2.0))))
	return got


func _cracks() -> PackedFloat32Array:
	var large := _cells(6, 21)
	var small := _cells(19, 22)
	var got := PackedFloat32Array()
	for i in large.size():
		got.append(smoothstep(0.02, 0.22, large[i].y - large[i].x) * (0.7 + 0.12 * large[i].z + 0.18 * smoothstep(0.0, 0.25, small[i].y - small[i].x)))
	return got
