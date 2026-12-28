@tool
class_name CelEffect
extends PostFXEffect
## Cel shading as a full-screen post-process: brightness quantised into bands with hue
## kept, and outlines drawn where depth or normals break. Runs before glow and tonemapping
## (see PostFXEffect), so the bands survive the tonemap and glow softens the lines a little.

enum Mode { CEL, PASS_THROUGH, EDGES, NORMALS }

@export_group("Bands")
## Brightness bands over the visible range; 0 turns banding off.
@export_range(0, 16, 1) var bands := 4
## Width of the ramp at each band edge, as a fraction of a band.
@export_range(0.0, 1.0, 0.01) var band_softness := 0.15
## Saturation after banding; 1 keeps it as it was.
@export_range(0.0, 2.0, 0.01) var saturation := 1.15

@export_group("Outlines")
## Pixels between the centre and the neighbours compared: the line's thickness.
@export_range(1, 6, 1) var outline_width := 1
## Relative second difference of depth that starts a line.
@export_range(0.001, 1.0, 0.001) var depth_threshold := 0.04
## 1 - cos of the angle between neighbouring normals that starts a line.
@export_range(0.01, 1.0, 0.01) var normal_threshold := 0.35
## Take the normals from the depth buffer instead of the renderer's. For ray marched objects
## and neural impostors, which are not in the renderer's, where what is behind them would draw
## its lines through them. Every facet has its own then: smoothing and normal maps are gone.
@export var normals_from_depth := false
## Distance where outlines start to fade, and where they are gone, in metres.
@export var fade_start := 60.0
@export var fade_end := 200.0
@export var outline_color := Color(0.06, 0.05, 0.05)

@export_group("Debug")
## PASS_THROUGH runs the shader without changing the frame; EDGES and NORMALS show its inputs.
@export var mode := Mode.CEL


func _init() -> void:
	needs_normal_roughness = true


func _get_shader_path() -> String:
	return "res://Experiments/Cel/cel.glsl"


func _get_params() -> PackedFloat32Array:
	# The outline colour is linear, like the frame it is mixed into.
	var c := outline_color.srgb_to_linear()
	return PackedFloat32Array([
		bands, band_softness, saturation, mode,
		outline_width, depth_threshold, normal_threshold, fade_start,
		fade_end, c.r, c.g, c.b,
		1.0 if normals_from_depth else 0.0,
	])
