#[compute]
#version 450

// Writes the streaks. A run's pixels follow each other in the list of addresses, and so do
// its colours in the sorted list, at the same places: the i-th address gets the i-th colour.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/streaks/pixel_streak_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_colour.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer Runs { uint runs[]; };
layout(set = 0, binding = 6, std430) restrict readonly buffer Values { uint values[]; };

const int VIEW_PASS_THROUGH = 1;
const int VIEW_RUNS = 2;
const int VIEW_FAULTS = 3;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size)) || VIEW == VIEW_PASS_THROUGH) {
		return;
	}
	uint i = address_of(pixel);
	uint run = runs[i];
	vec4 own = texelFetch(color_copy, pixel, 0);
	if (!RUN_SORTED(run)) {
		if (VIEW >= VIEW_RUNS) {
			imageStore(color, pixel, vec4(vec3(0.02), own.a));
		}
		return;
	}
	// The 3 passes of the second sort leave its result in the second half.
	uint half_way = uint(size.x * size.y);
	ivec2 from = pixel_of(values[half_way + i]);
	vec3 c = mix(own.rgb, texelFetch(color_copy, from, 0).rgb, AMOUNT);
	if (VIEW == VIEW_RUNS) {
		uint h = hash_u(RUN_START(run));
		c = 0.1 + 0.9 * vec3(h & 255u, (h >> 8u) & 255u, (h >> 16u) & 255u) / 255.0;
	} else if (VIEW == VIEW_FAULTS) {
		// Out of order, or an address that does not lead back to its pixel.
		bool fault = any(notEqual(pixel_of(i), pixel)) || RUN_START(run) != i
				&& colour_key_bits(from) < colour_key_bits(pixel_of(values[half_way + i - 1u]));
		c = fault ? vec3(8.0, 0.0, 0.0) : vec3(0.0, 0.2, 0.0);
	}
	imageStore(color, pixel, vec4(c, own.a));
}
