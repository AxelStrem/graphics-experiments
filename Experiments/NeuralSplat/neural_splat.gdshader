// Neural splat: draws one node of a mesh's splat tree (tools/build_tree.py) as a quad over
// its ellipsoid's silhouette, whose fragments evaluate the node's own small MLP
// (train/train_splats.py) on their ray and hand Godot the albedo, normal and depth it
// predicts, so Forward+ lights and shadows it like a mesh. Built from the neural
// impostor's shader (Experiments/NeuralImpostor/neural_impostor.gdshader).
//
// The node's frame is its whitened frame, x' = W (x - mu) with W = diag(1 / (k s)) R^T, in
// which its splat (the ellipsoid of k = 3 standard deviations) is the unit sphere. The
// network sees the ray (d, p) there: d the whitened direction towards the eye,
// renormalised, and p the whitened ray's point closest to the origin. Rays that miss the
// unit sphere are discarded before the network runs, and so are rays the node's tile of
// the mesh's occupancy texture (tools/build_occupancy.py) says cannot have their first
// hit on the node's own part. With use_early_out, a small network per node
// (train/train_earlyout.py) then discards the rays it is sure the full one leaves empty.
//
// Every node of a mesh shares this material (the mesh's one weights texture); what is a
// node's own comes in instance uniforms, which NeuralSplat (neural_splat.gd) sets: the
// rows of W with its offset, the node's row in the texture, and `fade`, the range of the
// screen-space dither in which the node is drawn. A node fading out and its children
// fading in get complementary ranges, so each pixel draws one or the other, with no
// blending and no sorting. The shadow pass sees the same instances, so it uses the same cut.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralSplat/net_eval_rows.gdshaderinc"
#include "res://Experiments/NeuralSplat/early_eval_rows.gdshaderinc"

// x' = vec3(dot(whiten_x, vec4(x, 1)), dot(whiten_y, ...), dot(whiten_z, ...)), x in the
// mesh's local space.
instance uniform vec4 whiten_x = vec4(1.0, 0.0, 0.0, 0.0);
instance uniform vec4 whiten_y = vec4(0.0, 1.0, 0.0, 0.0);
instance uniform vec4 whiten_z = vec4(0.0, 0.0, 1.0, 0.0);
// The first texture row of the node's network (tree.json's node.row).
instance uniform int row_base = 0;
// The node is drawn where lo <= dither < hi, the dither being a screen-space hash in [0, 1).
instance uniform vec2 fade = vec2(0.0, 1.0);
// The node's index in tree.json: its occupancy tile, and its outline colour.
instance uniform int node_id = 0;
// For debug_level only.
instance uniform int node_level = 0;

// How much larger than the silhouette the quad is drawn.
uniform float quad_margin = 1.02;
uniform float roughness : hint_range(0.0, 1.0) = 1.0;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.5;
// Pushes the surface away from the light in the shadow pass, in the mesh's units, as the
// impostor's shadow_depth_bias does (NeuralSplat sets 3% of the mesh's radius).
uniform float shadow_depth_bias = 0.03;
// Below the root, a pixel is covered where the alpha logit exceeds -coverage_bias, not 0
// (the network's own threshold, the one train_splats.py and the parity check use). Along
// the border between sibling splats, both networks often say empty, which leaves a crack;
// the bias closes it, at the cost of a slightly wider silhouette. The root has no sibling,
// so it keeps the network's own threshold.
uniform float coverage_bias = 2.0;
// Also dithers coverage by exp(-m^2 / 2), m the Mahalanobis distance of the ray's closest
// approach to the splat's centre: a fuzzy, splat-like edge, as a look.
uniform bool gauss_soft = false;
// Which rays can hit each node's own part: tools/build_occupancy.py's texture, a tile per
// node (node_id's, occ_cols tiles a row), each the impostor's layout of occ_dirs x
// occ_dirs octahedral direction cells of occ_disc x occ_disc texels over the disc of p.
// Off when the weights folder has none.
uniform bool use_occupancy = false;
uniform sampler2D occupancy : filter_nearest, repeat_disable;
uniform int occ_dirs = 16;
uniform int occ_disc = 32;
uniform int occ_cols = 1;
// Each node's early-out network (train/train_earlyout.py, early_eval_rows.gdshaderinc), in
// early_weights from row node_id * early_rows: where its logit is <= 0 the full network
// would leave the ray empty, nearly always (train_earlyout.py's --recall), and it is
// discarded before that runs. Off when the weights folder has none.
uniform bool use_early_out = false;
uniform int early_rows = 1;
// Tints each splat by its tree level, and outlines its ellipsoid in a colour of its node.
uniform bool debug_level = false;

// The quad's point and the ray through it, in the mesh's local space, as in the impostor.
varying vec3 v_obj_pos;
varying vec3 v_obj_ray;
// The camera's near distance (0 for an orthographic one), to drop surfaces in front of it.
varying flat float v_near;

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

// Interleaved gradient noise, the hash Godot's own shaders dither with.
float quick_hash(vec2 pos) {
	const vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
	return fract(magic.z * fract(dot(pos, magic.xy)));
}

vec3 level_color(int level) {
	const vec3 colors[4] = vec3[4](vec3(1.0, 0.35, 0.3), vec3(0.3, 0.9, 0.35), vec3(0.3, 0.55, 1.0), vec3(1.0, 0.85, 0.2));
	return colors[clamp(level, 0, 3)];
}

vec3 node_color(int id) {
	float h = fract(float(id) * 0.61803399);
	return clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}

vec2 oct_encode(vec3 v) {
	vec3 p = v / (abs(v.x) + abs(v.y) + abs(v.z));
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

// Whether the node's occupancy tile lets the ray (d, p) through: the impostor's lookup
// (neural_impostor.gdshader's ray_occupied, build_occupancy.py's lookup()) inside the
// node's tile. d's octahedral cell, then p projected onto the plane perpendicular to the
// cell's centre direction, in a frame fixed by that direction.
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
	ivec2 tile = ivec2(node_id % occ_cols, node_id / occ_cols) * (occ_dirs * occ_disc);
	return texelFetch(occupancy, tile + cell * occ_disc + t, 0).r > 0.5;
}

vec3 whiten_point(vec3 x) {
	vec4 h = vec4(x, 1.0);
	return vec3(dot(whiten_x, h), dot(whiten_y, h), dot(whiten_z, h));
}

vec3 whiten_dir(vec3 v) {
	return vec3(dot(whiten_x.xyz, v), dot(whiten_y.xyz, v), dot(whiten_z.xyz, v));
}

void vertex() {
	// W's linear part and its inverse, R diag(k s): columns of mat3 are given, so W is
	// built transposed.
	mat3 w_lin = transpose(mat3(whiten_x.xyz, whiten_y.xyz, whiten_z.xyz));
	mat3 w_inv = inverse(w_lin);
	vec3 mu = -(w_inv * vec3(whiten_x.w, whiten_y.w, whiten_z.w));
	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	bool ortho = PROJECTION_MATRIX[2][3] == 0.0;

	// The near distance: where view-space depth 0 or 1 of NDC lands, whichever is nearer,
	// so it holds for a reversed or a forward depth range.
	float near = 0.0;
	if (!ortho) {
		vec4 a = INV_PROJECTION_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
		vec4 b = INV_PROJECTION_MATRIX * vec4(0.0, 0.0, 1.0, 1.0);
		near = min(-a.z / a.w, -b.z / b.w);
	}
	v_near = near;

	// The silhouette: in the whitened frame, the eye's tangent cone touches the unit sphere
	// along a circle, of centre c and radius rho in the plane perpendicular to the eye's
	// direction; for an orthographic camera, the great circle perpendicular to the view.
	// Mapped back to the mesh's space it is a planar ellipse, and the parallelogram
	// around it, which the quad is, projects to a quadrilateral around the silhouette.
	vec3 axis;
	vec3 c;
	float rho;
	bool inside = false;
	if (ortho) {
		axis = normalize(whiten_dir((inv_mv * vec4(0.0, 0.0, 1.0, 0.0)).xyz));
		c = vec3(0.0);
		rho = 1.0;
	} else {
		vec3 eye = whiten_point((inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz);
		float e2 = dot(eye, eye);
		inside = e2 < 1.0001;
		axis = eye * inversesqrt(max(e2, 1e-8));
		c = eye / max(e2, 1e-8);
		rho = sqrt(max(1.0 - 1.0 / max(e2, 1e-8), 0.0));
	}
	vec3 ref = abs(axis.y) > 0.9 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 a1 = normalize(cross(ref, axis));
	vec3 a2 = cross(axis, a1);
	vec3 centre_obj = mu + w_inv * c;
	vec3 u_obj = w_inv * (a1 * rho * quad_margin);
	vec3 v_obj = w_inv * (a2 * rho * quad_margin);

	// The QuadMesh is 2 x 2, so VERTEX.xy is a corner in [-1, 1].
	vec3 pos_view = (MODELVIEW_MATRIX * vec4(centre_obj + VERTEX.x * u_obj + VERTEX.y * v_obj, 1.0)).xyz;
	if (!ortho && !inside) {
		// A corner in front of the near plane would be clipped, and the rays through the
		// clipped part lost: then the quad is drawn over the whole view instead.
		for (int i = 0; i < 4; i++) {
			vec2 k = vec2(i % 2 == 0 ? -1.0 : 1.0, i < 2 ? -1.0 : 1.0);
			float z = (MODELVIEW_MATRIX * vec4(centre_obj + k.x * u_obj + k.y * v_obj, 1.0)).z;
			inside = inside || -z < 1.05 * near;
		}
	}
	if (inside) {
		float zq = 1.1 * near;
		pos_view = vec3(VERTEX.x * zq * (1.0 + abs(PROJECTION_MATRIX[2][0])) / PROJECTION_MATRIX[0][0] * 1.2,
				VERTEX.y * zq * (1.0 + abs(PROJECTION_MATRIX[2][1])) / PROJECTION_MATRIX[1][1] * 1.2, -zq);
	}

	v_obj_pos = (inv_mv * vec4(pos_view, 1.0)).xyz;
	if (ortho) {
		v_obj_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_obj_ray = v_obj_pos - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
	VERTEX = pos_view;
	NORMAL = ortho ? vec3(0.0, 0.0, 1.0) : normalize(-pos_view);
}

void fragment() {
	// To the eye, in the mesh's space, and the same ray whitened.
	vec3 dir = -normalize(v_obj_ray);
	vec3 o = whiten_point(v_obj_pos);
	vec3 dw = whiten_dir(dir);
	float dw_len = length(dw);
	vec3 d = dw / dw_len;
	vec3 p = o - dot(o, d) * d;
	float p2 = dot(p, p);
	// Derivatives before any discard. The outline is about 1.5 pixels inside the rim.
	float rim_px = debug_level ? (1.0 - sqrt(min(p2, 1.0))) / max(fwidth(sqrt(p2)), 1e-6) : 1e9;
	if (p2 >= 1.0) {
		discard;
	}
	float dither = quick_hash(FRAGCOORD.xy);
	if (dither < fade.x || dither >= fade.y) {
		discard;
	}

	bool outline = debug_level && !IN_SHADOW_PASS && rim_px < 1.5;
	if (!outline && use_occupancy && !ray_occupied(d, p)) {
		discard;
	}
	if (!outline && use_early_out) {
		vec4 early;
		eval_early(d, p, node_id * early_rows, early);
		if (early.x <= 0.0) {
			discard;
		}
	}
	float t;
	vec3 albedo;
	vec3 n_obj;
	if (outline) {
		// The ellipsoid's front, whatever the network says there.
		t = sqrt(1.0 - p2);
		albedo = node_color(node_id);
		// The gradient of |x'|^2 in the mesh's space: W^T x'.
		vec3 q = p + t * d;
		n_obj = normalize(whiten_x.xyz * q.x + whiten_y.xyz * q.y + whiten_z.xyz * q.z);
	} else {
		vec4 out0;
		vec4 out1;
		eval_net(d, p, row_base, out0, out1);
		// Outputs: alpha logit, albedo (sigmoid, sRGB), mesh-space normal, depth (tanh).
		if (out0.x <= (node_level > 0 ? -coverage_bias : 0.0)) {
			discard;
		}
		if (gauss_soft && quick_hash(FRAGCOORD.yx + vec2(19.19, 47.53)) >= exp(-4.5 * p2)) {
			discard;
		}
		albedo = 1.0 / (1.0 + exp(-out0.yzw));
		n_obj = normalize(out1.xyz);
		t = tanh(out1.w);
		if (debug_level) {
			albedo = mix(albedo, level_color(node_level), 0.55);
		}
	}

	// The surface x' = p + t d lies on the ray x' = o + m d at m = t - o.d, and whitening is
	// affine, so in the mesh's space it is at a distance m / |W dir| from the quad's point
	// along dir.
	float along = (t - dot(o, d)) / dw_len;
	if (IN_SHADOW_PASS) {
		along -= shadow_depth_bias;
	}
	vec3 surf_obj = v_obj_pos + along * dir;
	vec3 surf_view = (VIEW_MATRIX * (MODEL_MATRIX * vec4(surf_obj, 1.0))).xyz;
	if (v_near > 0.0 && -surf_view.z < v_near) {
		discard;
	}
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
