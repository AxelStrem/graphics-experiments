#[compute]
#version 450

// Births and deaths of cells, a few a frame, so the partition changes gradually. Below the
// target count, cells are split; above it, cells start dying; at most max_changes of each
// a frame. Cells are lost when the camera's motion carries their sites out of the frame
// (voronoi_advect.glsl), and moving forward that can be many a frame, so births have to
// keep up. At the target, every swap_interval frames, the worst cell is retired and the best
// split, as long as the best's residual is more than swap_ratio times the worst's removal
// cost (up to max_changes pairs), so that cells move to where the picture needs them.
//
// One workgroup does it in rounds, one split and one retirement each. Each round finds,
// over every slot not yet taken this frame:
//   - the alive cell with the largest residual (the most error left in it): the one to split;
//   - the alive cell with the smallest removal cost (what the energy would gain without it):
//     the one to retire;
//   - the first free slot.
//
// A split puts two sites a hair either side of the old one, along the direction of its
// fill's slope, both with its fill: on the frame of the split nothing changes on screen.
// The two are given momentum apart, as if their gradients had pointed that way for a while,
// so they drift a few pixels apart at `speed` and then part as their fills are refitted to
// their halves: with a fill that fits both halves alike, a pair split a hair apart has no
// gradient to separate it and would stay together. A death sets
// the site dying, and voronoi_update.glsl shrinks it away.
//
// One workgroup of 256 threads. Push constant:
//   p0: site slots, target count, min_age (frames), split offset (height units)
//   p1: swap now (0 or 1), swap_ratio, aspect ratio, max_changes

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer StatsBuffer {
	int stats[];
};
layout(set = 0, binding = 2, std430) restrict buffer FillBuffer {
	Fill fills[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

// Every thread owns the slots t, t + 256, t + 512, ... (up to MAX_OWN of them).
#define MAX_OWN 24
#define NONE_HI 2147483647
#define NONE_LO -2147483647

shared int s_alive[256];
shared int s_best[256];
shared int s_best_score[256];
shared int s_worst[256];
shared int s_worst_score[256];
shared int s_free[256];
shared int s_pick[3];

void split_cell(int best, int slot) {
	Site parent = sites[best];
	vec2 dir = fill_direction(fills[best]);
	vec2 offset = dir * pc.p0.w;
	vec2 hi = vec2(pc.p1.z, 1.0);
	Site child = parent;
	child.pos = clamp(parent.pos + offset, vec2(0.0), hi);
	// The update pass steps by -m / sqrt(v), so this moves each away from the other.
	float kick = sqrt(max(parent.v, 1.0e-12));
	child.v = kick * kick;
	child.m = -dir * kick;
	child.age = 0.0;
	parent.pos = clamp(parent.pos - offset, vec2(0.0), hi);
	parent.m = dir * kick;
	parent.age = 0.0;
	sites[best] = parent;
	sites[slot] = child;
	fills[slot] = fills[best];
}

void main() {
	int t = int(gl_LocalInvocationID.x);
	int nmax = int(pc.p0.x);
	float min_age = pc.p0.z;
	int split_score[MAX_OWN];
	int keep_score[MAX_OWN];
	bool free_[MAX_OWN];
	int alive = 0;
	for (int m = 0; m < MAX_OWN; m++) {
		int k = t + 256 * m;
		split_score[m] = NONE_LO;
		keep_score[m] = NONE_HI;
		free_[m] = false;
		if (k >= nmax) {
			continue;
		}
		Site site = sites[k];
		if (site.state == SITE_DEAD) {
			free_[m] = true;
			continue;
		}
		if (site.state != SITE_ALIVE) {
			continue;
		}
		alive++;
		if (site.age < min_age) {
			continue;
		}
		int base = k * STATS_STRIDE;
		if (stats[base + ST_N] >= 16) {
			split_score[m] = stats[base + ST_RESIDUAL];
		}
		keep_score[m] = stats[base + ST_REMOVAL];
	}
	s_alive[t] = alive;
	barrier();
	for (int stride = 128; stride > 0; stride >>= 1) {
		if (t < stride) {
			s_alive[t] += s_alive[t + stride];
		}
		barrier();
	}
	alive = s_alive[0];
	int target = int(pc.p0.y);
	int max_changes = int(pc.p1.w);
	int births = clamp(target - alive, 0, max_changes);
	int retires = clamp(alive - target, 0, max_changes);
	bool swap = births == 0 && retires == 0 && pc.p1.x > 0.5;
	int rounds = swap ? max_changes : max(births, retires);

	for (int r = 0; r < rounds; r++) {
		int best = -1, best_score = NONE_LO;
		int worst = -1, worst_score = NONE_HI;
		int free_slot = NONE_HI;
		for (int m = 0; m < MAX_OWN; m++) {
			int k = t + 256 * m;
			if (split_score[m] > best_score) {
				best_score = split_score[m];
				best = k;
			}
			if (keep_score[m] < worst_score) {
				worst_score = keep_score[m];
				worst = k;
			}
			if (free_[m] && k < free_slot) {
				free_slot = k;
			}
		}
		s_best[t] = best;
		s_best_score[t] = best_score;
		s_worst[t] = worst;
		s_worst_score[t] = worst_score;
		s_free[t] = free_slot;
		barrier();
		for (int stride = 128; stride > 0; stride >>= 1) {
			if (t < stride) {
				int o = t + stride;
				if (s_best_score[o] > s_best_score[t]) {
					s_best_score[t] = s_best_score[o];
					s_best[t] = s_best[o];
				}
				if (s_worst_score[o] < s_worst_score[t]) {
					s_worst_score[t] = s_worst_score[o];
					s_worst[t] = s_worst[o];
				}
				s_free[t] = min(s_free[t], s_free[o]);
			}
			barrier();
		}
		if (t == 0) {
			best = s_best[0];
			worst = s_worst[0];
			free_slot = s_free[0] < nmax ? s_free[0] : -1;
			bool do_split = r < births;
			bool do_retire = r < retires;
			if (swap) {
				float gain = float(s_best_score[0]);
				float loss = max(float(s_worst_score[0]), 1.0);
				do_split = best >= 0 && worst >= 0 && best != worst && gain > pc.p1.y * loss;
				do_retire = do_split;
			}
			if (!(do_split && best >= 0 && free_slot >= 0)) {
				best = -1;
				free_slot = -1;
			}
			if (!(do_retire && worst >= 0) || worst == best) {
				worst = -1;
			}
			if (worst >= 0) {
				sites[worst].state = SITE_DYING;
				sites[worst].age = 0.0;
			}
			if (best >= 0) {
				split_cell(best, free_slot);
			}
			s_pick[0] = best;
			s_pick[1] = worst;
			s_pick[2] = free_slot;
		}
		barrier();
		// The cells and slot taken this round are out of the later rounds: neither half of a
		// split is retired, nor split again, in the same frame.
		for (int p = 0; p < 3; p++) {
			int k = s_pick[p];
			if (k >= 0 && k % 256 == t) {
				int m = k / 256;
				split_score[m] = NONE_LO;
				keep_score[m] = NONE_HI;
				free_[m] = false;
			}
		}
		barrier();
	}
}
