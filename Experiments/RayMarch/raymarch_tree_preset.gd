@tool
class_name RayMarchTreePreset
extends RayMarchPreset
## A tree, marched like the fractals: its branches come from cutting space into wedges again
## and again, and its leaves from repeating it (sdf_tree.gdshaderinc). It stands free in a box,
## on the middle of its floor. All sizes are in metres, for a tree as tall as `hull_size`; a box
## of another height scales it.
##
## Of what RayMarchPreset has, a tree uses `max_steps` and `relaxation` only.

enum Kind { BROAD, FIR }

## Exported here as they are in the shader, by these names: material_for() hands them over.
const SAME: PackedStringArray = ["tree_seed", "tree_height", "trunk_length", "trunk_radius", "root_flare", "variety",
		"fork_length", "fork_radius", "fork_tilt", "fork_from", "crooked", "upward", "inward", "levels_most", "levels_least",
		"leaf_size", "leaf_width", "leaf_gap", "leaf_tilt", "leaf_droop", "leaf_growth",
		"whorl_gap", "whorl_count", "whorl_uneven", "skirt", "first_whorl", "branch_slope", "branch_lift", "twig_gap", "twig_droop", "needle_size",
		"bark_color", "bark_dark", "bark_depth", "bark_cell", "bark_long", "bark_relief", "bark_crack", "bark_lines", "bark_twist", "bark_floor", "bark_glow",
		"leaf_color", "leaf_color_b", "leaf_through", "leaf_through_energy", "leaf_roughness",
		"leaf_glow", "leaf_glow_energy", "crown_middle", "crown_half", "crown_dark",
		"wind_bend", "wind_wave", "wind_swing", "wind_flutter", "detail_levels"]

@export var kind := Kind.BROAD
## The box the tree needs. Its real size is the mesh's.
@export var hull_size := Vector3(9, 9, 9)
## Another number is another tree. The `field` holds this one and the next few numbers', of which
## FractalObject.pattern_seed picks one.
@export var tree_seed := 1
## What tools/bake_trees.gd baked: the distances in and around the tree, or several, one above the
## other: `field_trees` of them. It has to be baked again after a change to the tree's shape;
## without it, the tree is the same and costs far more.
@export var field: Texture3D
@export var field_trees := 1
@export var field_texel := 0.09
## How tall it is, for the wind's bend, and for a FIR the trunk's height.
@export var tree_height := 9.0
@export var trunk_radius := 0.2
## How much wider the trunk is at the ground.
@export var root_flare := 0.7
## How much branches differ from each other.
@export_range(0.0, 1.0) var variety := 0.7

## Ever finer needles, teeth, veins and cells on the leaves, and cracks in the bark, for a camera close by: how
## many levels of them (sdf_detail.gdshaderinc). 0 for none.
@export_range(0, 4) var detail_levels := 3.0

@export_group("Broad")
## From the ground to the topmost of the first fork's branches.
@export var trunk_length := 2.6
## Three branches grow out of each: how long, how thick and how far away from it they are,
## against its own length and radius, and in radians.
@export var fork_length := 0.74
@export var fork_radius := 0.62
@export var fork_tilt := 0.6
## Where on it the lowest grows, as a part of its length.
@export_range(0.0, 1.0) var fork_from := 0.6
@export var crooked := 0.06
## How much branches that would lead down are held up.
@export_range(0.0, 1.0) var upward := 0.8
## How much of its tilt a branch keeps that leads back over its parent's foot. The higher, the wider
## the crown, but the more branches end cut off.
@export_range(0.0, 1.0) var inward := 0.4
## How often it forks close by, and how often at least, however far.
@export_range(1, 10) var levels_most := 7.0
@export_range(1, 10) var levels_least := 3.0
@export_group("Bark")
## Cracks cut into the trunk and the thicker branches, by detail_levels: plates this wide, in metres.
@export var bark_cell := 0.075
## How long a plate is against its width.
@export_range(0.05, 10.0) var bark_long := 4.0
## How deep the cracks are, against the wood's radius. 0 for none.
@export_range(0.0, 0.2) var bark_relief := 0.1
## How wide a crack is to one side, against a plate.
@export_range(0.02, 0.5) var bark_crack := 0.25
## From 0, cracks round each plate, to 1, thin lines across smooth bark, as on a birch.
@export_range(0.0, 1.0) var bark_lines := 0.0
## How much the plates wind round the wood.
@export var bark_twist := 0.0
## The colour of the cracks' floor, and how much of leaf_glow shines out of them.
@export var bark_floor := Color(0.13, 0.13, 0.08)
@export var bark_glow := 0.0

@export_group("Leaves")
## 0 for a bare tree.
@export var leaf_size := 0.11
## Half its width, as a part of its length.
@export var leaf_width := 0.3
## The whorls of three leaves along a twig: how far apart, and how far the leaves stand up from
## across the twig, in radians.
@export var leaf_gap := 0.06
@export var leaf_tilt := 0.6
@export var leaf_droop := 0.35
## How much larger the leaves get for each level of twigs that is left out far away.
@export var leaf_growth := 1.7

@export_group("Fir")
## Between two layers of branches, how many each has, how far they are from level, and how far
## out the lowest reach.
@export var whorl_gap := 0.4
@export_range(3, 12, 1) var whorl_count := 6.0
@export var whorl_uneven := 0.2
@export var skirt := 2.4
@export var first_whorl := 0.9
## How the lowest branches slope, up or down from the trunk, and how their tips lift.
@export var branch_slope := -0.35
@export var branch_lift := 0.1
@export var twig_gap := 0.11
## How steeply twigs hang to the sides of a branch.
@export var twig_droop := 0.25
@export var needle_size := 0.035

@export_group("Colours")
@export var bark_color := Color(0.42, 0.34, 0.26)
@export var bark_dark := Color(0.16, 0.12, 0.09)
@export_range(0.0, 0.3) var bark_depth := 0.12
## Leaves are between these two.
@export var leaf_color := Color(0.2, 0.34, 0.09)
@export var leaf_color_b := Color(0.42, 0.5, 0.14)
## Light that goes through a leaf.
@export var leaf_through := Color(0.55, 0.7, 0.15)
@export var leaf_through_energy := 1.8
@export_range(0.0, 1.0) var leaf_roughness := 0.45
@export var leaf_glow := Color(0.2, 0.9, 1.0)
@export var leaf_glow_energy := 0.0
## The crown's middle above the root and its half size, and how dark it is in there.
@export var crown_middle := Vector3(0, 5.5, 0)
@export var crown_half := Vector3(3, 3, 3)
@export_range(0.0, 1.0) var crown_dark := 0.6

@export_group("Wind")
## How far it bends the top and how far its waves push branches about, in metres, how far thin
## branches swing and leaves turn, in radians, and how fast all that goes; 0 stops it.
@export var wind_bend := 0.12
@export var wind_wave := 0.03
@export var wind_swing := 0.03
@export var wind_flutter := 0.25
@export var wind_rate := 1.0


func _init() -> void:
	free_standing = true
	max_steps = 48
	relaxation = 0.9


## The material for a box, with the pass for a camera inside it as its next_pass; null for any
## other mesh.
func material_for(mesh: Mesh) -> ShaderMaterial:
	if not mesh is BoxMesh:
		return null
	var mat := _pass(mesh, "")
	mat.next_pass = _pass(mesh, "_inside")
	return mat


func _pass(mesh: BoxMesh, which: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/tree_%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), which])
	for key in SAME:
		mat.set_shader_parameter(key, get(key))
	if field != null:
		mat.set_shader_parameter("field", field)
		mat.set_shader_parameter("field_trees", float(field_trees))
		mat.set_shader_parameter("field_texel", field_texel)
		mat.set_shader_parameter("field_size", Vector3(field.get_width(), field.get_height() / float(field_trees), field.get_depth()) * field_texel)
	mat.set_shader_parameter("hull_half", mesh.size * 0.5)
	mat.set_shader_parameter("tree_scale", mesh.size.y / hull_size.y)
	mat.set_shader_parameter("wind_speed", wind_rate)
	if kind == Kind.BROAD:
		mat.set_shader_parameter("crown_balls", balls())
	mat.set_shader_parameter("max_steps", max_steps)
	mat.set_shader_parameter("relaxation", relaxation)
	return mat


## The trunk of a tree in that box, for a collider: [its radius, its height]. The crown can be
## walked through.
func trunk_of(mesh: BoxMesh) -> Vector2:
	var s := mesh.size.y / hull_size.y
	return Vector2(trunk_radius * 1.2, trunk_length if kind == Kind.BROAD else tree_height * 0.7) * s


# By what they are made of: many trees of a scene share a preset.
static var _found_balls := {}


## The balls round a branch with 0, 1, 2 ... levels to come, for the shader: [how far up the
## middle is, the radius], for a branch of length 1. It follows branches at random, as
## tree_distance() draws them, and takes the smallest ball round all their tips. A few of the
## thousands may still reach out of it, and lose their last leaves there.
func balls() -> PackedVector2Array:
	const PATHS := 1500
	const LEVELS := 11
	var key := [fork_length, fork_tilt, fork_from, variety, upward, inward]
	if _found_balls.has(key):
		return _found_balls[key]
	var random := RandomNumberGenerator.new()
	random.seed = 7
	# For each level, the tips' places: up the first branch, and away from it.
	var tips: Array[PackedVector2Array] = []
	for i in LEVELS + 1:
		tips.append(PackedVector2Array([Vector2(0, 0)]))
	for k in PATHS:
		var at := Transform3D()
		# The first branch itself leans by any angle.
		var up := Vector3(0, 1, 0).rotated(Vector3.RIGHT, random.randf() * 1.3)
		var length := 1.0
		for i in LEVELS + 1:
			var tip := at * Vector3(0, length, 0)
			tips[i].append(Vector2(tip.y, Vector2(tip.x, tip.z).length()))
			var h := Vector3(random.randf(), random.randf(), random.randf())
			h = Vector3.ONE * 0.5 + (h - Vector3.ONE * 0.5) * variety
			var which := random.randi() % 3
			var order := (which + 0.5) / 3.0
			at = at.translated_local(Vector3(0, length * lerpf(fork_from, 0.97, order + (h.x - 0.5) / 3.0), 0))
			var turn := which * TAU / 3.0 + atan(1.1 * (random.randf() - 0.5))
			at = at.rotated_local(Vector3.UP, -turn)
			var tilt := fork_tilt * (1.4 - 0.8 * order + 0.7 * (h.y - 0.5))
			tilt *= lerpf(inward, 1.0, smoothstep(-0.5, 1.0, cos(turn)))
			var rise := (at.basis * Vector3(sin(tilt), cos(tilt), 0)).dot(up)
			tilt *= lerpf(1.0 - upward, 1.0, smoothstep(-0.3, 0.4, rise)) + wind_swing
			at = at.rotated_local(Vector3.BACK, -tilt)
			length *= fork_length * (0.75 + 0.5 * h.z)
	var balls := PackedVector2Array()
	var all := PackedVector2Array()
	for i in LEVELS + 1:
		# A branch's own tip counts too where others grow from it.
		all.append_array(tips[i])
		var best := Vector2(0, INF)
		for step in 41:
			var middle := step * 0.075
			var most := 0.0
			for tip in all:
				most = maxf(most, tip.distance_squared_to(Vector2(middle, 0)))
			if most < best.y:
				best = Vector2(middle, most)
		balls.append(Vector2(best.x, sqrt(best.y) + 0.02))
	_found_balls[key] = balls
	return balls
