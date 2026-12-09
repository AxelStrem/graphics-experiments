// The neural impostor's shader body, shared by every architecture: the quad, the ray, the
// occupancy test and the outputs. A shader of one architecture (neural_impostor.gdshader,
// neural_impostor_w32.gdshader) sets shader_type and render_mode, includes the net_eval it
// was generated for, which declares `weights` and `eval_net`, and then this file. Keeping
// the body here keeps the variants from drifting apart. The network variants of
// variants/<name>/ include it the same way; one whose net_eval defines NET_EXTRA gets an
// eval_net with one more input, which the fragment computes below. The vertex/pixel split
// of vnet/<shader>/ defines NET_VNET instead, with eval_vnet and eval_pnet: the quad, then
// subdivided into a grid, is laid along the object frame's axes, the vertex net runs per
// vertex, and the pixel net on its interpolated outputs (train/train_vnet.py).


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
#ifdef NET_VNET
// The vertex/pixel split (vnet/<shader>/net_eval.gdshaderinc): the vertex net's outputs
// at each grid vertex, interpolated across the grid's triangles for the pixel net.
varying vec4 v_feat0;
varying vec4 v_feat1;
varying vec4 v_feat2;
// The vertex's place on the flat grid, VERTEX.xy in [-1, 1], to draw the cells by.
varying vec2 v_grid;
// Draws the grid's cells over the impostor, this strong (0: off), grid_n cells a side:
// with offsets, the cells show how the grid bent.
uniform float grid_lines : hint_range(0.0, 1.0) = 0.0;
uniform int grid_n = 16;
#ifdef NET_VNET_OFFSET
// Scales the vertex offsets the net gives (vnet.py, o1): 1 draws them as trained, 0 the
// flat grid, more pushes the grid past what was trained, for distortions.
uniform float offset_gain = 1.0;
#endif
#endif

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
	// The quad lies in the plane that touches the sphere on the eye's side, not through
	// its centre, so every surface the network can predict is at or behind it. That is
	// what render_mode depth_behind promises the GPU (the fragment's DEPTH only moves
	// farther), and it lets early-Z reject the impostor's fragments behind other geometry.
	vec3 z;
	float half_size;
	// Whether the eye is outside the sphere, where the touching plane is in front of it.
	bool outside = true;
	if (ortho) {
		z = vec3(0.0, 0.0, 1.0);
		half_size = r;
	} else {
		// Faces the eye, not the view plane. The cone from the eye tangent to the sphere
		// has half-angle asin(r / dist), so at the touching plane, dist - r from the eye,
		// it is this wide.
		float dist = length(c_view);
		z = -c_view / dist;
		outside = dist > r * 1.0001;
		half_size = r * (dist - r) / sqrt(max(dist * dist - r * r, 1e-8 * dist * dist));
	}
	vec3 x = normalize(cross(vec3(0.0, 1.0, 0.0), z));
#ifdef NET_VNET
	// The grid's cells must lie where train_vnet.py put them: along the object frame's
	// (right, up) for the direction to the eye, the axes of render_dataset.gd's cameras,
	// right = cross(up0, d) with up0 = +y, or +z near the poles. The grid then turns with
	// the object, not with the camera's roll.
	vec3 d_obj = normalize(inverse(mat3(MODELVIEW_MATRIX)) * z);
	vec3 up0 = abs(d_obj.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);
	vec3 xv = mat3(MODELVIEW_MATRIX) * normalize(cross(up0, d_obj));
	x = normalize(xv - dot(xv, z) * z);
#endif
	vec3 y = cross(z, x);
	float h = half_size * quad_margin;
	vec3 front = c_view + z * r;
	// The near plane's distance, from reverse Z's NDC depth 1 there.
	vec4 near_point = INV_PROJECTION_MATRIX * vec4(0.0, 0.0, 1.0, 1.0);
	float near_dist = -near_point.z / near_point.w;
	// The quad's nearest corner, measured along the view axis like the near plane.
	float quad_near = -front.z - h * (abs(x.z) + abs(y.z));
	vec3 pos_view;
	bool on_quad = outside && quad_near > near_dist * 1.01 + 1e-5;
	if (on_quad) {
		// The QuadMesh is 2 x 2, so VERTEX.xy is a corner in [-1, 1].
		pos_view = front + (VERTEX.x * x + VERTEX.y * y) * h;
	} else {
		// The eye is inside the sphere, or so close that the near plane would cut the
		// quad: cover the whole view just past the near plane instead. Every visible point
		// is behind that plane too, and the sphere test discards the rays that miss.
		vec4 corner = INV_PROJECTION_MATRIX * vec4(VERTEX.x, VERTEX.y, 1.0, 1.0);
		pos_view = corner.xyz / corner.w;
		if (ortho) {
			pos_view.z -= 1e-3 * r;
		} else {
			pos_view *= 1.01;
		}
		z = vec3(0.0, 0.0, 1.0);
	}

	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	v_obj_pos = (inv_mv * vec4(pos_view, 1.0)).xyz;
	if (ortho) {
		v_obj_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_obj_ray = v_obj_pos - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
#ifdef NET_VNET
	v_grid = VERTEX.xy;
	// The vertex net on this vertex's own ray, which the fragment below computes the same
	// way for its pixel.
	vec3 vd = -normalize(v_obj_ray);
	vec3 vo = (v_obj_pos - center) / radius;
	vec4 f0;
	vec4 f1;
	vec4 f2;
#ifdef NET_VNET_OFFSET
	vec2 off;
	eval_vnet(vd, vo - dot(vo, vd) * vd, f0, f1, f2, off);
	// The offset moves the vertex in the quad's plane, in quad half-sizes, as
	// train_vnet.py moves it; the border stays put, so the bent grid still covers the
	// quad. The net ran on the undisplaced vertex; the fragment's ray is the true one at
	// the displaced point. Off the quad (the near-plane cover) there is no grid to bend.
	if (on_quad && max(abs(VERTEX.x), abs(VERTEX.y)) < 0.999) {
		pos_view += (off.x * x + off.y * y) * h * offset_gain;
		v_obj_pos = (inv_mv * vec4(pos_view, 1.0)).xyz;
		if (!ortho) {
			v_obj_ray = v_obj_pos - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
		}
	}
#else
	eval_vnet(vd, vo - dot(vo, vd) * vd, f0, f1, f2);
#endif
	v_feat0 = f0;
	v_feat1 = f1;
	v_feat2 = f2;
#endif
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
#ifdef NET_VNET
	eval_pnet(v_feat0, v_feat1, v_feat2, d, p, out0, out1);
#else
#ifdef NET_EXTRA
	// A network variant with an extra input (train/variants.py): its net_eval declares
	// these uniforms. The net was trained with the input in [-1, 1] meaning nothing, and
	// extra_gain takes it past that, so the distortion is the net extrapolating.
	float extra;
	if (extra_source == 0) {
		extra = sin(extra_speed * TIME);
	} else if (extra_source == 1) {
		extra = extra_seed;
	} else {
		// Bands across the world, through the ray's point nearest the centre, drifting.
		vec3 wp = (MODEL_MATRIX * vec4(center + radius * p, 1.0)).xyz;
		extra = sin(extra_freq * dot(wp, vec3(0.8, 0.5, 0.33)) + extra_speed * TIME);
	}
	eval_net(d, p, extra_gain * extra, out0, out1);
#else
	eval_net(d, p, out0, out1);
#endif
#endif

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
	// Never nearer than the quad (reverse Z: nearer is larger). tanh can put a surface a
	// little outside the sphere along its ray, in front of the quad, and depth_behind
	// promises the GPU it is not; clamping keeps that promise in every case.
	DEPTH = min(clip.z / clip.w, FRAGCOORD.z);
	// Light and shadow lookups at the predicted surface, not on the quad.
	LIGHT_VERTEX = surf_view;

#ifdef NET_VNET
	if (grid_lines > 0.0) {
		// Distance to the nearest cell edge or diagonal, in pixels.
		vec2 g = (v_grid * 0.5 + 0.5) * float(grid_n);
		vec2 e = abs(fract(g + 0.5) - 0.5) / max(fwidth(g), vec2(1e-6));
		float diag = abs(fract(g.x - g.y + 0.5) - 0.5) / max(fwidth(g.x - g.y), 1e-6);
		float line = 1.0 - clamp(min(min(e.x, e.y), diag) - 0.5, 0.0, 1.0);
		albedo = mix(albedo, vec3(1.0), grid_lines * line);
	}
#endif
	ALBEDO = srgb_to_linear(albedo);
	NORMAL = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * n_obj));
	ROUGHNESS = roughness;
	METALLIC = metallic;
	SPECULAR = specular;
}
