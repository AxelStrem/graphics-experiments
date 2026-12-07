@tool
class_name NeuralSplat
extends Node3D
## Draws one mesh as its tree of neural Gaussian splats (neural_splat.gdshader), refined
## by screen size: far away one splat for the whole mesh, and as it grows on screen, each
## splat gives way to its children. Give it the mesh's weights folder,
## res://Experiments/NeuralSplat/weights/<mesh>/, and the same transform as the
## MeshInstance3D it stands in for: the splats are in the mesh's local space.
##
## The folder holds tree.json (tools/build_tree.py, train/train_splats.py) and either
## weights.res (an ImageTexture, tools/import_weights.gd writes it) or weights.bin
## (train_splats.py's float texels, one network a node, 13 rows each), from which the
## texture is built at load. If tools/build_occupancy.py has run, it also holds
## occupancy.res or occupancy.png, each node's tile of which rays can reach its own part,
## and the shader skips the rest without running the network. If train/train_earlyout.py
## has run, early.res or early.bin holds each node's early-out network, which with
## use_early_out discards the rays the full network would leave empty. Every node of every
## NeuralSplat of one folder whose level has the same network architecture shares one
## material (levels may differ: train_splats.py --level-arch); what differs per node is
## in instance uniforms.
##
## The cut. Every frame, from the root down, a node is refined into its children while
## its splat's projected diameter exceeds split_px. Over a band of fade_band * split_px
## above it, the node and its children are both drawn, cross-faded by a screen-space
## dither: each node owns a range of the dither's [0, 1), and a node fading out hands the
## rest of its range to its children, so every pixel draws exactly one level. The shadow
## pass draws the same instances, so it uses the camera's cut.
##
## Godot's own visibility_range fade is not used: it is set by distance, the same for
## every camera and resolution, and its fade goes through the instance's transparency,
## which moves the splat into the alpha-blended pass.

const SHADER_PATH := "res://Experiments/NeuralSplat/neural_splat.gdshader"
## The network evaluation the shader includes; its NET_ARCH line names the architecture.
const NET_EVAL_PATH := "res://Experiments/NeuralSplat/net_eval_rows.gdshaderinc"
## A second network evaluation, for the levels trained with a smaller network than level
## 0's (train_splats.py --level-arch): generated the same way, with the same function and
## sampler names, so a node of such a level is drawn by the shader with this include in
## place of NET_EVAL_PATH's, in a material of its own.
const LEAF_EVAL_PATH := "res://Experiments/NeuralSplat/net_eval_leaf.gdshaderinc"
## The early-out networks' evaluation (train/train_earlyout.py), likewise.
const EARLY_EVAL_PATH := "res://Experiments/NeuralSplat/early_eval_rows.gdshaderinc"
const WEIGHTS_ROOT := "res://Experiments/NeuralSplat/weights"
const TEX_WIDTH := 256
# The impostor's shadow bias, 3% of the radius, in the mesh's units here.
const SHADOW_BIAS := 0.03

## The mesh's weights folder.
@export_dir var weights_dir := "":
	set(value):
		weights_dir = value
		if is_inside_tree():
			rebuild()

## A node is refined into its children while its splat's projected diameter exceeds this
## many pixels. The default is a fifth of a 1080-pixel-high view: about where a node's
## networks, trained on views of 192-256 pixels across its sphere, run out of detail.
@export var split_px := 216.0
## The cross-fade band, as a share of split_px above it: a node of diameter split_px is
## drawn alone, and one of split_px * (1 + fade_band) wholly as its children.
@export_range(0.0, 2.0) var fade_band := 0.25
## Draw every node of this level (or the deepest above it, where a branch ends earlier)
## instead of the cut by size; -1 for the cut.
@export var force_level := -1
## Draw only this node, without fading; -1 for the cut. For the parity check.
@export var solo_node := -1
## Draw unshaded: the network's albedo as is, for the parity check against ref_NN_VVVV.png.
@export var unshaded := false:
	set(value):
		unshaded = value
		if is_inside_tree():
			rebuild()
## Tint each splat by its level and outline its ellipsoid in its node's colour.
@export var debug_level := false:
	set(value):
		debug_level = value
		if is_inside_tree():
			rebuild()
## Below the root, covers a pixel where the network's alpha logit exceeds -coverage_bias,
## not 0. Along the border between sibling splats both networks often say empty, which
## leaves cracks (0.3-0.75% of the mesh's inside at level 2, tools/splat_test.gd seams); 2
## closes nearly all of them, and widens the silhouette by 2-3% of its area at level 2
## and 4-6% at level 1. 0 draws each network as trained, as the parity check needs.
@export var coverage_bias := 2.0:
	set(value):
		coverage_bias = value
		if is_inside_tree():
			rebuild()
## Skip the rays the folder's occupancy texture (tools/build_occupancy.py) says cannot
## reach a node's own part, before its network runs. No effect without one.
@export var use_occupancy := true:
	set(value):
		use_occupancy = value
		if is_inside_tree():
			rebuild()
## Before the full network, run the node's early-out network (train/train_earlyout.py) and
## discard the rays it says the full one leaves empty. No effect without one. Off by
## default: on the RTX 3090 it saves no more than it costs (README, Neural splats).
@export var use_early_out := false:
	set(value):
		use_early_out = value
		if is_inside_tree():
			rebuild()
## Whether the splats cast shadows.
@export var cast_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
	set(value):
		cast_shadow = value
		for mi in _instances:
			mi.cast_shadow = value
## The camera the cut is made for; the viewport's current camera if not set.
@export var camera: Camera3D

# Materials by "<folder>|<unshaded>|<debug>|<coverage_bias>|<use_occupancy>|<use_early_out>|<include>",
# shared by every NeuralSplat of one mesh.
static var _materials := {}
static var _quad: QuadMesh
static var _shaders := {}
# NET_ARCH lines by include path.
static var _archs := {}

var tree := {}
var _instances: Array[MeshInstance3D] = []
# Per node: the dither range it is drawn in, or Vector2.ZERO if hidden.
var _shown: Array[Vector2] = []
var _nodes: Array = []


func _ready() -> void:
	rebuild()


func _process(_delta: float) -> void:
	if not _instances.is_empty():
		update_cut()


## Loads the folder's tree and network, and makes one quad instance per node. Returns
## false, with an error printed, if the folder cannot be used.
func rebuild() -> bool:
	for mi in _instances:
		mi.queue_free()
	_instances.clear()
	_shown.clear()
	_nodes = []
	if weights_dir == "":
		return false
	tree = load_tree(weights_dir)
	if tree.is_empty():
		return false
	# One material per include the tree's levels are evaluated with (load_tree's level_eval).
	var mats := {}
	for path in tree.level_eval:
		if not mats.has(path):
			mats[path] = _material(path)
			if mats[path] == null:
				return false
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2(2.0, 2.0)
	var k := float(tree.k)
	_nodes = tree.nodes
	for n in _nodes:
		var mi := MeshInstance3D.new()
		mi.name = "Splat%02d" % int(n.id)
		mi.mesh = _quad
		mi.material_override = mats[tree.level_eval[int(n.level)]]
		mi.cast_shadow = cast_shadow
		var frame := node_frame(n, k)
		mi.set_instance_shader_parameter("whiten_x", frame[0])
		mi.set_instance_shader_parameter("whiten_y", frame[1])
		mi.set_instance_shader_parameter("whiten_z", frame[2])
		mi.set_instance_shader_parameter("row_base", int(n.row))
		mi.set_instance_shader_parameter("node_id", int(n.id))
		mi.set_instance_shader_parameter("node_level", int(n.level))
		mi.set_instance_shader_parameter("fade", Vector2(0.0, 1.0))
		# The quad is moved onto the silhouette in the shader, so culling needs the
		# ellipsoid's box.
		mi.custom_aabb = node_aabb(n, k)
		mi.visible = false
		add_child(mi, false, Node.INTERNAL_MODE_BACK)
		_instances.append(mi)
		_shown.append(Vector2.ZERO)
	update_cut()
	return true


## The material of this folder and these settings whose shader evaluates the network with
## the given include; null, with an error printed, if its weights cannot be loaded.
func _material(eval_path: String) -> ShaderMaterial:
	var key := "%s|%s|%s|%s|%s|%s|%s" % [weights_dir, unshaded, debug_level, coverage_bias, use_occupancy, use_early_out, eval_path]
	var mat: ShaderMaterial = _materials.get(key)
	if mat == null:
		var tex := load_weights_texture(weights_dir, tree)
		if tex == null:
			return null
		mat = ShaderMaterial.new()
		mat.shader = _shader(unshaded, eval_path)
		mat.set_shader_parameter("weights", tex)
		mat.set_shader_parameter("shadow_depth_bias", SHADOW_BIAS * float(tree.radius))
		mat.set_shader_parameter("debug_level", debug_level)
		mat.set_shader_parameter("coverage_bias", coverage_bias)
		var occ := load_occupancy_texture(weights_dir, tree) if use_occupancy else null
		mat.set_shader_parameter("use_occupancy", occ != null)
		if occ != null:
			mat.set_shader_parameter("occupancy", occ)
			mat.set_shader_parameter("occ_dirs", int(tree.occupancy.dirs))
			mat.set_shader_parameter("occ_disc", int(tree.occupancy.disc))
			mat.set_shader_parameter("occ_cols", int(tree.occupancy.cols))
		var early := load_early_texture(weights_dir, tree) if use_early_out else null
		mat.set_shader_parameter("use_early_out", early != null)
		if early != null:
			mat.set_shader_parameter("early_weights", early)
			mat.set_shader_parameter("early_rows", int(tree.early.rows_per_node))
		_materials[key] = mat
	return mat


## Chooses the nodes to draw for the camera, and each one's dither range.
func update_cut(cam: Camera3D = null) -> void:
	if _nodes.is_empty():
		return
	var want: Array[Vector2] = []
	want.resize(_nodes.size())
	want.fill(Vector2.ZERO)
	if solo_node >= 0 and solo_node < _nodes.size():
		want[solo_node] = Vector2(0.0, 1.0)
	else:
		if cam == null:
			cam = _camera()
		_visit(0, 0.0, 1.0, cam, want)
	for i in _nodes.size():
		if want[i] == _shown[i]:
			continue
		_shown[i] = want[i]
		var on := want[i] != Vector2.ZERO
		_instances[i].visible = on
		if on:
			_instances[i].set_instance_shader_parameter("fade", want[i])


## How many nodes each level draws now: [level 0, level 1, ...]; a node in a cross-fade
## counts in its level.
func drawn_per_level() -> Array:
	var counts := []
	counts.resize(int(tree.get("levels", 0)))
	counts.fill(0)
	for i in _nodes.size():
		if _shown[i] != Vector2.ZERO:
			counts[int(_nodes[i].level)] += 1
	return counts


## The drawn nodes' dither ranges by node id, for logs: {id: Vector2}.
func drawn() -> Dictionary:
	var out := {}
	for i in _nodes.size():
		if _shown[i] != Vector2.ZERO:
			out[i] = _shown[i]
	return out


## The projected diameter in pixels of a node's splat (its bounding sphere) for a camera;
## INF if the camera is inside it.
func projected_px(id: int, cam: Camera3D) -> float:
	var n: Dictionary = _nodes[id]
	var k := float(tree.k)
	var s: Array = n.s
	var xf := global_transform
	var scale := xf.basis.get_scale()
	var r := k * maxf(maxf(s[0], s[1]), s[2]) * maxf(maxf(absf(scale.x), absf(scale.y)), absf(scale.z))
	var c := xf * _vec3(n.mu)
	var vp_h := float(cam.get_viewport().get_visible_rect().size.y)
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		# keep_aspect KEEP_HEIGHT, the default: size is the view's height.
		return vp_h * 2.0 * r / cam.size
	var dist := (c - cam.global_position).length()
	if dist <= r:
		return INF
	var tan_half := tan(deg_to_rad(cam.fov) * 0.5)
	return vp_h * (r / sqrt(dist * dist - r * r)) / tan_half


func _visit(id: int, lo: float, hi: float, cam: Camera3D, want: Array[Vector2]) -> void:
	var n: Dictionary = _nodes[id]
	var children: Array = n.children
	if children.is_empty():
		want[id] = Vector2(lo, hi)
		return
	if force_level >= 0:
		if int(n.level) >= force_level:
			want[id] = Vector2(lo, hi)
		else:
			for c in children:
				_visit(int(c), lo, hi, cam, want)
		return
	if cam == null:
		want[id] = Vector2(lo, hi)
		return
	var px := projected_px(id, cam)
	if px <= split_px:
		want[id] = Vector2(lo, hi)
		return
	var band := fade_band * split_px
	# 1 at split_px, where the node is drawn alone, down to 0 at the top of the band.
	var keep := 0.0 if band <= 0.0 else clampf(1.0 - (px - split_px) / band, 0.0, 1.0)
	var mid := lo + keep * (hi - lo)
	if keep > 0.0:
		want[id] = Vector2(lo, mid)
	for c in children:
		_visit(int(c), mid, hi, cam, want)


func _camera() -> Camera3D:
	if camera != null and is_instance_valid(camera):
		return camera
	if Engine.is_editor_hint():
		var ei = Engine.get_singleton("EditorInterface")
		if ei != null:
			var vp: SubViewport = ei.get_editor_viewport_3d(0)
			if vp != null:
				return vp.get_camera_3d()
		return null
	return get_viewport().get_camera_3d()


## tree.json of a weights folder, checked against the architecture the shader evaluates
## and the weights it needs; empty if it is missing, untrained or differs.
static func load_tree(dir: String) -> Dictionary:
	var path := dir.path_join("tree.json")
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		push_error("NeuralSplat: no tree.json in %s" % dir)
		return {}
	var data = JSON.parse_string(text)
	if not data is Dictionary:
		push_error("NeuralSplat: %s does not parse" % path)
		return {}
	var net: Dictionary = data.get("net", {})
	if net.is_empty():
		push_error("NeuralSplat: %s has no network; run train/train_splats.py" % path)
		return {}
	# Each level's network (net_levels; net for every level of a tree trained before levels
	# had their own) must be one an include evaluates, at the texels it reads.
	var levels: Array = data.get("net_levels", [])
	var level_eval := []
	for lv in int(data.levels):
		var lnet: Dictionary = levels[mini(lv, levels.size() - 1)] if not levels.is_empty() else net
		var eval_path := ""
		for p in [NET_EVAL_PATH, LEAF_EVAL_PATH]:
			if _net_matches(lnet, shader_arch(p)):
				eval_path = p
				break
		if eval_path == "":
			push_error("NeuralSplat: %s's level %d has a %sx%s network (freqs %s/%s) that neither %s nor %s evaluates; generate one with gen_net_shader.py --row-base" % [
				path, lv, lnet.get("width"), lnet.get("layers"), lnet.get("freqs"), lnet.get("dir_freqs"),
				NET_EVAL_PATH.get_file(), LEAF_EVAL_PATH.get_file()])
			return {}
		level_eval.append(eval_path)
	if int(net.get("tex_width", 0)) != TEX_WIDTH:
		push_error("NeuralSplat: %s's weights texture is not %d texels wide" % [path, TEX_WIDTH])
		return {}
	data["level_eval"] = level_eval
	for n in data.nodes:
		if not n.has("row"):
			push_error("NeuralSplat: node %d of %s has no row; run train/train_splats.py again" % [n.id, path])
			return {}
	return data


## Whether a network of tree.json (net, or an entry of net_levels) is the one a generated
## include evaluates: the same architecture, with its weights at the texels it reads.
static func _net_matches(net: Dictionary, arch: Dictionary) -> bool:
	if arch.is_empty():
		return false
	for k in ["width", "layers", "freqs", "dir_freqs", "activation", "input_size"]:
		# JSON numbers come back as floats; the NET_ARCH line's values are strings.
		if str(net.get(k)).trim_suffix(".0") != arch.get(k, ""):
			return false
	var expected := _layout(arch)
	var layout: Array = net.get("layout", [])
	var ok := layout.size() == expected.size()
	for l in expected.size():
		ok = ok and l < layout.size() and int(layout[l].w_offset) == expected[l][0] and int(layout[l].b_offset) == expected[l][1]
	return ok


## The architecture a generated include (net_eval_rows.gdshaderinc by default) was
## generated for, from its NET_ARCH line, as strings; empty if there is no such include.
static func shader_arch(path := NET_EVAL_PATH) -> Dictionary:
	if not _archs.has(path):
		var arch := {}
		if FileAccess.file_exists(path):
			for line in FileAccess.get_file_as_string(path).split("\n"):
				if line.begins_with("// NET_ARCH "):
					for pair in line.trim_prefix("// NET_ARCH ").split(" ", false):
						var kv := pair.split("=")
						if kv.size() == 2:
							arch[kv[0]] = kv[1]
		_archs[path] = arch
	return _archs[path]


## The early-out networks' texture of a folder (train/train_earlyout.py), or null, with a
## warning if tree.json names one that cannot be used: one trained for other full
## networks than weights.bin's, or for another architecture than the shader evaluates.
## early.res if it is there and the right size, else built from early.bin.
static func load_early_texture(dir: String, tree_data: Dictionary) -> Texture2D:
	if not tree_data.has("early"):
		return null
	var early: Dictionary = tree_data.early
	var bin_path := dir.path_join("weights.bin")
	if FileAccess.file_exists(bin_path) and FileAccess.get_sha256(bin_path).substr(0, 16) != str(early.get("trained_on", "")):
		push_warning("NeuralSplat: %s's early-out networks were trained for other weights; run train/train_earlyout.py" % dir)
		return null
	var arch := shader_arch(EARLY_EVAL_PATH)
	for k in ["width", "layers", "freqs", "dir_freqs", "activation", "input_size"]:
		if str(early.get(k)).trim_suffix(".0") != arch.get(k, ""):
			push_warning("NeuralSplat: %s's early-out networks have %s = %s, the shader evaluates %s" % [dir, k, early.get(k), arch.get(k)])
			return null
	var expected := _layout(arch)
	var layout: Array = early.get("layout", [])
	var ok := layout.size() == expected.size() and int(early.get("tex_width", 0)) == TEX_WIDTH
	for l in expected.size():
		ok = ok and l < layout.size() and int(layout[l].w_offset) == expected[l][0] and int(layout[l].b_offset) == expected[l][1]
	if not ok:
		push_warning("NeuralSplat: %s's early-out networks have a layout the shader does not read" % dir)
		return null
	var h := int(early.tex_height)
	var res_path := dir.path_join("early.res")
	if ResourceLoader.exists(res_path):
		var tex := load(res_path) as Texture2D
		if tex != null and tex.get_height() == h:
			return tex
	return early_from_bin(dir, tree_data)


## early.bin as a texture, or null with a warning if it is missing or the wrong size.
static func early_from_bin(dir: String, tree_data: Dictionary) -> ImageTexture:
	var h := int(tree_data.early.tex_height)
	var bytes := FileAccess.get_file_as_bytes(dir.path_join("early.bin"))
	if bytes.size() != TEX_WIDTH * h * 16:
		push_warning("NeuralSplat: %s/early.bin is missing or not %d rows" % [dir, h])
		return null
	return ImageTexture.create_from_image(Image.create_from_data(TEX_WIDTH, h, false, Image.FORMAT_RGBAF, bytes))


## The weights texture of a folder: weights.res if it is there, else built from weights.bin.
static func load_weights_texture(dir: String, tree_data: Dictionary) -> Texture2D:
	var res_path := dir.path_join("weights.res")
	if ResourceLoader.exists(res_path):
		var tex := load(res_path) as Texture2D
		if tex != null and tex.get_height() == int(tree_data.net.tex_height):
			return tex
		push_warning("NeuralSplat: %s does not match tree.json; reading weights.bin (run tools/import_weights.gd)" % res_path)
	return texture_from_bin(dir, tree_data)


## The occupancy texture of a folder (tools/build_occupancy.py), or null if tree.json names
## none: occupancy.res if it is there and the size tree.json gives, else built from
## occupancy.png. Without it the shader runs every node's network on every ray that
## crosses its splat.
static func load_occupancy_texture(dir: String, tree_data: Dictionary) -> Texture2D:
	if not tree_data.has("occupancy"):
		return null
	var size := occupancy_size(tree_data)
	var res_path := dir.path_join("occupancy.res")
	if ResourceLoader.exists(res_path):
		var tex := load(res_path) as Texture2D
		if tex != null and Vector2i(tex.get_width(), tex.get_height()) == size:
			return tex
		push_warning("NeuralSplat: %s does not match tree.json; reading occupancy.png (run tools/import_weights.gd)" % res_path)
	return occupancy_from_png(dir, tree_data)


## occupancy.png read as is, not through the importer, which may compress a texture it
## sees on a 3D material; returns null with an error if it is missing or the wrong size.
static func occupancy_from_png(dir: String, tree_data: Dictionary) -> ImageTexture:
	var png_path := dir.path_join("occupancy.png")
	var img := Image.load_from_file(png_path)
	var size := occupancy_size(tree_data)
	if img == null or img.get_size() != size:
		push_error("NeuralSplat: %s is missing or not %d x %d" % [png_path, size.x, size.y])
		return null
	img.convert(Image.FORMAT_R8)
	return ImageTexture.create_from_image(img)


## The occupancy texture's size: a tile of (dirs * disc)^2 texels per node, cols a row.
static func occupancy_size(tree_data: Dictionary) -> Vector2i:
	var occ: Dictionary = tree_data.occupancy
	var side := int(occ.dirs) * int(occ.disc)
	var cols := int(occ.cols)
	var rows: int = (tree_data.nodes.size() + cols - 1) / cols
	return Vector2i(cols * side, rows * side)


static func texture_from_bin(dir: String, tree_data: Dictionary) -> ImageTexture:
	var bin_path := dir.path_join("weights.bin")
	var bytes := FileAccess.get_file_as_bytes(bin_path)
	var w := int(tree_data.net.tex_width)
	var h := int(tree_data.net.tex_height)
	if bytes.size() != w * h * 16:
		push_error("NeuralSplat: %s holds %d bytes, tree.json says %d x %d texels" % [bin_path, bytes.size(), w, h])
		return null
	# float32 little-endian RGBA, the byte order of FORMAT_RGBAF.
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBAF, bytes)
	return ImageTexture.create_from_image(img)


## The weights folder trained for a mesh, or "" if there is none. Folders are named
## after the mesh's resource name, as the impostor's are.
static func weights_dir_for(m: Mesh, root := WEIGHTS_ROOT) -> String:
	if m == null or m.resource_name == "":
		return ""
	var dir := root.path_join(m.resource_name.validate_filename().replace(" ", "_"))
	if not FileAccess.file_exists(dir.path_join("tree.json")):
		return ""
	if not FileAccess.file_exists(dir.path_join("weights.bin")) and not ResourceLoader.exists(dir.path_join("weights.res")):
		return ""
	return dir


## A node's whitening, x' = diag(1 / (k s)) R^T (x - mu), as the 3 rows [W | -W mu].
static func node_frame(n: Dictionary, k: float) -> Array:
	var mu := _vec3(n.mu)
	var rows := []
	for j in 3:
		# R's columns are the axes.
		var axis := Vector3(n.R[0][j], n.R[1][j], n.R[2][j]) / (k * float(n.s[j]))
		rows.append(Vector4(axis.x, axis.y, axis.z, -axis.dot(mu)))
	return rows


## The box around a node's ellipsoid, in the mesh's space.
static func node_aabb(n: Dictionary, k: float) -> AABB:
	var half := Vector3.ZERO
	for i in 3:
		var e := 0.0
		for j in 3:
			e += pow(float(n.R[i][j]) * k * float(n.s[j]), 2.0)
		half[i] = sqrt(e)
	return AABB(_vec3(n.mu) - half, 2.0 * half)


# The shader, unshaded if plain, evaluating the network with the given include in place
# of NET_EVAL_PATH's.
static func _shader(plain: bool, eval_path := NET_EVAL_PATH) -> Shader:
	var key := "%s|%s" % [plain, eval_path]
	if not _shaders.has(key):
		var base := load(SHADER_PATH) as Shader
		if plain or eval_path != NET_EVAL_PATH:
			var s := Shader.new()
			s.code = base.code
			if plain:
				s.code = s.code.replace("render_mode ", "render_mode unshaded, ")
			if eval_path != NET_EVAL_PATH:
				s.code = s.code.replace('#include "%s"' % NET_EVAL_PATH, '#include "%s"' % eval_path)
			_shaders[key] = s
		else:
			_shaders[key] = base
	return _shaders[key]


# [w_offset, b_offset] of each layer in texels, as train.py packs them.
static func _layout(arch: Dictionary) -> Array:
	var sizes := [int(arch.input_size)]
	for i in int(arch.layers):
		sizes.append(int(arch.width))
	sizes.append(int(arch.get("outputs", "8")))
	var result := []
	var at := 0
	for l in sizes.size() - 1:
		var w := at
		at += sizes[l] * sizes[l + 1] / 4
		var b := at
		at += (sizes[l + 1] + 3) / 4
		result.append([w, b])
	return result


static func _vec3(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])
