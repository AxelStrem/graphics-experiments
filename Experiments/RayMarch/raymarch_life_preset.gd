@tool
class_name RayMarchLifePreset
extends RayMarchPreset
## A fern, a tendril, a creature or the like, marched like the fractals (sdf_life.gdshaderinc).
## It stands free in a box, on the middle of its floor, and moves. All sizes are in metres, for one
## as tall as `hull_size`; a box of another height scales it. To grow out of a wall, the box is
## turned so that its y axis points away from the wall.
##
## Of what RayMarchPreset has, it uses `max_steps`, `relaxation`, and `skin` on a CREATURE.

enum Kind { FERN, TENDRIL, VINE, BUDS, ROSETTE, CREATURE, CHAIN, HEAD }
## What a HEAD's first parts stand on: a dome, as a cauliflower's; a disc, as a sunflower's; or a ball or an egg, as a flower ball's
## and a pine cone's.
enum Body { DOME, DISC, BALL }
## What such a part is under its own parts: round, or a cup if it has a rim; a flower; or a cone's scale.
enum Part { ROUND, FLOWER, SCALE }
## What wears fur: a round body, a long one along an arm, a low cushion.
enum Fur { BALL, ARM, CUSHION }
## What a skin can have on it up close: the files in reliefs/, by these names.
enum Relief { NONE, PORES, BUDS, CRACKS }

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
## The same for a HEAD alone.
const HEAD_SAME: PackedStringArray = ["head_body", "head_middle", "head_core", "stalk_spread", "disc_radius", "disc_high", "disc_lean", "disc_florets", "disc_floret_size", "disc_open",
		"ball_radius", "ball_long", "ball_taper", "ball_parts", "ball_low", "ball_part_size", "ball_shrink", "ball_lean", "ball_turned",
		"part_form", "part_cut", "part_count", "part_low", "part_size", "part_off", "part_uneven", "part_core", "part_cup", "part_rim", "part_lobes", "head_levels"]
## What the picture of a bud or of a head's part goes by (raymarch_granule.gd).
const BUD_SHAPE: PackedStringArray = ["cone_slope", "bud_step", "bud_neighbours", "bud_size", "bud_upward", "bud_out", "bud_levels", "detail_levels"]
const HEAD_SHAPE: PackedStringArray = ["part_form", "part_cut", "part_count", "part_low", "part_size", "part_off", "part_uneven", "part_core", "part_cup", "part_rim", "part_lobes",
		"head_levels", "detail_levels"]
## The same as SAME for a CHAIN alone.
const CHAIN_SAME: PackedStringArray = ["spine_open", "spine_shut", "spine_radius", "spine_length", "spine_sway", "spine_waves",
		"spine_from", "spine_lean", "spine_bob", "spine_flat", "ring_count", "ring_shrink", "ring_high", "corner_high", "knob_high", "ring_round",
		"corner_count", "corner_fade", "thorn_high", "thorn_every", "spine_skin",
		"side_kind", "side_every", "side_where", "side_length", "side_rows", "side_angle", "side_lean",
		"curl_radius", "curl_spine", "curl_first", "curl_hand", "curl_count", "curl_small", "curl_levels",
		"fin", "head_kind", "head_size", "head_turn", "head_snout", "crown_count", "crown_length", "spine_bands", "glow_deep"]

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
## Seen from close by, a few rays first find how far the others may go at once (raymarch_first.gd). It saves a tenth to two fifths
## of the GPU time there, beside a wrap too, and fewer pieces go missing; `cost` and `holes` in tools/life_test.gd tell if it pays. Not for fur, nor
## for a CREATURE with a `skin`; those go without.
@export var first_pass := false

## Of a ROSETTE or a CREATURE: a small relief that repeats, and again on itself at smaller scales,
## for skin that would be smooth to the last pixel up close. Fur has none, and it is not meant for
## scales. It fades where its parts would be a few pixels wide, from about 1 m on in a picture 1080
## pixels high, and does not change the outline.
@export_group("Relief")
@export var relief := Relief.NONE
## How wide its picture is on the thing, in metres; about eight of its parts go side by side.
@export_range(0.005, 0.2, 0.001) var relief_wide := 0.04
@export_range(0.0, 2.0) var relief_steep := 1.0
## How dark its hollows are.
@export_range(0.0, 1.0) var relief_dark := 0.6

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
@export_range(0, 9, 1) var petal_rings := 7.0
@export_range(3, 60, 1) var petal_count := 5.0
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

## Of a HEAD: large heads on a dome, florets on a disc with petals round it (petal_rings of petal_count, 0 for none), or parts all over
## a ball or an egg, each made of parts that are made of parts. Lengths in metres. stalk_radius above 0 gives a dome's heads stalks,
## which meet at stalk_height, and a ball one stalk.
## body_color and body_tip_color are between and on top of the parts, leaf_other_color is what others of them have some of, and on
## a disc the shut ones; leaf_color and leaf_tip_color are the petals'.
@export_group("Head")
@export var head_body := Body.DOME
## Of a dome: how many heads, how far their middles are from the dome's, how large they are at 1 for as much room as each has, how much
## smaller some are, and down to which height on it they stand, from 1 at the top to -1.
@export_range(1, 16, 1) var dome_heads := 9
@export var dome_radius := 0.2
@export var dome_size := 1.0
@export_range(0.0, 0.8) var dome_uneven := 0.3
@export_range(-1.0, 0.9) var dome_low := -0.2
## The middle of the dome, the disc or the ball, and the radius of what fills the dome or the ball.
@export var head_middle := Vector3(0, 0.1, 0)
@export var head_core := 0.2
## How thick a stalk is at its head, against that.
@export var stalk_spread := 0.35
## Of a disc: its radius, how much higher its middle is, how far it leans to the front, in radians, its florets, and from which
## part of the way out on they are open.
@export var disc_radius := 0.3
@export var disc_high := 0.05
@export var disc_lean := 0.4
@export_range(20, 1200, 1) var disc_florets := 400.0
@export var disc_floret_size := 1.05
@export var disc_open := Vector2(0.35, 0.65)
## Of a ball: how far out its parts' middles are, how long it is along y against that, and how much narrower at its top.
@export var ball_radius := 0.2
@export_range(0.5, 2.5) var ball_long := 1.0
@export_range(-0.6, 0.6) var ball_taper := 0.0
## Its parts, as many as would cover all of it; down to which height on it they stand, from 1 at the top to -1; how large they are at
## 1 for as much room as each has, and how much smaller at the top.
@export_range(20, 1200, 1) var ball_parts := 120.0
@export_range(-1.0, 0.9) var ball_low := -0.95
@export var ball_part_size := 1.2
@export_range(0.0, 0.8) var ball_shrink := 0.0
## How far they lean to the top, in radians, and how much each is turned and moved its own way.
@export var ball_lean := 0.0
@export_range(0.0, 1.0) var ball_turned := 1.0
## What a part is under its own parts: part_cup is how much deeper its middle or what is round it is, part_rim how far its petals or
## its edge stand out, and part_lobes how many petals a flower has.
@export var part_form := Part.ROUND
## How far in the notches between a flower's petals go; or how long a scale is, against its width.
@export_range(0.1, 1.0) var part_cut := 0.45
## How many parts a part has, as many as would cover a whole ball; down to which height on it they stand; how large they are; how far
## off their places; and how much smaller some are.
@export_range(12, 200, 1) var part_count := 60.0
@export_range(-0.9, 0.9) var part_low := -0.35
@export var part_size := 1.2
@export_range(0.0, 0.4) var part_off := 0.15
@export_range(0.0, 0.8) var part_uneven := 0.3
## The ball between them, against the part.
@export_range(0.3, 1.0) var part_core := 0.8
## A floret's cup: how deep its bottom is, how high its rim, and how many lobes that has. A rim of 0 for none.
@export var part_cup := 0.0
@export var part_rim := 0.0
@export_range(3, 12, 1) var part_lobes := 5.0
## How often a part is made of parts.
@export_range(1, 5) var head_levels := 3.0

## Of a CHAIN: a body of rings, whose two halves grow from one place, the hip, to the head and to the tail. Lengths in metres.
## body_color and body_tip_color are the body's, stem_tip_color is on its ridges, leaf_other_color in its bands, leaf_color
## and leaf_tip_color are of what grows on it, and glow_color is the eyes' too.
@export_group("Chain")
## How far each of its arcs bends, open and shut, in radians, less than 3: six to the head, then six to the tail.
@export var spine_open := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
@export var spine_shut := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
## How thick it is at the arcs' ends, the hip first: seven to the head, then seven to the tail.
@export var spine_radius := PackedFloat32Array([0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05])
## Of the head's half and the tail's: its length, each arc's length against the one before, and how much of life_sway it
## has. A length of 0 leaves a half out; its bends still shape the smaller chains, if curl_spine says so.
@export var spine_length := Vector2(0.5, 0.5)
@export var spine_shrink := Vector2(0.85, 0.75)
@export var spine_sway := Vector2(1, 1)
@export var spine_waves := 0.7
## Where the hip is, along x and how high, and how far it leans to x, in radians.
@export var spine_from := Vector2(0, 0.5)
@export var spine_lean := 0.0
@export var spine_bob := 0.0
## Its width against its depth at the hip.
@export_range(0.5, 1.6) var spine_flat := 1.0
## Rings on each half, and how far apart the last are against the first.
@export var ring_count := Vector2(12, 26)
@export var ring_shrink := Vector2(0.6, 0.2)
## How far rings, ridges along the corners, and knobs where both meet stand out, against the radius.
@export_range(0.0, 0.4) var ring_high := 0.08
@export_range(0.0, 0.4) var corner_high := 0.1
@export_range(0.0, 0.6) var knob_high := 0.2
## From sharp edges to round waves.
@export_range(0.0, 1.0) var ring_round := 0.0
## An even number; every other corner goes away along the tail, by corner_fade.
@export_range(2, 24, 2) var corner_count := 8.0
@export_range(0.0, 1.0) var corner_fade := 1.0
@export var thorn_high := 0.0
@export_range(1, 8, 1) var thorn_every := 1.0
## What its skin has up close.
@export_enum("Warts", "Growth lines") var spine_skin := 0
@export var spine_bands := 0.0
## Whether the knobs glow, 0, or the hollows between the rings, 1.
@export_range(0.0, 1.0) var glow_deep := 0.0
## What grows at the rings, on every side_every-th one, where along the head's half (x to y) and the tail's (z to w), and how
## long the first and the last are.
@export_enum("Nothing", "Curled chains", "Leaves", "Legs") var side_kind := 0
@export_range(1, 8, 1) var side_every := 1.0
@export var side_where := Vector4(0, 1, 0, 1)
@export var side_length := Vector2(0.3, 0.1)
## One row, two that mirror each other, or four, two more of them on the other side; how far round from the front, in radians, and how far they lean to the end.
@export_range(1, 4, 1) var side_rows := 1.0
@export var side_angle := PI
@export var side_lean := 0.0
## Curled chains are the end of a spine of the large one again, from an arc on: 0 the head's, 1 the tail's. The radius is against the length.
@export var curl_radius := Vector2(0.09, 0.02)
@export_range(0, 1) var curl_spine := 1
@export_range(0, 5) var curl_first := 2
@export_range(-1, 1, 2) var curl_hand := 1.0
## How many smaller ones are on each, how large against it, and how often again.
@export var curl_count := 9.0
@export_range(0.0, 0.8) var curl_small := 0.4
@export_range(0, 2) var curl_levels := 1
## A fin along the back of the head's half: how high, and from where to where along it.
@export var fin := Vector3(0, 0.1, 0.5)
@export_enum("None", "Seahorse", "Crawler", "Ammonite") var head_kind := 0
@export var head_size := 0.1
## How far it is turned down from the neck's direction, in radians.
@export var head_turn := 1.4
@export var head_snout := 1.0
## The arms round an ammonite's mouth.
@export_range(0, 24, 1) var crown_count := 10.0
@export var crown_length := 0.3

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
	var suffix := _skinned()
	if can_wrap():
		suffix += "_wrap"
	if can_have_first_pass():
		suffix += "_first"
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


## The material that draws the picture that stands for it far away, for a RayMarchImpostors.
func capture_material(mesh: BoxMesh) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/capture_%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), _skinned()])
	_tell(mat, mesh)
	mat.set_shader_parameter("max_steps", max_steps)
	return mat


func can_wrap() -> bool:
	return wrap_texels > 1 and (kind == Kind.FERN or kind == Kind.TENDRIL or kind == Kind.BUDS or kind == Kind.CHAIN or kind == Kind.CREATURE and fur_length <= 0.0)


func can_have_first_pass() -> bool:
	return first_pass and _skinned() == ""


## The material that draws its first pass, for a RayMarchFirst; null where there is none.
func first_material(mesh: BoxMesh) -> ShaderMaterial:
	return _first_material(mesh, "") if can_have_first_pass() else null


func _first_material(mesh: BoxMesh, suffix: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("%s/first_%s%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), suffix])
	_tell(mat, mesh)
	return mat


## Whether its parts are all alike, so that one picture may stand for them (raymarch_granule.gd).
func can_have_granules() -> bool:
	return kind == Kind.BUDS or kind == Kind.HEAD


## What draws that picture, and the parameters it goes by: a thing with others needs another picture.
func granule_draw_shader() -> Shader:
	return load("res://Experiments/RayMarch/granule_%s_draw.gdshader" % (Kind.keys()[kind] as String).to_lower())


func granule_shape() -> PackedStringArray:
	return HEAD_SHAPE if kind == Kind.HEAD else BUD_SHAPE


## The shader that reads that picture, and the one for a camera inside.
func granule_shader(inside: bool) -> Shader:
	return load("%s/life_%s_granule%s.gdshader" % [RayMarchSolid.SHADERS, (Kind.keys()[kind] as String).to_lower(), "_inside" if inside else ""])


## The material that draws its first pass by that picture.
func granule_first_material(mesh: BoxMesh) -> ShaderMaterial:
	return _first_material(mesh, "_granule")


func has_fur() -> bool:
	return kind == Kind.CREATURE and fur_length > 0.0


## What a shader's name has for the skin.
func _skinned() -> String:
	if has_fur():
		return ["_fur", "_fur_arm", "_fur_flat"][fur_shape]
	return "_" + RayMarchSolid.FAMILIES[skin.family] if kind == Kind.CREATURE and skin != null else ""


## What its shape and pose go by, and its colours.
func _tell(mat: ShaderMaterial, mesh: BoxMesh) -> void:
	for key in SAME:
		mat.set_shader_parameter(key, get(key))
	if kind == Kind.CHAIN:
		for key in CHAIN_SAME:
			mat.set_shader_parameter(key, get(key))
		mat.set_shader_parameter("spine_starts", _spine_starts())
	if kind == Kind.HEAD:
		for key in HEAD_SAME:
			mat.set_shader_parameter(key, get(key))
		var places := _head_places()
		mat.set_shader_parameter("head_count", places.size())
		var reach := 0.0
		for place in places:
			reach = maxf(reach, Vector3(place.x, place.y - stalk_height, place.z).length() + stalk_spread * place.w)
		mat.set_shader_parameter("stalk_reach", maxf(reach, stalk_height + 1.25 * stalk_radius))
		places.resize(16)
		mat.set_shader_parameter("head_places", places)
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
	if relief != Relief.NONE and (kind == Kind.ROSETTE or kind == Kind.CREATURE and not has_fur()):
		mat.set_shader_parameter("relief_map", load("res://Experiments/RayMarch/reliefs/%s.res" % (Relief.keys()[relief] as String).to_lower()))
		mat.set_shader_parameter("relief_levels", 3)
		for key: String in ["relief_wide", "relief_steep", "relief_dark"]:
			mat.set_shader_parameter(key, get(key))
	mat.set_shader_parameter("hull_half", mesh.size * 0.5)
	mat.set_shader_parameter("life_scale", mesh.size.y / hull_size.y)
	mat.set_shader_parameter("life_speed", life_rate)
	mat.set_shader_parameter("relaxation", relaxation)


## The part in that box that stops a player: [its radius, its height], 0 for none.
func trunk_of(mesh: BoxMesh) -> Vector2:
	return solid_part * mesh.size.y / hull_size.y


## Of a CHAIN: how far along each spine its 6 arcs start, and its end, as parts of its length.
func _spine_starts() -> PackedFloat32Array:
	var starts := PackedFloat32Array()
	for shrink: float in [spine_shrink.x, spine_shrink.y]:
		var whole := 0.0
		for i in 6:
			whole += pow(shrink, i)
		var along := 0.0
		for i in 7:
			starts.append(along / whole)
			along += pow(shrink, i)
	return starts


## Of a HEAD on a dome: its heads, each a middle and a radius, on the golden-angle spiral, uneven by life_seed. None on a disc or a ball.
func _head_places() -> PackedVector4Array:
	var places := PackedVector4Array()
	if head_body != Body.DOME:
		return places
	var random := RandomNumberGenerator.new()
	random.seed = life_seed
	# As many as would cover the whole ball.
	var whole := dome_heads * 2.0 / (1.0 - dome_low)
	var gap := sqrt(4.0 * PI / whole)
	for n in dome_heads:
		var up := 1.0 - (2.0 * n + 1.0) / whole
		var angle := n * 2.39996323 + 0.5 * life_variety * random.randf_range(-1, 1) * gap
		var across := sqrt(maxf(1.0 - up * up, 0.0))
		var radius := dome_size * 0.5 * gap * dome_radius * (1.0 - dome_uneven * random.randf())
		# Larger ones stand out further, or all would end on one ball.
		var far := dome_radius * (1.0 + 0.25 * life_variety * random.randf_range(-1, 1))
		var place := head_middle + Vector3(cos(angle) * across, up, sin(angle) * across) * far
		places.append(Vector4(place.x, place.y, place.z, radius))
	return places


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
