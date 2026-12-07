#[compute]
#version 450

// Sorts the sites into the bucket grid that voronoi_search.glslinc searches, by counting:
//   mode 0 (a thread per slot): count the sites of each bucket;
//   mode 1 (one workgroup):     the exclusive prefix sum of the counts gives each bucket's
//                               start, and the counts are reset as cursors;
//   mode 2 (a thread per slot): each site is written at its bucket's start plus a cursor.
// Exact, with no limit on how many sites one bucket holds. The buffer is cleared before
// mode 0. Layout: NB counts, NB + 1 starts, then the sorted site indices.
//
// Push constant: p0: site slots, bucket grid width, height, bucket side.

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict buffer BucketBuffer {
	uint buckets[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

shared uint s_sum[256];

int bucket_of(vec2 p) {
	ivec2 size = ivec2(pc.p0.yz);
	ivec2 b = clamp(ivec2(floor(p / pc.p0.w)), ivec2(0), size - 1);
	return b.y * size.x + b.x;
}

void main() {
	int mode = int(pc.p1.x);
	int nmax = int(pc.p0.x);
	int nb = int(pc.p0.y) * int(pc.p0.z);
	if (mode == 1) {
		int t = int(gl_LocalInvocationID.x);
		int chunk = (nb + 255) / 256;
		int first = t * chunk;
		int last = min(first + chunk, nb);
		uint sum = 0u;
		for (int b = first; b < last; b++) {
			sum += buckets[b];
		}
		s_sum[t] = sum;
		barrier();
		// Inclusive scan of the 256 chunk sums (Hillis-Steele).
		for (int stride = 1; stride < 256; stride <<= 1) {
			uint add = t >= stride ? s_sum[t - stride] : 0u;
			barrier();
			s_sum[t] += add;
			barrier();
		}
		uint start = t > 0 ? s_sum[t - 1] : 0u;
		for (int b = first; b < last; b++) {
			uint count = buckets[b];
			buckets[nb + b] = start;
			buckets[b] = 0u;
			start += count;
		}
		if (t == 255) {
			buckets[2 * nb] = s_sum[255];
		}
		return;
	}
	int k = int(gl_GlobalInvocationID.x);
	if (k >= nmax || sites[k].state == SITE_DEAD) {
		return;
	}
	int b = bucket_of(sites[k].pos);
	if (mode == 0) {
		atomicAdd(buckets[b], 1u);
	} else {
		uint slot = buckets[nb + b] + atomicAdd(buckets[b], 1u);
		buckets[2 * nb + 1 + int(slot)] = uint(k);
	}
}
