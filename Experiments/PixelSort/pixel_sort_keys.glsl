#[compute]
#version 450

// The pixel sort's keys, one a pixel, with the pixel's index as the value sorted with it.
// pc.view says which:
//   0  path: the pixel's grain and its place along the grain's path. Writes grains[] too.
//   1  colour: the pixel's grain, from grains[], and its brightness, hue, saturation or depth.
//   2  mask: 0 or 1, as the i-th pixel of the path list is in the mask or not. Sorting by it
//      keeps the path's order among the pixels in the mask, and puts the others after them.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_colour.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_mask.glslinc"

layout(set = 0, binding = 5, std430) restrict buffer Grains { uint grains[]; };
layout(set = 0, binding = 6, std430) restrict writeonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 7, std430) restrict writeonly buffer Values { uint values[]; };
layout(set = 0, binding = 8, std430) restrict readonly buffer Path { uint path[]; };

const int PATH_SPIRAL = 0;
const int PATH_INSET = 1;
const int PATH_LINEAR = 2;
const int PATH_HILBERT = 3;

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

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	uint i = uint(pixel.y * size.x + pixel.x);
	uint value = i;
	uint key;
	if (pc.view < 0.5) {
		Grain g = grain_at(pixel);
		grains[i] = uint(g.id) | (uint(clamp(g.edge * 16.0, 0.0, 4095.0)) << 20u);
		int bits = min(32 - GRAIN_BITS, 31);
		key = (uint(g.id) << uint(bits)) | place_on_path(g, bits);
	} else if (pc.view < 1.5) {
		uint grain = MASKED && !in_mask(pixel) ? NO_GRAIN : GRAIN_ID(grains[i]);
		key = (grain << uint(KEY_BITS)) | colour_key_bits(pixel);
	} else {
		value = path[i];
		key = in_mask(ivec2(int(value) % size.x, int(value) / size.x)) ? 0u : 1u;
	}
	keys[i] = key;
	values[i] = value;
}
