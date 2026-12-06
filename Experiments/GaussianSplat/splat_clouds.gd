class_name SplatClouds
extends RefCounted
## Procedural splat clouds for testing the renderer, as GDGS canonical dictionaries for
## GaussianSplat.set_canonical. Deterministic: the same arguments give the same cloud.

const BuilderScript := preload("res://addons/gdgs/importers/builders/gaussian_resource_builder.gd")
const SH_C0 := 0.28209479177387814


## Sets splat i's colour (sRGB, 0..1) as its degree-0 spherical-harmonic term, the rest 0.
static func set_color(canonical: Dictionary, i: int, color: Color) -> void:
	var sh: PackedFloat32Array = canonical["sh_coeffs"]
	var o := i * BuilderScript.SH_FLOAT_COUNT
	sh[o] = (color.r - 0.5) / SH_C0
	sh[o + 1] = (color.g - 0.5) / SH_C0
	sh[o + 2] = (color.b - 0.5) / SH_C0


## Two nested spheres about the origin: an outer shell of `count` flat splats lying on
## the sphere of `radius`, translucent (`outer_opacity`) and striped in hue by longitude
## and in brightness by latitude, round a smaller opaque red ball. Wrong sorting shows as
## the red ball drawn over the shell's near side, or stripes flickering on an orbit.
static func nested_spheres(count: int, radius: float, outer_opacity := 0.35) -> Dictionary:
	var inner := count / 4
	var c := BuilderScript.create_canonical(count + inner)
	_shell(c, 0, count, radius, outer_opacity, false)
	_shell(c, count, inner, radius * 0.45, 1.0, true)
	return c


static func _shell(c: Dictionary, first: int, n: int, radius: float, opacity: float, red: bool) -> void:
	var pos: PackedVector3Array = c["positions"]
	var scl: PackedVector3Array = c["scales_linear"]
	var rot: Array = c["rotations"]
	var opa: PackedFloat32Array = c["opacities"]
	# Splat radius so that n discs about cover the sphere's area.
	var s := radius * sqrt(4.0 / n) * 1.2
	var golden := PI * (3.0 - sqrt(5.0))
	for k in n:
		var i := first + k
		var y := 1.0 - 2.0 * (k + 0.5) / n
		var r := sqrt(1.0 - y * y)
		var phi := golden * k
		var dir := Vector3(cos(phi) * r, y, sin(phi) * r)
		pos[i] = dir * radius
		# Flat along the normal: z is the thin axis, turned onto dir.
		scl[i] = Vector3(s, s, s * 0.05)
		rot[i] = Quaternion(Vector3.BACK, dir) if dir.dot(Vector3.BACK) > -0.999 else Quaternion(Vector3.UP, PI)
		opa[i] = opacity
		var col: Color
		if red:
			col = Color(0.9, 0.1, 0.08)
		else:
			var lon := fposmod(atan2(dir.z, dir.x) / TAU, 1.0)
			col = Color.from_hsv(floorf(lon * 12.0) / 12.0, 0.75, 0.45 + 0.5 * (0.5 + 0.5 * y))
		set_color(c, i, col)


## `count` small round splats spread evenly through a box of `size`, opacity 0.5, coloured
## by position: the GPU-cost test, where every splat lands on screen.
static func box_volume(count: int, size: Vector3, splat_radius: float) -> Dictionary:
	var c := BuilderScript.create_canonical(count)
	var pos: PackedVector3Array = c["positions"]
	var scl: PackedVector3Array = c["scales_linear"]
	var rot: Array = c["rotations"]
	var opa: PackedFloat32Array = c["opacities"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var q := Quaternion.IDENTITY
	var sv := Vector3.ONE * splat_radius
	for i in count:
		var u := Vector3(rng.randf(), rng.randf(), rng.randf())
		pos[i] = (u - Vector3(0.5, 0.5, 0.5)) * size
		scl[i] = sv
		rot[i] = q
		opa[i] = 0.5
		set_color(c, i, Color(u.x, u.y, u.z))
	return c
