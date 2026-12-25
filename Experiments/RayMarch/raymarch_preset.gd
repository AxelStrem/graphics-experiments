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
@export_range(0.0, 1.0) var metallic := 0.0
@export_range(0.0, 1.0) var roughness := 0.9
