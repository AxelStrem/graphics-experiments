// Exact signed distances of the solids Godot's primitive meshes draw, in the mesh's local
// space: negative inside. `s` is the mesh's sizes, as RayMarchSolid.describe() makes them.

// s.xyz: half the size.
float sd_box(vec3 p, vec4 s) {
	vec3 q = abs(p) - s.xyz;
	return length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}

// s.x: the radius.
float sd_sphere(vec3 p, vec4 s) {
	return length(p) - s.x;
}

// A CylinderMesh, capped, cones included. s.x: half the height, y: the bottom radius,
// z: the top radius.
float sd_cone(vec3 p, vec4 s) {
	vec2 q = vec2(length(p.xz), p.y);
	vec2 k1 = vec2(s.z, s.x);
	vec2 k2 = vec2(s.z - s.y, 2.0 * s.x);
	vec2 ca = vec2(q.x - min(q.x, q.y < 0.0 ? s.y : s.z), abs(q.y) - s.x);
	vec2 cb = q - k1 + k2 * clamp(dot(k1 - q, k2) / dot(k2, k2), 0.0, 1.0);
	float inside = (cb.x < 0.0 && ca.y < 0.0) ? -1.0 : 1.0;
	return inside * sqrt(min(dot(ca, ca), dot(cb, cb)));
}

// s.x: the ring's radius, y: the tube's.
float sd_torus(vec3 p, vec4 s) {
	return length(vec2(length(p.xz) - s.x, p.y)) - s.y;
}

// s.x: the radius, y: half the length of the axis between the two round ends.
float sd_capsule(vec3 p, vec4 s) {
	p.y -= clamp(p.y, -s.y, s.y);
	return length(p) - s.x;
}

// s.xyz: half the size, w: the x of the ridge (PrismMesh.left_to_right). A triangle's
// distance, extruded along z.
float sd_prism(vec3 p, vec4 s) {
	vec2 a = vec2(-s.x, -s.y);
	vec2 b = vec2(s.x, -s.y);
	vec2 c = vec2(s.w, s.y);
	vec2 e0 = b - a, e1 = c - b, e2 = a - c;
	vec2 v0 = p.xy - a, v1 = p.xy - b, v2 = p.xy - c;
	vec2 q0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
	vec2 q1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
	vec2 q2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
	// The corners go counter-clockwise, so a point inside is left of every edge.
	vec2 d = min(min(vec2(dot(q0, q0), e0.x * v0.y - e0.y * v0.x),
			vec2(dot(q1, q1), e1.x * v1.y - e1.y * v1.x)),
			vec2(dot(q2, q2), e2.x * v2.y - e2.y * v2.x));
	vec2 w = vec2(-sqrt(d.x) * sign(d.y), abs(p.z) - s.z);
	return min(max(w.x, w.y), 0.0) + length(max(w, vec2(0.0)));
}

#ifdef PREFAB
// Joining solids (RayMarchPrefab). min() and max() of distances are bounds of the joined
// solid's, and so are these smooth ones: they round a join over a width of `k`, moving the
// surface by k / 4 at most.
float smooth_min(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

float smooth_max(float a, float b, float k) {
	return -smooth_min(-a, -b, k);
}

// The point in the nearest of `count` copies, `spacing` apart and centred on 0. Exact as
// long as each copy stays in its own part of the space.
vec3 nearest_copy(vec3 p, vec3 count, vec3 spacing) {
	vec3 last = (count - 1.0) * 0.5;
	return p - spacing * (clamp(round(p / spacing + last), vec3(0.0), count - 1.0) - last);
}
#else
// A wrapper in shaders/ defines one SOLID_* before including this, so a shader holds one
// solid only and nothing branches on its type at every step.
#ifdef SOLID_MESH
// A mesh of any shape, from its RayMarchField: the distance on a grid, read between texels,
// so it is off by up to half a texel, most at edges and in thin parts.
uniform sampler3D field_distance : filter_linear, repeat_disable;
uniform vec3 field_from = vec3(-1.0);
uniform vec3 field_size = vec3(2.0);
uniform float field_texel = 0.02;
// The middle of the mesh, which the mappings go round: its origin is often at its foot.
uniform vec3 field_middle = vec3(0.0);
#else
uniform vec4 solid = vec4(1.0);
#endif

float solid_distance(vec3 p) {
#ifdef SOLID_MESH
	vec3 q = clamp(p, field_from, field_from + field_size);
	// Not texture(): the steps of a march have no derivatives to pick a mipmap by.
	return textureLod(field_distance, (q - field_from) / field_size, 0.0).r + length(p - q);
#elif defined(SOLID_BOX)
	return sd_box(p, solid);
#elif defined(SOLID_SPHERE)
	return sd_sphere(p, solid);
#elif defined(SOLID_CONE)
	return sd_cone(p, solid);
#elif defined(SOLID_TORUS)
	return sd_torus(p, solid);
#elif defined(SOLID_CAPSULE)
	return sd_capsule(p, solid);
#else
	return sd_prism(p, solid);
#endif
}
#endif
