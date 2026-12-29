// micro_block.gdshaderinc for a living thing, for a wrapper that defines one LIFE_*.
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"

uniform vec3 seen_camera;
uniform vec3 seen_place;
uniform float relaxation = 0.85;

// The same detail as the full rays see (raymarch_life.gdshaderinc).
float block_distance(vec3 p, float t, float pixel) {
	vec4 trap;
	vec4 at;
	float s = life_scale * max(grown, 1e-3);
	float d = carved(p, pixel * now_life.w / s, pixel * t / s, trap, at);
	return min(d * relaxation, trap.z);
}

vec3 block_normal(vec3 p, float t, float pixel) {
	float s = life_scale * max(grown, 1e-3);
	return life_normal(p, max(0.5 * pixel * t, 2e-5 * s), pixel * now_life.w / s, pixel * t / s);
}

float block_shade(vec3 p, vec3 n, float t, float pixel) {
	float s = life_scale * max(grown, 1e-3);
	return life_occlusion(p, n, s, max(0.5 * pixel * t, 2e-5 * s), pixel * now_life.w / s);
}

#define BLOCK_HULL hull_half
#define BLOCK_DISTANCE(p, t) block_distance(p, t, seen_pixel)
#define BLOCK_NORMAL(p, t) block_normal(p, t, seen_pixel)
#define BLOCK_SHADE(p, n, t) block_shade(p, n, t, seen_pixel)
#include "res://Experiments/RayMarch/tools/micro_block.gdshaderinc"

void vertex() {
	now_life = life_now(seen_camera, seen_place, seen_eye, TIME);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
}
