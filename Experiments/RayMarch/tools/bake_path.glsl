#[compute]
#version 450
// For tools/bake_paths.gd: for each texel of a grid, the distance to the nearest piece of a
// path, the way to it, and the angle there.

layout(local_size_x = 64) in;

// xyz: a corner of the path, w: the angle at it, which only grows along the path.
layout(set = 0, binding = 0, std430) readonly buffer Path { vec4 path[]; };
layout(set = 0, binding = 1, std430) writeonly buffer Result { vec4 result[]; };
layout(set = 0, binding = 2, std430) writeonly buffer Angles { float angles[]; };

layout(push_constant, std430) uniform Params {
	// xyz: the first texel's centre, w: a texel's side.
	vec4 origin;
	ivec4 size;
	int first;
	int count;
	int corners;
	int pad;
} params;

void main() {
	int k = int(gl_GlobalInvocationID.x);
	if (k >= params.count) {
		return;
	}
	k += params.first;
	ivec3 at = ivec3(k % params.size.x, (k / params.size.x) % params.size.y, k / (params.size.x * params.size.y));
	vec3 p = params.origin.xyz + vec3(at) * params.origin.w;
	float best = 1e30;
	float angle = 0.0;
	vec3 way = vec3(0.0);
	for (int i = 0; i < params.corners - 1; i++) {
		vec4 a = path[i];
		vec4 along = path[i + 1] - a;
		float t = clamp(dot(p - a.xyz, along.xyz) / max(dot(along.xyz, along.xyz), 1e-12), 0.0, 1.0);
		vec3 off = p - a.xyz - along.xyz * t;
		float d = dot(off, off);
		if (d < best) {
			best = d;
			way = -off;
			angle = a.w + along.w * t;
		}
	}
	result[k] = vec4(way, sqrt(best));
	angles[k] = angle;
}
