@tool
class_name RayMarchPreset
extends Resource
## How a solid's surface is made fractal: the fold family and its coefficients, in metres
## and independent of the solid. RayMarchSolid.material_for() fits it to a mesh.

enum Family { MENGER, KALEIDO, BOXSPHERE }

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

@export_group("Colour")
## The palette comes from the mesh's albedo: these turn its hue (0-1), and scale its
## saturation and value, for the two orbit traps and the bottom of the shell.
@export var trap_a_hsv := Vector3(0.05, 1.3, 0.85)
@export var trap_b_hsv := Vector3(-0.08, 1.4, 1.1)
@export var deep_hsv := Vector3(0.02, 1.8, 0.5)
## Added to the saturation before scaling, so that a grey mesh gets some colour too.
@export var tint := 0.12
@export_range(0.0, 1.0) var trap_strength := 0.7
