@tool
class_name RayMarchLifePreset
extends RayMarchPreset
## A fern, a tendril, a creature or the like, marched like the fractals (sdf_life.gdshaderinc).
## It stands free in a box, on the middle of its floor, and moves. All sizes are in metres, for one
## as tall as `hull_size`; a box of another height scales it. To grow out of a wall, the box is
## turned so that its y axis points away from the wall.
##
## Of what RayMarchPreset has, it uses `max_steps`, `relaxation`, and `skin` on a CREATURE.

enum Kind { FERN, TENDRIL, VINE, BUDS, ROSETTE, CREATURE }
## What wears fur: a round body, a long one along an arm, a low cushion.
enum Fur { BALL, ARM, CUSHION }

## Exported here as they are in the shader, by these names: material_for() hands them over.
const SAME: PackedStringArray = ["life_seed", "life_variety", "life_sway", "open_near", "open_far", "open_least", "open_most",
		"leaf_size", "leaf_width", "leaf_gap", "leaf_thick",
		"arm_count", "arm_rings", "arms_asked", "arm_length", "arm_inner", "arm_radius", "arm_from", "arm_lean", "arm_upright", "arm_bend",
		"arm_curl", "arm_curl_from", "arm_curl_open", "arm_shrink", "arm_waves",
		"frond_width", "frond_bare", "leaflets", "leaflet_lean", "leaflet_droop",
		"body_half", "body_height", "body_bell", "body_thick", "body_ribs", "body_rib", "body_pulse", "body_bob", "body_blend", "arm_detail", "body_detail",
		"scale_count", "scale_row", "scale_tilt", "scale_point", "scale_keel", "scale_crest", "scale_rings", "scale_bands", "scale_shine", "scale_shine_color",
		"fur_length", "fur_flat", "fur_count", "fur_thick", "fur_comb", "fur_curl", "fur_clump", "fur_clump_size", "fur_wave", "fur_under",
		"fur_shine", "fur_gloss", "eye_size", "eye_place", "fur_bands", "fur_tuft",
		"column", "vine_height", "vine_rise", "vine_strands", "vine_radius", "vine_wander", "vine_off",
		"cone_length", "bud_step", "bud_size", "bud_upward", "bud_out", "bud_levels",
		"petal_rings", "petal_count", "petal_length", "petal_inner", "petal_width", "petal_thick", "petal_closed", "petal_open",
		"petal_bend", "petal_cup", "petal_full", "stalk_height", "stalk_radius", "middle_size",
		"stem_color", "stem_tip_color", "leaf_color", "leaf_tip_color", "leaf_other_color", "leaf_other", "body_color", "body_tip_color",
		"through_color", "through_energy", "life_roughness", "glow_color", "glow_energy", "glow_spots", "glow_rest",
		"shadow_push", "ao_reach", "detail_levels"]

@export var kind := Kind.FERN
## The box it needs. Its real size is the mesh's.
@export var hull_size := Vector3(2, 2, 2)
## Another number is another one of its kind; FractalObject.pattern_seed adds to it.
@export var life_seed := 1
## How much its parts differ from each other.
@export_range(0.0, 1.0) var life_variety := 0.5
## How far it moves by itself, in radians for its arms and petals, and how fast; 0 stops it.
@export var life_sway := 0.1
@export var life_rate := 1.0
## The part of it that stops a player, for a collider: its radius and height; 0 for none.
@export var solid_part := Vector2.ZERO

## Ever finer leaflets, teeth, veins, cells, buds, suckers and small arms for a camera a step away or less: how many
## levels of them (sdf_detail.gdshaderinc). 0 for none.
@export_range(0, 4) var detail_levels := 3.0
## Points along the longest side, at most, of a grid that is drawn anew each frame and says where the box is
## empty, so that rays cross that cheaply (raymarch_wrap.gd). The picture is as good as without. 0 for none, 64 to use it. For a
## FERN, TENDRIL, BUDS and a CREATURE without fur; the others go without. It pays for what is spread out, with arms, and not for the compact.
@export_range(0, 128, 1) var wrap_texels := 0

@export_group("Opening")
## It is as open as open_most with the camera open_near metres away, and as open_least from
## open_far on. With open_near the larger, it shuts when one comes close. Both 0: always open_most.
@export var open_near := 0.0
@export var open_far := 0.0
@export_range(0.0, 1.0) var open_least := 0.0
@export_range(0.0, 1.0) var open_most := 1.0

## Of a FERN, TENDRIL or CREATURE. Radii and leaves are parts of an arm's length.
@export_group("Arms")
## How many in a ring, and how many rings, each arm_inner as long as the one outside it.
@export_range(1, 24, 1) var arm_count := 9.0
@export_range(1, 3, 1) var arm_rings := 1.0
## How many arms of each ring the formula asks for every place. With 3, fewer pieces of them go missing close up where
## arms slant and cross, for about an eighth more GPU time there: `holes` in tools/life_test.gd tells if it pays.
@export_range(2, 3, 1) var arms_asked := 2
@export var arm_length := 1.0
@export var arm_inner := 0.7
## The radius at the root and at the tip.
@export var arm_radius := Vector2(0.012, 0.003)
## Where they grow from: how far from the axis, and how high, in metres.
@export var arm_from := Vector2(0.02, 0.0)
## How far they lean out at the root, in radians: more than PI / 2 hangs. And how much less in each
## ring further in.
@export var arm_lean := 0.5
@export var arm_upright := 0.25
## How far an open one bends outwards in all, and a closed one inwards in each of its 6 arcs, 3 at
## most, from which part of its length on; and what is left of that at the tip of an open one.
@export var arm_bend := 1.2
@export var arm_curl := 2.3
@export_range(0.0, 1.0) var arm_curl_from := 0.35
@export_range(0.0, 1.0) var arm_curl_open := 0.0
## Each arc's length against the one before: how fast a curled tip gets narrower.
@export_range(0.5, 0.95) var arm_shrink := 0.8
@export var arm_waves := 0.7

## Of a TENDRIL and a VINE: for a tendril in parts of its length, for a vine in metres.
@export_group("Leaves")
@export var leaf_size := 0.1
@export_range(0.05, 0.45) var leaf_width := 0.25
@export var leaf_gap := 0.1
@export var leaf_thick := 0.004

@export_group("Fern")
@export var frond_width := 0.17
@export var frond_bare := 0.14
@export var leaflets := 22.0
@export var leaflet_lean := 0.35
@export var leaflet_droop := 0.6

@export_group("Creature")
@export var body_half := Vector2(0.3, 0.4)
@export var body_height := 0.4
## A bell that hangs in the air, instead of a column.
@export var body_bell := false
@export var body_thick := 0.03
@export var body_ribs := 16.0
@export var body_rib := 0.012
@export var body_pulse := 0.06
@export var body_bob := 0.0
## How wide the arms melt into it.
@export var body_blend := 0.08
## What grows on its arms and on its body up close, as many times over as detail_levels says. Canals
## are a net that shows in the light going through. A `skin` gets more of its own folds instead.
@export_enum("Suckers", "Warts", "Small arms", "Scales") var arm_detail := 0
@export_enum("Canals", "Warts", "Suckers", "Scales") var body_detail := 0

## Of a CREATURE with scales, which overlap like the tiles of a roof. Sizes are against a scale's width.
@export_group("Scales")
## How many go round an arm, and round the body: whole numbers. Fewer are larger.
@export var scale_count := Vector2(16, 24)
## How far one row is from the next.
@export_range(0.3, 1.2) var scale_row := 0.55
## How far their free ends are lifted, as the sine of the angle.
@export_range(0.0, 0.6) var scale_tilt := 0.22
## From a round end to a pointed one.
@export_range(0.0, 1.0) var scale_point := 0.3
## The height of the ridge down the middle of each.
@export_range(0.0, 0.1) var scale_keel := 0.04
## How much more those along an arm's outer side are lifted, as a crest.
@export_range(0.0, 3.0) var scale_crest := 0.0
## What is on each up close: from small scales, 0, to the rings it grew by, 1.
@export_range(0.0, 1.0) var scale_rings := 0.0
## How many bands of the other colour are along an arm or the body; 0 gives each scale some of it by chance.
@export var scale_bands := 0.0
## How far the colour changes where one looks along the scales, and to which.
@export_range(0.0, 1.0) var scale_shine := 0.0
@export var scale_shine_color := Color(0.1, 0.7, 0.6)

## Of a CREATURE: with a fur_length it has hairs all over, and is what fur_shape says. Lengths in metres.
@export_group("Fur")
## BALL is a round body with two eyes, body_half and body_height of the group above.
## ARM is a long one that lies along the first arm's spine, with arm_lean 90 degrees and the numbers arm_length,
## arm_radius, arm_from and arm_shrink. body_half is half its head. life_sway is the slope of the arm_waves that run
## through it, and arm_curl how far the head is lifted when open, from arm_curl_from on.
## CUSHION is moss or the like on the ground: body_half is its radius and its height, life_variety how uneven it is.
@export var fur_shape := Fur.BALL
## The longest hairs, and what is left of that on one that is shut.
@export_range(0.0, 0.5) var fur_length := 0.0
@export_range(0.0, 1.0) var fur_flat := 0.6
## How many hairs there are along a quarter of the way round, and a hair's radius at its root against the way
## from one to the next.
@export_range(20, 600) var fur_count := 160.0
@export_range(0.02, 0.3) var fur_thick := 0.14
## Where the hairs are combed to, and how far their tips go there, against their length.
@export var fur_comb := Vector3(0, -0.7, 0)
@export_range(0.0, 1.0) var fur_curl := 0.3
## How much the tips gather in clumps, and how far one is from the next.
@export_range(0.0, 1.0) var fur_clump := 0.6
@export var fur_clump_size := 0.07
## How far waves of wind move the tips, against their length.
@export_range(0.0, 0.6) var fur_wave := 0.15
## How dense the short soft hair between the roots is.
@export_range(0.0, 1.0) var fur_under := 0.5
## The light that runs along the hairs: how strong, and how narrow.
@export_range(0.0, 1.0) var fur_shine := 0.3
@export var fur_gloss := 40.0
## An eye's radius, and how far to the side and up from the front they are, in radians. Their colour is glow_color.
@export var eye_size := 0.06
@export var eye_place := Vector2(0.36, 0.25)
## Of an ARM: rings of longer hair in leaf_other_color, how many along it, and how much shorter it is between them.
@export var fur_bands := 0.0
@export_range(0.0, 1.0) var fur_tuft := 0.0

@export_group("Vine")
## Half the column's size along x and z less its edges' rounding, and that: 0, 0 and the radius
## for a round one.
@export var column := Vector3(0, 0, 0.5)
@export var vine_height := 4.0
@export var vine_rise := 2.0
@export_range(2, 12, 2) var vine_strands := 4.0
@export var vine_radius := Vector2(0.045, 0.012)
@export var vine_wander := 0.08
@export var vine_off := 0.02

@export_group("Buds")
## Half the angle at the cone's tip, in degrees, and its length from the tip to the rim.
@export_range(10, 85) var cone_angle := 37.0
@export var cone_length := 1.0
## How much nearer to the tip each bud is than the last, as a logarithm.
@export var bud_step := 0.05
@export var bud_size := 0.27
@export var bud_upward := 0.35
@export var bud_out := 0.2
## How often a bud is made of buds.
@export_range(1, 4) var bud_levels := 3.0

@export_group("Rosette")
@export_range(1, 9, 1) var petal_rings := 7.0
@export_range(3, 12, 1) var petal_count := 5.0
@export var petal_length := 0.5
@export var petal_inner := 0.35
@export var petal_width := 0.26
@export var petal_thick := 0.05
## How far the innermost and the outermost lean out, in radians, closed and open; how far they bend
## inwards, if less than 0, closed and open.
@export var petal_closed := Vector2(0.02, 0.25)
@export var petal_open := Vector2(0.15, 1.25)
@export var petal_bend := Vector2(-0.6, -0.5)
@export var petal_cup := 0.8
@export var petal_full := 0.6
@export var stalk_height := 0.05
@export var stalk_radius := 0.03
@export var middle_size := 0.05

@export_group("Colours")
@export var stem_color := Color(0.34, 0.28, 0.14)
@export var stem_tip_color := Color(0.42, 0.52, 0.16)
## Leaves and arms, from the root to the tip, and what others of them have some of.
@export var leaf_color := Color(0.15, 0.35, 0.08)
@export var leaf_tip_color := Color(0.4, 0.55, 0.15)
@export var leaf_other_color := Color(0.3, 0.4, 0.1)
@export_range(0.0, 1.0) var leaf_other := 0.5
@export var body_color := Color(0.6, 0.3, 0.3)
@export var body_tip_color := Color(0.9, 0.6, 0.5)
## Light that goes through what is thin.
@export var through_color := Color(0.5, 0.7, 0.1)
@export var through_energy := 1.0
@export_range(0.0, 1.0) var life_roughness := 0.5
## Spots that glow, how many along an arm or leaf, and what stays between two pulses.
@export var glow_color := Color(0.2, 0.9, 1.0)
@export var glow_energy := 0.0
@export var glow_spots := 9.0
@export_range(0.0, 1.0) var glow_rest := 0.25
## How far it looks for what shades a place, and how far its shadow starts behind it, in metres.
@export var ao_reach := 0.12
@export var shadow_push := 0.02


func _init() -> void:
	free_standing = true
	max_steps = 64
	# 1.0 is faster, and right for forms whose distance is never too long: `still` in tools/life_test.gd tells.
	relaxation = 0.85


## The material for a box, with the pass for a camera inside it as its next_pass; null for any
## other mesh.
func material_for(mesh: Mesh) -> ShaderMaterial:
	if not mesh is BoxMesh:
		return null
	var mat := _pass(mesh, "")
	if mat != null:
		mat.next_pass = _pass(mesh, "_inside")
	return mat


func _pass(mesh: BoxMesh, which: String) -> ShaderMaterial:
	var suffix: String = ["_fur", "_fur_arm", "_fur_flat"][fur_shape] if kind == Kind.CREATURE and fur_length > 0.0 else _skinned()
	if can_wrap():
		suffix += "_wrap"
	var path := "%s/life_%s%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), suffix, which]
	if not ResourceLoader.exists(path):
		push_error("RayMarchLifePreset: no shader %s: add it to tools/gen_shaders.py" % path)
		return null
	var mat := ShaderMaterial.new()
	mat.shader = load(path)
	_tell(mat, mesh)
	mat.set_shader_parameter("max_steps", max_steps)
	return mat


## The material that draws the wrap, for a RayMarchWrap; null where there is none.
func wrap_material(mesh: BoxMesh) -> ShaderMaterial:
	if not can_wrap():
		return null
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/wrap_%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), _skinned()])
	_tell(mat, mesh)
	return mat


## The material that draws the picture that stands for it far away, for a RayMarchImpostors; null where there is none.
func capture_material(mesh: BoxMesh) -> ShaderMaterial:
	if not can_impostor():
		return null
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/capture_%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), _skinned()])
	_tell(mat, mesh)
	mat.set_shader_parameter("max_steps", max_steps)
	return mat


## A vine is one with its column, and fur has a light of its own.
func can_impostor() -> bool:
	return kind != Kind.VINE and fur_length <= 0.0


func can_wrap() -> bool:
	return wrap_texels > 1 and (kind == Kind.FERN or kind == Kind.TENDRIL or kind == Kind.BUDS or kind == Kind.CREATURE and fur_length <= 0.0)


## What a shader's name has for the skin.
func _skinned() -> String:
	return "_" + RayMarchSolid.FAMILIES[skin.family] if kind == Kind.CREATURE and skin != null else ""


## What its shape and pose go by, and its colours.
func _tell(mat: ShaderMaterial, mesh: BoxMesh) -> void:
	for key in SAME:
		mat.set_shader_parameter(key, get(key))
	if kind == Kind.BUDS:
		mat.set_shader_parameter("cone_slope", Vector2.from_angle(PI / 2 - deg_to_rad(cone_angle)))
		mat.set_shader_parameter("bud_neighbours", _neighbours())
	if kind == Kind.CREATURE and skin != null:
		mat.set_shader_parameter("skin_cell", skin.cell)
		mat.set_shader_parameter("skin_depth", skin.shell_depth)
		mat.set_shader_parameter("skin_iterations", float(skin.iterations))
		mat.set_shader_parameter("skin_scale", skin.fold_scale)
		mat.set_shader_parameter("skin_offset", skin.fold_offset)
		mat.set_shader_parameter("skin_rotation", Basis.from_euler(skin.fold_rotation * (PI / 180.0)))
		mat.set_shader_parameter("skin_min_radius2", skin.min_radius * skin.min_radius)
	mat.set_shader_parameter("hull_half", mesh.size * 0.5)
	mat.set_shader_parameter("life_scale", mesh.size.y / hull_size.y)
	mat.set_shader_parameter("life_speed", life_rate)
	mat.set_shader_parameter("relaxation", relaxation)


## The part in that box that stops a player: [its radius, its height], 0 for none.
func trunk_of(mesh: BoxMesh) -> Vector2:
	return solid_part * mesh.size.y / hull_size.y


## Which steps along the golden-angle spiral lead from a bud to its two nearest neighbours: two
## Fibonacci numbers, one after the other, whose spirals are the ones the eye sees.
func _neighbours() -> Vector2:
	var golden := 2.39996323
	var least := INF
	var best := Vector2(1, 2)
	var a := 1
	var b := 2
	while b < 150:
		var longest := 0.0
		for n: int in [a, b]:
			var across := (n * golden / TAU - roundf(n * golden / TAU)) * TAU * sin(deg_to_rad(cone_angle))
			longest = maxf(longest, Vector2(across, n * bud_step).length())
		if longest < least:
			least = longest
			best = Vector2(a, b)
		var next := a + b
		a = b
		b = next
	return best
