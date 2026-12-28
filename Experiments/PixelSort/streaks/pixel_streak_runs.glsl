#[compute]
#version 450

// Finds the runs of pixels to sort in one line a workgroup, and makes the first sort's keys:
// a 16-bit colour key a pixel, with the pixel's address as its value. Each thread takes a
// stretch of the line, notes the last break in it, and learns from the stretches before
// where the run it begins in started.

#define POSTFX_OWN_LOCAL_SIZE
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/streaks/pixel_streak_inc.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_colour.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_mask.glslinc"

const int THREADS = 256;
layout(local_size_x = THREADS) in;

layout(set = 0, binding = 5, std430) restrict writeonly buffer Runs { uint runs[]; };
layout(set = 0, binding = 6, std430) restrict writeonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 7, std430) restrict writeonly buffer Values { uint values[]; };

// The place of the last break at or before the end of each thread's stretch, -1 for none.
shared int s_last[THREADS];

float raw_depth_at(int line, int place) {
	return postfx_depth_at(pixel_at(line, clamp(place, 0, lines_and_length().x - 1)));
}

// Whether the depth breaks between a place and the one before. On a flat surface raw depth
// is linear along the screen, so the step between the two is compared with the slopes on
// both sides, and the ground does not break however far it recedes. The gentler slope
// counts: across an outline with a pixel of a depth half way, the steeper one is part of
// the step itself, and the run would go through.
bool depth_breaks(int line, int place) {
	float a0 = raw_depth_at(line, place - 2);
	float a1 = raw_depth_at(line, place - 1);
	float b0 = raw_depth_at(line, place);
	float b1 = raw_depth_at(line, place + 1);
	float before = a1 - a0;
	float after = b1 - b0;
	float slope = before * after <= 0.0 ? 0.0 : abs(before) < abs(after) ? before : after;
	return abs(b0 - a1 - slope) > DEPTH_EDGE * max(a1, b0);
}

// Whether a run starts at a place in the mask, given whether the one before is in it too.
bool starts_run(int line, int place, bool before, int cut) {
	if (!before || (cut >= 0 && (place + cut) % MAX_LENGTH == 0)) {
		return true;
	}
	// The line has gone round the frame's border.
	ivec2 n = lines_and_length();
	if (floor(float(line + shear(place)) / float(n.y)) != floor(float(line + shear(place - 1)) / float(n.y))) {
		return true;
	}
	return DEPTH_EDGE > 0.0 && depth_breaks(line, place);
}

void main() {
	int length = lines_and_length().x;
	int line = int(gl_WorkGroupID.x);
	int thread = int(gl_LocalInvocationID.x);
	// Where the cuts of long runs lie differs from line to line but not from frame to frame.
	// None where a whole line is short enough.
	int cut = MAX_LENGTH >= length ? -1 : int(hash_u(uint(line) + SEED * 65536u) % uint(MAX_LENGTH));
	int stretch = (length + THREADS - 1) / THREADS;
	int first = thread * stretch;
	int end = min(first + stretch, length);

	// Bits of the stretch's places: in the mask, and a break. 128 places are a line of 32768.
	uint sorted[4] = uint[4](0u, 0u, 0u, 0u);
	uint breaks[4] = uint[4](0u, 0u, 0u, 0u);
	int last = -1;
	bool before = first > 0 && first < length && in_mask(pixel_at(line, first - 1));
	for (int place = first; place < end; place++) {
		int k = place - first;
		bool inside = in_mask(pixel_at(line, place));
		if (inside) {
			sorted[k >> 5] |= 1u << uint(k & 31);
		}
		if (!inside || starts_run(line, place, before, cut)) {
			breaks[k >> 5] |= 1u << uint(k & 31);
			last = place;
		}
		before = inside;
	}
	s_last[thread] = last;
	barrier();
	// The highest of all threads up to each, doubling the distance.
	for (int d = 1; d < THREADS; d *= 2) {
		int other = thread >= d ? s_last[thread - d] : -1;
		barrier();
		s_last[thread] = max(s_last[thread], other);
		barrier();
	}
	int start = thread > 0 ? s_last[thread - 1] : 0;

	uint base = uint(line * length);
	for (int place = first; place < end; place++) {
		int k = place - first;
		if ((breaks[k >> 5] & (1u << uint(k & 31))) != 0u) {
			start = place;
		}
		bool inside = (sorted[k >> 5] & (1u << uint(k & 31))) != 0u;
		uint address = base + uint(place);
		runs[address] = (base + uint(start)) | (inside ? 0x80000000u : 0u);
		keys[address] = inside ? colour_key_bits(pixel_at(line, place)) : 0u;
		values[address] = address;
	}
}
