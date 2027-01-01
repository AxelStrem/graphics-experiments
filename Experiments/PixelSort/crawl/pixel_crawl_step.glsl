#[compute]
#version 450

// One step on the picture kept from frame to frame. pc.view says which: 0 puts in some of the
// new frame's pixels, chosen at random; a number n, or its negative, compares the pixels n apart in pairs, and swaps
// those in the wrong order. The sign says which of a pixel's two neighbours it pairs with.
//
// The fourth channel holds how strongly the pixels of a place move, from 0 to 1 (depth_strength.glslinc). It
// stays with the place when the colours change theirs.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/crawl/pixel_crawl.glslinc"
#include "res://Experiments/Medium/depth_strength.glslinc"
#include "res://Experiments/Medium/depth_entry.glslinc"

layout(rgba16f, set = 0, binding = 5) uniform restrict image2D kept;

// The step of this frame, from 1.
#define STEP pc.p3.x

float random(ivec2 pixel, uint n) {
	uint h = uint(pixel.y * int(pc.raster_size.x) + pixel.x) * 0x9e3779b9u + n * 0x85ebca6bu;
	h = (h ^ (h >> 16u)) * 0x7feb352du;
	h = (h ^ (h >> 15u)) * 0x846ca68bu;
	return float((h ^ (h >> 16u)) >> 8u) / 16777216.0;
}

// See depth_strength.glslinc: 1 where movement is strongest.
float strength_at(ivec2 pixel) {
	return BY_DEPTH == 0.0 && BOOST <= 1.0 ? 1.0 : strength_for(log_distance_at(pixel), SPAN, BY_DEPTH, BOOST);
}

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
		float strength = strength_at(pixel);
		vec4 held = imageLoad(kept, pixel);
		// A turn has just brought this into view (pixel_crawl_turn.glsl). The edge takes the colours beside it, as
		// the renderer's ambient occlusion darkens the last column of the frame.
		ivec2 from = held.a < 0.0 ? clamp(pixel, ivec2(1), size - 2) : pixel;
		vec4 fresh = texelFetch(color_copy, from, 0);
		float chance = entry_for(REFRESH, min(strength * BOOST, 1.0));
		// What held still near the camera and has moved out of the way does not stay behind.
		chance = max(chance, (strength - held.a) * BOOST * 3.0);
		if (random(pixel, uint(pc.reserved)) < chance) {
			held.rgb = fresh.rgb;
		}
		imageStore(kept, pixel, vec4(held.rgb, strength));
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
	// The weaker of the two places decides, so that nothing gets in where things hold still.
	float strength = min(a.a, b.a);
	if (strength < 1.0 && random(pixel, uint(pc.reserved) * 64u + uint(STEP) + 0x40000000u) >= strength) {
		return;
	}
	float ga = grey(a.rgb);
	float gb = grey(b.rgb);
	if (moves(ga) && moves(gb) && (DESCENDING ? ga < gb : ga > gb)) {
		imageStore(kept, pixel, vec4(b.rgb, a.a));
		imageStore(kept, other, vec4(a.rgb, b.a));
	}
}
