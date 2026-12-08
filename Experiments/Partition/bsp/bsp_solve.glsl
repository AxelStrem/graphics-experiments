#[compute]
#version 450

// Each leaf's and each twig's fill, from the statistics its samples gathered this frame
// (partition_fit.glslinc), blended into the fill its slot held last frame. A slot keeps
// its node while the node lives, and a new leaf's slot is given its parent's fill when it
// is made (bsp_spawn.glsl), so the blend always runs on from the right fill. A leaf with
// no sample this frame (a sliver between fit samples) keeps its last fill. Any other slot
// is marked unsolved (area < 0), so that a split that becomes a twig again starts afresh.
//
// One thread per node slot. Push constant:
//   p0: node slots, gradient mode (0 flat, 1 1D gradient), gradient strength, sample area
//   p1: fill_smoothing (share of the last fill kept), -, -, -

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

// Fewer samples than this, and a region is filled flat: as in the line partition, the
// slopes fitted to thin slivers take on stray hues.
#define MIN_GRADIENT 64

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer InfoBuffer {
	NInfo info[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer StatsBuffer {
	int stats[];
};
layout(set = 0, binding = 3, std430) restrict writeonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer PrevFillBuffer {
	Fill prev_fills[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void main() {
	uint k = gl_GlobalInvocationID.x;
	if (k >= uint(pc.p0.x)) {
		return;
	}
	uvec4 c = tree[k].k;
	bool leaf = c.x == NONE && tnode_state(c) == NODE_LEAF;
	if (!leaf && !tnode_twig(c)) {
		fills[k].a.w = -1.0;
		return;
	}
	int s[STATS_STRIDE];
	for (int f = 0; f < STATS_STRIDE; f++) {
		s[f] = f < LSTRIDE ? stats[int(k) * LSTRIDE + f] : 0;
	}
	Fill last = prev_fills[k];
	if (s[ST_N] == 0) {
		if (leaf && last.a.w >= 0.0) {
			fills[k] = last;
		} else {
			fills[k].a.w = -1.0;
		}
		return;
	}
	float mode = s[ST_N] < MIN_GRADIENT ? 0.0 : pc.p0.y;
	Fill fresh = fill_solve(s, info[k].f.xy, mode, pc.p0.z, pc.p0.w);
	fills[k] = fill_blend(fresh, last, pc.p1.x);
}
