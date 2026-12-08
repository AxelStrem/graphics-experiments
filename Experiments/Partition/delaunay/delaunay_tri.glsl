#[compute]
#version 450

// The Delaunay triangulation of the vertices, every frame, as one fan per vertex
// (delaunay_inc.glslinc), with no triangle list and nothing kept from the last frame.
//
// Mode 0, a thread per vertex: its fan.
//   1. Candidates: the KS nearest vertices in each of SECTORS directions round it, from the
//      buckets (voronoi_grid.glsl), searched in rings until every sector has its KS within
//      the rings searched or the frame ends in that direction. Taking them by sector rather
//      than the K nearest overall matters because the fitted vertices crowd onto edges:
//      the 24 nearest of a vertex on an object's outline all lie along the outline, and its
//      Delaunay neighbour across an empty sky would be missed.
//   2. Gift-wrapping: the nearest candidate is always a Delaunay neighbour. From the edge to
//      it, the next neighbour round is the candidate on the edge's left whose circumcircle
//      with the edge bulges least to the left - that circle is empty of the other
//      candidates. Round until the first comes back (a closed fan), or no candidate is left
//      on that side (the frame's border, or a missed neighbour); then the other way round
//      from the first, for an open fan.
// Mode 1, a thread per vertex: counts the triangles (each once, from its lowest-numbered
// vertex) and checks that the fans agree - each triangle of v's fan must be in its other two
// vertices' fans - counting those that do not, for the debug readout.
//
// Push constant:
//   p0: vertex slots, bucket grid width, height, bucket side
//   p1: mode, aspect ratio

layout(local_size_x = 16, local_size_y = 1, local_size_z = 1) in;  // GROUP

#define HAS_BUCKETS
#define HAS_FANS
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};
layout(set = 0, binding = 2, std430) restrict buffer FanBuffer {
	int fans[];
};
layout(set = 0, binding = 3, std430) restrict buffer ControlBuffer {
	int control[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer InfoBuffer {
	ivec4 infos[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/delaunay/delaunay_inc.glslinc"

#define SECTORS 8
#define KS 6
#define NC (SECTORS * KS)
#define PI 3.14159265

// The candidates: per sector, KS slots sorted by squared distance, and their positions
// relative to the vertex. In shared memory, a slice per thread: they are indexed by
// computed indices throughout, which as local arrays the D3D12 compiler puts in slow
// scratch memory.
#define GROUP 16
shared float s_d[GROUP * NC];
shared int s_i[GROUP * NC];
shared vec2 s_p[GROUP * NC];
shared int s_n[GROUP * SECTORS];
#define c_d(k) s_d[gl_LocalInvocationID.x * NC + (k)]
#define c_i(k) s_i[gl_LocalInvocationID.x * NC + (k)]
#define c_p(k) s_p[gl_LocalInvocationID.x * NC + (k)]
#define c_n(k) s_n[gl_LocalInvocationID.x * SECTORS + (k)]

void consider_vertex(int v, vec2 pv, int k) {
	if (k == v || sites[k].state == SITE_DEAD) {
		return;
	}
	vec2 d = sites[k].pos - pv;
	float dd = dot(d, d);
	if (dd < 1.0e-14) {
		return;
	}
	int s = clamp(int(floor((atan(d.y, d.x) + PI) / (2.0 * PI) * float(SECTORS))), 0, SECTORS - 1);
	int base = s * KS;
	int n = c_n(s);
	if (n == KS && dd >= c_d(base + KS - 1)) {
		return;
	}
	int at = min(n, KS - 1);
	while (at > 0 && c_d(base + at - 1) > dd) {
		c_d(base + at) = c_d(base + at - 1);
		c_i(base + at) = c_i(base + at - 1);
		c_p(base + at) = c_p(base + at - 1);
		at--;
	}
	c_d(base + at) = dd;
	c_i(base + at) = k;
	c_p(base + at) = d;
	c_n(s) = min(n + 1, KS);
}

// How far a ray from p inside the frame runs before it leaves it.
float exit_distance(vec2 p, vec2 dir, vec2 hi) {
	float t = 1.0e30;
	if (dir.x > 1.0e-9) t = min(t, (hi.x - p.x) / dir.x);
	if (dir.x < -1.0e-9) t = min(t, -p.x / dir.x);
	if (dir.y > 1.0e-9) t = min(t, (hi.y - p.y) / dir.y);
	if (dir.y < -1.0e-9) t = min(t, -p.y / dir.y);
	return max(t, 0.0);
}

// The farthest point of the frame within a sector seen from p: past it, no vertex can be.
// The rays are taken a hair inside the sector, so that for a vertex on a side of the frame
// a sector lying outside the frame but for its edge along the side counts as empty: its
// edge ray, along the side, would otherwise send the search over the whole grid.
float sector_reach(vec2 p, int s, vec2 hi) {
	float a0 = -PI + float(s) * 2.0 * PI / float(SECTORS) + 1.0e-3;
	float a1 = a0 + 2.0 * PI / float(SECTORS) - 2.0e-3;
	vec2 r0 = vec2(cos(a0), sin(a0));
	vec2 r1 = vec2(cos(a1), sin(a1));
	float far = max(exit_distance(p, r0, hi), exit_distance(p, r1, hi));
	vec2 corners[4] = vec2[](vec2(0.0), vec2(hi.x, 0.0), vec2(0.0, hi.y), hi);
	for (int c = 0; c < 4; c++) {
		vec2 d = corners[c] - p;
		if (cross2(r0, d) >= 0.0 && cross2(d, r1) >= 0.0) {
			far = max(far, length(d));
		}
	}
	return far;
}

void gather(int v, vec2 pv, ivec2 gsize, float side, vec2 hi) {
	for (int s = 0; s < SECTORS; s++) {
		c_n(s) = 0;
	}
	float far[SECTORS];
	for (int s = 0; s < SECTORS; s++) {
		far[s] = sector_reach(pv, s, hi);
	}
	int nb = gsize.x * gsize.y;
	ivec2 b0 = clamp(ivec2(floor(pv / side)), ivec2(0), gsize - 1);
	int max_r = max(gsize.x, gsize.y);
	for (int r = 0; r <= max_r; r++) {
		for (int dy = -r; dy <= r; dy++) {
			// The ring only: the whole row at its top and bottom, its two ends between.
			int dx_step = (dy == -r || dy == r) ? 1 : 2 * r;
			for (int dx = -r; dx <= r; dx += max(dx_step, 1)) {
				ivec2 b = b0 + ivec2(dx, dy);
				if (any(lessThan(b, ivec2(0))) || any(greaterThanEqual(b, gsize))) {
					continue;
				}
				int bucket = b.y * gsize.x + b.x;
				uint first = buckets[nb + bucket];
				uint last = buckets[nb + bucket + 1];
				for (uint e = first; e < last; e++) {
					consider_vertex(v, pv, int(buckets[2 * nb + 1 + int(e)]));
				}
			}
		}
		float reach = float(r) * side;
		bool done = true;
		for (int s = 0; s < SECTORS; s++) {
			bool full = c_n(s) == KS && c_d(s * KS + KS - 1) <= reach * reach;
			if (!full && far[s] > reach) {
				done = false;
				break;
			}
		}
		if (done) {
			break;
		}
	}
}

// Of the candidates on one side of the edge from v (at the origin) to A, the one that makes
// the Delaunay triangle there: side 1 is the left (positive turn), -1 the right.
int wrap_step(vec2 pv, vec2 A, float side, int exclude) {
	vec2 nl = rot90(A) * side;
	float aa = dot(A, A);
	float best_t = 1.0e30;
	int best = -1;
	for (int s = 0; s < SECTORS; s++) {
		for (int m = 0; m < c_n(s); m++) {
			int k = c_i(s * KS + m);
			if (k == exclude) {
				continue;
			}
			vec2 B = c_p(s * KS + m);
			float cr = cross2(A, B) * side;
			if (cr <= 1.0e-5 * sqrt(aa * dot(B, B))) {
				continue;
			}
			float bb = dot(B, B);
			float D = 2.0 * cross2(A, B);
			vec2 cc = vec2(B.y * aa - A.y * bb, A.x * bb - B.x * aa) / D;
			float t = dot(cc, nl);
			if (t < best_t) {
				best_t = t;
				best = k;
			}
		}
	}
	return best;
}

void build_fan(int v) {
	int base = v * FSTRIDE;
	if (v >= int(pc.p0.x)) {
		return;
	}
	if (sites[v].state == SITE_DEAD) {
		fans[base] = 0;
		fans[base + 1] = 0;
		fans[base + 2] = -1;
		return;
	}
	vec2 pv = sites[v].pos;
	vec2 hi = vec2(pc.p1.y, 1.0);
	gather(v, pv, ivec2(pc.p0.yz), pc.p0.w, hi);

	int first = -1;
	float first_d = 1.0e30;
	for (int s = 0; s < SECTORS; s++) {
		if (c_n(s) > 0 && c_d(s * KS) < first_d) {
			first_d = c_d(s * KS);
			first = c_i(s * KS);
		}
	}
	if (first < 0) {
		fans[base] = 0;
		fans[base + 1] = 0;
		fans[base + 2] = -1;
		return;
	}
	int ccw[FMAX];
	int n_ccw = 1;
	ccw[0] = first;
	int flags = 0;
	bool open = false;
	int cur = first;
	while (true) {
		int next = wrap_step(pv, sites[cur].pos - pv, 1.0, cur);
		if (next < 0) {
			open = true;
			break;
		}
		if (next == first) {
			flags |= FAN_CLOSED;
			break;
		}
		bool seen = false;
		for (int k = 0; k < n_ccw; k++) {
			seen = seen || ccw[k] == next;
		}
		if (seen || n_ccw == FMAX) {
			flags |= FAN_TRUNCATED;
			open = true;
			break;
		}
		ccw[n_ccw++] = next;
		cur = next;
	}
	int cw[FMAX];
	int n_cw = 0;
	if (open && (flags & FAN_TRUNCATED) == 0) {
		cur = first;
		while (n_cw + n_ccw < FMAX) {
			int next = wrap_step(pv, sites[cur].pos - pv, -1.0, cur);
			if (next < 0) {
				break;
			}
			bool seen = false;
			for (int k = 0; k < n_ccw; k++) {
				seen = seen || ccw[k] == next;
			}
			for (int k = 0; k < n_cw; k++) {
				seen = seen || cw[k] == next;
			}
			if (seen) {
				flags |= FAN_TRUNCATED;
				break;
			}
			cw[n_cw++] = next;
			cur = next;
		}
	}
	int n = 0;
	for (int k = n_cw - 1; k >= 0; k--) {
		fans[base + FAN_FIRST + n++] = cw[k];
	}
	for (int k = 0; k < n_ccw; k++) {
		fans[base + FAN_FIRST + n++] = ccw[k];
	}
	fans[base] = n;
	fans[base + 1] = flags;
	fans[base + 2] = first;
}

void check_fan(int v) {
	if (v >= int(pc.p0.x) || sites[v].state == SITE_DEAD) {
		return;
	}
	int n = fan_count(v);
	int nt = fan_triangles(v);
	int tris = 0;
	int bad = 0;
	for (int k = 0; k < nt; k++) {
		int a = fan_at(v, k);
		int b = fan_at(v, (k + 1) % n);
		if (v < a && v < b) {
			tris++;
		}
		// (v, a, b) positive is (a, b, v) round a and (b, v, a) round b.
		if (fan_next(a, b) != v || fan_next(b, v) != a) {
			bad++;
		}
	}
	if (tris > 0) {
		atomicAdd(control[CTL_TRIANGLES], tris);
	}
	if (bad > 0) {
		atomicAdd(control[CTL_FAN_MISMATCH], bad);
	}
	int flags = fans[v * FSTRIDE + 1];
	if ((flags & FAN_TRUNCATED) != 0) {
		atomicAdd(control[CTL_TRUNCATED], 1);
	}
	if ((flags & FAN_CLOSED) == 0 && infos[v].x == KIND_FREE) {
		atomicAdd(control[CTL_OPEN], 1);
	}
}

void main() {
	int v = int(gl_GlobalInvocationID.x);
	if (int(pc.p1.x) == 0) {
		build_fan(v);
	} else {
		check_fan(v);
	}
}
