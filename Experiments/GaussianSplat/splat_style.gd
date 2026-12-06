@tool
class_name SplatStyle
extends Resource
## Stylisation of every Gaussian splat in a scene: size, count, anisotropy, colour and
## kernel. Set it as the `style` of the scene's GaussianCompositorEffect (a local patch of
## GDGS, see addons/gdgs/README.md); the projection and render shaders apply it each frame,
## so a change shows at once, with no new splat file and no rebuild. The defaults change
## nothing. Presets are .tres files in Experiments/GaussianSplat/looks/.

enum Anisotropy {
	KEEP,  ## The splat's own shape, its axes stretched by `elongation`.
	ROUND,  ## Round splats of the same screen area.
	SCREEN,  ## Strokes along `stroke_angle` on screen.
	SURFACE,  ## Strokes along the surface: world up laid into each splat's plane, turned by `stroke_angle`.
}
enum Kernel {
	GAUSSIAN,  ## The usual exp(-d²/2) falloff.
	DISC,  ## A hard-edged disc out to 2 sigma, at the splat's opacity.
	RING,  ## Only the outer `ring_width` of that disc: outlines.
}
enum ColorMode {
	SH,  ## The splat's own colour.
	DEPTH,  ## A cold-to-warm ramp over view depth, `depth_near` to `depth_far`.
	NORMAL,  ## The splat's view-space normal as RGB.
}

const MAX_PALETTE := 8
## The number of floats `pack` returns: 5 vec4 of parameters, then the palette.
const FLOAT_COUNT := 20 + MAX_PALETTE * 4

@export_group("Size")
## Multiplies every splat's three axes.
@export_range(0.05, 10.0, 0.01, "or_greater") var size_scale := 1.0
## Screen-space floor on each axis's standard deviation, in pixels (0: none).
@export_range(0.0, 64.0, 0.1, "or_greater") var min_pixels := 0.0
## Screen-space ceiling on each axis's standard deviation, in pixels (0: none).
@export_range(0.0, 256.0, 0.1, "or_greater") var max_pixels := 0.0
## Multiplies every splat's opacity (clamped to 1).
@export_range(0.0, 4.0, 0.01) var opacity_scale := 1.0

@export_group("Count")
## Draw this fraction of the splats, a fixed hashed subset; the kept ones grow by
## 1/sqrt(fraction) on each axis so that the surface stays about covered.
@export_range(0.001, 1.0, 0.001) var keep_fraction := 1.0
## Grow the kept splats to cover for the dropped ones.
@export var compensate := true

@export_group("Anisotropy")
@export var anisotropy: Anisotropy = Anisotropy.KEEP
## Stretches the major axis by this and shrinks the minor one by it, keeping the area.
@export_range(0.1, 16.0, 0.01, "or_greater") var elongation := 1.0
## The stroke direction of SCREEN (from screen right, counter-clockwise) and SURFACE (from
## world up, about the normal), in degrees.
@export_range(-180.0, 180.0, 0.1) var stroke_angle := 0.0

@export_group("Colour")
@export var color_mode: ColorMode = ColorMode.SH
## How much of `color_mode` replaces the splat's own colour.
@export_range(0.0, 1.0, 0.01) var color_mix := 1.0
## View depth of the ramp's cold end, in metres.
@export var depth_near := 2.0
## View depth of the ramp's warm end, in metres.
@export var depth_far := 40.0
## 1 keeps the colour; 0 greys it; above 1 boosts it.
@export_range(0.0, 4.0, 0.01) var saturation := 1.0
## Turns each splat's hue by a random amount up to this, in turns (0.5: any hue).
@export_range(0.0, 0.5, 0.005) var hue_jitter := 0.0
## Quantises each channel to this many levels (0: off). Applied after the palette.
@export_range(0, 64, 1) var levels := 0
## Snaps each colour to the nearest of these (sRGB; the first MAX_PALETTE; empty: off).
@export var palette := PackedColorArray()

@export_group("Kernel")
@export var kernel: Kernel = Kernel.GAUSSIAN
## The ring's width, as a fraction of the disc's radius.
@export_range(0.02, 1.0, 0.01) var ring_width := 0.25


## The parameters as the projection shader's style block reads them (see the Uniforms of
## addons/gdgs/runtime/render/compute/shaders/gsplat_projection.glsl).
func pack() -> PackedFloat32Array:
	var f := PackedFloat32Array()
	f.resize(FLOAT_COUNT)
	var grow := 1.0 / sqrt(keep_fraction) if compensate else 1.0
	f[0] = size_scale * grow
	f[1] = min_pixels
	f[2] = max_pixels
	f[3] = keep_fraction
	f[4] = float(anisotropy)
	f[5] = elongation
	f[6] = deg_to_rad(stroke_angle)
	f[7] = float(kernel)
	f[8] = float(levels)
	f[9] = saturation
	f[10] = hue_jitter
	var n := mini(palette.size(), MAX_PALETTE)
	f[11] = float(n)
	f[12] = float(color_mode)
	f[13] = color_mix
	f[14] = depth_near
	f[15] = depth_far
	f[16] = ring_width
	f[17] = opacity_scale
	for i in n:
		var c := palette[i]
		f[20 + i * 4] = c.r
		f[21 + i * 4] = c.g
		f[22 + i * 4] = c.b
		f[23 + i * 4] = 1.0
	return f

