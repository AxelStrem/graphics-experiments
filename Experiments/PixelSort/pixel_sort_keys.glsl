#[compute]
#version 450

// The pixel sort's keys, one a pixel, with the pixel's index as the value sorted with it.
// pc.view says which:
//   0  path: the pixel's grain and its place along the grain's path. Writes grains[] too.
//   1  colour: the pixel's grain, from grains[], and its brightness, hue, saturation or depth.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_inc.glslinc"

layout(set = 0, binding = 5, std430) restrict buffer Grains { uint grains[]; };
layout(set = 0, binding = 6, std430) restrict writeonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 7, std430) restrict writeonly buffer Values { uint values[]; };

const int PATH_SPIRAL = 0;
const int PATH_INSET = 1;
const int PATH_LINEAR = 2;
const int PATH_HILBERT = 3;

const int SORT_BRIGHTNESS = 0;
const int SORT_HUE = 1;
const int SORT_SATURATION = 2;
const int SORT_DEPTH = 3;

// Place of a cell along the Hilbert curve of a square of 2^order cells a side.
uint hilbert(uvec2 p, int order) {
	uint d = 0u;
	for (int i = order - 1; i >= 0; i--) {
		uvec2 r = (p >> uint(i)) & 1u;
		d = (d << 2u) | ((3u * r.x) ^ r.y);
		// Turn the quadrant, on the bits still to come.
		if (r.y == 0u) {
			if (r.x == 1u) {
				p = ~p;
			}
			p = p.yx;
		}
	}
	return d;
}

// Place along a spiral that has made `turns` turns at the pixel's distance, in `bits` bits.
uint spiral(float turns, float max_turns, vec2 rel, int bits) {
	float a = dot(rel, rel) > 0.0 ? fract(atan(rel.y, rel.x) / TAU + 1.0) : 0.0;
	float turn = clamp(floor(turns - a) + 1.0, 0.0, max_turns + 1.0);
	uint steps = ((1u << uint(bits)) - 1u) / uint(max_turns + 2.0);
	return uint(turn) * steps + min(uint(a * float(steps)), steps - 1u);
}

uint place_on_path(Grain g, int bits) {
	if (PATH == PATH_SPIRAL) {
		return spiral(length(g.rel) / PITCH, ceil(length(g.extent) / PITCH), g.rel, bits);
	}
	if (PATH == PATH_INSET) {
		// The turns are as many as fit between the centre and the nearest side, and wider
		// apart towards the corners.
		float turns = max(g.inner / PITCH, 1.0);
		return spiral(g.gauge * turns, ceil(turns), g.rel, bits);
	}
	if (PATH == PATH_LINEAR) {
		float a = ANGLE + TAU * ANGLE_RANDOM * hash3(ivec2(g.id, 7), 2u).x;
		float along = dot(g.rel, vec2(cos(a), sin(a))) / length(g.extent);
		return uint(clamp(along * 0.5 + 0.5, 0.0, 1.0) * float((1u << uint(min(bits, 24))) - 1u));
	}
	// The curve's square is stretched over the grain's box, so that it never leaves it.
	int order = min(bits / 2, 15);
	vec2 at = clamp(g.rel / g.extent * 0.5 + 0.5, 0.0, 0.999999);
	return hilbert(uvec2(at * float(1 << order)), order);
}

// Near-greys, which have no hue, come first by brightness, and then the rest by hue.
float hue_key(vec3 c, float brightness) {
	float top = max(max(c.r, c.g), c.b);
	float chroma = top - min(min(c.r, c.g), c.b);
	if (chroma < 0.06 * top || top < 1.0e-6) {
		return brightness * 0.12;
	}
	float hue = top == c.r ? (c.g - c.b) / chroma : top == c.g ? 2.0 + (c.b - c.r) / chroma : 4.0 + (c.r - c.g) / chroma;
	return 0.125 + 0.875 * fract(hue / 6.0 + 1.0);
}

float colour_key(ivec2 pixel) {
	if (SORT_KEY == SORT_DEPTH) {
		float raw = postfx_depth_at(pixel);
		// 5 cm to 3 km, in stops; the sky is last.
		return postfx_is_sky(raw) ? 1.0 : min((log2(max(postfx_linear_depth(pixel, raw), 0.05)) + 4.4) / 16.0, 0.999);
	}
	vec3 c = clamp(texelFetch(color_copy, pixel, 0).rgb, 0.0, 65000.0);
	// The colour is linear light, before the tonemapper: 16 stops, 2^-10 to 2^6.
	float brightness = clamp((log2(max(postfx_luma(c), 1.0e-6)) + 10.0) / 16.0, 0.0, 1.0);
	if (SORT_KEY == SORT_BRIGHTNESS) {
		if (HUE_BITS == 0) {
			return brightness;
		}
		float steps = float(1u << uint(KEY_BITS - HUE_BITS));
		return min((min(floor(brightness * steps), steps - 1.0) + hue_key(c, brightness)) / steps, 1.0);
	}
	if (SORT_KEY == SORT_SATURATION) {
		float top = max(max(c.r, c.g), c.b);
		return top > 1.0e-6 ? 1.0 - min(min(c.r, c.g), c.b) / top : 0.0;
	}
	return hue_key(c, brightness);
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	uint i = uint(pixel.y * size.x + pixel.x);
	uint key;
	if (pc.view < 0.5) {
		Grain g = grain_at(pixel);
		grains[i] = uint(g.id) | (uint(clamp(g.edge * 16.0, 0.0, 4095.0)) << 20u);
		int bits = min(32 - GRAIN_BITS, 31);
		key = (uint(g.id) << uint(bits)) | place_on_path(g, bits);
	} else {
		float levels = float((1u << uint(KEY_BITS)) - 1u);
		float k = clamp(colour_key(pixel), 0.0, 1.0);
		key = (GRAIN_ID(grains[i]) << uint(KEY_BITS)) | uint((DESCENDING ? 1.0 - k : k) * levels + 0.5);
	}
	keys[i] = key;
	values[i] = i;
}
