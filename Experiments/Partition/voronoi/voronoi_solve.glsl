#[compute]
#version 450

// Each cell's fill, from the statistics its samples gathered this frame, blended into the
// last one (partition_fit.glslinc). A cell with no sample keeps its fill.
//
// One thread per site slot. Push constant:
//   p0: site slots, gradient mode (0 flat, 1 1D gradient), gradient strength, sample area
//   p1: fill_smoothing (share of the last fill kept)

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SiteBuffer {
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

void main() {
	int k = int(gl_GlobalInvocationID.x);
	if (k >= int(pc.p0.x) || sites[k].state == SITE_DEAD) {
		return;
	}
	int s[STATS_STRIDE];
	for (int f = 0; f < STATS_STRIDE; f++) {
		s[f] = stats[k * STATS_STRIDE + f];
	}
	if (s[ST_N] == 0) {
		return;
	}
	Fill fresh = fill_solve(s, sites[k].pos, pc.p0.y, pc.p0.z, pc.p0.w);
	fills[k] = fill_blend(fresh, fills[k], pc.p1.x);
}
