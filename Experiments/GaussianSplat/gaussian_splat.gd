@tool
class_name GaussianSplat
extends Node3D
## A cloud of 3D Gaussian splats, drawn by the vendored GDGS renderer (addons/gdgs).
##
## Give it a splat file (`source_path`: a standard 3DGS .ply, .splat, .sog or
## .compressed.ply) or, from code, a canonical dictionary (`set_canonical`, the layout of
## GDGS's GaussianResourceBuilder.create_canonical). The splats are read in this node's
## local space: a point (x, y, z) of the file lands at `transform * (x, y, z)`. Files from
## the usual capture pipelines (COLMAP, y down) set `y_down_source`.
##
## The splats are drawn by a GaussianSplatNode child this node makes and keeps; nothing
## of it is saved in the scene. For them to show, the scene's WorldEnvironment needs a
## Compositor holding GDGS's GaussianCompositorEffect: `GaussianSplat.add_effect(env)`, or
## Experiments/GaussianSplat/tools/add_splat_effect.gd for a saved scene.
##
## The file is decoded in GDScript, which takes seconds for a million splats. Decoded
## files and built resources are cached for the session, so several nodes on one file
## (and the same settings) share one decode and one GPU buffer.

const BuilderScript := preload("res://addons/gdgs/importers/builders/gaussian_resource_builder.gd")
const SplatNodeScript := preload("res://addons/gdgs/runtime/nodes/gaussian_splat_node.gd")
const EffectScript := preload("res://addons/gdgs/runtime/compositor/gaussian_compositor_effect.gd")
const DECODERS := {
	"ply": "res://addons/gdgs/importers/decoders/standard_ply_decoder.gd",
	"compressed.ply": "res://addons/gdgs/importers/decoders/compressed_ply_decoder.gd",
	"splat": "res://addons/gdgs/importers/decoders/splat_decoder.gd",
	"sog": "res://addons/gdgs/importers/decoders/sog_decoder.gd",
}
const CHILD_NAME := "_Splats"

## The splat file, in this node's local space.
@export_file("*.ply", "*.splat", "*.sog") var source_path := "":
	set(value):
		source_path = value
		_canonical_override = {}
		_queue_rebuild()
## The file is in the y-down convention of COLMAP captures: turn it upright (a half turn
## about z, as GDGS does for its own nodes).
@export var y_down_source := false:
	set(value):
		y_down_source = value
		_queue_rebuild()
## Multiplies every splat's three axes.
@export_range(0.01, 10.0, 0.01, "or_greater") var size_scale := 1.0:
	set(value):
		size_scale = value
		_queue_rebuild()
## Multiplies every splat's opacity (clamped to 1).
@export_range(0.0, 4.0, 0.01) var opacity_scale := 1.0:
	set(value):
		opacity_scale = value
		_queue_rebuild()
## Draw at most this many splats (0: all), keeping every n-th of the file.
@export_range(0, 100000000, 1, "or_greater") var max_splats := 0:
	set(value):
		max_splats = value
		_queue_rebuild()

static var _decoded := {}  # path -> canonical
static var _built := {}  # cache key -> GaussianResource

var _canonical_override := {}
var _rebuild_queued := false
var _child: Node3D


## Adds GDGS's compositor effect to a WorldEnvironment's Compositor, unless it holds one
## already; returns the effect.
static func add_effect(env: WorldEnvironment) -> CompositorEffect:
	var compositor := env.compositor
	if compositor == null:
		compositor = Compositor.new()
		env.compositor = compositor
	for e in compositor.compositor_effects:
		if e != null and e.get_script() == EffectScript:
			return e
	var effect: CompositorEffect = EffectScript.new()
	var effects := compositor.compositor_effects
	effects.append(effect)
	compositor.compositor_effects = effects
	return effect


## Decodes a splat file into GDGS's canonical dictionary, cached for the session.
static func decode(path: String) -> Dictionary:
	if _decoded.has(path):
		return _decoded[path]
	var lower := path.to_lower()
	var kind := "compressed.ply" if lower.ends_with(".compressed.ply") else lower.get_extension()
	if not DECODERS.has(kind):
		push_error("GaussianSplat: unknown splat format %s" % path.get_file())
		return {}
	var file := _file_for(path)
	var result: Dictionary = load(DECODERS[kind]).decode(file)
	if kind == "ply" and not result.get("ok", false):
		# A compressed .ply without the double extension: try that decoder too.
		result = load(DECODERS["compressed.ply"]).decode(file)
	if not result.get("ok", false):
		push_error("GaussianSplat: cannot decode %s: %s" % [path.get_file(), result.get("message", "")])
		return {}
	_decoded[path] = result["canonical"]
	return result["canonical"]


## Where to read a splat file from. An exported build has the files of data/, which Godot
## ignores, beside its executable instead of in the pack (Tools/build.ps1).
static func _file_for(path: String) -> String:
	if OS.has_feature("template") and path.begins_with("res://") and not FileAccess.file_exists(path):
		return OS.get_executable_path().get_base_dir().path_join(path.trim_prefix("res://"))
	return path


## Draws the given canonical dictionary instead of a file (for generated clouds). It is
## not saved with the scene.
func set_canonical(canonical: Dictionary) -> void:
	_canonical_override = canonical
	_queue_rebuild()


## The number of splats drawn now.
func get_splat_count() -> int:
	var res = _child.get("gaussian") if _child != null else null
	return res.point_count if res != null else 0


func _ready() -> void:
	_rebuild()


func _queue_rebuild() -> void:
	if not is_inside_tree() or _rebuild_queued:
		return
	_rebuild_queued = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_queued = false
	var canonical := _canonical_override
	var key := ""
	if canonical.is_empty() and source_path != "":
		canonical = decode(source_path)
		key = "%s|%f|%f|%d" % [source_path, size_scale, opacity_scale, max_splats]
	var res: Resource = null
	var center := Vector3.ZERO
	if not canonical.is_empty():
		if key != "" and _built.has(key):
			res = _built[key]
		else:
			res = _build(canonical)
			if key != "" and res != null:
				_built[key] = res
		if res != null:
			center = res.get_meta("source_center", Vector3.ZERO)
	if _child == null or not is_instance_valid(_child):
		_child = get_node_or_null(CHILD_NAME) as Node3D
	if _child == null:
		_child = SplatNodeScript.new()
		_child.name = CHILD_NAME
		# Internal, so it is neither saved in the scene nor shown in the editor's tree.
		add_child(_child, false, Node.INTERNAL_MODE_BACK)
	# GDGS centres the splats on their mean; put the centre back, and turn y-down files
	# upright. Set after add_child, which applies GDGS's own default turn.
	var basis := Basis(Vector3(0.0, 0.0, 1.0), PI) if y_down_source else Basis.IDENTITY
	_child.transform = Transform3D(basis, basis * center)
	_child.set("gaussian", res)


func _build(canonical: Dictionary) -> Resource:
	var count := int(canonical.get("count", 0))
	var stride := 1
	if max_splats > 0 and count > max_splats:
		stride = ceili(count / float(max_splats))
	var src := canonical
	if stride != 1 or size_scale != 1.0 or opacity_scale != 1.0:
		src = _modified(canonical, stride)
	var built := BuilderScript.build(src)
	if not built.get("ok", false):
		push_error("GaussianSplat: %s" % built.get("message", "cannot build the splats"))
		return null
	var res: Resource = built["resource"]
	var positions: PackedVector3Array = src["positions"]
	var center := Vector3.ZERO
	for p in positions:
		center += p
	if positions.size() > 0:
		center /= float(positions.size())
	res.set_meta("source_center", center)
	return res


func _modified(canonical: Dictionary, stride: int) -> Dictionary:
	var count := int(canonical["count"])
	var n := ceili(count / float(stride))
	var out := BuilderScript.create_canonical(n)
	var pos_in: PackedVector3Array = canonical["positions"]
	var scl_in: PackedVector3Array = canonical["scales_linear"]
	var rot_in: Array = canonical["rotations"]
	var opa_in: PackedFloat32Array = canonical["opacities"]
	var sh_in: PackedFloat32Array = canonical["sh_coeffs"]
	var pos: PackedVector3Array = out["positions"]
	var scl: PackedVector3Array = out["scales_linear"]
	var rot: Array = out["rotations"]
	var opa: PackedFloat32Array = out["opacities"]
	var sh: PackedFloat32Array = out["sh_coeffs"]
	var shn := BuilderScript.SH_FLOAT_COUNT
	for j in n:
		var i := j * stride
		pos[j] = pos_in[i]
		scl[j] = scl_in[i] * size_scale
		rot[j] = rot_in[i]
		opa[j] = minf(opa_in[i] * opacity_scale, 1.0)
		for k in shn:
			sh[j * shn + k] = sh_in[i * shn + k]
	return out
