// Writes object-space data of a mesh for the neural impostor dataset: its normal or its
// depth along the view direction, as raw linear values. Rendered unshaded into an HDR
// viewport, so the values come back as they were written (see render_dataset.gd).
// The mesh is drawn with an identity transform, so VERTEX and NORMAL are in object space.
shader_type spatial;
render_mode unshaded, cull_back, fog_disabled;

// 0: normal (xyz). 1: depth, (pos - center) . view_dir / radius, in all three channels.
uniform int mode = 0;
uniform vec3 center;
uniform float radius = 1.0;
// Unit vector from the object towards the camera, in object space.
uniform vec3 view_dir = vec3(0.0, 0.0, 1.0);

// The source material's alpha cut, so coverage matches the albedo pass.
uniform bool use_alpha = false;
uniform float alpha_cutoff = 0.5;
uniform sampler2D albedo_texture : source_color, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);

varying vec3 obj_pos;
varying vec3 obj_normal;

void vertex() {
	obj_pos = VERTEX;
	obj_normal = NORMAL;
	UV = UV * uv1_scale.xy + uv1_offset.xy;
}

void fragment() {
	if (use_alpha && texture(albedo_texture, UV).a * albedo_color.a < alpha_cutoff) {
		discard;
	}
	if (mode == 0) {
		vec3 n = normalize(obj_normal);
		// A face seen from behind (double-sided materials) shows its other side.
		ALBEDO = FRONT_FACING ? n : -n;
	} else {
		ALBEDO = vec3(dot(obj_pos - center, view_dir) / radius);
	}
}
