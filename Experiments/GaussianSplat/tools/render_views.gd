extends SceneTree
## Renders a scene from a few hundred cameras with known poses, the training set of
## Experiments/GaussianSplat/train/train_splats.py, and writes them with a transforms.json
## in the NeRF / nerfstudio convention. No structure from motion is needed: the poses are
## known, and the seed points come from the depth pass.
##
## Run windowed (a --headless run renders nothing):
##   godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- <scene.tscn> [options]
##   godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- --replay <transforms.json> <scene.tscn> --out <dir> [--splits val,shot]
##
## Options (all optional):
##   --out <dir>          where the views go (default res://Experiments/GaussianSplat/data/views/<Scene>)
##   --size <WxH>         image size (default 1280x720)
##   --shell <n>          cameras on shells round the scene's objects (default 160)
##   --shells <a,b,..>    the shells' radii, as fractions of half the object box's
##                        horizontal diagonal (default 0.55,0.85,1.3). A scene whose objects
##                        spread far round a small centre of detail wants them smaller.
##   --path <n>           cameras along the scene's BenchPath (default 60)
##   --prop <n>           cameras round each object, close up (default 8)
##   --low <n>            cameras near the ground, looking at the objects or out along it (default 200)
##   --val-every <n>      every n-th camera is held out for validation (default 10)
##   --depth-every <n>    write the depth pass for every n-th camera only (default 4)
##   --max-object <m>     meshes larger than this (the ground plane) are not "objects":
##                        they are rendered, but cameras are not aimed at them (default 100)
##   --seed <n>           the camera layout's random seed (default 7)
##
## Per camera NNNN, <out>/ holds:
##   images/NNNN.png  the final frame (sRGB, 8 bit): the scene's own environment, tonemapping
##                    and glow, as a capture shows it.
##   linear/NNNN.exr  the same frame before tonemapping: linear HDR scene colour (RGB half),
##                    rendered with the environment's tonemapper set to linear, exposure 1
##                    and glow off. This is what the splats are trained on, since GDGS
##                    composites them into the frame before tonemapping and glow.
##   sky/NNNN.exr     the same, with every mesh hidden: what shows behind the splats.
##   depth/NNNN.exr   (every --depth-every-th camera) R float: the distance along the
##                    camera's -Z to the opaque surface, in metres; 0 where there is none.
## The scene's Shot_* cameras are rendered too, as split "shot": never trained on, they are
## there to compare the trained splats with the captures.
##
## transforms.json: per frame, file_path (images/), linear_path, sky_path, depth_path (or
## ""), split ("train", "val" or "shot"), kind (how the camera was placed), the
## intrinsics fl_x, fl_y, cx, cy, w, h (pixels; the camera's fov is vertical) and
## transform_matrix: camera to world, 4x4 rows, in OpenGL axes (x right, y up, looking down
## -z), in the scene's own world space (y up). Godot's camera axes are the OpenGL ones, so
## this is the camera's global transform as it is. "godot" holds the scene, its
## tonemapper (mode, exposure, white), the object box and the image size.
##
## --replay renders the frames of an existing transforms.json (of the given splits) from
## another scene - a copy drawn with trained splats - as final frames, to <out>/NNNN.png,
## the same pipeline as images/, so the two compare pixel for pixel.

const DEFAULT_OUT := "res://Experiments/GaussianSplat/data/views"
const DEPTH_SHADER := "res://Experiments/GaussianSplat/tools/view_depth.gdshader"
const CaptureScript := preload("res://Tools/capture/capture.gd")
# The depth quad has a layer of its own, which only the depth camera sees.
const LAYER_DEPTH_QUAD := 1 << 19
const SCENE_LAYERS := 0xFFFFF & ~LAYER_DEPTH_QUAD
const SETTLE_FRAMES := 3

var _scene_path := ""
var _out_dir := ""
var _size := Vector2i(1280, 720)
var _n_shell := 160
var _shells: PackedFloat32Array = [0.55, 0.85, 1.3]
var _n_path := 60
var _n_prop := 8
var _n_low := 200
var _val_every := 10
var _depth_every := 4
var _max_object := 100.0
var _seed := 7
var _floor := 0.0  # the lowest a camera may stand: just above the ground (_layout)
var _replay := ""
var _blockers := []  # meshes too large to be objects that a camera must not stand in (_large_solids)
var _splits: PackedStringArray = ["val", "shot"]

var _rng := RandomNumberGenerator.new()
var _errors := 0


func _initialize() -> void:
	_parse_args(OS.get_cmdline_user_args())
	_run.call_deferred()


func _parse_args(args: PackedStringArray) -> void:
	var i := 0
	while i < args.size():
		var a := args[i]
		var value := args[i + 1] if i + 1 < args.size() else ""
		match a:
			"--out":
				_out_dir = value.trim_suffix("/"); i += 1
			"--size":
				var parts := value.split("x")
				_size = Vector2i(int(parts[0]), int(parts[1])); i += 1
			"--shell":
				_n_shell = value.to_int(); i += 1
			"--shells":
				_shells = PackedFloat32Array(Array(value.split(",", false)).map(func(x: String) -> float: return x.to_float())); i += 1
			"--path":
				_n_path = value.to_int(); i += 1
			"--prop":
				_n_prop = value.to_int(); i += 1
			"--low":
				_n_low = value.to_int(); i += 1
			"--val-every":
				_val_every = maxi(2, value.to_int()); i += 1
			"--depth-every":
				_depth_every = maxi(1, value.to_int()); i += 1
			"--max-object":
				_max_object = value.to_float(); i += 1
			"--seed":
				_seed = value.to_int(); i += 1
			"--replay":
				_replay = value; i += 1
			"--splits":
				_splits = value.split(",", false); i += 1
			_:
				_scene_path = a
		i += 1


func _run() -> void:
	if _scene_path == "":
		printerr("usage: godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- <scene.tscn> [options] | --replay <transforms.json> <scene.tscn> --out <dir>")
		quit(2)
		return
	var packed := load(_scene_path) as PackedScene
	if packed == null:
		printerr("render_views: cannot load %s" % _scene_path)
		quit(1)
		return
	if _replay != "":
		await _run_replay(packed)
	else:
		await _run_views(packed)
	quit(1 if _errors > 0 else 0)


# --- viewports ------------------------------------------------------------------------

func _make_viewport(world: World3D, hdr: bool, cull_mask: int, env: Environment) -> Array:
	var vp := SubViewport.new()
	vp.size = _size
	vp.world_3d = world
	vp.use_hdr_2d = hdr
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if hdr:
		# Raw values: no anti-aliasing may blend them with the background or each other.
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		vp.use_taa = false
		vp.use_debanding = false
	else:
		# The project's own anti-aliasing and scaling, as the capture tool uses them.
		vp.msaa_3d = ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0)
		vp.screen_space_aa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/screen_space_aa", 0)
		vp.use_taa = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_taa", false)
		vp.use_debanding = ProjectSettings.get_setting("rendering/anti_aliasing/quality/use_debanding", false)
	vp.scaling_3d_scale = 1.0
	var cam := Camera3D.new()
	cam.cull_mask = cull_mask
	if env != null:
		cam.environment = env
	vp.add_child(cam)
	root.add_child(vp)
	cam.make_current()
	return [vp, cam]


## The scene's environment as the training frames see it: linear tonemapping at exposure 1
## and no glow, so the frame holds the scene colour the splats are composited into.
func _linear_env(env: Environment) -> Environment:
	var e: Environment = env.duplicate() if env != null else Environment.new()
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	e.tonemap_white = 1.0
	e.glow_enabled = false
	e.adjustment_enabled = false
	return e


func _scene_env(scene: Node) -> Environment:
	var envs := scene.find_children("*", "WorldEnvironment", true, false)
	return (envs[0] as WorldEnvironment).environment if not envs.is_empty() else null


func _freeze(scene: Node) -> void:
	# The capture tool's own freeze of TIME-driven shader motion, so frames repeat.
	var cap: Node = CaptureScript.new()
	cap._freeze_shader_time(scene)
	cap.free()


func _place(cam: Camera3D, frame: Dictionary) -> void:
	cam.global_transform = frame.xform
	cam.fov = frame.fov
	cam.near = frame.near
	cam.far = frame.far
	cam.keep_aspect = Camera3D.KEEP_HEIGHT


# --- views ----------------------------------------------------------------------------

func _run_views(packed: PackedScene) -> void:
	var scene_name := _scene_path.get_file().get_basename()
	if _out_dir == "":
		_out_dir = DEFAULT_OUT.path_join(scene_name)
	var out_abs := ProjectSettings.globalize_path(_out_dir)
	for sub in ["images", "linear", "sky", "depth"]:
		DirAccess.make_dir_recursive_absolute(out_abs.path_join(sub))
	_rng.seed = _seed

	var world := World3D.new()
	var scene := packed.instantiate() as Node3D
	var final_vp := _make_viewport(world, false, SCENE_LAYERS, null)
	final_vp[0].add_child(scene)
	_freeze(scene)
	final_vp[1].make_current()
	var env := _scene_env(scene)
	var lin_env := _linear_env(env)
	var linear_vp := _make_viewport(world, true, SCENE_LAYERS, lin_env)
	var sky_vp := _make_viewport(world, true, 0, lin_env)
	var depth_vp := _make_viewport(world, true, SCENE_LAYERS | LAYER_DEPTH_QUAD, lin_env)
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	quad.mesh = qm
	quad.layers = LAYER_DEPTH_QUAD
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.extra_cull_margin = 16384.0
	var qmat := ShaderMaterial.new()
	qmat.shader = load(DEPTH_SHADER)
	quad.material_override = qmat
	depth_vp[1].add_child(quad)
	quad.position = Vector3(0.0, 0.0, -1.0)

	var objects := _objects(scene)
	if objects.is_empty():
		printerr("render_views: %s has no object meshes under %.0f m" % [scene_name, _max_object])
		_errors += 1
		return
	var box: AABB = objects[0].aabb
	for o in objects:
		box = box.merge(o.aabb)
	_blockers = _large_solids(scene)
	var frames := _layout(scene, objects, box)
	print("render_views: %s, %d objects, %d large solids, box %s, %d frames at %dx%d -> %s" % [
		scene_name, objects.size(), _blockers.size(), box, frames.size(), _size.x, _size.y, out_abs])

	var started := Time.get_ticks_msec()
	var json_frames := []
	var train_i := 0
	for i in frames.size():
		var f: Dictionary = frames[i]
		var tag := "%04d" % i
		var with_depth: bool = f.split != "shot" and i % _depth_every == 0
		for p in [final_vp, linear_vp, sky_vp, depth_vp]:
			_place(p[1], f)
		for k in SETTLE_FRAMES:
			await RenderingServer.frame_post_draw
		_save_png(final_vp[0].get_texture().get_image(), out_abs.path_join("images/%s.png" % tag))
		_save_exr(linear_vp[0].get_texture().get_image(), out_abs.path_join("linear/%s.exr" % tag), Image.FORMAT_RGBH)
		_save_exr(sky_vp[0].get_texture().get_image(), out_abs.path_join("sky/%s.exr" % tag), Image.FORMAT_RGBH)
		if with_depth:
			_save_exr(depth_vp[0].get_texture().get_image(), out_abs.path_join("depth/%s.exr" % tag), Image.FORMAT_RF)
		var fy: float = 0.5 * _size.y / tan(deg_to_rad(f.fov) * 0.5)
		json_frames.append({
			"file_path": "images/%s.png" % tag,
			"linear_path": "linear/%s.exr" % tag,
			"sky_path": "sky/%s.exr" % tag,
			"depth_path": "depth/%s.exr" % tag if with_depth else "",
			"split": f.split,
			"kind": f.kind,
			"fl_x": fy, "fl_y": fy,
			"cx": 0.5 * _size.x, "cy": 0.5 * _size.y,
			"w": _size.x, "h": _size.y,
			"transform_matrix": _matrix(f.xform),
		})
		if i % 50 == 49:
			print("  %d/%d (%.0f s)" % [i + 1, frames.size(), (Time.get_ticks_msec() - started) / 1000.0])

	var counts := {}
	for f in frames:
		counts[f.split] = counts.get(f.split, 0) + 1
	var meta := {
		"camera_model": "OPENCV",
		"k1": 0.0, "k2": 0.0, "p1": 0.0, "p2": 0.0,
		"w": _size.x, "h": _size.y,
		"godot": {
			"scene": _scene_path,
			"tonemap": {
				"mode": env.tonemap_mode if env else 0,
				"exposure": env.tonemap_exposure if env else 1.0,
				"white": env.tonemap_white if env else 1.0,
			},
			"object_box": {"min": _vec(box.position), "max": _vec(box.end)},
			"counts": counts,
			"seed": _seed,
			"axes": "transform_matrix is camera to world, OpenGL camera axes, Godot world (y up)",
		},
		"frames": json_frames,
	}
	var file := FileAccess.open(out_abs.path_join("transforms.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(meta, "\t"))
	file.close()
	print("render_views: %s in %.1f s, %d errors" % [str(counts), (Time.get_ticks_msec() - started) / 1000.0, _errors])


## Every visible mesh instance smaller than --max-object, with its world AABB.
func _objects(scene: Node3D) -> Array:
	var result := []
	for node in scene.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var aabb := gi.global_transform * gi.get_aabb()
		if aabb.size.length() > _max_object or aabb.size.length() < 0.01:
			continue
		result.append({"node": gi, "aabb": aabb})
	return result


## Every visible mesh instance larger than --max-object that is not flat: terrain pieces
## and mesas. Cameras are not aimed at them, but one standing inside one sees its
## underside or back faces, a dark frame that trains junk (RuinsVista's mesas, 300 m wide
## and 60 m tall, held cameras placed far out along the ground). The ground plane is flat
## and stays out, so cameras may stand on it.
func _large_solids(scene: Node3D) -> Array:
	var result := []
	for node in scene.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if not gi.is_visible_in_tree():
			continue
		var aabb := gi.global_transform * gi.get_aabb()
		if aabb.size.length() > _max_object and aabb.size.y > 1.0:
			result.append({"node": gi, "aabb": aabb})
	return result


## The cameras: random but repeatable (the seed), each checked to stand outside every
## object's box. Every --val-every-th is held out; the scene's Shot_* cameras come last.
func _layout(scene: Node3D, objects: Array, box: AABB) -> Array:
	var frames := []
	var center := box.get_center()
	var ground := box.position.y
	_floor = ground + 0.2
	var radius := 0.5 * Vector2(box.size.x, box.size.z).length()
	# Aim points stay low, where most of the detail is, whatever the tallest object.
	var aim_box := AABB(box.position, Vector3(box.size.x, minf(box.size.y, 4.0), box.size.z))

	for k in _n_shell:
		var r: float = _shells[k % _shells.size()] * radius * _rng.randf_range(0.9, 1.1)
		var elev := asin(_rng.randf_range(sin(deg_to_rad(4.0)), sin(deg_to_rad(70.0))))
		var az := _rng.randf() * TAU
		var pos := Vector3(center.x, ground, center.z) + r * Vector3(cos(elev) * cos(az), sin(elev), cos(elev) * sin(az))
		var target := center.lerp(_random_in(aim_box), 0.6)
		_add(frames, objects, "shell", pos, target, _rng.randf_range(50.0, 65.0))

	var path := scene.find_child("BenchPath", true, false) as Path3D
	if path != null and path.curve != null and path.curve.point_count > 1:
		var length := path.curve.get_baked_length()
		var look: Vector3 = path.get_meta("look_target", center)
		for k in _n_path:
			var p := path.global_transform * path.curve.sample_baked(length * (k + _rng.randf()) / _n_path)
			p += Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-0.8, 0.8), _rng.randf_range(-1.0, 1.0))
			var target := look + Vector3(_rng.randf_range(-3.0, 3.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-3.0, 3.0))
			_add(frames, objects, "path", p, target, _rng.randf_range(55.0, 65.0))

	for o in objects:
		var aabb: AABB = o.aabb
		var c := aabb.get_center()
		var size := aabb.size.length() * 0.5
		for k in _n_prop:
			var dist := clampf(size * _rng.randf_range(1.8, 3.0), 1.2, 40.0)
			var elev := deg_to_rad(_rng.randf_range(0.0, 55.0))
			var az := _rng.randf() * TAU
			var pos := c + dist * Vector3(cos(elev) * cos(az), sin(elev), cos(elev) * sin(az))
			pos.y = maxf(pos.y, ground + 0.25)
			var target := c + 0.15 * size * Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1))
			_add(frames, objects, "prop", pos, target, _rng.randf_range(50.0, 65.0))

	# Low cameras matter most: seen from above, splats floating just over the ground show
	# against the ground, which they can match, so only views along the ground expose
	# them. Heights are biased low; every other camera looks out along the ground at a
	# random bearing rather than at an object, so the air over all of the ground is seen
	# against the horizon.
	for k in _n_low:
		var r := radius * _rng.randf_range(0.1, 1.3)
		var az := _rng.randf() * TAU
		var u := _rng.randf()
		var pos := Vector3(center.x + r * cos(az), ground + 0.2 + 2.0 * u * u, center.z + r * sin(az))
		var target: Vector3
		if k % 2 == 0:
			var o: Dictionary = objects[_rng.randi() % objects.size()]
			target = o.aabb.get_center()
			target.y = lerpf(ground + 0.3, target.y, 0.5)
		else:
			var bearing := _rng.randf() * TAU
			target = pos + 20.0 * Vector3(cos(bearing), 0.0, sin(bearing))
			target.y = ground + _rng.randf_range(-0.5, 0.5) * (pos.y - ground)
		_add(frames, objects, "low", pos, target, _rng.randf_range(55.0, 70.0))

	for i in frames.size():
		frames[i].split = "val" if i % _val_every == _val_every - 1 else "train"

	var shots := scene.find_children("Shot_*", "Camera3D", true, false)
	shots.sort_custom(func(a: Node, b: Node) -> bool: return a.name < b.name)
	for cam: Camera3D in shots:
		frames.append({
			"kind": String(cam.name), "split": "shot", "xform": cam.global_transform,
			"fov": cam.fov, "near": cam.near, "far": cam.far,
		})
	return frames


func _random_in(box: AABB) -> Vector3:
	return box.position + box.size * Vector3(_rng.randf(), _rng.randf(), _rng.randf())


## Adds a camera at `pos` looking at `target`, unless it stands inside an object or a
## large solid (_large_solids); a
## rejected camera is tried again a little farther out, a few times. No camera goes below
## _floor: one under the ground sees through it (the plane is one-sided), and training on
## that view teaches the ground's splats to be transparent, a haze from low views.
func _add(frames: Array, objects: Array, kind: String, pos: Vector3, target: Vector3, fov: float) -> void:
	for attempt in 6:
		pos.y = maxf(pos.y, _floor)
		if not _inside_object(pos, objects) and not _inside_object(pos, _blockers) and pos.distance_to(target) > 0.5:
			var up := Vector3.UP if absf((target - pos).normalized().y) < 0.98 else Vector3.BACK
			var xform := Transform3D.IDENTITY.translated(pos).looking_at(target, up)
			frames.append({"kind": kind, "xform": xform, "fov": fov, "near": 0.05, "far": 1500.0})
			return
		pos = target + (pos - target) * 1.3 + Vector3(0.0, 0.3, 0.0)


func _inside_object(p: Vector3, objects: Array) -> bool:
	for o in objects:
		if (o.aabb as AABB).grow(0.3).has_point(p):
			return true
	return false


# --- replay ---------------------------------------------------------------------------

func _run_replay(packed: PackedScene) -> void:
	var meta = JSON.parse_string(FileAccess.get_file_as_string(_replay))
	if not meta is Dictionary:
		printerr("render_views: cannot read %s" % _replay)
		_errors += 1
		return
	if _out_dir == "":
		printerr("render_views: --replay needs --out")
		_errors += 1
		return
	var out_abs := ProjectSettings.globalize_path(_out_dir)
	DirAccess.make_dir_recursive_absolute(out_abs)
	_size = Vector2i(int(meta.w), int(meta.h))
	var world := World3D.new()
	var scene := packed.instantiate() as Node3D
	var vp := _make_viewport(world, false, SCENE_LAYERS, null)
	vp[0].add_child(scene)
	_freeze(scene)
	vp[1].make_current()
	# Let the splats load and upload before the first frame is kept.
	for k in 30:
		await RenderingServer.frame_post_draw
	var n := 0
	var started := Time.get_ticks_msec()
	for f in meta.frames:
		if not _splits.has(String(f.split)):
			continue
		var m: Array = f.transform_matrix
		var xform := Transform3D(
			Basis(Vector3(m[0][0], m[1][0], m[2][0]), Vector3(m[0][1], m[1][1], m[2][1]), Vector3(m[0][2], m[1][2], m[2][2])),
			Vector3(m[0][3], m[1][3], m[2][3]))
		var fov := rad_to_deg(2.0 * atan(0.5 * float(f.h) / float(f.fl_y)))
		_place(vp[1], {"xform": xform, "fov": fov, "near": 0.05, "far": 1500.0})
		for k in SETTLE_FRAMES + 2:
			await RenderingServer.frame_post_draw
		_save_png(vp[0].get_texture().get_image(), out_abs.path_join(String(f.file_path).get_file()))
		n += 1
	print("render_views: replayed %d frames of %s in %.1f s -> %s" % [n, ",".join(_splits), (Time.get_ticks_msec() - started) / 1000.0, out_abs])


# --- files ----------------------------------------------------------------------------

func _save_png(image: Image, path: String) -> void:
	if image.get_format() != Image.FORMAT_RGB8:
		image.convert(Image.FORMAT_RGB8)
	if image.save_png(path) != OK:
		printerr("render_views: cannot write %s" % path)
		_errors += 1


func _save_exr(image: Image, path: String, format: Image.Format) -> void:
	image.convert(format)
	if image.save_exr(path, false) != OK:
		printerr("render_views: cannot write %s" % path)
		_errors += 1


func _matrix(t: Transform3D) -> Array:
	var b := t.basis
	return [
		[b.x.x, b.y.x, b.z.x, t.origin.x],
		[b.x.y, b.y.y, b.z.y, t.origin.y],
		[b.x.z, b.y.z, b.z.z, t.origin.z],
		[0.0, 0.0, 0.0, 1.0],
	]


func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]
