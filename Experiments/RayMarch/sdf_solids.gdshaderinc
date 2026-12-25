// Exact signed distances of the solids Godot's primitive meshes draw, in the mesh's local
// space: negative inside. A wrapper in shaders/ defines one SOLID_* before including this,
// so a shader holds one solid only and nothing branches on its type at every step.
// RayMarchSolid (raymarch_solid.gd) fills `solid` from the mesh resource.

uniform vec4 solid = vec4(1.0);

#ifdef SOLID_BOX
// solid.xyz: half the size.
float solid_distance(vec3 p) {
	vec3 q = abs(p) - solid.xyz;
	return length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
}
#endif

#ifdef SOLID_SPHERE
// solid.x: the radius.
float solid_distance(vec3 p) {
	return length(p) - solid.x;
}
#endif

#ifdef SOLID_CONE
// A CylinderMesh, capped, cones included. solid.x: half the height, y: the bottom radius,
// z: the top radius.
float solid_distance(vec3 p) {
	vec2 q = vec2(length(p.xz), p.y);
	vec2 k1 = vec2(solid.z, solid.x);
	vec2 k2 = vec2(solid.z - solid.y, 2.0 * solid.x);
	vec2 ca = vec2(q.x - min(q.x, q.y < 0.0 ? solid.y : solid.z), abs(q.y) - solid.x);
	vec2 cb = q - k1 + k2 * clamp(dot(k1 - q, k2) / dot(k2, k2), 0.0, 1.0);
	float s = (cb.x < 0.0 && ca.y < 0.0) ? -1.0 : 1.0;
	return s * sqrt(min(dot(ca, ca), dot(cb, cb)));
}
#endif

#ifdef SOLID_TORUS
// solid.x: the ring's radius, y: the tube's.
float solid_distance(vec3 p) {
	return length(vec2(length(p.xz) - solid.x, p.y)) - solid.y;
}
#endif

#ifdef SOLID_CAPSULE
// solid.x: the radius, y: half the length of the axis between the two round ends.
float solid_distance(vec3 p) {
	p.y -= clamp(p.y, -solid.y, solid.y);
	return length(p) - solid.x;
}
#endif

#ifdef SOLID_PRISM
// solid.xyz: half the size, w: the x of the ridge (PrismMesh.left_to_right). A triangle's
// distance, extruded along z.
float solid_distance(vec3 p) {
	vec2 a = vec2(-solid.x, -solid.y);
	vec2 b = vec2(solid.x, -solid.y);
	vec2 c = vec2(solid.w, solid.y);
	vec2 e0 = b - a, e1 = c - b, e2 = a - c;
	vec2 v0 = p.xy - a, v1 = p.xy - b, v2 = p.xy - c;
	vec2 q0 = v0 - e0 * clamp(dot(v0, e0) / dot(e0, e0), 0.0, 1.0);
	vec2 q1 = v1 - e1 * clamp(dot(v1, e1) / dot(e1, e1), 0.0, 1.0);
	vec2 q2 = v2 - e2 * clamp(dot(v2, e2) / dot(e2, e2), 0.0, 1.0);
	// The corners go counter-clockwise, so a point inside is left of every edge.
	vec2 d = min(min(vec2(dot(q0, q0), e0.x * v0.y - e0.y * v0.x),
			vec2(dot(q1, q1), e1.x * v1.y - e1.y * v1.x)),
			vec2(dot(q2, q2), e2.x * v2.y - e2.y * v2.x));
	vec2 w = vec2(-sqrt(d.x) * sign(d.y), abs(p.z) - solid.z);
	return min(max(w.x, w.y), 0.0) + length(max(w, vec2(0.0)));
}
#endif
