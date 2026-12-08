#[compute]
#version 450

// Splits and merges, so that the partition keeps about `target` leaves and changes
// gradually. Each frame, in one workgroup:
//   1. A split that has finished dying becomes a leaf again, and its two leaves are freed.
//      A twig whose line has left its region (one leaf empty) is merged at once.
//   2. Every `interval` frames, at most `max_changes` changes start:
//      - below the target, the leaves of most residual are split;
//      - above it, the twigs of least removal cost start to die;
//      - at the target, the leaf of most residual is split and the twig of least removal
//        cost dies, pair by pair, while the one's residual is over swap_ratio times the
//        other's cost.
//      Both scores are energies (summed errors times the sample area), so they compare.
//   3. While the effect warms up, after its buffers are made or the camera cuts, up to
//      warm_births leaves are split a frame, whole and at once, until the target is met or
//      no leaf's residual is over spawn_min.
//
// A leaf is split by a line through its seed (bsp_grad.glsl), along the colour edge there:
// the main direction of the structure tensor summed over the 5 x 5 samples round it. A leaf
// with no seed is split through its centroid, across its fill's slope. The two new leaves
// take the leaf's fill, and the leaf, now a twig, keeps it as the fill of the region it was,
// so nothing changes on screen on the frame of the split. Then the line grows across the
// region from the seed, or crossfades in (bsp_update.glsl).
//
// A leaf may be split only if its parent is a settled split (not being born or dying), and
// only a twig may die, so a pixel's path holds at most one node in transition, and several
// changes can run at once.
//
// One workgroup of 256 threads. Push constant:
//   p0: node slots, target leaves, min_age (frames), aspect ratio
//   p1: grow mode, interval (frames), swap_ratio, spawn_min
//   p2: warm births a frame, band half-width h, sample area, initial extent (grow)
//   p3: fit grid width, height, max_changes, warm-up frames

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) coherent restrict buffer NodeBuffer {
	Node nodes[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 2, std430) restrict buffer ControlBuffer {
	uint control[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer InfoBuffer {
	NInfo info[];
};
layout(set = 0, binding = 5, std430) restrict readonly buffer GeoBuffer {
	vec4 geo[];
};
layout(set = 0, binding = 6, std430) restrict buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 7, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#define MAX_CHANGES 64
#define MAX_FREE (2 * MAX_CHANGES)
// A leaf of fewer fit samples is not split.
#define MIN_SPLIT_SAMPLES 16

shared uint s_leaves;
shared uint s_transitions;
shared uint s_depth;
shared uint s_free_count;
shared uint s_free[MAX_FREE];
shared uint s_taken[MAXN / 32];
shared uint s_best;
shared uint s_best_node;
shared uint s_splits;
shared uint s_retires;
shared uint s_split_node[MAX_CHANGES];
shared float s_split_score[MAX_CHANGES];
shared uint s_retire_node[MAX_CHANGES];
shared float s_retire_score[MAX_CHANGES];
shared uint s_want_splits;
shared uint s_want_retires;
shared bool s_warm;
shared bool s_swap;

// A float as a uint that sorts the same way; never 0 for a finite float.
uint ordered(float f) {
	uint b = floatBitsToUint(f);
	return (b & 0x80000000u) != 0u ? ~b : b | 0x80000000u;
}

bool taken(uint k) {
	return (s_taken[k >> 5] & (1u << (k & 31u))) != 0u;
}

uint state_of(uint k) {
	return uint(nodes[k].d.x);
}

bool is_twig(uint k) {
	uvec4 c = nodes[k].k;
	return c.x != NONE && state_of(c.x) == NODE_LEAF && state_of(c.y) == NODE_LEAF;
}

float residual(uint k) {
	return float(grads[GSTRIDE * k + G_RESIDUAL]) / R_S * pc.p2.z;
}

float removal_cost(uint k) {
	return float(grads[GSTRIDE * k + G_REMOVAL]) / R_S * pc.p2.z;
}

// A leaf that may be split now, and was a leaf when this frame's sums were taken.
bool splittable(uint k) {
	Node l = nodes[k];
	if (uint(l.d.x) != NODE_LEAF || tnode_state(tree[k].k) != NODE_LEAF || l.d.z >= float(MAXDEPTH)) {
		return false;
	}
	if (grads[GSTRIDE * k + G_COUNT] < MIN_SPLIT_SAMPLES) {
		return false;
	}
	return l.k.z == NONE || state_of(l.k.z) == NODE_SPLIT;
}

// A twig that may start to die now, and was a twig when this frame's sums were taken.
bool retirable(uint k) {
	Node l = nodes[k];
	return uint(l.d.x) == NODE_SPLIT && l.a.w >= pc.p0.z && is_twig(k) && tnode_twig(tree[k].k)
			&& !taken(l.k.x) && !taken(l.k.y);
}

// Turns a split back into a leaf and frees its two leaves. Its slot holds the twig's fill,
// the fit of the region it is now.
void merge(uint k) {
	Node l = nodes[k];
	uint a = l.k.x, b = l.k.y;
	l.a = vec4(0.0, 0.0, 1.0, 0.0);
	l.b = vec4(0.0);
	l.c = vec4(0.0, -1.0, 0.0, 0.0);
	l.d.x = float(NODE_LEAF);
	l.k.xy = uvec2(NONE);
	nodes[k] = l;
	nodes[a].d.xy = vec2(float(NODE_DEAD), 0.0);
	nodes[b].d.xy = vec2(float(NODE_DEAD), 0.0);
}

vec3 q_at(ivec2 s, ivec2 fit) {
	s = clamp(s, ivec2(0), fit - 1);
	return samples[s.y * fit.x + s.x].rgb;
}

void split(uint k, uint a, uint b, bool warm) {
	ivec2 fit = ivec2(pc.p3.xy);
	float aspect = pc.p0.w;
	vec2 c = vec2(0.5 * aspect, 0.5);
	uint seed = uint(grads[GSTRIDE * k + G_SEED]);
	vec2 p = info[k].f.xy;
	vec2 n = vec2(0.0);
	if (seed != 0u) {
		uint idx = seed & SEED_MASK;
		ivec2 s = ivec2(int(idx % uint(fit.x)), int(idx / uint(fit.x)));
		p = (vec2(s) + 0.5) / pc.p3.y;
		float jxx = 0.0, jxy = 0.0, jyy = 0.0;
		for (int y = -2; y <= 2; y++) {
			for (int x = -2; x <= 2; x++) {
				ivec2 o = s + ivec2(x, y);
				vec3 gx = 0.5 * (q_at(o + ivec2(1, 0), fit) - q_at(o - ivec2(1, 0), fit));
				vec3 gy = 0.5 * (q_at(o + ivec2(0, 1), fit) - q_at(o - ivec2(0, 1), fit));
				jxx += dot(gx, gx);
				jxy += dot(gx, gy);
				jyy += dot(gy, gy);
			}
		}
		if (jxx + jyy > 1.0e-8) {
			float angle = 0.5 * atan(2.0 * jxy, jxx - jyy);
			n = vec2(cos(angle), sin(angle));
		}
	}
	if (n == vec2(0.0)) {
		n = fill_direction(fills[k]);
	}
	bool grow = pc.p1.x > 0.5;
	Node l = nodes[k];
	float theta = atan(n.y, n.x);
	l.a = vec4(theta, dot(p - c, n), warm || grow ? 1.0 : 0.0, 0.0);
	l.b = vec4(0.0);
	l.c = vec4(dot(p - c, vec2(-n.y, n.x)), warm || !grow ? -1.0 : pc.p2.w, 0.0, 0.0);
	l.d.x = float(warm ? NODE_SPLIT : NODE_BORN);
	l.k.xy = uvec2(a, b);
	nodes[k] = l;
	for (int side = 0; side < 2; side++) {
		uint child = side == 0 ? a : b;
		Node m;
		m.a = vec4(0.0, 0.0, 1.0, 0.0);
		m.b = vec4(0.0);
		m.c = vec4(0.0, -1.0, 0.0, 0.0);
		m.d = vec4(float(NODE_LEAF), 0.0, l.d.z + 1.0, float(side));
		m.k = uvec4(NONE, NONE, k, 0u);
		nodes[child] = m;
		fills[child] = fills[k];
	}
}

void retire(uint k) {
	Node l = nodes[k];
	l.d.x = float(NODE_DYING);
	if (pc.p1.x > 0.5) {
		// Retracts towards the middle of its chord.
		l.c.x = geo[k].x;
		l.c.y = geo[k].y + 0.01;
	}
	nodes[k] = l;
}

// The node of best score among those `pick` accepts, not taken yet, as s_best_node (NONE
// if there is none); `lowest` picks the least score instead. Run by every thread.
void best_of(int pick, bool lowest) {
	if (gl_LocalInvocationIndex == 0u) {
		s_best = 0u;
		s_best_node = NONE;
	}
	barrier();
	uint slots = uint(pc.p0.x);
	uint local_best = 0u;
	uint local_node = NONE;
	for (uint k = gl_LocalInvocationIndex; k < slots; k += 256u) {
		if (taken(k) || !(pick == 0 ? splittable(k) : retirable(k))) {
			continue;
		}
		float score = pick == 0 ? residual(k) : removal_cost(k);
		uint o = ordered(lowest ? -score : score);
		if (o > local_best) {
			local_best = o;
			local_node = k;
		}
	}
	atomicMax(s_best, local_best);
	barrier();
	if (local_node != NONE && local_best == s_best) {
		atomicMin(s_best_node, local_node);
	}
	barrier();
}

void main() {
	uint t = gl_LocalInvocationIndex;
	uint slots = uint(pc.p0.x);
	for (uint i = t; i < MAXN / 32; i += 256u) {
		s_taken[i] = 0u;
	}
	if (t == 0u) {
		s_leaves = 0u;
		s_transitions = 0u;
		s_depth = 0u;
		s_free_count = 0u;
		s_splits = 0u;
		s_retires = 0u;
	}
	bool grow = pc.p1.x > 0.5;

	// 1. Finished deaths, and twigs whose line has left their region.
	for (uint k = t; k < slots; k += 256u) {
		Node l = nodes[k];
		uint state = uint(l.d.x);
		if (state == NODE_DYING && (grow ? l.c.y <= 0.0 : l.a.z <= 0.0)) {
			merge(k);
		} else if ((state == NODE_SPLIT || state == NODE_BORN) && l.a.w > 2.0 && geo[k].y <= 1.0e-4
				&& is_twig(k)) {
			merge(k);
		}
	}
	memoryBarrierBuffer();
	barrier();

	// 2. The census.
	for (uint k = t; k < slots; k += 256u) {
		Node l = nodes[k];
		uint state = uint(l.d.x);
		if (state == NODE_LEAF) {
			atomicAdd(s_leaves, 1u);
			atomicMax(s_depth, uint(l.d.z));
		} else if (state == NODE_BORN || state == NODE_DYING) {
			atomicAdd(s_transitions, 1u);
		} else if (state == NODE_DEAD && l.d.y >= 2.0) {
			uint i = atomicAdd(s_free_count, 1u);
			if (i < MAX_FREE) {
				s_free[i] = k;
			}
		}
	}
	barrier();

	// 3. What this frame may do.
	if (t == 0u) {
		uint target = uint(pc.p0.y);
		uint since = control[CTL_SINCE] + 1u;
		uint frames = control[CTL_FRAMES] + 1u;
		uint free_pairs = min(s_free_count, uint(MAX_FREE)) / 2u;
		uint changes = min(uint(pc.p3.z), uint(MAX_CHANGES));
		s_warm = control[CTL_WARM] != 0u && s_leaves < target && float(frames) < pc.p3.w;
		s_swap = false;
		s_want_splits = 0u;
		s_want_retires = 0u;
		if (s_warm) {
			s_want_splits = min(min(uint(pc.p2.x), target - s_leaves), min(free_pairs, uint(MAX_CHANGES)));
		} else if (since >= uint(pc.p1.y)) {
			if (s_leaves > target) {
				s_want_retires = min(changes, s_leaves - target);
			} else if (s_leaves < target) {
				s_want_splits = min(min(changes, target - s_leaves), free_pairs);
			} else {
				s_swap = true;
				s_want_splits = min(changes, free_pairs);
				s_want_retires = s_want_splits;
			}
		}
		control[CTL_FRAMES] = frames;
		control[CTL_SINCE] = since;
		control[CTL_LEAVES] = s_leaves;
		control[CTL_DEPTH] = s_depth;
		control[CTL_TRANSITIONS] = s_transitions;
		control[CTL_WARM] = s_warm ? 1u : 0u;
	}
	barrier();

	// 4. The leaves of most residual, then the twigs of least removal cost that are not
	// the parents of those leaves.
	for (uint r = 0u; r < s_want_splits; r++) {
		best_of(0, false);
		if (s_best_node == NONE || residual(s_best_node) <= pc.p1.w) {
			break;
		}
		if (t == 0u) {
			s_split_node[r] = s_best_node;
			s_split_score[r] = residual(s_best_node);
			s_splits = r + 1u;
			s_taken[s_best_node >> 5] |= 1u << (s_best_node & 31u);
		}
		barrier();
	}
	for (uint r = 0u; r < s_want_retires; r++) {
		best_of(1, true);
		if (s_best_node == NONE) {
			break;
		}
		if (t == 0u) {
			s_retire_node[r] = s_best_node;
			s_retire_score[r] = removal_cost(s_best_node);
			s_retires = r + 1u;
			s_taken[s_best_node >> 5] |= 1u << (s_best_node & 31u);
		}
		barrier();
	}
	barrier();

	// 5. The changes, made by one thread.
	if (t != 0u) {
		return;
	}
	uint splits = s_splits;
	uint retires = s_retires;
	if (s_swap) {
		uint pairs = 0u;
		while (pairs < min(splits, retires)
				&& s_split_score[pairs] > max(pc.p1.z * s_retire_score[pairs], pc.p1.w)) {
			pairs++;
		}
		splits = pairs;
		retires = pairs;
	}
	for (uint i = 0u; i < splits; i++) {
		split(s_split_node[i], s_free[2u * i], s_free[2u * i + 1u], s_warm);
	}
	for (uint i = 0u; i < retires; i++) {
		retire(s_retire_node[i]);
	}
	if (s_warm && splits == 0u) {
		// No leaf left worth a split: the warm-up is over, and swaps take it from here.
		control[CTL_WARM] = 0u;
	}
	if (splits + retires > 0u) {
		control[CTL_SINCE] = 0u;
	}
}
