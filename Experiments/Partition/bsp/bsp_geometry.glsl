#[compute]
#version 450

// The first pass of the BSP partition each frame, after the shared prep: for every node,
// its region (the frame clipped by its ancestors' lines, a convex polygon) and from it:
//   - the region's centroid and area, the anchor its statistics are summed relative to;
//   - for a split, the chord of its line inside the region (the turn's pivot and the
//     segment a growing split must span), and the range of rho over which the line still
//     crosses the region (the update pass keeps it there);
//   - the packed node the descending passes read (bsp_inc.glslinc), and whether it is a
//     twig.
// This is the frame's snapshot of the tree: the passes after it, the draw included, read
// the packed nodes, not the node buffer the update and spawn passes change.
//
// One thread per node slot. Push constant:
//   p0: node slots, aspect ratio, grow mode (0 crossfade, 1 grow), -

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer NodeBuffer {
	Node nodes[];
};
layout(set = 0, binding = 1, std430) restrict writeonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 2, std430) restrict writeonly buffer InfoBuffer {
	NInfo info[];
};
// Per node: the chord's middle and half-length (u, as line_du measures it), and the
// range of rho (min, max) over the region.
layout(set = 0, binding = 3, std430) restrict writeonly buffer GeoBuffer {
	vec4 geo[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

vec2 poly[MAXV];
vec2 clipped[MAXV];

// Keeps the part of the polygon where s * (dot(v, n) - c0) >= 0.
int clip(int count, vec2 n, float c0, float s) {
	int m = 0;
	for (int i = 0; i < count; i++) {
		vec2 a = poly[i];
		vec2 b = poly[i + 1 == count ? 0 : i + 1];
		float da = s * (dot(a, n) - c0);
		float db = s * (dot(b, n) - c0);
		if (da >= 0.0 && m < MAXV) {
			clipped[m++] = a;
		}
		if ((da >= 0.0) != (db >= 0.0) && m < MAXV) {
			clipped[m++] = a + (b - a) * (da / (da - db));
		}
	}
	for (int i = 0; i < m; i++) {
		poly[i] = clipped[i];
	}
	return m;
}

vec4 line_g(Node l, vec2 c) {
	vec2 n = vec2(cos(l.a.x), sin(l.a.x));
	return vec4(n, dot(c, n) + l.a.y, dot(c, vec2(-n.y, n.x)));
}

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (i >= uint(pc.p0.x)) {
		return;
	}
	Node l = nodes[i];
	uint state = uint(l.d.x);
	if (state == NODE_DEAD) {
		tree[i].k = uvec4(NONE, NONE, NONE, 0u);
		return;
	}
	float aspect = pc.p0.y;
	vec2 c = vec2(0.5 * aspect, 0.5);

	// The region: the frame, clipped by every ancestor's line on this node's side.
	int count = 4;
	poly[0] = vec2(0.0, 0.0);
	poly[1] = vec2(aspect, 0.0);
	poly[2] = vec2(aspect, 1.0);
	poly[3] = vec2(0.0, 1.0);
	uint cur = i;
	for (int k = 0; k < MAXDEPTH + 1 && count > 0; k++) {
		uint parent = nodes[cur].k.z;
		if (parent == NONE) {
			break;
		}
		vec4 g = line_g(nodes[parent], c);
		count = clip(count, g.xy, g.z, nodes[cur].d.w > 0.5 ? 1.0 : -1.0);
		cur = parent;
	}
	float area = 0.0;
	vec2 centre_of_mass = vec2(0.0);
	vec2 mean = vec2(0.0);
	for (int v = 0; v < count; v++) {
		vec2 a = poly[v];
		vec2 b = poly[v + 1 == count ? 0 : v + 1];
		float cr = a.x * b.y - b.x * a.y;
		area += cr;
		centre_of_mass += (a + b) * cr;
		mean += a;
	}
	area *= 0.5;
	// A sliver's centroid is ill-conditioned: its corners' mean is near enough.
	centre_of_mass = abs(area) > 1.0e-7 ? centre_of_mass / (6.0 * area) : (count > 0 ? mean / float(count) : c);
	area = abs(area);

	bool leaf = l.k.x == NONE;
	bool twig = !leaf && uint(nodes[l.k.x].d.x) == NODE_LEAF && uint(nodes[l.k.y].d.x) == NODE_LEAF;
	vec4 g = leaf ? vec4(0.0) : line_g(l, c);
	float lo = -1.0e6, hi = 1.0e6;
	bool grow = pc.p0.z > 0.5;
	if (!leaf && grow && l.c.y >= 0.0) {
		lo = l.c.x - l.c.y;
		hi = l.c.x + l.c.y;
	}
	tree[i].g = g;
	tree[i].k = uvec4(l.k.xyz, state | (twig ? 16u : 0u));
	info[i].e = vec4(lo, hi, leaf || grow ? 1.0 : l.a.z, l.d.z);
	info[i].f = vec4(centre_of_mass, area, 0.0);

	if (leaf) {
		geo[i] = vec4(0.0, 0.0, 0.0, 0.0);
		return;
	}
	// The chord of the line inside the region, and the range of rho over it.
	vec2 np = vec2(-g.y, g.x);
	float u_lo = 1.0e6, u_hi = -1.0e6;
	float r_lo = 1.0e6, r_hi = -1.0e6;
	for (int v = 0; v < count; v++) {
		vec2 a = poly[v];
		vec2 b = poly[v + 1 == count ? 0 : v + 1];
		float da = dot(a, g.xy) - g.z;
		float db = dot(b, g.xy) - g.z;
		float r = dot(a - c, g.xy);
		r_lo = min(r_lo, r);
		r_hi = max(r_hi, r);
		if ((da > 0.0) != (db > 0.0)) {
			vec2 x = a + (b - a) * (da / (da - db));
			float u = dot(x, np) - g.w;
			u_lo = min(u_lo, u);
			u_hi = max(u_hi, u);
		}
	}
	if (u_hi < u_lo) {
		// The line misses its region: one child is empty.
		float u = dot(centre_of_mass, np) - g.w;
		geo[i] = vec4(u, 0.0, r_lo, r_hi);
	} else {
		geo[i] = vec4(0.5 * (u_lo + u_hi), 0.5 * (u_hi - u_lo), r_lo, r_hi);
	}
}
