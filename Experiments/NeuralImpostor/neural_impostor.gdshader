// Neural impostor: draws a mesh as one camera-facing quad whose fragments evaluate the
// mesh's small MLP (trained by train/train.py) on their own ray, and hand Godot the
// albedo, normal and depth it predicts, so Forward+ lights and shadows it like a mesh.
//
// The network sees a ray (d, p) in the object frame: the mesh's local space, centred on
// `center` and divided by `radius`. d is the unit direction from the object towards the
// eye, p the ray's point closest to the centre. Rays that miss the bounding sphere are
// discarded before the network runs, and so are rays the mesh's occupancy texture
// (tools/build_occupancy.py) says cannot hit it. In the shadow pass the light is the camera, so the
// same code casts the impostor's shadow from the light's rays.
//
// The network itself is net_eval.gdshaderinc, which tools/gen_net_shader.py writes for
// one architecture (train.py's default: 56 inputs, 3 hidden ReLU layers of 64, 8 outputs)
// with every loop unrolled and every weight read from the `weights` texture (train.py's
// float RGBA texels) at a constant texel. NeuralImpostor (neural_impostor.gd) refuses a
// net.json of another architecture or layout.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/net_eval.gdshaderinc"

// The object frame, in the mesh's local space (net.json's center and radius).
uniform vec3 center = vec3(0.0);
uniform float radius = 1.0;
// How much larger than the sphere's silhouette the quad is drawn.
uniform float quad_margin = 1.02;
uniform float roughness : hint_range(0.0, 1.0) = 1.0;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.5;
// Pushes the surface away from the light in the shadow pass, in units of the radius:
// the network's depth seen from the light and from the camera disagree a little, and
// without it the impostor shadows itself in blotches.
uniform float shadow_depth_bias = 0.03;
// Which rays can hit the mesh: tools/build_occupancy.py's texture, occ_dirs x occ_dirs
// octahedral direction cells of occ_disc x occ_disc texels over the disc of p. Off when
// the weights folder has none.
uniform bool use_occupancy = false;
uniform sampler2D occupancy : filter_nearest, repeat_disable;
uniform int occ_dirs = 16;
uniform int occ_disc = 32;

// The quad's point and the ray through it, in the mesh's local space. Both are affine in
// the view-space position, so they interpolate exactly across the quad.
varying vec3 v_obj_pos;
varying vec3 v_obj_ray;

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec2 oct_encode(vec3 d) {
	vec3 p = d / (abs(d.x) + abs(d.y) + abs(d.z));
	vec2 xy = p.xy;
	if (p.z < 0.0) {
		vec2 s = vec2(xy.x >= 0.0 ? 1.0 : -1.0, xy.y >= 0.0 ? 1.0 : -1.0);
		xy = (1.0 - abs(p.yx)) * s;
	}
	return xy;
}

vec3 oct_decode(vec2 uv) {
	vec3 v = vec3(uv, 1.0 - abs(uv.x) - abs(uv.y));
	if (v.z < 0.0) {
		vec2 s = vec2(uv.x >= 0.0 ? 1.0 : -1.0, uv.y >= 0.0 ? 1.0 : -1.0);
		v.xy = (1.0 - abs(uv.yx)) * s;
	}
	return normalize(v);
}

// Whether the occupancy texture lets the ray (d, p) through. The same lookup as
// build_occupancy.py's lookup(): d's octahedral cell, then p projected onto the plane
// perpendicular to the cell's centre direction, in a frame fixed by that direction.
bool ray_occupied(vec3 d, vec3 p) {
	float n = float(occ_dirs);
	ivec2 cell = clamp(ivec2(floor((oct_encode(d) * 0.5 + 0.5) * n)), ivec2(0), ivec2(occ_dirs - 1));
	vec3 c = oct_decode((vec2(cell) + 0.5) / n * 2.0 - 1.0);
	vec3 ref = abs(c.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 right = normalize(cross(ref, c));
	vec3 up = cross(c, right);
	vec3 q = p - dot(p, c) * c;
	vec2 uv = vec2(dot(q, right), dot(q, up));
	ivec2 t = clamp(ivec2(floor((uv * 0.5 + 0.5) * float(occ_disc))), ivec2(0), ivec2(occ_disc - 1));
	return texelFetch(occupancy, cell * occ_disc + t, 0).r > 0.5;
}

void vertex() {
	vec3 c_view = (MODELVIEW_MATRIX * vec4(center, 1.0)).xyz;
	// The sphere's radius in view space: the largest axis scale bounds the ellipsoid that
	// a non-uniform scale makes of it.
	float s = max(length(MODELVIEW_MATRIX[0].xyz), max(length(MODELVIEW_MATRIX[1].xyz), length(MODELVIEW_MATRIX[2].xyz)));
	float r = radius * s;
	bool ortho = PROJECTION_MATRIX[2][3] == 0.0;
	vec3 z;
	float half_size;
	if (ortho) {
		z = vec3(0.0, 0.0, 1.0);
		half_size = r;
	} else {
		// Faces the eye, not the view plane: the cone from the eye tangent to the sphere
		// cuts the plane through the centre perpendicular to it in a circle of this radius.
		float dist = length(c_view);
		z = -c_view / dist;
		half_size = r * dist / sqrt(max(dist * dist - r * r, 1e-4 * dist * dist));
	}
	vec3 x = normalize(cross(vec3(0.0, 1.0, 0.0), z));
	vec3 y = cross(z, x);
	// The QuadMesh is 2 x 2, so VERTEX.xy is a corner in [-1, 1].
	vec3 pos_view = c_view + (VERTEX.x * x + VERTEX.y * y) * half_size * quad_margin;

	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	v_obj_pos = (inv_mv * vec4(pos_view, 1.0)).xyz;
	if (ortho) {
		v_obj_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_obj_ray = v_obj_pos - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
	VERTEX = pos_view;
	NORMAL = z;
}

void fragment() {
	vec3 d = -normalize(v_obj_ray);
	vec3 o = (v_obj_pos - center) / radius;
	vec3 p = o - dot(o, d) * d;
	if (dot(p, p) >= 1.0) {
		discard;
	}
	if (use_occupancy && !ray_occupied(d, p)) {
		discard;
	}

	vec4 out0;
	vec4 out1;
	eval_net(d, p, out0, out1);

	// Outputs: alpha logit, albedo (sigmoid, sRGB), object-space normal, depth (tanh).
	if (out0.x <= 0.0) {
		discard;
	}
	vec3 albedo = 1.0 / (1.0 + exp(-out0.yzw));
	vec3 n_obj = normalize(vec3(out1.x, out1.y, out1.z));
	float t = tanh(out1.w);
	if (IN_SHADOW_PASS) {
		t -= shadow_depth_bias;
	}
	vec3 surf_obj = center + radius * (p + t * d);
	vec3 surf_view = (VIEW_MATRIX * (MODEL_MATRIX * vec4(surf_obj, 1.0))).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(surf_view, 1.0);
	DEPTH = clip.z / clip.w;
	// Light and shadow lookups at the predicted surface, not on the quad.
	LIGHT_VERTEX = surf_view;

	ALBEDO = srgb_to_linear(albedo);
	NORMAL = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * n_obj));
	ROUGHNESS = roughness;
	METALLIC = metallic;
	SPECULAR = specular;
}
