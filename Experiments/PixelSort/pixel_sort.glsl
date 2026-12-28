#[compute]
#version 450

// Writes the sorted picture. path[] holds the pixels in order of (grain, place on its path)
// and values[], from its half the sort ended in, the pixels in order of (grain, colour key).
// A grain has the same stretch of both, so the i-th place of the screen gets the i-th colour.
// Pixels outside the mask are left as they are.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_mask.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer Path { uint path[]; };
layout(set = 0, binding = 6, std430) restrict readonly buffer Values { uint values[]; };
layout(set = 0, binding = 7, std430) restrict readonly buffer Grains { uint grains[]; };

const int VIEW_PASS_THROUGH = 1;
const int VIEW_GRAINS = 2;

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(at, size)) || VIEW == VIEW_PASS_THROUGH) {
		return;
	}
	int i = at.y * size.x + at.x;
	// An odd number of 8-bit passes leaves the result in the second half.
	int offset = (((GRAIN_BITS + KEY_BITS) / 8) & 1) * size.x * size.y;
	int to = int(path[i]);
	int from = int(values[offset + i]);
	ivec2 pixel = ivec2(to % size.x, to / size.x);
	if (MASKED && !in_mask(pixel)) {
		return;
	}
	vec4 own = texelFetch(color_copy, pixel, 0);
	vec3 c = texelFetch(color_copy, ivec2(from % size.x, from / size.x), 0).rgb;
	c = mix(own.rgb, c, AMOUNT);
	if (VIEW == VIEW_GRAINS) {
		c = hash3(ivec2(int(GRAIN_ID(grains[to])), 11), 3u);
	}
	if (LINE_PX > 0.0) {
		// Each of the two grains at a side draws half the line.
		float line = clamp(0.5 * LINE_PX + 0.5 - GRAIN_EDGE(grains[to]), 0.0, 1.0);
		c *= 1.0 - line * LINE_DARKENING;
	}
	imageStore(color, pixel, vec4(c, own.a));
}
