#[compute]
#version 450

// For every fit sample: its nearest two sites, kept for the gradient pass, and its share of
// its cell's statistics (partition_fit.glslinc), added with atomics.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, -, site slots
//   p1: bucket grid width, height, bucket side, method (METHOD_BRUTE, else the buckets)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#define HAS_BUCKETS
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict writeonly buffer IdBuffer {
	ivec4 ids[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 3, std430) restrict buffer StatsBuffer {
	int stats[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"

// The workgroup's samples mostly fall in one cell, and thousands of atomics on the same
// few addresses serialise: with 16 cells this pass took 0.6 ms at 1080p, more than with
// 1024. So the samples in the cell of the group's first sample sum their share in shared
// memory first, and one thread per field adds the group's total; only the others go to
// global memory one by one.
shared int s_leader;
shared int s_sum[15];

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 s = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	if (t < 15u) {
		s_sum[t] = 0;
	}
	bool inside = all(lessThan(s, fit));
	int i = -1, j = -1;
	float gi = 1.0e30, gj = 1.0e30;
	int idx = s.y * fit.x + s.x;
	vec2 p = (vec2(s) + 0.5) / pc.p0.y;
	if (inside) {
		if (int(pc.p1.w) == METHOD_BRUTE) {
			nearest_two_brute(p, int(pc.p0.w), i, j, gi, gj);
		} else {
			Grid grid = Grid(ivec2(pc.p1.xy), pc.p1.z, int(pc.p0.w));
			nearest_two_grid(p, grid, i, j, gi, gj);
		}
		ids[idx] = ivec4(i, j, floatBitsToInt(gi), floatBitsToInt(gj));
	}
	if (t == 0u) {
		s_leader = i;
	}
	barrier();
	int v[15];
	for (int f = 0; f < 15; f++) {
		v[f] = 0;
	}
	if (i >= 0) {
		vec3 q = samples[idx].rgb;
		vec2 d = p - sites[i].pos;
		v[0] = 1;
		v[1] = int(round(d.x * POS_S));
		v[2] = int(round(d.y * POS_S));
		v[3] = int(round(d.x * d.x * POS2_S));
		v[4] = int(round(d.x * d.y * POS2_S));
		v[5] = int(round(d.y * d.y * POS2_S));
		for (int c = 0; c < 3; c++) {
			v[6 + c] = int(round(q[c] * Q_S));
			v[9 + c] = int(round(q[c] * d.x * QP_S));
			v[12 + c] = int(round(q[c] * d.y * QP_S));
		}
		int base = i * STATS_STRIDE;
		for (int f = 0; f < 15; f++) {
			if (i == s_leader) {
				atomicAdd(s_sum[f], v[f]);
			} else {
				atomicAdd(stats[base + f], v[f]);
			}
		}
	}
	barrier();
	if (t < 15u && s_leader >= 0) {
		atomicAdd(stats[s_leader * STATS_STRIDE + int(t)], s_sum[t]);
	}
}
