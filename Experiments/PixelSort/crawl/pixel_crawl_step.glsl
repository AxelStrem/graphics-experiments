#[compute]
#version 450

// One step on the picture kept from frame to frame. pc.view says which: 0 puts in some of the
// new frame's pixels, chosen at random; a number n, or its negative, compares the pixels n apart in pairs, and swaps
// those in the wrong order. The sign says which of a pixel's two neighbours it pairs with.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/crawl/pixel_crawl.glslinc"

layout(rgba16f, set = 0, binding = 5) uniform restrict image2D kept;

float grey(vec3 c) {
	return pow(max(postfx_luma(c), 0.0), 1.0 / 2.2);
}

bool moves(float g) {
	return g >= MASK_LOW && (g <= MASK_HIGH || MASK_HIGH >= 1.0);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	int step_length = int(pc.view);
	if (step_length == 0) {
		vec4 fresh = texelFetch(color_copy, pixel, 0);
		uint h = uint(pixel.y * size.x + pixel.x) * 0x9e3779b9u + uint(pc.reserved) * 0x85ebca6bu;
		h = (h ^ (h >> 16u)) * 0x7feb352du;
		h = (h ^ (h >> 15u)) * 0x846ca68bu;
		if (float((h ^ (h >> 16u)) >> 8u) / 16777216.0 < REFRESH) {
			imageStore(kept, pixel, fresh);
		}
		return;
	}
	int reach = abs(step_length);
	int place = ALONG.x != 0 ? pixel.x : pixel.y;
	// The first of a pair does the work for both.
	if (((place / reach) & 1) != (step_length > 0 ? 0 : 1)) {
		return;
	}
	ivec2 other = pixel + ALONG * reach;
	if (any(greaterThanEqual(other, size))) {
		return;
	}
	vec4 a = imageLoad(kept, pixel);
	vec4 b = imageLoad(kept, other);
	float ga = grey(a.rgb);
	float gb = grey(b.rgb);
	if (moves(ga) && moves(gb) && (DESCENDING ? ga < gb : ga > gb)) {
		imageStore(kept, pixel, b);
		imageStore(kept, other, a);
	}
}
