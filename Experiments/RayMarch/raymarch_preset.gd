@tool
class_name RayMarchPreset
extends Resource
## How a solid's surface is made fractal: the fold family and its coefficients, in metres
## and independent of the solid. RayMarchSolid.material_for() fits it to a mesh.

enum Family { MENGER, KALEIDO, BOXSPHERE }
## Which mirrors the cells are seen through (sdf_mappings.gdshaderinc). GRID: cells mirrored
## into each other. REPEAT: the same, not mirrored. WEDGES: a kaleidoscope round the y axis.
## POLYHEDRAL: one round the centre, with a polyhedron's mirrors. SURFACE: layers that follow
## the solid's surface and mirror at it; a cone, torus or prism gets GRID instead.
enum Mapping { GRID, REPEAT, WEDGES, POLYHEDRAL, SURFACE }
enum Mirrors { TETRAHEDRON = 3, OCTAHEDRON = 4, ICOSAHEDRON = 5 }
enum ColorMode { TRAPS, PALETTE, BANDS }

@export var family := Family.MENGER
@export_range(0, 12) var iterations := 6
## Each iteration's scale. The Mandelbox (BOXSPHERE) also takes negative ones.
@export var fold_scale := 3.0
@export var fold_offset := Vector3.ONE
## Euler angles, in degrees, turned before each iteration's folds.
@export var fold_rotation := Vector3.ZERO
## The sphere fold's inner radius (BOXSPHERE).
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
## How much of that light's colour comes from the palette (with a drift only).
@export_range(0.0, 1.0) var glow_palette := 0.0
@export_range(0.0, 1.0) var metallic := 0.0
@export_range(0.0, 1.0) var roughness := 0.9


## Whether anything of it needs the shaders with a drift.
func drifts() -> bool:
	return drift_distance != 0.0 or drift_noise != 0.0 or drift_seed != 0.0 or drift_speed != 0.0 \
			or cell_variety + cells_whole + cells_missing > 0.0 or glow_palette > 0.0
