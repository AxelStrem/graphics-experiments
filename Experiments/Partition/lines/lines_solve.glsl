#[compute]
#version 450

// Each region's fill, from the statistics its samples gathered this frame
// (partition_fit.glslinc), blended into its fill of the last frame. That is looked up in
// the last frame's table by the keys the insert pass left in the slot: the region's own
// signature (or, the frame after a line finished dying, the merged region it was), and
// failing that the region a newborn line cut it from. A region new to the table on both
// counts takes its fresh fill. Empty slots are marked unsolved (area < 0).
//
// One thread per table slot. Push constant:
//   p0: table size, gradient mode (0 flat, 1 1D gradient), gradient strength, sample area
//   p1: fill_smoothing (share of the last fill kept), fit grid width, rows, -

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#define MIN_GRADIENT 64

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer KeyBuffer {
	uint keys[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer AuxBuffer {
	uvec4 aux[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer StatsBuffer {
	int stats[];
};
layout(set = 0, binding = 3, std430) restrict writeonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer PrevKeyBuffer {
	uint prev_keys[];
};
layout(set = 0, binding = 5, std430) restrict readonly buffer PrevFillBuffer {
	Fill prev_fills[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

// table_find on the last frame's table.
uint prev_find(uvec2 k, uint mask) {
	k |= uvec2(1u);
	uint s = key_hash(k) & mask;
	for (int i = 0; i < PROBES; i++) {
		uint x = prev_keys[4u * s];
		if (x == 0u) {
			return NONE;
		}
		if (x == k.x && prev_keys[4u * s + 1u] == k.y) {
			return s;
		}
		s = (s + 1u) & mask;
	}
	return NONE;
}

void main() {
	uint k = gl_GlobalInvocationID.x;
	uint size = uint(pc.p0.x);
	if (k >= size) {
		return;
	}
	if (keys[4u * k] == 0u) {
		fills[k].a.w = -1.0;
		return;
	}
	int s[STATS_STRIDE];
	for (int f = 0; f < STATS_STRIDE; f++) {
		s[f] = f < LSTRIDE ? stats[int(k) * LSTRIDE + f] : 0;
	}
	if (s[ST_N] == 0) {
		fills[k].a.w = -1.0;
		return;
	}
	uint a = ~keys[4u * k + 2u];
	uint fit_w = uint(pc.p1.y);
	vec2 anchor = (vec2(a % fit_w, a / fit_w) + 0.5) / pc.p1.z;
	// The thin slivers between lines that are nearly parallel hold few samples, and the
	// slopes fitted to them take on stray hues (each channel's noise differs), so a region
	// of fewer than MIN_GRADIENT samples is filled flat.
	float mode = s[ST_N] < MIN_GRADIENT ? 0.0 : pc.p0.y;
	Fill fresh = fill_solve(s, anchor, mode, pc.p0.z, pc.p0.w);
	uint mask = size - 1u;
	uvec4 look = aux[k];
	uint last = prev_find(look.xy, mask);
	if (last == NONE && any(notEqual(look.zw, look.xy))) {
		last = prev_find(look.zw, mask);
	}
	fills[k] = last == NONE ? fresh : fill_blend(fresh, prev_fills[last], pc.p1.x);
}
