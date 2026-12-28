// The first pass of a living thing, for a wrapper that defines one LIFE_*, and GRANULE to go by its granule: few rays, each
// for all the pixels it covers, find how far those may go at once (granule_first.gdshaderinc). RayMarchFirst has it drawn
// before each frame that uses it.
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#ifdef GRANULE
#ifdef LIFE_HEAD
#include "res://Experiments/RayMarch/granule_head.gdshaderinc"
#else
#include "res://Experiments/RayMarch/granule_buds.gdshaderinc"
#endif
#endif
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"

// The camera and the thing's middle, in the world.
uniform vec3 seen_camera;
uniform vec3 seen_place;

uniform float relaxation = 0.85;

// As long a step as the march would take from here, and by the shape that it sees: a thing with arms asks only the nearest of
// them, and trap.z says how far the others are at least.
float first_distance(vec3 p, float t, float pixel) {
	vec4 trap;
	vec4 at;
	float s = life_scale * max(grown, 1e-3);
	float d = carved(p, pixel * now_life.w / s, pixel * t / s, trap, at);
	return min(d * relaxation, trap.z);
}

#define FIRST_HULL hull_half
#define FIRST_DISTANCE(p, t) first_distance(p, t, seen_pixel)
#define FIRST_STEP 1.0
#include "res://Experiments/RayMarch/granule_first.gdshaderinc"

void vertex() {
	now_life = life_now(seen_camera, seen_place, seen_eye, TIME);
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
}
