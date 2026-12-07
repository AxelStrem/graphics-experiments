#[compute]
#version 450

// Jump flooding, the third way of finding each pixel's cell (METHOD_JFA): the sites are
// written into a buffer of one entry per pixel (mode 0, a thread per slot), and each pass
// (mode 1, a thread per pixel) looks at the 3 x 3 entries `step` pixels apart and keeps the
// site nearest the pixel, halving `step` from half the frame down to 1. A pass costs the
// same whatever the number of sites, and log2 of the frame's size passes (plus one more at
// step 1, which mends most of its errors) find the nearest site of nearly every pixel. It
// finds only the nearest: the draw pass takes the second from the neighbouring pixels.
// Entries hold the site index plus 1; the buffer is cleared to 0 (no site) before mode 0.
//
// Push constant: p0: width, height (pixels), step, site slots; p1: mode.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer SrcBuffer {
	uint src[];
};
layout(set = 0, binding = 2, std430) restrict writeonly buffer DstBuffer {
	uint dst[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void main() {
	ivec2 size = ivec2(pc.p0.xy);
	float h = pc.p0.y;
	if (int(pc.p1.x) == 0) {
		int k = int(gl_GlobalInvocationID.y) * int(gl_NumWorkGroups.x * 8u) + int(gl_GlobalInvocationID.x);
		if (k >= int(pc.p0.w) || sites[k].state == SITE_DEAD) {
			return;
		}
		ivec2 pix = clamp(ivec2(sites[k].pos * h), ivec2(0), size - 1);
		dst[pix.y * size.x + pix.x] = uint(k + 1);
		return;
	}
	ivec2 pix = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pix, size))) {
		return;
	}
	vec2 p = (vec2(pix) + 0.5) / h;
	int step = int(pc.p0.z);
	uint best = 0u;
	float best_g = 1.0e30;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			ivec2 q = pix + ivec2(dx, dy) * step;
			if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, size))) {
				continue;
			}
			uint e = src[q.y * size.x + q.x];
			if (e == 0u || e == best) {
				continue;
			}
			int k = int(e) - 1;
			if (sites[k].state == SITE_DEAD) {
				continue;
			}
			vec2 d = p - sites[k].pos;
			float g = dot(d, d) - sites[k].w;
			if (g < best_g) {
				best_g = g;
				best = e;
			}
		}
	}
	dst[pix.y * size.x + pix.x] = best;
}
