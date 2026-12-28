extends SceneTree
## Follows strange attractors, and bakes the path of each into a RayMarchField, for presets of
## the PATH family: the way to the path, and the place along it. Run windowed, as
## --headless has no GPU:
##
##   godot --path . -s res://Experiments/RayMarch/tools/bake_paths.gd -- [--only lorenz,aizawa] [--texels <n>]
##
## An attractor has no distance formula: it is where a point ends up that moves by a rule for
## its speed. So the point is followed for a while here, and its path becomes a tube. The
## files are fields/path_<name>.tres and the two textures it names. The path is scaled into
## [-1, 1], with y up.
##
## An attractor's strands come as near to each other as you like, and a grid cannot tell those
## nearer than about two texels apart. So neighbouring strands are pushed apart, to `apart` at
## least: the path stays whole, and is off its true way by about that much where it is crowded.
##
## A path can be several lines, each from a start of its own, with a number and so a colour of
## its own. A line can be broken into pieces, and be thin where the point ran fast.

## `rule` is the one in _speed() that the path follows. Each line has a start, and `steps` steps
## of `time`, the first `skip` of them left out. The rest may be left out too:
## - turns: how many times the angle goes round along each line;
## - texels: along the longest side; apart: how far apart the strands are pushed, that side
##   being 2: twice the radius and a little over two texels;
## - radius: the tube's where it is thickest, in the same units, which is the preset's
##   path_radius. `room` is that of a channel round it, if a set is to have one;
## - thin: how thick the tube is where the point runs fastest, as a part of the thickest;
## - lines: how thick each line is beside the first;
## - piece, gap: how long the pieces and the gaps between them are, from and to; taper: over what
##   length a piece gets thinner towards its ends; seed: for both.
const PATHS := {
	"lorenz": {"rule": "lorenz", "starts": [Vector3(1, 1, 20)], "time": 0.004, "steps": 4600, "skip": 1000, "turns": 7},
	"aizawa": {"rule": "aizawa", "starts": [Vector3(0.1, 0, 0)], "time": 0.01, "steps": 5200, "skip": 500, "turns": 10},
	"thomas": {"rule": "thomas", "starts": [Vector3(1.1, 1.1, -0.01)], "time": 0.04, "steps": 7000, "skip": 1000, "turns": 10},
	"halvorsen": {"rule": "halvorsen", "starts": [Vector3(-1.48, -1.51, 2.04)], "time": 0.004, "steps": 5000, "skip": 1000, "turns": 10},
	"lorenz_lines": {"rule": "lorenz", "starts": [Vector3(1, 1, 20), Vector3(-6, -9, 22), Vector3(12, 14, 30)], "time": 0.004, "steps": 3000, "skip": 800,
			"turns": 5, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.3, "lines": [1.0, 0.75, 0.6], "piece": Vector2(0.8, 3.5), "gap": Vector2(0.1, 0.5), "taper": 0.3, "seed": 3},
	"aizawa_lines": {"rule": "aizawa", "starts": [Vector3(0.1, 0, 0), Vector3(-0.6, 0.4, 0.3), Vector3(0.3, -0.9, 0.2)], "time": 0.01, "steps": 3700, "skip": 700,
			"turns": 6, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.35, "lines": [1.0, 0.7, 0.5], "piece": Vector2(0.5, 3.0), "gap": Vector2(0.1, 0.6), "taper": 0.25, "seed": 5},
	"thomas_lines": {"rule": "thomas", "starts": [Vector3(1.1, 1.1, -0.01), Vector3(-1.0, 0.4, 2.0), Vector3(2.4, -0.8, 0.3)], "time": 0.04, "steps": 4200, "skip": 900,
			"turns": 6, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.35, "lines": [1.0, 0.7, 0.5], "piece": Vector2(0.6, 4.0), "gap": Vector2(0.1, 0.5), "taper": 0.3, "seed": 2},
	"halvorsen_lines": {"rule": "halvorsen", "starts": [Vector3(-1.48, -1.51, 2.04), Vector3(2.0, -1.5, -1.4), Vector3(-5.0, 0.5, 0.0)], "time": 0.004, "steps": 3300, "skip": 700,
			"turns": 6, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.3, "lines": [1.0, 0.7, 0.5], "piece": Vector2(0.8, 4.0), "gap": Vector2(0.1, 0.6), "taper": 0.3, "seed": 4},
	"dadras_lines": {"rule": "dadras", "starts": [Vector3(1, 1, 1), Vector3(-3, 2, 1)], "time": 0.005, "steps": 5600, "skip": 800,
			"turns": 8, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.3, "lines": [1.0, 0.65], "piece": Vector2(0.8, 4.0), "gap": Vector2(0.1, 0.5), "taper": 0.3, "seed": 1},
	"chen_lines": {"rule": "chen", "starts": [Vector3(-3, 2, 20), Vector3(5, 6, 25)], "time": 0.002, "steps": 5600, "skip": 1000,
			"turns": 8, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.3, "lines": [1.0, 0.65], "piece": Vector2(0.8, 4.0), "gap": Vector2(0.1, 0.5), "taper": 0.3, "seed": 1},
	"wings_lines": {"rule": "wings", "starts": [Vector3(1.3, -0.18, 0.01), Vector3(-1.3, 0.3, 0.1)], "time": 0.05, "steps": 9000, "skip": 1000,
			"turns": 8, "texels": 144, "apart": 0.085, "radius": 0.02, "thin": 0.3, "lines": [1.0, 0.65], "piece": Vector2(0.8, 4.0), "gap": Vector2(0.1, 0.5), "taper": 0.3, "seed": 1},
	# Few strands and thick, to be carved.
	"lorenz_thick": {"rule": "lorenz", "starts": [Vector3(1, 1, 20)], "time": 0.004, "steps": 2300, "skip": 900,
			"turns": 4, "apart": 0.24, "radius": 0.085, "thin": 0.55},
	"thomas_thick": {"rule": "thomas", "starts": [Vector3(1.1, 1.1, -0.01)], "time": 0.04, "steps": 3000, "skip": 1000,
			"turns": 4, "apart": 0.24, "radius": 0.085, "thin": 0.55},
	# Few strands and wide apart, for a set that they run through, or round.
	"aizawa_wide": {"rule": "aizawa", "starts": [Vector3(0.1, 0, 0)], "time": 0.01, "steps": 2600, "skip": 500,
			"turns": 5, "apart": 0.16, "radius": 0.03, "room": 0.07, "thin": 0.5},
	"halvorsen_wide": {"rule": "halvorsen", "starts": [Vector3(-1.48, -1.51, 2.04)], "time": 0.004, "steps": 2600, "skip": 1000,
			"turns": 5, "apart": 0.16, "radius": 0.03, "room": 0.11, "thin": 0.5},
}
## What a path has that does not say.
const PLAIN := {"turns": 8, "texels": 112, "apart": 0.1, "radius": 0.02, "room": 0.0, "thin": 1.0, "lines": [], "piece": Vector2.ZERO, "gap": Vector2.ZERO, "taper": 0.0, "seed": 0}
## Texels of room round the path, for the tube.
const MARGIN := 5
const ROUNDS := 150
## The way to the path is kept this many texels far, or two farther than the tube is thick, and
## the distance beyond in whole quarters of a texel, rounded down: neither shows, and the files
## are a fraction as large.
const NEAR := 3.0
## The pieces of path times texels in one go, so that the GPU is not held up for long.
const WORK := 200000000

## How many of the last path's points, in percent, are so near to another strand that there are
## less than two texels between the tubes, for want of room. Between those the field is wrong
## about the way, and specks are seen: then a shorter path, fewer lines or a thinner tube.
static var _crowded := 0.0

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID


func _initialize() -> void:
	var only: PackedStringArray = PATHS.keys()
	var texels := 0
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--only":
				only = args[i + 1].split(",", false); i += 1
			"--texels":
				texels = int(args[i + 1]); i += 1
			_:
				printerr("usage: godot --path . -s res://Experiments/RayMarch/tools/bake_paths.gd -- [--only <name>,<name>] [--texels <n>]")
				quit(2)
				return
		i += 1
	_rd = RenderingServer.create_local_rendering_device()
	if _rd == null:
		printerr("bake_paths: no GPU: run without --headless")
		quit(1)
		return
	_shader = _rd.shader_create_from_spirv((load("res://Experiments/RayMarch/tools/bake_path.glsl") as RDShaderFile).get_spirv())
	_pipeline = _rd.compute_pipeline_create(_shader)
	var failed := false
	for title in only:
		if not PATHS.has(title):
			printerr("bake_paths: no path %s, only %s" % [title, ", ".join(PATHS.keys())])
			failed = true
		elif _bake(title, texels) != OK:
			failed = true
	_rd.free_rid(_pipeline)
	_rd.free_rid(_shader)
	_rd.free()
	quit(1 if failed else 0)


static func _speed(title: String, p: Vector3) -> Vector3:
	var x := p.x
	var y := p.y
	var z := p.z
	match title:
		"lorenz":
			return Vector3(10.0 * (y - x), x * (28.0 - z) - y, x * y - 8.0 / 3.0 * z)
		"aizawa":
			return Vector3((z - 0.7) * x - 3.5 * y, 3.5 * x + (z - 0.7) * y,
					0.6 + 0.95 * z - z * z * z / 3.0 - (x * x + y * y) * (1.0 + 0.25 * z) + 0.1 * z * x * x * x)
		"thomas":
			return Vector3(sin(y), sin(z), sin(x)) - 0.18 * p
		"dadras":
			return Vector3(y - 3.0 * x + 2.7 * y * z, 1.7 * y - x * z + z, 2.0 * x * y - 9.0 * z)
		"chen":
			return Vector3(40.0 * (y - x), -12.0 * x - x * z + 28.0 * y, x * y - 3.0 * z)
		"wings":
			return Vector3(0.2 * x + y * z, 0.01 * x - 0.4 * y - x * z, -z - x * y)
	return Vector3(-1.4 * x - 4.0 * y - 4.0 * z - y * y, -1.4 * y - 4.0 * z - 4.0 * x - z * z, -1.4 * z - 4.0 * x - 4.0 * y - x * x)


## The path's corners, scaled into [-1, 1] and y up, with the angle at each; and for each its
## thickness, below 0 where there is no piece from it to the next, and the number of its line,
## from 0 to 1.
static func _follow(path_of: Dictionary) -> Array:
	var points: Array[PackedVector3Array] = []
	# How fast the point runs, there.
	var speeds: Array[PackedFloat32Array] = []
	var h: float = path_of.time
	var box := AABB()
	for start: Vector3 in path_of.starts:
		var p := start
		var line := PackedVector3Array()
		var fast := PackedFloat32Array()
		for i: int in path_of.steps:
			var a := _speed(path_of.rule, p)
			var b := _speed(path_of.rule, p + a * h * 0.5)
			var c := _speed(path_of.rule, p + b * h * 0.5)
			var d := _speed(path_of.rule, p + c * h)
			p += (a + 2.0 * b + 2.0 * c + d) * h / 6.0
			if i >= path_of.skip:
				line.append(Vector3(p.x, p.z, -p.y))
				fast.append(a.length())
		if points.is_empty():
			box = AABB(line[0], Vector3.ZERO)
		for p_now in line:
			box = box.expand(p_now)
		points.append(line)
		speeds.append(fast)
	var scale := 2.0 / box.get_longest_axis_size()
	# Even steps, short against `apart`.
	var apart: float = path_of.apart
	var step := apart * 0.4
	var even := PackedVector3Array()
	var fast := PackedFloat32Array()
	# Where each line begins, and after the last where that ends.
	var first := PackedInt32Array([0])
	for n in points.size():
		var line := points[n]
		var to_go := 0.0
		for i in range(1, line.size()):
			var from := (line[i - 1] - box.get_center()) * scale
			var to := (line[i] - box.get_center()) * scale
			var piece := from.distance_to(to)
			while to_go <= piece:
				even.append(from.lerp(to, to_go / piece))
				fast.append(lerpf(speeds[n][i - 1], speeds[n][i], to_go / piece))
				to_go += step
			to_go -= piece
		first.append(even.size())
	even = _push_apart(even, first, step, apart, 2.0 * (path_of.radius + 2.0 / (path_of.texels - 2 * MARGIN)))
	var sorted := fast.duplicate()
	sorted.sort()
	# A tenth of the way is slower than this, and as thick as it gets; a tenth is faster than that.
	var slow := sorted[sorted.size() / 10]
	var quick := maxf(sorted[sorted.size() * 9 / 10], slow * 1.001)
	var random := RandomNumberGenerator.new()
	random.seed = path_of.seed
	var path := PackedVector4Array()
	var looks := PackedVector2Array()
	for n in points.size():
		var from := first[n]
		var last := first[n + 1] - 1
		var of_line: float = path_of.lines[n] if path_of.lines else 1.0
		# The piece that is being gone along, by the way from the line's start.
		var piece_from := 0.0
		var piece_to := _draw(random, path_of.piece) * random.randf() if path_of.piece else INF
		var whole := (last - from) * step
		for i in range(from, last):
			var thick := of_line * lerpf(1.0, path_of.thin, clampf(log(fast[i] / slow) / log(quick / slow), 0.0, 1.0))
			for k in 4:
				var q := even[i].cubic_interpolate(even[i + 1], even[maxi(i - 1, from)], even[mini(i + 2, last)], k * 0.25)
				var way := (i - from + k * 0.25) * step
				while way > piece_to:
					piece_from = piece_to + _draw(random, path_of.gap)
					piece_to = piece_from + _draw(random, path_of.piece)
				var here := thick
				if path_of.taper > 0.0:
					here *= clampf(sqrt(maxf(minf(way - piece_from, minf(piece_to, whole) - way), 0.0) / path_of.taper), 0.25, 1.0)
				path.append(Vector4(q.x, q.y, q.z, (i - from + k * 0.25) / (last - from) * TAU * path_of.turns))
				var ends := i == last - 1 and k == 3
				looks.append(Vector2(-here if ends and n < points.size() - 1 or way < piece_from or way + 0.25 * step > piece_to else here,
						n / maxf(points.size() - 1, 1.0)))
	return [path, looks]


static func _draw(random: RandomNumberGenerator, between: Vector2) -> float:
	return random.randf_range(between.x, between.y)


## Moves the strands of lines, given in even steps one line after the other, away from others
## nearer than `apart`.
static func _push_apart(points: PackedVector3Array, first: PackedInt32Array, step: float, apart: float, clear: float) -> PackedVector3Array:
	# Nearer along the path than this, two points are of one strand.
	var own := ceili(2.5 * apart / step)
	var line := PackedInt32Array()
	line.resize(points.size())
	for n in first.size() - 1:
		for i in range(first[n], first[n + 1]):
			line[i] = n
	for round_now in ROUNDS:
		var cells := {}
		for i in points.size():
			var c := Vector3i((points[i] / apart).floor())
			if not cells.has(c):
				cells[c] = PackedInt32Array()
			cells[c].append(i)
		var moved := points.duplicate()
		var near_ones := 0
		for i in points.size():
			var nearest := apart
			var p := points[i]
			var c := Vector3i((p / apart).floor())
			var push := Vector3.ZERO
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					for z in [-1, 0, 1]:
						for j: int in cells.get(c + Vector3i(x, y, z), PackedInt32Array()):
							var off := p - points[j]
							var far := off.length()
							if far < apart and (absi(i - j) > own or line[i] != line[j]):
								nearest = minf(nearest, far)
								# Two strands that cross in one point have no way apart: any will do.
								push += (off / far if far > 1e-5 else Vector3.UP * signf(i - j)) * (apart - far)
			near_ones += int(nearest < clear)
			moved[i] = p + push.limit_length(apart * 0.3) * 0.4
		if round_now == ROUNDS - 1:
			_crowded = 100.0 * near_ones / points.size()
		# Smooth, or the push would leave kinks.
		for i in points.size():
			points[i] = moved[i] if i == first[line[i]] or i == first[line[i] + 1] - 1 else moved[i] * 0.6 + (moved[i - 1] + moved[i + 1]) * 0.2
	return points


func _bake(title: String, texels: int) -> Error:
	var start := Time.get_ticks_msec()
	var path_of: Dictionary = PATHS[title].merged(PLAIN)
	if texels == 0:
		texels = path_of.texels
	var followed := _follow(path_of)
	var path: PackedVector4Array = followed[0]
	var thick := maxf(path_of.radius, path_of.room)
	var solid := AABB(Vector3(path[0].x, path[0].y, path[0].z), Vector3.ZERO)
	for q in path:
		solid = solid.expand(Vector3(q.x, q.y, q.z))
	var texel := 2.0 / (texels - 2 * MARGIN)
	var near := maxf(NEAR, thick / texel + 2.0)
	var size := Vector3i((solid.size / texel).ceil()) + Vector3i.ONE * 2 * maxi(MARGIN, ceili(near))
	var box := AABB(solid.get_center() - Vector3(size) * texel * 0.5, Vector3(size) * texel)
	var got := _run(path, followed[1], path_of.radius, box.position + Vector3.ONE * texel * 0.5, texel, size)

	var count := size.x * size.y * size.z
	var ways := got.slice(0, count * 4)
	var places := PackedByteArray()
	places.resize(count * 4)
	for k in count:
		if ways[k * 4 + 3] > near * texel:
			ways[k * 4] = 0.0
			ways[k * 4 + 1] = 0.0
			ways[k * 4 + 2] = 0.0
			ways[k * 4 + 3] = floorf(ways[k * 4 + 3] / texel * 4.0) * 0.25 * texel
		var at := count * 4 + k * 4
		var angle := got[at]
		places[k * 4] = roundi((cos(angle) * 0.5 + 0.5) * 255.0)
		places[k * 4 + 1] = roundi((sin(angle) * 0.5 + 0.5) * 255.0)
		places[k * 4 + 2] = roundi(got[at + 1] * 255.0)
		places[k * 4 + 3] = roundi(got[at + 2] * 255.0)
	var field := RayMarchField.new()
	field.box = box
	field.texel = texel
	field.solid_box = solid
	field.inside = 0.0
	field.thickest = maxf(thick, 1.1 * texel)
	var base := "%s/path_%s" % [RayMarchField.DIR, title]
	field.distance = _texture(ways.to_byte_array(), Image.FORMAT_RGBAF, 16, size, base + "_distance.res")
	field.color = _texture(places, Image.FORMAT_RGBA8, 4, size, base + "_color.res")
	var err := ResourceSaver.save(field, base + ".tres")
	if err != OK:
		printerr("bake_paths: cannot save %s.tres (error %d)" % [base, err])
		return err
	var bytes := FileAccess.get_file_as_bytes(base + "_distance.res").size() + FileAccess.get_file_as_bytes(base + "_color.res").size()
	print("bake_paths: %-10s %d pieces, %dx%dx%d texels of %.4f, %d kB, %.1f%% crowded, %.1f s" % [title, path.size() - 1, size.x, size.y, size.z,
			texel, bytes / 1024, _crowded, (Time.get_ticks_msec() - start) / 1000.0])
	return OK


## The way and the distance for each texel, 4 numbers, and after all of those 4 more for each:
## the angle, the line's number, the thickness and nothing.
func _run(path: PackedVector4Array, looks: PackedVector2Array, radius: float, origin: Vector3, texel: float, size: Vector3i) -> PackedFloat32Array:
	var count := size.x * size.y * size.z
	var bytes := path.to_byte_array()
	var buffers: Array[RID] = [_rd.storage_buffer_create(bytes.size(), bytes), _rd.storage_buffer_create(count * 16), _rd.storage_buffer_create(count * 16),
			_rd.storage_buffer_create(looks.size() * 8, looks.to_byte_array())]
	var uniforms: Array[RDUniform] = []
	for i in buffers.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = i
		u.add_id(buffers[i])
		uniforms.append(u)
	var set_rid := _rd.uniform_set_create(uniforms, _shader, 0)
	var batch := clampi(WORK / path.size() / 64, 1, 60000) * 64
	for first in range(0, count, batch):
		var push := PackedFloat32Array([origin.x, origin.y, origin.z, texel]).to_byte_array()
		push.append_array(PackedInt32Array([size.x, size.y, size.z, 0, first, mini(batch, count - first), path.size()]).to_byte_array())
		push.append_array(PackedFloat32Array([radius]).to_byte_array())
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, set_rid, 0)
		_rd.compute_list_set_push_constant(list, push, push.size())
		_rd.compute_list_dispatch(list, ceili(mini(batch, count - first) / 64.0), 1, 1)
		_rd.compute_list_end()
		_rd.submit()
		_rd.sync()
	var got := _rd.buffer_get_data(buffers[1]).to_float32_array()
	got.append_array(_rd.buffer_get_data(buffers[2]).to_float32_array())
	_rd.free_rid(set_rid)
	for b in buffers:
		_rd.free_rid(b)
	return got


func _texture(bytes: PackedByteArray, format: Image.Format, texel_bytes: int, size: Vector3i, path: String) -> Texture3D:
	var slice := size.x * size.y * texel_bytes
	var images: Array[Image] = []
	for z in size.z:
		var image := Image.create_from_data(size.x, size.y, false, format, bytes.slice(z * slice, (z + 1) * slice))
		if format == Image.FORMAT_RGBAF:
			image.convert(Image.FORMAT_RGBAH)
		images.append(image)
	var texture := ImageTexture3D.new()
	texture.create(images[0].get_format(), size.x, size.y, size.z, false, images)
	var err := ResourceSaver.save(texture, path, ResourceSaver.FLAG_COMPRESS)
	if err != OK:
		printerr("bake_paths: cannot save %s (error %d)" % [path, err])
	texture.take_over_path(path)
	return texture
