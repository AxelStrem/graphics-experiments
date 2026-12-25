#[compute]
#version 450
// For tools/bake_fields.gd. Two jobs, by `mode`:
//   0: the winding number of the mesh round each of a list of points, 1 inside, 0 outside.
//      Unlike counting a ray's crossings, it still makes sense where the mesh has holes.
//   1: for each texel of a grid, the distance to the nearest of `pieces`, negative where the
//      winding number is above a half, and which piece that is, and where on it.

layout(local_size_x = 64) in;

// Three corners each.
layout(set = 0, binding = 0, std430) readonly buffer Whole { vec4 whole[]; };
layout(set = 0, binding = 1, std430) readonly buffer Pieces { vec4 pieces[]; };
layout(set = 0, binding = 2, std430) readonly buffer Points { vec4 points[]; };
layout(set = 0, binding = 3, std430) writeonly buffer Result { vec4 result[]; };

layout(push_constant, std430) uniform Params {
	// xyz: the first texel's centre, w: a texel's side.
	vec4 origin;
	ivec4 size;
	int mode;
	int first;
	int count;
	int whole_count;
	int piece_count;
	int pad0;
	int pad1;
	int pad2;
} params;

// Van Oosterom and Strackee's solid angle of each triangle, summed.
float winding(vec3 p) {
	float sum = 0.0;
	for (int i = 0; i < params.whole_count; i++) {
		vec3 a = whole[i * 3].xyz - p;
		vec3 b = whole[i * 3 + 1].xyz - p;
		vec3 c = whole[i * 3 + 2].xyz - p;
		float la = length(a), lb = length(b), lc = length(c);
		float n = dot(a, cross(b, c));
		float d = la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb;
		if (n != 0.0 || d != 0.0) {
			sum += atan(n, d);
		}
	}
	// Godot's front faces go clockwise, which turns the sign.
	return -sum / 6.28318530718;
}

// The nearest point of a triangle as weights of b and c (Ericson, Real-Time Collision
// Detection, 5.1.5).
vec2 nearest(vec3 p, vec3 a, vec3 b, vec3 c) {
	vec3 ab = b - a, ac = c - a, ap = p - a;
	float d1 = dot(ab, ap), d2 = dot(ac, ap);
	if (d1 <= 0.0 && d2 <= 0.0) return vec2(0.0);
	vec3 bp = p - b;
	float d3 = dot(ab, bp), d4 = dot(ac, bp);
	if (d3 >= 0.0 && d4 <= d3) return vec2(1.0, 0.0);
	float vc = d1 * d4 - d3 * d2;
	if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) return vec2(d1 / (d1 - d3), 0.0);
	vec3 cp = p - c;
	float d5 = dot(ab, cp), d6 = dot(ac, cp);
	if (d6 >= 0.0 && d5 <= d6) return vec2(0.0, 1.0);
	float vb = d5 * d2 - d1 * d6;
	if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) return vec2(0.0, d2 / (d2 - d6));
	float va = d3 * d6 - d5 * d4;
	if (va <= 0.0 && d4 - d3 >= 0.0 && d5 - d6 >= 0.0) {
		float w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
		return vec2(1.0 - w, w);
	}
	return vec2(vb, vc) / (va + vb + vc);
}

void main() {
	int i = int(gl_GlobalInvocationID.x);
	if (i >= params.count) {
		return;
	}
	i += params.first;
	if (params.mode == 0) {
		result[i] = vec4(winding(points[i].xyz));
		return;
	}
	vec3 p = params.origin.xyz + params.origin.w
			* vec3(i % params.size.x, i / params.size.x % params.size.y, i / (params.size.x * params.size.y));
	float best = 1e30;
	int which = 0;
	vec2 at = vec2(0.0);
	for (int k = 0; k < params.piece_count; k++) {
		vec3 a = pieces[k * 3].xyz, b = pieces[k * 3 + 1].xyz, c = pieces[k * 3 + 2].xyz;
		vec2 w = nearest(p, a, b, c);
		vec3 d = p - (a + (b - a) * w.x + (c - a) * w.y);
		float d2 = dot(d, d);
		if (d2 < best) {
			best = d2;
			which = k;
			at = w;
		}
	}
	result[i] = vec4(sqrt(best) * (winding(p) > 0.5 ? -1.0 : 1.0), float(which), at);
}
