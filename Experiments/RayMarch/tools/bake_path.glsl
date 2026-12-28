#[compute]
#version 450
// For tools/bake_paths.gd: for each texel of a grid, the distance to the nearest piece of a
// path, the way to it, and the angle there. Nearest is what has the nearest surface, where the
// path is thicker in one place than in another.

layout(local_size_x = 64) in;

// xyz: a corner of the path, w: the angle at it, which only grows along the path.
layout(set = 0, binding = 0, std430) readonly buffer Path { vec4 path[]; };
layout(set = 0, binding = 1, std430) writeonly buffer Result { vec4 result[]; };
layout(set = 0, binding = 2, std430) writeonly buffer Places { vec4 places[]; };
// For each corner, x: how thick the tube is, as a part of the radius, below 0 where there is no
// piece from here to the next. y: the number of its line.
layout(set = 0, binding = 3, std430) readonly buffer Looks { vec2 looks[]; };

layout(push_constant, std430) uniform Params {
	// xyz: the first texel's centre, w: a texel's side.
	vec4 origin;
	ivec4 size;
	int first;
	int count;
	int corners;
	// The tube's radius where it is thickest.
	float radius;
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
	vec4 place = vec4(0.0);
	vec3 way = vec3(0.0);
	for (int i = 0; i < params.corners - 1; i++) {
		if (looks[i].x < 0.0) {
			continue;
		}
		vec4 a = path[i];
		vec4 along = path[i + 1] - a;
		float t = clamp(dot(p - a.xyz, along.xyz) / max(dot(along.xyz, along.xyz), 1e-12), 0.0, 1.0);
		vec3 off = p - a.xyz - along.xyz * t;
		float thick = mix(looks[i].x, abs(looks[i + 1].x), t);
		float d = length(off) - params.radius * thick;
		if (d < best) {
			best = d;
			way = -off;
			place = vec4(a.w + along.w * t, looks[i].y, thick, 0.0);
		}
	}
	result[k] = vec4(way, length(way));
	places[k] = place;
}
