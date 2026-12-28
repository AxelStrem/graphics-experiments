// The first pass of a living thing, for a wrapper that defines one LIFE_*, and GRANULE to go by its granule: few rays, each
// for all the pixels it covers, find how far those may go at once (granule_first.gdshaderinc). RayMarchGranule has it drawn
// before each frame that uses it.
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#ifdef GRANULE
#include "res://Experiments/RayMarch/granule_buds.gdshaderinc"
#endif
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"

// The camera and the thing's middle, in the world.
uniform vec3 seen_camera;
uniform vec3 seen_place;

float first_distance(vec3 p, float t, float pixel) {
	vec4 trap;
	vec4 at;
	float s = life_scale * max(grown, 1e-3);
	return carved(p, pixel * t / s, pixel * t / s, trap, at);
}

#define FIRST_HULL hull_half
#define FIRST_DISTANCE(p, t) first_distance(p, t, seen_pixel)
#define FIRST_STEP 0.85
#include "res://Experiments/RayMarch/granule_first.gdshaderinc"

void vertex() {
	now_life = life_now(seen_camera, seen_place, seen_eye, TIME);
}
