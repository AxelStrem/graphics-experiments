// For the trial of micro-patterns (micro_test.gd): one ray for a block of pixels. Unlike a first pass (granule_first.gdshaderinc) it
// goes on to the surface, and notes on the way how far all the rays of its block may go at once. After what defines BLOCK_HULL,
// BLOCK_DISTANCE, the step to take from a place, BLOCK_NORMAL and BLOCK_SHADE, the occlusion; and BLOCK_READY if something is to be
// done first, with the ray, the box's face that it meets and how far that is.
//
// What it gives: the distance, less than 0 if nothing was hit; the normal in two numbers; and in one the occlusion, in 32 steps, and
// what part of the distance is safe for all, in 64.

uniform int block_steps = 48;
// The camera in the thing's own units, as granule_first.gdshaderinc has it.
uniform vec3 seen_eye;
uniform mat3 seen_axes;
uniform vec2 seen_wide;
uniform float seen_pixel;

vec2 octahedral(vec3 n) {
	n /= abs(n.x) + abs(n.y) + abs(n.z);
	return n.z >= 0.0 ? n.xy : (1.0 - abs(n.yx)) * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xy, vec2(0.0)));
}

void fragment() {
	vec3 rd = normalize(seen_axes * vec3((UV * 2.0 - 1.0) * seen_wide, 1.0));
	float wide = 0.75 * length(2.0 * seen_wide * vec2(dFdx(UV.x), dFdy(UV.y)));
	vec3 safe_rd = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 to_front = (-sign(safe_rd) * BLOCK_HULL - seen_eye) / safe_rd;
	vec3 to_back = (sign(safe_rd) * BLOCK_HULL - seen_eye) / safe_rd;
	float t = max(max(to_front.x, max(to_front.y, to_front.z)), 0.02);
	float last = min(to_back.x, min(to_back.y, to_back.z));
	float free = t;
#ifdef BLOCK_READY
	vec3 face = vec3(greaterThanEqual(to_front, vec3(max(to_front.x, max(to_front.y, to_front.z)))));
	BLOCK_READY(rd, face, t);
#endif
	bool open = true;
	bool hit = false;
	for (int i = 0; i < block_steps && t < last; i++) {
		float d = BLOCK_DISTANCE(seen_eye + rd * t, t);
		if (d < 0.5 * seen_pixel * t) {
			hit = true;
			break;
		}
		// While nothing is near any of them, only as far as is free for all.
		float room = d - wide * t;
		open = open && room > 0.25 * wide * t;
		t += open ? room : d;
		free = open ? t : free;
	}
	if (hit) {
		vec3 p = seen_eye + rd * t;
		vec3 n = BLOCK_NORMAL(p, t);
		COLOR = vec4(t, octahedral(n), floor(clamp(BLOCK_SHADE(p, n, t), 0.0, 1.0) * 31.0) + min(floor(free / t * 64.0), 63.0) / 64.0);
	} else {
		COLOR = vec4(-free, 0.0, 0.0, 0.0);
	}
}
