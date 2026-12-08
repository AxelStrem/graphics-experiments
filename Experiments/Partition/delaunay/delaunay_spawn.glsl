#[compute]
#version 450

// Births and deaths of vertices, a few at a time, so the triangulation changes gradually
// and the count of free vertices stays at the target. The sides' and corners' vertices are
// never born or retired. Below the target, vertices are born; above it, they start dying;
// at the target, every swap_interval frames, a vertex is born and one retired in pairs
// while the birth's residual is more than swap_ratio times the death's removal cost.
//
// - A birth is a new vertex at the worst fit sample of the vertex with the most residual
//   (delaunay_stats.glsl), with the colour the fill already has there: a vertex inserted
//   into a linear interpolant with its own value leaves it unchanged inside the triangle it
//   splits, so the picture does not jump; only the Delaunay flips round it change the
//   fill, a little. The fit then moves and recolours it. A vertex is not a source while
//   it or a neighbour is younger than BIRTH_AGE, so births do not pile up in one place
//   before the last has settled.
// - A death sets the vertex of least removal cost dying, onto its nearest neighbour,
//   for fade_frames (delaunay_update.glsl moves it there). A vertex some other is dying
//   onto, or that neighbour, is not retired.
//
// One workgroup of 256 threads, each owning the slots t, t + 256, ... Push constant:
//   p0: vertex slots, target count, min_age, swap now (0 or 1)
//   p1: swap_ratio, max_changes, fade_frames, -
//   p2: fit width, fit height

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#define HAS_FANS
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict buffer InfoBuffer {
	ivec4 infos[];
};
layout(set = 0, binding = 2, std430) restrict buffer ColorBuffer {
	vec4 colors[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer AccBuffer {
	int acc[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer FanBuffer {
	int fans[];
};
layout(set = 0, binding = 5, std430) restrict readonly buffer FitBuffer {
	vec4 fitted[];
};
layout(set = 0, binding = 6, std430) restrict buffer ControlBuffer {
	int control[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/delaunay/delaunay_inc.glslinc"

#define MAX_OWN 24
#define MASK_WORDS 192
#define NONE_HI 2147483647
#define NONE_LO -2147483647
#define BIRTH_AGE 15.0

shared uint s_held[MASK_WORDS];
shared int s_live[256];
shared int s_best[256];
shared int s_best_score[256];
shared int s_worst[256];
shared int s_worst_score[256];
shared int s_free[256];
shared int s_pick[4];

void hold(int k) {
	if (k >= 0 && k < MASK_WORDS * 32) {
		atomicOr(s_held[k >> 5], 1u << uint(k & 31));
	}
}

bool held(int k) {
	return k >= 0 && k < MASK_WORDS * 32 && (s_held[k >> 5] & (1u << uint(k & 31))) != 0u;
}

void main() {
	int t = int(gl_LocalInvocationID.x);
	int nmax = int(pc.p0.x);
	float min_age = pc.p0.z;
	if (t < MASK_WORDS) {
		s_held[t] = 0u;
	}
	barrier();
	// The targets of dying vertices are held: they may not die themselves.
	for (int m = 0; m < MAX_OWN; m++) {
		int k = t + 256 * m;
		if (k < nmax && sites[k].state == SITE_DYING) {
			hold(k);
			hold(infos[k].y);
		}
	}
	barrier();

	int split_score[MAX_OWN];
	int keep_score[MAX_OWN];
	bool free_[MAX_OWN];
	int live = 0;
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
		bool is_free = infos[k].x == KIND_FREE;
		if (is_free) {
			live++;
		}
		int base = k * ASTRIDE;
		// A source of births: settled, with a settled neighbourhood, and a seed.
		if (acc[base + A_N] >= 8 && acc[base + A_WORST] > 0 && site.age >= BIRTH_AGE) {
			bool settled = true;
			int n = fan_count(k);
			for (int f = 0; f < n; f++) {
				settled = settled && sites[fan_at(k, f)].age >= BIRTH_AGE;
			}
			if (settled) {
				split_score[m] = acc[base + A_RESIDUAL];
			}
		}
		if (is_free && site.age >= min_age && !held(k)) {
			int u = fan_nearest(k);
			if (u >= 0 && sites[u].state == SITE_ALIVE && !held(u)) {
				keep_score[m] = acc[base + A_REMOVAL];
			}
		}
	}
	s_live[t] = live;
	barrier();
	for (int stride = 128; stride > 0; stride >>= 1) {
		if (t < stride) {
			s_live[t] += s_live[t + stride];
		}
		barrier();
	}
	live = s_live[0];
	if (t == 0) {
		control[CTL_LIVE] = live;
	}
	int target = int(pc.p0.y);
	int max_changes = int(pc.p1.y);
	int births = clamp(target - live, 0, max_changes);
	int retires = clamp(live - target, 0, max_changes);
	bool swap = births == 0 && retires == 0 && pc.p0.w > 0.5;
	int rounds = swap ? max_changes : max(births, retires);
	ivec2 fit = ivec2(pc.p2.xy);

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
			best = s_best_score[0] > NONE_LO ? s_best[0] : -1;
			worst = s_worst_score[0] < NONE_HI ? s_worst[0] : -1;
			free_slot = s_free[0] < nmax ? s_free[0] : -1;
			bool do_birth = r < births;
			bool do_death = r < retires;
			if (swap) {
				float gain = float(s_best_score[0]);
				float loss = max(float(s_worst_score[0]), 1.0);
				do_birth = best >= 0 && worst >= 0 && best != worst && gain > pc.p1.x * loss;
				do_death = do_birth;
			}
			if (!(do_birth && best >= 0 && free_slot >= 0)) {
				best = -1;
				free_slot = -1;
			}
			if (!(do_death && worst >= 0) || worst == best) {
				worst = -1;
			}
			int u = worst >= 0 ? fan_nearest(worst) : -1;
			if (worst >= 0) {
				sites[worst].state = SITE_DYING;
				infos[worst] = ivec4(KIND_FREE, u, int(pc.p1.z), 0);
			}
			if (best >= 0) {
				int idx = int(uint(acc[best * ASTRIDE + A_WORST]) & SEED_MASK);
				ivec2 s = ivec2(idx % fit.x, idx / fit.x);
				Site child;
				child.pos = (vec2(s) + 0.5) / float(fit.y);
				child.m = vec2(0.0);
				child.v = 0.0;
				child.w = 0.0;
				child.age = 0.0;
				child.state = SITE_ALIVE;
				sites[free_slot] = child;
				infos[free_slot] = ivec4(KIND_FREE, -1, 0, 0);
				colors[free_slot] = vec4(fitted[idx].rgb, 1.0);
			}
			s_pick[0] = best;
			s_pick[1] = worst;
			s_pick[2] = free_slot;
			s_pick[3] = u;
		}
		barrier();
		// What this round took is out of the later rounds: the source of a birth (its
		// seed is spent), the dying vertex and its target, the slot filled.
		for (int p = 0; p < 4; p++) {
			int k = s_pick[p];
			if (k >= 0 && k % 256 == t && k / 256 < MAX_OWN) {
				int m = k / 256;
				split_score[m] = NONE_LO;
				keep_score[m] = NONE_HI;
				free_[m] = false;
			}
		}
		barrier();
	}
}
