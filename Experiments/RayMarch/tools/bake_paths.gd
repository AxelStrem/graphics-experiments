extends SceneTree
## Follows strange attractors, and bakes the path of each into a RayMarchField, for presets of
## the PATH family: the way to the path, and the place along it. Run windowed, as
## --headless has no GPU:
##
##   godot --path . -s res://Experiments/RayMarch/tools/bake_paths.gd -- [--only lorenz,aizawa] [--texels 112]
##
## An attractor has no distance formula: it is where a point ends up that moves by a rule for
## its speed. So the point is followed for a while here, and its path becomes a tube. The
## files are fields/path_<name>.tres and the two textures it names. The path is scaled into
## [-1, 1], with y up.
##
## An attractor's strands come as near to each other as you like, and a grid cannot tell those
## nearer than about two texels apart. So neighbouring strands are pushed apart, to APART at
## least: the path stays whole, and is off its true way by about that much where it is crowded.

## [the start, the time step, how many steps, how many of them to leave out at the start, and
## how many times the angle goes round along the path]. The rules are in _speed().
const PATHS := {
	"lorenz": [Vector3(1, 1, 20), 0.004, 4600, 1000, 7],
	"aizawa": [Vector3(0.1, 0, 0), 0.01, 5200, 500, 10],
	"thomas": [Vector3(1.1, 1.1, -0.01), 0.04, 7000, 1000, 10],
	"halvorsen": [Vector3(-1.48, -1.51, 2.04), 0.004, 5000, 1000, 10],
}
## Texels of room round the path, for the tube.
const MARGIN := 5
## How far apart the strands are pushed, the longest side of the path being 2.
const APART := 0.1
const ROUNDS := 150
## The way to the path is kept this many texels far, and the distance beyond in whole quarters
## of a texel, rounded down: neither shows, and the files are a fraction as large.
const NEAR := 3.0
## The pieces of path times texels in one go, so that the GPU is not held up for long.
const WORK := 200000000

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID


func _initialize() -> void:
	var only: PackedStringArray = PATHS.keys()
	var texels := 112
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
	return Vector3(-1.4 * x - 4.0 * y - 4.0 * z - y * y, -1.4 * y - 4.0 * z - 4.0 * x - z * z, -1.4 * z - 4.0 * x - 4.0 * y - x * x)


## The path, scaled into [-1, 1] and y up, with the angle at each point.
static func _follow(title: String) -> PackedVector4Array:
	var rule: Array = PATHS[title]
	var p: Vector3 = rule[0]
	var h: float = rule[1]
	var points := PackedVector3Array()
	for i in rule[2]:
		var a := _speed(title, p)
		var b := _speed(title, p + a * h * 0.5)
		var c := _speed(title, p + b * h * 0.5)
		var d := _speed(title, p + c * h)
		p += (a + 2.0 * b + 2.0 * c + d) * h / 6.0
		if i >= rule[3]:
			points.append(Vector3(p.x, p.z, -p.y))
	var box := AABB(points[0], Vector3.ZERO)
	for p_now in points:
		box = box.expand(p_now)
	var scale := 2.0 / box.get_longest_axis_size()
	# Even steps, short against APART.
	var step := APART * 0.4
	var even := PackedVector3Array()
	var to_go := 0.0
	for i in range(1, points.size()):
		var from := (points[i - 1] - box.get_center()) * scale
		var to := (points[i] - box.get_center()) * scale
		var piece := from.distance_to(to)
		while to_go <= piece:
			even.append(from.lerp(to, to_go / piece))
			to_go += step
		to_go -= piece
	even = _push_apart(even, step)
	var path := PackedVector4Array()
	for i in even.size() - 1:
		for k in 4:
			var q := even[i].cubic_interpolate(even[i + 1], even[maxi(i - 1, 0)], even[mini(i + 2, even.size() - 1)], k * 0.25)
			path.append(Vector4(q.x, q.y, q.z, (i + k * 0.25) / (even.size() - 1) * TAU * rule[4]))
	return path


## Moves strands of a path, given in even steps, away from others nearer than APART.
static func _push_apart(points: PackedVector3Array, step: float) -> PackedVector3Array:
	# Nearer along the path than this, two points are of one strand.
	var own := ceili(2.5 * APART / step)
	for round_now in ROUNDS:
		var cells := {}
		for i in points.size():
			var c := Vector3i((points[i] / APART).floor())
			if not cells.has(c):
				cells[c] = PackedInt32Array()
			cells[c].append(i)
		var moved := points.duplicate()
		for i in points.size():
			var p := points[i]
			var c := Vector3i((p / APART).floor())
			var push := Vector3.ZERO
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					for z in [-1, 0, 1]:
						for j: int in cells.get(c + Vector3i(x, y, z), PackedInt32Array()):
							var off := p - points[j]
							var far := off.length()
							if absi(i - j) > own and far < APART:
								# Two strands that cross in one point have no way apart: any will do.
								push += (off / far if far > 1e-5 else Vector3.UP * signf(i - j)) * (APART - far)
			moved[i] = p + push.limit_length(APART * 0.3) * 0.4
		# Smooth, or the push would leave kinks.
		for i in points.size():
			points[i] = moved[i] if i in [0, points.size() - 1] else moved[i] * 0.6 + (moved[i - 1] + moved[i + 1]) * 0.2
	return points


func _bake(title: String, texels: int) -> Error:
	var start := Time.get_ticks_msec()
	var path := _follow(title)
	var solid := AABB(Vector3(path[0].x, path[0].y, path[0].z), Vector3.ZERO)
	for q in path:
		solid = solid.expand(Vector3(q.x, q.y, q.z))
	var texel := 2.0 / (texels - 2 * MARGIN)
	var size := Vector3i((solid.size / texel).ceil()) + Vector3i.ONE * 2 * MARGIN
	var box := AABB(solid.get_center() - Vector3(size) * texel * 0.5, Vector3(size) * texel)
	var got := _run(path, box.position + Vector3.ONE * texel * 0.5, texel, size)

	var count := size.x * size.y * size.z
	var ways := got.slice(0, count * 4)
	var places := PackedByteArray()
	places.resize(count * 2)
	for k in count:
		if ways[k * 4 + 3] > NEAR * texel:
			ways[k * 4] = 0.0
			ways[k * 4 + 1] = 0.0
			ways[k * 4 + 2] = 0.0
			ways[k * 4 + 3] = floorf(ways[k * 4 + 3] / texel * 4.0) * 0.25 * texel
		var angle := got[count * 4 + k]
		places[k * 2] = roundi((cos(angle) * 0.5 + 0.5) * 255.0)
		places[k * 2 + 1] = roundi((sin(angle) * 0.5 + 0.5) * 255.0)
	var field := RayMarchField.new()
	field.box = box
	field.texel = texel
	field.solid_box = solid
	field.inside = 0.0
	var base := "%s/path_%s" % [RayMarchField.DIR, title]
	field.distance = _texture(ways.to_byte_array(), Image.FORMAT_RGBAF, 16, size, base + "_distance.res")
	field.color = _texture(places, Image.FORMAT_RG8, 2, size, base + "_color.res")
	var err := ResourceSaver.save(field, base + ".tres")
	if err != OK:
		printerr("bake_paths: cannot save %s.tres (error %d)" % [base, err])
		return err
	var bytes := FileAccess.get_file_as_bytes(base + "_distance.res").size() + FileAccess.get_file_as_bytes(base + "_color.res").size()
	print("bake_paths: %-10s %d pieces, %dx%dx%d texels of %.4f, %d kB, %.1f s" % [title, path.size() - 1, size.x, size.y, size.z,
			texel, bytes / 1024, (Time.get_ticks_msec() - start) / 1000.0])
	return OK


## The way and the distance for each texel, 4 numbers, and after all of those the angles.
func _run(path: PackedVector4Array, origin: Vector3, texel: float, size: Vector3i) -> PackedFloat32Array:
	var count := size.x * size.y * size.z
	var bytes := path.to_byte_array()
	var buffers: Array[RID] = [_rd.storage_buffer_create(bytes.size(), bytes), _rd.storage_buffer_create(count * 16), _rd.storage_buffer_create(count * 4)]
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
		push.append_array(PackedInt32Array([size.x, size.y, size.z, 0, first, mini(batch, count - first), path.size(), 0]).to_byte_array())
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
