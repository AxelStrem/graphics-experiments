#[compute]
#version 450

// Births and retirements of lines, so that the partition changes gradually: one line is
// born or dies at a time (its merged regions are fitted, lines_insert.glsl), and a change
// starts at most every `interval` frames.
//   - Below the target count, a line is born at the strongest peak of the Hough
//     accumulator (lines_hough.glsl) that is away from every live line, if the peak's
//     error is over spawn_min.
//   - Above it, the line of least removal cost is retired.
//   - At the target, the line of least removal cost is retired when the best peak's error
//     is over swap_ratio times that cost, and a line is born at the peak once it has gone.
// Both scores are an error per unit of width, summed along the line: the removal cost is
// the band's sum of e_across - e_own over its width (lines_grad.glsl), the peak the votes
// of three bins of rho over their width.
//
// While the effect warms up, after its buffers are made or the camera cuts, up to
// warm_births lines are born a frame, whole and at once, until the target is reached or
// no peak is left over spawn_min.
//
// One workgroup of 256 threads. Push constant:
//   p0: line slots, target count, min_age (frames), aspect ratio
//   p1: grow mode, interval (frames), swap_ratio, spawn_min
//   p2: warm births a frame, band half-width h, sample area, initial extent (grow)
//   p3: frame number, separation in theta (radians), separation in rho, warm-up frames

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer LineBuffer {
	Line lines[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 2, std430) restrict buffer ControlBuffer {
	uint control[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer HoughBuffer {
	int hough[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#define MAX_FREE 8
#define MAX_ROUNDS 12
#define SUPPRESS 3

shared uint s_live;
shared uint s_transition;
shared uint s_worst_score;
shared uint s_worst;
shared uint s_free_count;
shared uint s_free[MAX_FREE];
shared uint s_wanted;
shared float s_threshold;
shared bool s_swap;
shared int s_best_value;
shared uint s_best_bin;
shared bool s_near;
shared uint s_born;
shared uint s_tried;
shared ivec2 s_tried_bins[MAX_ROUNDS];
shared uint s_accepted[MAX_FREE];
shared bool s_done;

// A float as a uint that sorts the same way.
uint ordered(float f) {
	uint b = floatBitsToUint(f);
	return (b & 0x80000000u) != 0u ? ~b : b | 0x80000000u;
}

float removal_cost(int k) {
	return float(grads[4 * k + 2]) / G_S * pc.p2.z / (2.0 * pc.p2.y);
}

float r_max() {
	return 0.5 * sqrt(pc.p0.w * pc.p0.w + 1.0);
}

int peak_value(int tb, int rb) {
	int v = 0;
	for (int dr = -1; dr <= 1; dr++) {
		int r = rb + dr;
		if (r >= 0 && r < HOUGH_R) {
			v += hough[2 * (tb * HOUGH_R + r)];
		}
	}
	return v;
}

// The error a peak's votes stand for, as an error per unit width along the line.
float peak_error(int value) {
	float bin_width = 2.0 * r_max() / float(HOUGH_R);
	return float(value) / H_S * pc.p2.z / (3.0 * bin_width);
}

bool suppressed(int tb, int rb) {
	for (uint i = 0u; i < s_tried; i++) {
		ivec2 b = s_tried_bins[i];
		int dt = abs(tb - b.x);
		dt = min(dt, HOUGH_T - dt);
		if (dt <= SUPPRESS && abs(rb - b.y) <= SUPPRESS) {
			return true;
		}
	}
	return false;
}

void birth(uint slot, int tb, int rb, uint serial) {
	float theta = (float(tb) + 0.5) * PI / float(HOUGH_T);
	float rho = (float(rb) + 0.5) / float(HOUGH_R) * 2.0 * r_max() - r_max();
	int bin = 2 * (tb * HOUGH_R + rb);
	float seed = float(hough[bin + 1]) / max(float(hough[bin]), 1.0);
	vec2 ch = chord(theta, rho, pc.p0.w);
	seed = clamp(seed, ch.x - ch.y, ch.x + ch.y);
	bool warm = control[CTL_WARM] != 0u;
	bool grow = pc.p1.x > 0.5;
	Line l;
	l.a = vec4(theta, rho, warm || grow ? 1.0 : 0.0, 0.0);
	l.b = vec4(0.0);
	l.c = vec4(ch, seed, warm || !grow ? -1.0 : pc.p2.w);
	l.d = vec4(float(warm ? LINE_ALIVE : LINE_BORN), 0.0, 0.0, 0.0);
	uint frame = uint(pc.p3.x);
	uint h0 = hash_u(slot * 0x9e3779b1u ^ hash_u(frame * 0x85ebca77u + serial));
	l.k = uvec4(hash_u(h0 + 1u), hash_u(h0 + 2u), hash_u(h0 + 3u), hash_u(h0 + 4u));
	lines[slot] = l;
}

void retire(uint slot) {
	Line l = lines[slot];
	l.d.x = float(LINE_DYING);
	if (pc.p1.x > 0.5) {
		// Retracts towards the middle of its chord.
		l.c.z = l.c.x;
		l.c.w = l.c.y + 0.01;
	}
	lines[slot] = l;
}

void main() {
	uint t = gl_LocalInvocationIndex;
	if (t == 0u) {
		s_live = 0u;
		s_transition = 0u;
		s_worst_score = NONE;
		s_worst = NONE;
		s_free_count = 0u;
		s_born = 0u;
		s_tried = 0u;
		s_done = false;
	}
	barrier();
	int slots = int(pc.p0.x);
	for (int k = int(t); k < slots; k += 256) {
		uint state = uint(lines[k].d.x);
		if (state == LINE_ALIVE || state == LINE_BORN) {
			atomicAdd(s_live, 1u);
		}
		if (state == LINE_BORN || state == LINE_DYING) {
			atomicAdd(s_transition, 1u);
		}
		if (state == LINE_ALIVE && lines[k].a.w >= pc.p0.z) {
			atomicMin(s_worst_score, ordered(removal_cost(k)));
		}
		if (state == LINE_DEAD && lines[k].d.y >= 2.0) {
			uint i = atomicAdd(s_free_count, 1u);
			if (i < MAX_FREE) {
				s_free[i] = uint(k);
			}
		}
	}
	barrier();
	for (int k = int(t); k < slots; k += 256) {
		if (uint(lines[k].d.x) == LINE_ALIVE && lines[k].a.w >= pc.p0.z
				&& ordered(removal_cost(k)) == s_worst_score) {
			atomicMin(s_worst, uint(k));
		}
	}
	barrier();

	// What this frame may do.
	if (t == 0u) {
		uint target = uint(pc.p0.y);
		uint since = control[CTL_SINCE] + 1u;
		uint frames = control[CTL_FRAMES] + 1u;
		bool warm = control[CTL_WARM] != 0u && s_live < target && float(frames) < pc.p3.w;
		uint free_count = min(s_free_count, uint(MAX_FREE));
		s_wanted = 0u;
		s_swap = false;
		s_threshold = pc.p1.w;
		if (warm) {
			s_wanted = min(min(uint(pc.p2.x), target - s_live), free_count);
		} else if (s_transition == 0u && float(since) >= pc.p1.y) {
			if (s_live > target) {
				if (s_worst != NONE) {
					retire(s_worst);
					since = 0u;
				}
			} else if (s_live < target) {
				s_wanted = min(1u, free_count);
			} else if (s_worst != NONE) {
				s_swap = true;
				s_wanted = 1u;
				s_threshold = max(pc.p1.z * removal_cost(int(s_worst)), pc.p1.w);
			}
		}
		control[CTL_WARM] = warm ? 1u : 0u;
		control[CTL_FRAMES] = frames;
		control[CTL_SINCE] = since;
		control[CTL_LIVE] = s_live;
	}
	barrier();
	if (s_wanted == 0u) {
		return;
	}

	// The peaks, best first, skipping those near the peaks tried already and those near a
	// live line, until enough are found or the best left is too weak.
	for (int round = 0; round < MAX_ROUNDS; round++) {
		if (t == 0u) {
			s_best_value = 0;
			s_best_bin = NONE;
			s_near = false;
		}
		barrier();
		int local_best = 0;
		uint local_bin = NONE;
		for (int b = int(t); b < HOUGH_T * HOUGH_R; b += 256) {
			int tb = b / HOUGH_R;
			int rb = b % HOUGH_R;
			int v = peak_value(tb, rb);
			if (v > local_best && !suppressed(tb, rb)) {
				local_best = v;
				local_bin = uint(b);
			}
		}
		atomicMax(s_best_value, local_best);
		barrier();
		if (local_bin != NONE && local_best == s_best_value) {
			atomicMin(s_best_bin, local_bin);
		}
		barrier();
		if (s_best_bin == NONE || peak_error(s_best_value) <= s_threshold) {
			break;
		}
		int tb = int(s_best_bin) / HOUGH_R;
		int rb = int(s_best_bin) % HOUGH_R;
		float theta = (float(tb) + 0.5) * PI / float(HOUGH_T);
		float rho = (float(rb) + 0.5) / float(HOUGH_R) * 2.0 * r_max() - r_max();
		for (int k = int(t); k < slots; k += 256) {
			uint state = uint(lines[k].d.x);
			// A dying line is going; a new one may take its place.
			if (state == LINE_DEAD || state == LINE_DYING) {
				continue;
			}
			float dt = theta - lines[k].a.x;
			float r = lines[k].a.y;
			if (dt > 0.5 * PI) {
				dt -= PI;
				r = -r;
			} else if (dt < -0.5 * PI) {
				dt += PI;
				r = -r;
			}
			if (abs(dt) < pc.p3.y && abs(rho - r) < pc.p3.z) {
				s_near = true;
			}
		}
		barrier();
		if (t == 0u) {
			s_tried_bins[s_tried] = ivec2(tb, rb);
			s_tried++;
			if (!s_near) {
				s_accepted[s_born] = s_best_bin;
				s_born++;
			}
			s_done = s_born >= s_wanted;
		}
		barrier();
		if (s_done) {
			break;
		}
	}
	if (t == 0u && s_born == 0u && control[CTL_WARM] != 0u) {
		// No peak left worth a line: the warm-up is over, and swaps take it from here.
		control[CTL_WARM] = 0u;
	}
	if (t == 0u && s_born > 0u) {
		if (s_swap) {
			// The birth follows once the retired line has gone.
			retire(s_worst);
		} else {
			for (uint i = 0u; i < min(s_born, min(s_free_count, uint(MAX_FREE))); i++) {
				birth(s_free[i], int(s_accepted[i]) / HOUGH_R, int(s_accepted[i]) % HOUGH_R, i);
			}
		}
		control[CTL_SINCE] = 0u;
	}
}
