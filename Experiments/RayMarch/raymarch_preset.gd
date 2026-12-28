@tool
class_name RayMarchPreset
extends Resource
## How a solid's surface is made fractal: the fold family and its coefficients, in metres
## and independent of the solid. RayMarchSolid.material_for() fits it to a mesh.

## BULB, JULIA and KLEINIAN are sets of their own (sdf_sets.gdshaderinc), for a wall's cells
## or standing free. PATH, a tube along `path`, stands free only, and so do those that look the
## same through no mirror, which a wall's cells would give them: SEAHORSE, flat Julia sets
## stacked up, UNEVEN, another fold at each level, SPIRAL, beads along a spiral that are such
## spirals themselves, and CHAIN, circles that touch and spirals between them.
enum Family { MENGER, KALEIDO, BOXSPHERE, BULB, JULIA, KLEINIAN, PATH, SEAHORSE, UNEVEN, SPIRAL, CHAIN }
## Which mirrors the cells are seen through (sdf_mappings.gdshaderinc). GRID: cells mirrored
## into each other. REPEAT: the same, not mirrored. WEDGES: a kaleidoscope round the y axis.
## POLYHEDRAL: one round the centre, with a polyhedron's mirrors. SURFACE: layers that follow
## the solid's surface and mirror at it; a cone, torus or prism gets GRID instead.
enum Mapping { GRID, REPEAT, WEDGES, POLYHEDRAL, SURFACE }
enum Mirrors { TETRAHEDRON = 3, OCTAHEDRON = 4, ICOSAHEDRON = 5 }
## A level of UNEVEN. BOX: the Mandelbox's. SURF: the same, with one side left open. POWER: the
## Mandelbulb's. MIRROR: a mirror in one plane.
enum Level { BOX, SURF, POWER, MIRROR }
enum ColorMode { TRAPS, PALETTE, BANDS }

@export var family := Family.MENGER
@export_range(0, 12) var iterations := 6
## Each iteration's scale. The Mandelbox (BOXSPHERE) also takes negative ones. A set of its
## own has none: there it only says how much finer each iteration's detail is than the last's,
## to know which are too small to see.
@export var fold_scale := 3.0
## For BULB the power, and what is added to its two angles; for JULIA the constant, along the
## upright axis, across it, and out of the slice; for KLEINIAN the box it folds in. For SEAHORSE
## the constant halfway up, and how far the slices turn, in radians for a unit of height; for
## UNEVEN the box of its folds; for SPIRAL the turn from one bead to the next, in radians, how
## large that is beside the last, and how far the spiral is drawn out; for CHAIN the two parts
## of its number, and half the depth of what it repeats.
@export var fold_offset := Vector3.ONE
## Euler angles, in degrees, turned before each iteration's folds.
@export var fold_rotation := Vector3.ZERO
## The sphere fold's inner radius (BOXSPHERE), or the sphere's that turns inside out (KLEINIAN).
@export var min_radius := 0.5
## Half a cell's size, in metres; smaller on a solid too thin for it.
@export var cell := 1.25
## How deep the carving goes, in metres; less on a thin solid.
@export var shell_depth := 0.6
## Carve the fractal out, instead of keeping it and carving away what is around it.
@export var carve_fractal := false
## Below 1 where the distance is an estimate (BOXSPHERE), or rays step over thin parts.
@export_range(0.1, 1.0) var relaxation := 1.0
@export var max_steps := 96

@export_group("Set")
## How much of a set of its own a cell shows, or the whole hull if it stands free: half the
## width in the set's units.
@export var set_zoom := 1.25
## Nothing is carved: the set stands free inside a box or sphere, of which nothing is left.
## `cell`, `shell_depth`, the mapping, and what a drift does beyond the folds' rotation and
## offset and the palette, mean nothing then.
@export var free_standing := false
## The field that tools/bake_paths.gd baked, and the tube's radius, as a part of the hull's
## half size where it is thickest (PATH): 0.02 at most, or the strands grow into each other, but
## for a field that was baked for a thicker one. BULB and JULIA can have a path beside the set.
@export var path: RayMarchField
@export var path_radius := 0.02
## Light running along the path, from the crease's: how many, how much of the path each
## takes, and how many places a minute it moves on.
@export var run_count := 1.0
@export_range(0.0, 1.0) var run_length := 0.3
@export var run_rate := 0.0
## How far the palette and the lights move on from the first line of a path to its last.
@export var line_phase := 0.0
## A path beside a set (BULB or JULIA, without a skin or a warp): how large it is, 1 for the
## whole hull; how wide the two melt, 0 for not at all; how much wider than the tube the channel
## is that it lies in, 0 for none; and how far on in the palette it is.
@export var path_scale := 0.8
@export var path_blend := 0.0
@export var path_channel := 0.0
@export var path_phase := Vector3.ZERO
## A free set's surface can be carved as a wall is, by the folds of another preset with its
## cell and shell_depth in metres. Of its colours nothing is used.
@export var skin: RayMarchPreset
## A free set can melt into a rounded box: its centre, its half size without the rounding,
## that, and how wide the two melt, as parts of the hull's half size. 0 for none.
@export var core_center := Vector3.ZERO
@export var core_half := Vector3.ZERO
@export var core_round := 0.3
@export var core_blend := 0.0

## Space is bent by three waves before the set is asked, for a free one that has a _warp shader
## and no skin: how far they push and how many radians the longest goes through, both for half
## the hull; a seed for where they begin; and how many times a minute they go by.
@export var warp_height := 0.0
@export var warp_waves := 3.0
@export var warp_seed := 0
@export var warp_rate := 0.0
## In place of the waves, an attractor's flow carries each point along for this long, less than 0
## for backwards (BULB and JULIA). Past 1.5 the steps get short. The rest of the above goes for it.
@export var flow_time := 0.0

@export_group("Uneven sets")
## SEAHORSE: how the constant moves with each unit of height, and with its square; half the
## height, in the set's units; how long the slices stay wide, 2 for an egg, and how
## wide they are at the ends; and how many of the levels there are at the foot, few for a stout
## trunk that splits on its way up.
@export var stack_path := Vector2.ZERO
@export var stack_bend := Vector2.ZERO
@export var stack_height := 1.4
@export var stack_round := 4.0
@export_range(0.05, 1.0) var stack_tip := 0.5
@export_range(0, 12) var stack_foot := 12.0
## UNEVEN: the kinds of its levels, begun again after the last.
@export var level_kinds: Array[Level] = [Level.BOX]
## The turn and the shift of each level are drawn from the seed; the variety says how large they
## are (UNEVEN), or how differently a SPIRAL's beads are turned, from 0 to 1.
@export var level_seed := 1
@export_range(0.0, 1.0) var level_variety := 0.5
## The power of its POWER levels.
@export var level_power := 3.0
## SPIRAL: how thick the stem under the beads is, and the part of the beads left whole.
@export var spiral_stem := 0.06
@export_range(0.0, 1.0) var spiral_whole := 0.0
## CHAIN: the ball whose mirror picture is seen, its middle and its radius.
@export var chain_center := Vector3(0.0, 1.0, 0.0)
@export var chain_radius := 1.0

@export_group("Mapping")
@export var mapping := Mapping.GRID
## How many wedges (WEDGES, and SURFACE on a column or capsule).
@export_range(2, 48) var sectors := 8
## Whose mirrors (POLYHEDRAL, and SURFACE on a sphere).
@export var mirrors := Mirrors.ICOSAHEDRON

@export_group("Motion")
## Turns the folds' rotation further, in degrees a second.
@export var spin_speed := 0.0
@export var spin_axis := Vector3.UP
## Swings fold_offset by breathe_amount to each side, this many times a minute.
@export var breathe_rate := 0.0
@export var breathe_amount := Vector3.ZERO

## The drift: one number for each ray, which pushes the pattern away from what is set above
## (sdf_drift.gdshaderinc). These are where it comes from, added up. A prefab ignores it.
@export_group("Drift")
## How fast it grows with the distance from the camera, a metre, from drift_near on.
@export var drift_distance := 0.0
@export var drift_near := 2.0
## A smooth noise over the surface, drift_noise_size metres wide.
@export var drift_noise := 0.0
@export var drift_noise_size := 4.0
@export var drift_noise_speed := 0.0
## How much solids differ by where they stand. One that moves needs the shader parameter
## drift_own_seed, from 0 to 1.
@export var drift_seed := 0.0
## How fast it grows with time, a second.
@export var drift_speed := 0.0
## Above 0 the shape swings between this drift and its opposite; colours and light go on.
@export var drift_limit := 0.0

## What a drift of 1 does to the pattern.
@export_subgroup("What it moves", "drift_")
## Turns the folds' rotation, in degrees.
@export var drift_rotation := 0.0
@export var drift_axis := Vector3.UP
## Swings fold_offset, this far at most.
@export var drift_offset := Vector3.ZERO
## Screws the pattern round the solid's y axis, in degrees for each metre of height; less on a
## wide solid, where that would smear it.
@export var drift_twist := 0.0
## Bends it in waves this high and this long, in metres.
@export var drift_bend := 0.0
@export var drift_bend_size := 6.0
## Moves on in the palette; 1 is once round.
@export var drift_phase := 0.0
## Sends waves of light through the creases, this many, and how dark it gets between them.
@export var drift_glow_rate := 0.0
@export_range(0.0, 1.0) var drift_glow := 0.0

## Cells that differ from each other (Mapping.GRID and REPEAT only).
@export_subgroup("Cells")
## How far their folds differ.
@export var cell_variety := 0.0
## The parts of them left whole, and taken out down to the bottom of the shell.
@export_range(0.0, 1.0) var cells_whole := 0.0
@export_range(0.0, 1.0) var cells_missing := 0.0

@export_group("Colour")
## The palette comes from the mesh's albedo: these turn its hue (0-1), and scale its
## saturation and value, for the two orbit traps and the bottom of the shell.
@export var trap_a_hsv := Vector3(0.05, 1.3, 0.85)
@export var trap_b_hsv := Vector3(-0.08, 1.4, 1.1)
@export var deep_hsv := Vector3(0.02, 1.8, 0.5)
## Added to the saturation before scaling, so that a grey mesh gets some colour too.
@export var tint := 0.12
@export_range(0.0, 1.0) var trap_strength := 0.7
## Instead of the mesh's own colour, by its alpha.
@export var base_color := Color(0, 0, 0, 0)
@export var color_mode := ColorMode.TRAPS
## The cosine palette of PALETTE and BANDS: middle, swing, rate and phase of each channel.
@export var palette_mid := Vector3(0.5, 0.5, 0.5)
@export var palette_swing := Vector3(0.5, 0.5, 0.5)
@export var palette_rate := Vector3.ONE
@export var palette_phase := Vector3(0.0, 0.33, 0.67)
@export var crease_color := Color(1.0, 0.35, 0.08)
## Light from the creases; above about 1.3 it blooms in Blockout.
@export var crease_energy := 0.0
## How much of that light's colour comes from the palette (with a drift, or standing free).
@export_range(0.0, 1.0) var glow_palette := 0.0
@export_range(0.0, 1.0) var metallic := 0.0
@export_range(0.0, 1.0) var roughness := 0.9


## Whether anything of it needs the shaders with a drift.
func drifts() -> bool:
	return drift_distance != 0.0 or drift_noise != 0.0 or drift_seed != 0.0 or drift_speed != 0.0 \
			or cell_variety + cells_whole + cells_missing > 0.0 or glow_palette > 0.0
