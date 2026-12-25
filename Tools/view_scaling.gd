extends RefCounted
## How a viewport draws its 3D view: at what part of its size, and what makes the full
## size of that. Shared by the capture tool, the play scene and the experiments' tests.
##
## Kinds:
##   off        full size, nothing temporal, whatever the scale
##   taa        full size with Godot's temporal antialiasing
##   bilinear   stretched
##   fsr1       FSR 1: sharpened from the one frame
##   fsr2       FSR 2: gathered over frames; at scale 1 it is antialiasing alone

const KINDS: PackedStringArray = ["off", "taa", "bilinear", "fsr1", "fsr2"]


static func apply(viewport: Viewport, kind: String, scale := 1.0) -> void:
	assert(kind in KINDS)
	viewport.use_taa = kind == "taa"
	match kind:
		"fsr1":
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		"fsr2":
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		_:
			viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	viewport.scaling_3d_scale = 1.0 if kind in ["off", "taa"] else scale


## Tells the shaders under `root` that have a `view_scale` uniform how much finer than its
## own pixels to draw: FSR 2 puts together from several frames what one is too coarse for.
## FSR 1 has only the one frame, where finer detail would be noise. In memory only.
static func tell_shaders(root: Node, kind: String, scale := 1.0) -> void:
	for gi: GeometryInstance3D in root.find_children("*", "GeometryInstance3D", true, false):
		if gi is FractalObject:
			# Its materials are not in its properties.
			gi.view_scale = scale if kind == "fsr2" else 1.0
			continue
		var mats: Array[Material] = [gi.material_override]
		if gi is MeshInstance3D:
			for s in gi.get_surface_override_material_count():
				mats.append(gi.get_surface_override_material(s))
		for m in mats:
			var mat := m as ShaderMaterial
			if mat != null and mat.shader != null and mat.shader.get_shader_uniform_list().any(
					func(u: Dictionary) -> bool: return u.name == "view_scale"):
				mat.set_shader_parameter("view_scale", scale if kind == "fsr2" else 1.0)


## The viewport's own settings, to hand back to `restore`.
static func save(viewport: Viewport) -> Dictionary:
	return {"mode": viewport.scaling_3d_mode, "scale": viewport.scaling_3d_scale, "taa": viewport.use_taa}


static func restore(viewport: Viewport, saved: Dictionary) -> void:
	viewport.scaling_3d_mode = saved.mode
	viewport.scaling_3d_scale = saved.scale
	viewport.use_taa = saved.taa
