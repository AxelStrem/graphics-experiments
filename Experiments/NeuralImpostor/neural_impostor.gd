@tool
class_name NeuralImpostor
extends MeshInstance3D
## Draws one mesh as a camera-facing quad that evaluates the mesh's trained network
## (neural_impostor.gdshader). Give it the mesh's weights folder,
## res://Experiments/NeuralImpostor/weights/<mesh>/, and the same transform as the
## MeshInstance3D it stands in for: the network's frame is the mesh's local space.
##
## The folder holds net.json and either weights.res (an ImageTexture,
## tools/import_weights.gd writes it) or weights.bin (train.py's float texels), from which
## the texture is built at load. Every impostor of one folder shares one material.
##
## The shader is chosen by net.json's width: 64-wide nets (train.py's default, weights/)
## and 32-wide ones (train.py --width 32, weights_w32/) each have their own, which differ
## only in the network evaluation they include.
##
## With conservative_depth (the default) the shader adds the fork's render_mode
## depth_behind: the quad lies in front of the mesh's bounding sphere, so the depth the
## shader writes only moves fragments farther, and early-Z can reject fragments hidden
## behind nearer geometry before the network runs. Vulkan only; D3D12 ignores it.
##
## With depth_prepass off (the default) the shader adds the fork's render_mode depth_prepass_disabled:
## Forward+ leaves the impostor out of the depth prepass and draws it once, in the colour
## pass, which writes its depth. With the prepass the network runs twice per covered
## pixel, once for the prepass's depth and again in the colour pass, because the shader
## writes DEPTH. The cost: the impostor is missing from the prepass's depth and
## normal-roughness buffers, so SSAO, SSIL and SSR do not see it: it receives no SSAO
## and casts none onto the ground. On PropShowcase that costs little to the eye and saves
## 20-43% of the impostors' GPU time (README, "Impostors outside the depth prepass").
##
## Network variants (README, "Network variants"; train/variants.py) each have their own
## shader, variants/<name>/neural_impostor.gdshader. A net.json naming a "variant" (train.py
## --variant, weights_variants/<name>/) is drawn with its variant's shader; `variant`
## overrides that, for the render-only variants (warp, rquant) that draw the base nets of
## weights/ another way.
##
## A net.json with "vnet" (train/train_vnet.py, weights_vnet/<config>/; README,
## "Vertex/pixel split") is drawn by its vnet/<shader>/neural_impostor.gdshader on a quad
## subdivided into its grid of n x n cells: a vertex net runs per grid vertex, and a small
## pixel net on what the GPU interpolates between them. `variant` does not apply to it;
## `grid_cells` draws it on another grid than it was trained on. A vnet with offsets (o1)
## bends its grid: each vertex moves by what its vertex net gives, times `offset_gain`.

## Shader and the network evaluation it includes, by net width. Each net_eval's NET_ARCH
## line names the architecture it was generated for.
const SHADERS := {
	64: ["res://Experiments/NeuralImpostor/neural_impostor.gdshader",
		"res://Experiments/NeuralImpostor/net_eval.gdshaderinc"],
	32: ["res://Experiments/NeuralImpostor/neural_impostor_w32.gdshader",
		"res://Experiments/NeuralImpostor/net_eval_w32.gdshaderinc"],
}
const WEIGHTS_ROOT := "res://Experiments/NeuralImpostor/weights"
## The 32-wide nets of the same meshes, to compare against WEIGHTS_ROOT's.
const WEIGHTS_ROOT_W32 := "res://Experiments/NeuralImpostor/weights_w32"
const TEX_WIDTH := 256
const VARIANTS_ROOT := "res://Experiments/NeuralImpostor/variants"
## The trained variants' networks, weights_variants/<variant>/<mesh>/.
const WEIGHTS_ROOT_VARIANTS := "res://Experiments/NeuralImpostor/weights_variants"
## The vertex/pixel split's shaders, vnet/<shader>/, and its networks,
## weights_vnet/<config>/<mesh>/.
const VNET_ROOT := "res://Experiments/NeuralImpostor/vnet"
const WEIGHTS_ROOT_VNET := "res://Experiments/NeuralImpostor/weights_vnet"

## The mesh's weights folder.
@export_dir var weights_dir := "":
	set(value):
		weights_dir = value
		if is_inside_tree():
			rebuild()

## The network variant whose shader draws the folder, variants/<variant>/; empty: the one
## net.json names, if any, else the base shader of its width.
@export var variant := "":
	set(value):
		variant = value
		if is_inside_tree():
			rebuild()

## For a vertex/pixel split net: the grid's cells along each side, 0 for the n it was
## trained on. Any other n draws the same net with its vertex outputs interpolated over
## cells it never saw: a coarser grid smears and facets it, a finer one sharpens it toward
## what the vertex net alone would give.
@export var grid_cells := 0:
	set(value):
		grid_cells = value
		if is_inside_tree():
			rebuild()

## For a vertex/pixel split net with offsets (vnet.py, o1): how far its vertices move,
## 1 as trained, 0 the flat grid; more bends the grid past what was trained.
@export var offset_gain := 1.0:
	set(value):
		offset_gain = value
		if is_inside_tree():
			rebuild()

## Draw unshaded: the network's albedo as is, for the parity check against ref_NNNN.png.
@export var unshaded := false:
	set(value):
		unshaded = value
		if is_inside_tree():
			rebuild()

## Declare depth_behind (see above). Off draws the same image, without early-Z, for
## comparing.
@export var conservative_depth := true:
	set(value):
		conservative_depth = value
		if is_inside_tree():
			rebuild()

## Draw the impostor in Godot's depth prepass (see above). Off, the default, runs the
## network once per pixel instead of twice, and hides the impostor from SSAO, SSIL and SSR.
@export var depth_prepass := false:
	set(value):
		depth_prepass = value
		if is_inside_tree():
			rebuild()

# Materials by "<folder>|<unshaded>|<conservative_depth>|<depth_prepass>|<variant>|<grid
# cells>|<offset gain>", shared by every impostor of one mesh.
static var _materials := {}
static var _quad: QuadMesh
# The vertex/pixel split's grids, QuadMeshes subdivided into n x n cells, by n.
static var _grids := {}
# Shaders by "<shader path>|<unshaded>|<conservative_depth>|<depth_prepass>",
# architectures by net_eval path.
static var _shaders := {}
static var _arch := {}

var net := {}


func _ready() -> void:
	rebuild()


## Loads the folder's network and sets up the quad, material and culling box. Returns
## false, with an error printed, if the folder cannot be used.
func rebuild() -> bool:
	if weights_dir == "":
		return false
	var key := "%s|%s|%s|%s|%s|%s|%s" % [weights_dir, unshaded, conservative_depth, depth_prepass, variant,
		grid_cells, offset_gain]
	var mat: ShaderMaterial = _materials.get(key)
	net = load_net(weights_dir, variant)
	if net.is_empty():
		return false
	if mat == null:
		var tex := load_weights_texture(weights_dir, net)
		if tex == null:
			return false
		mat = ShaderMaterial.new()
		mat.shader = _shader(net.shader_path, unshaded, conservative_depth, depth_prepass)
		mat.set_shader_parameter("weights", tex)
		mat.set_shader_parameter("center", _vec3(net.center))
		mat.set_shader_parameter("radius", float(net.radius))
		var occ := load_occupancy_texture(weights_dir, net)
		mat.set_shader_parameter("use_occupancy", occ != null)
		if occ != null:
			mat.set_shader_parameter("occupancy", occ)
			mat.set_shader_parameter("occ_dirs", int(net.occupancy.dirs))
			mat.set_shader_parameter("occ_disc", int(net.occupancy.disc))
		_materials[key] = mat
	if net.has("vnet"):
		var cells := grid_cells if grid_cells > 0 else int(net.vnet.n)
		mesh = grid_mesh(cells)
		mat.set_shader_parameter("grid_n", cells)
		if int(net.vnet.get("o", 0)):
			mat.set_shader_parameter("offset_gain", offset_gain)
	else:
		if _quad == null:
			_quad = QuadMesh.new()
			_quad.size = Vector2(2.0, 2.0)
		mesh = _quad
	material_override = mat
	# The quad is moved to face the camera in the shader, so culling needs the sphere.
	var c := _vec3(net.center)
	var r := float(net.radius)
	custom_aabb = AABB(c - Vector3.ONE * r, Vector3.ONE * 2.0 * r)
	return true


## net.json of a weights folder, checked against the architecture of the shader its width
## (or its variant, or the given variant) selects; empty if it is missing, has a width no
## shader evaluates, or differs. The variant drawing it is returned as "shader_variant".
static func load_net(dir: String, variant_override := "") -> Dictionary:
	var path := dir.path_join("net.json")
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		push_error("NeuralImpostor: no net.json in %s" % dir)
		return {}
	var data = JSON.parse_string(text)
	if not data is Dictionary:
		push_error("NeuralImpostor: %s does not parse" % path)
		return {}
	if data.has("vnet"):
		return _check_vnet(data, path)
	var width := int(data.get("width", 0))
	var v: String = variant_override if variant_override != "" else str(data.get("variant", ""))
	if v == "" and not SHADERS.has(width):
		push_error("NeuralImpostor: %s has width %s, and only widths %s have a shader" % [path, data.get("width"), SHADERS.keys()])
		return {}
	if v != "" and not FileAccess.file_exists(shader_paths(width, v)[1]):
		push_error("NeuralImpostor: no shader for variant %s (tools/gen_net_shader.py --variant %s)" % [v, v])
		return {}
	var arch := shader_arch(width, v)
	# What net.json says of the encoding and the extra input, as NET_ARCH writes them; a
	# base net's say nothing. A render-only variant draws base nets, whatever it feeds them.
	var have: Dictionary = data.duplicate()
	have["encoding"] = data.get("encoding_kind", "ray")
	have["extra"] = data.get("extra", 0)
	var keys := ["width", "layers", "freqs", "dir_freqs", "activation", "input_size"]
	if arch.has("variant"):
		keys += ["encoding"] if arch.has("render") else ["encoding", "extra"]
	if arch.has("render") and data.has("variant"):
		push_error("NeuralImpostor: %s is the %s variant's net; %s draws only base nets" % [path, data.variant, v])
		return {}
	for k in keys:
		# JSON numbers come back as floats; the NET_ARCH line's values are strings.
		if str(have.get(k)).trim_suffix(".0") != arch.get(k, ""):
			push_error("NeuralImpostor: %s has %s = %s, the shader evaluates %s (tools/gen_net_shader.py)" % [path, k, have.get(k), arch.get(k)])
			return {}
	# The shader reads each weight at a texel fixed when it was generated; check the
	# export put them there.
	var expected := _layout(arch)
	var layout: Array = data.get("layout", [])
	var ok := layout.size() == expected.size() and int(data.get("tex_width", 0)) == TEX_WIDTH
	for l in expected.size():
		ok = ok and l < layout.size() and int(layout[l].w_offset) == expected[l][0] and int(layout[l].b_offset) == expected[l][1]
	if not ok:
		push_error("NeuralImpostor: %s has a weight layout the shader does not read" % path)
		return {}
	data["shader_variant"] = v
	data["shader_path"] = shader_paths(width, v)[0]
	return data


## A vertex/pixel split's net.json, checked against the NET_ARCH line of the net_eval its
## shader folder holds: the configuration and both nets' layouts. Empty if they differ.
static func _check_vnet(data: Dictionary, path: String) -> Dictionary:
	var folder := VNET_ROOT.path_join(str(data.vnet.get("shader", "")))
	var eval_path := folder.path_join("net_eval.gdshaderinc")
	if not FileAccess.file_exists(eval_path):
		push_error("NeuralImpostor: no shader for %s's vnet (tools/gen_net_shader.py --vnet %s)" % [path, data.vnet.get("config")])
		return {}
	var arch := _read_arch(eval_path)
	var have := {
		"vnet": data.vnet.shader, "k": data.vnet.k, "p": data.vnet.p, "l": data.vnet.l, "f": data.vnet.f,
		"vertex_width": data.vnet.vertex_width, "vertex_layers": data.vnet.vertex_layers,
		"freqs": data.vnet.freqs, "dir_freqs": data.vnet.dir_freqs, "pixel_base": data.get("pixel_base"),
		"vlayout": _layout_text(data.get("vertex_layout", [])), "playout": _layout_text(data.get("pixel_layout", [])),
		# Offsets (o1): NET_ARCH names them only when the shader moves the vertices.
		"o": data.vnet.get("o", 0) if int(data.vnet.get("o", 0)) else "",
		"offset_max": data.vnet.get("offset_max", 0.0) if int(data.vnet.get("o", 0)) else "",
	}
	for k in have:
		if str(have[k]).trim_suffix(".0") != arch.get(k, ""):
			push_error("NeuralImpostor: %s has %s = %s, the shader evaluates %s (tools/gen_net_shader.py --vnet)" % [path, k, have[k], arch.get(k)])
			return {}
	if int(data.get("tex_width", 0)) != TEX_WIDTH or int(data.vnet.get("n", 0)) < 1:
		push_error("NeuralImpostor: %s has a texture width or grid the shader does not read" % path)
		return {}
	data["shader_variant"] = ""
	data["shader_path"] = folder.path_join("neural_impostor.gdshader")
	return data


# A layout as NET_ARCH writes it: "w,b;w,b;...".
static func _layout_text(layout: Array) -> String:
	var parts := []
	for l in layout:
		parts.append("%d,%d" % [int(l.w_offset), int(l.b_offset)])
	return ";".join(parts)


## The quad of the vertex/pixel split: 2 x 2, as the plain one, in n x n cells. Godot's
## PlaneMesh splits each cell along the diagonal from its (-x, -y) corner to its (+x, +y)
## one, which train_vnet.py's interpolation assumes.
static func grid_mesh(n: int) -> QuadMesh:
	if not _grids.has(n):
		var q := QuadMesh.new()
		q.size = Vector2(2.0, 2.0)
		q.subdivide_width = n - 1
		q.subdivide_depth = n - 1
		_grids[n] = q
	return _grids[n]


## [shader, net_eval] of a width's base shader, or of a variant's.
static func shader_paths(width: int, v := "") -> Array:
	if v == "":
		return SHADERS[width]
	return [VARIANTS_ROOT.path_join(v).path_join("neural_impostor.gdshader"),
		VARIANTS_ROOT.path_join(v).path_join("net_eval.gdshaderinc")]


## The architecture the net_eval of a width (or of a variant) was generated for, from its
## NET_ARCH line: width, layers, freqs, dir_freqs, activation, input_size, and a variant's
## variant, encoding, extra and render, as strings.
static func shader_arch(width := 64, v := "") -> Dictionary:
	return _read_arch(shader_paths(width, v)[1])


static func _read_arch(path: String) -> Dictionary:
	if not _arch.has(path):
		var arch := {}
		for line in FileAccess.get_file_as_string(path).split("\n"):
			if line.begins_with("// NET_ARCH "):
				for pair in line.trim_prefix("// NET_ARCH ").split(" ", false):
					var kv := pair.split("=")
					if kv.size() == 2:
						arch[kv[0]] = kv[1]
		_arch[path] = arch
	return _arch[path]


## The weights texture of a folder: weights.res if it is there, else built from weights.bin.
static func load_weights_texture(dir: String, net_data: Dictionary) -> Texture2D:
	var res_path := dir.path_join("weights.res")
	if ResourceLoader.exists(res_path):
		return load(res_path) as Texture2D
	return texture_from_bin(dir, net_data)


## The occupancy texture of a folder (tools/build_occupancy.py), or null if net.json names
## none: occupancy.res if it is there, else built from occupancy.png. Without it the shader
## runs the network on every ray inside the sphere.
static func load_occupancy_texture(dir: String, net_data: Dictionary) -> Texture2D:
	if not net_data.has("occupancy"):
		return null
	var res_path := dir.path_join("occupancy.res")
	if ResourceLoader.exists(res_path):
		return load(res_path) as Texture2D
	return occupancy_from_png(dir, net_data)


## occupancy.png read as is, not through the importer, which may compress a texture it
## sees on a 3D material; returns null with an error if it is missing or the wrong size.
static func occupancy_from_png(dir: String, net_data: Dictionary) -> ImageTexture:
	var png_path := dir.path_join("occupancy.png")
	var img := Image.load_from_file(png_path)
	var side := int(net_data.occupancy.dirs) * int(net_data.occupancy.disc)
	if img == null or img.get_width() != side or img.get_height() != side:
		push_error("NeuralImpostor: %s is missing or not %d x %d" % [png_path, side, side])
		return null
	img.convert(Image.FORMAT_R8)
	return ImageTexture.create_from_image(img)


static func texture_from_bin(dir: String, net_data: Dictionary) -> ImageTexture:
	var bin_path := dir.path_join("weights.bin")
	var bytes := FileAccess.get_file_as_bytes(bin_path)
	var w := int(net_data.tex_width)
	var h := int(net_data.tex_height)
	if bytes.size() != w * h * 16:
		push_error("NeuralImpostor: %s holds %d bytes, net.json says %d x %d texels" % [bin_path, bytes.size(), w, h])
		return null
	# float32 little-endian RGBA, the byte order of FORMAT_RGBAF.
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBAF, bytes)
	return ImageTexture.create_from_image(img)


## The weights folder trained for a mesh, or "" if there is none. The dataset names each
## mesh after its resource name (render_dataset.gd).
static func weights_dir_for(m: Mesh, root := WEIGHTS_ROOT) -> String:
	if m == null or m.resource_name == "":
		return ""
	var dir := root.path_join(m.resource_name.validate_filename().replace(" ", "_"))
	return dir if FileAccess.file_exists(dir.path_join("net.json")) else ""


static func _shader(path: String, plain: bool, conservative: bool, prepass: bool) -> Shader:
	var key := "%s|%s|%s|%s" % [path, plain, conservative, prepass]
	if not _shaders.has(key):
		var base := load(path) as Shader
		var modes := ("unshaded, " if plain else "") + ("depth_behind, " if conservative else "")
		if not prepass:
			modes += "depth_prepass_disabled, "
		if modes != "":
			var s := Shader.new()
			s.code = base.code.replace("render_mode ", "render_mode " + modes)
			_shaders[key] = s
		else:
			_shaders[key] = base
	return _shaders[key]


# [w_offset, b_offset] of each layer in texels, as train.py packs them.
static func _layout(arch: Dictionary) -> Array:
	var sizes := [int(arch.input_size)]
	for i in int(arch.layers):
		sizes.append(int(arch.width))
	sizes.append(8)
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
