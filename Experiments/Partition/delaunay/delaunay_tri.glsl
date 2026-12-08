#[compute]
#version 450

// The Delaunay triangulation of the vertices, every frame, as one fan per vertex
// (delaunay_inc.glslinc), with no triangle list and nothing kept from the last frame.
//
// Mode 0, TPV threads (lanes) per vertex, VPG vertices to a group: its fan.
//   1. Candidates: the KS nearest vertices in each of SECTORS directions round it, from the
//      buckets (voronoi_grid.glsl), searched in rings until every sector has its KS within
//      the rings searched or the frame ends in that direction. Taking them by sector rather
//      than the K nearest overall matters because the fitted vertices crowd onto edges:
//      the 24 nearest of a vertex on an object's outline all lie along the outline, and its
//      Delaunay neighbour across an empty sky would be missed.
//      The lanes split each ring's buckets between them and queue the vertices that could
//      enter a sector's list; then one lane per sector merges the queue into its list.
//   2. Gift-wrapping: the nearest candidate is always a Delaunay neighbour. From the edge to
//      it, the next neighbour round is the candidate on the edge's left whose circumcircle
//      with the edge bulges least to the left - that circle is empty of the other
//      candidates. Round until the first comes back (a closed fan), or no candidate is left
//      on that side (the frame's border, or a missed neighbour); then the other way round
//      from the first, for an open fan. Each step, the lanes score the candidates between
//      them, and lane 0 takes the best and keeps the fan.
//   A vertex alone in an empty stretch searches many rings, and as one thread it set the
//   pass's time; shared between 16 lanes, its search is about as many times shorter.
// Mode 1, a thread per vertex: counts the triangles (each once, from its lowest-numbered
// vertex) and checks that the fans agree - each triangle of v's fan must be in its other two
// vertices' fans - counting those that do not, for the debug readout.
//
// Push constant:
//   p0: vertex slots, bucket grid width, height, bucket side
//   p1: mode, aspect ratio

#define TPV 16
#define VPG 4
#define GROUP 64  // TPV * VPG
layout(local_size_x = GROUP, local_size_y = 1, local_size_z = 1) in;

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
// Queued candidates a vertex can hold between two merges. A ring that brings more is merged
// in several passes.
#define STAGE 64

// The candidates: per sector, KS slots sorted by squared distance, and their positions
// relative to the vertex. A slice per vertex, shared by its lanes. (Indexed by computed
// indices throughout, which as local arrays the D3D12 compiler puts in slow scratch memory.)
shared float s_d[VPG * NC];
shared int s_i[VPG * NC];
shared vec2 s_p[VPG * NC];
shared int s_n[VPG * SECTORS];
// The queue: the candidate's index times SECTORS plus its sector, its squared distance and
// its position relative to the vertex.
shared int s_qk[VPG * STAGE];
shared float s_qd[VPG * STAGE];
shared vec2 s_qp[VPG * STAGE];
shared int s_qn[VPG];
shared int s_again;
// Per sector: how far the frame reaches in it, and whether its search is done.
shared float s_far[VPG * SECTORS];
shared int s_ok[VPG * SECTORS];
// The wrap: each lane's best candidate, and each vertex's current edge and phase.
shared float s_rt[GROUP];
shared int s_rj[GROUP];
shared int s_cur[VPG];
shared int s_phase[VPG];

#define PHASE_CCW 0
#define PHASE_CW 1
#define PHASE_DONE 2

int g_vl;  // this thread's vertex within the group
#define c_d(k) s_d[g_vl * NC + (k)]
#define c_i(k) s_i[g_vl * NC + (k)]
#define c_p(k) s_p[g_vl * NC + (k)]
#define c_n(k) s_n[g_vl * SECTORS + (k)]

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

// The i-th bucket of ring r round the centre, of 8r (1 for ring 0): its top row, its
// bottom row, then its two sides from the top down.
ivec2 ring_offset(int r, int i) {
	int row = 2 * r + 1;
	if (i < row) {
		return ivec2(-r + i, -r);
	}
	if (i < 2 * row) {
		return ivec2(-r + i - row, r);
	}
	int j = i - 2 * row;
	return ivec2((j & 1) != 0 ? r : -r, -r + 1 + (j >> 1));
}

// Queues vertex k, if it could enter its sector's list. False if the queue is full and k
// has to wait for the next pass.
bool queue_vertex(int v, vec2 pv, int k) {
	if (k == v || sites[k].state == SITE_DEAD) {
		return true;
	}
	vec2 d = sites[k].pos - pv;
	float dd = dot(d, d);
	if (dd < 1.0e-14) {
		return true;
	}
	int s = clamp(int(floor((atan(d.y, d.x) + PI) / (2.0 * PI) * float(SECTORS))), 0, SECTORS - 1);
	// The lists only change between passes, so this is safe to read while queueing.
	if (c_n(s) == KS && dd >= c_d(s * KS + KS - 1)) {
		return true;
	}
	int slot = atomicAdd(s_qn[g_vl], 1);
	if (slot >= STAGE) {
		return false;
	}
	int q = g_vl * STAGE + slot;
	s_qk[q] = k * SECTORS + s;
	s_qd[q] = dd;
	s_qp[q] = d;
	return true;
}

// Inserts the queued candidates of sector s into its sorted list.
void merge_sector(int s) {
	int nq = min(s_qn[g_vl], STAGE);
	int base = s * KS;
	for (int j = 0; j < nq; j++) {
		int q = g_vl * STAGE + j;
		int qk = s_qk[q];
		if ((qk % SECTORS) != s) {
			continue;
		}
		float dd = s_qd[q];
		int n = c_n(s);
		if (n == KS && dd >= c_d(base + KS - 1)) {
			continue;
		}
		int at = min(n, KS - 1);
		while (at > 0 && c_d(base + at - 1) > dd) {
			c_d(base + at) = c_d(base + at - 1);
			c_i(base + at) = c_i(base + at - 1);
			c_p(base + at) = c_p(base + at - 1);
			at--;
		}
		c_d(base + at) = dd;
		c_i(base + at) = qk / SECTORS;
		c_p(base + at) = s_qp[q];
		c_n(s) = min(n + 1, KS);
	}
}

// Whether every vertex of the group has finished its search.
bool vertex_done(int vl) {
	for (int s = 0; s < SECTORS; s++) {
		if (s_ok[vl * SECTORS + s] == 0) {
			return false;
		}
	}
	return true;
}

bool group_done() {
	for (int vl = 0; vl < VPG; vl++) {
		if (!vertex_done(vl)) {
			return false;
		}
	}
	return true;
}

// Every lane of the group runs this, with the same number of barriers, whatever its vertex.
void gather(int v, bool is_live, vec2 pv, int lane, ivec2 gsize, float side, vec2 hi) {
	if (lane < SECTORS) {
		c_n(lane) = 0;
		s_far[g_vl * SECTORS + lane] = is_live ? sector_reach(pv, lane, hi) : 0.0;
		s_ok[g_vl * SECTORS + lane] = is_live ? 0 : 1;
	}
	if (lane == 0) {
		s_qn[g_vl] = 0;
	}
	if (gl_LocalInvocationID.x == 0) {
		s_again = 0;
	}
	barrier();
	int nb = gsize.x * gsize.y;
	ivec2 b0 = clamp(ivec2(floor(pv / side)), ivec2(0), gsize - 1);
	int max_r = max(gsize.x, gsize.y);
	for (int r = 0; r <= max_r; r++) {
		bool searching = !vertex_done(g_vl);
		int count = r == 0 ? 1 : 8 * r;
		// This lane's next bucket of the ring, and the entries left in the one it is on.
		int idx = lane;
		uint e = 0u;
		uint last = 0u;
		while (true) {
			// Queue what this lane's buckets hold, until they are done or the queue is full.
			while (searching) {
				if (e >= last) {
					if (idx >= count) {
						break;
					}
					ivec2 b = b0 + ring_offset(r, idx);
					idx += TPV;
					if (any(lessThan(b, ivec2(0))) || any(greaterThanEqual(b, gsize))) {
						continue;
					}
					int bucket = b.y * gsize.x + b.x;
					e = buckets[nb + bucket];
					last = buckets[nb + bucket + 1];
					continue;
				}
				if (!queue_vertex(v, pv, int(buckets[2 * nb + 1 + int(e)]))) {
					s_again = 1;
					break;
				}
				e++;
			}
			barrier();
			if (searching && lane < SECTORS) {
				merge_sector(lane);
			}
			barrier();
			bool again = s_again != 0;
			barrier();
			if (lane == 0) {
				s_qn[g_vl] = 0;
			}
			if (gl_LocalInvocationID.x == 0) {
				s_again = 0;
			}
			barrier();
			if (!again) {
				break;
			}
		}
		if (searching && lane < SECTORS) {
			float reach = float(r) * side;
			bool full = c_n(lane) == KS && c_d(lane * KS + KS - 1) <= reach * reach;
			s_ok[g_vl * SECTORS + lane] = (full || s_far[g_vl * SECTORS + lane] <= reach) ? 1 : 0;
		}
		barrier();
		if (group_done()) {
			break;
		}
	}
}

// This lane's best of its share of the candidates on one side of the edge from the vertex
// (at the origin) to A, the one that makes the Delaunay triangle there: side 1 is the left
// (positive turn), -1 the right. Written to s_rt/s_rj: the circle's bulge, and the
// candidate's slot (-1 if none); the lowest slot wins a tie, as in a serial scan.
void wrap_share(int lane, vec2 A, float side, int exclude) {
	vec2 nl = rot90(A) * side;
	float aa = dot(A, A);
	float best_t = 1.0e30;
	int best = -1;
	for (int j = lane; j < NC; j += TPV) {
		if (j % KS >= c_n(j / KS)) {
			continue;
		}
		if (c_i(j) == exclude) {
			continue;
		}
		vec2 B = c_p(j);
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
			best = j;
		}
	}
	s_rt[gl_LocalInvocationID.x] = best_t;
	s_rj[gl_LocalInvocationID.x] = best;
}

// Lane 0: the best of the lanes' candidates, as a vertex index, or -1.
int wrap_best() {
	int l0 = g_vl * TPV;
	float best_t = 1.0e30;
	int best = -1;
	for (int l = 0; l < TPV; l++) {
		int j = s_rj[l0 + l];
		if (j < 0) {
			continue;
		}
		float t = s_rt[l0 + l];
		if (t < best_t || (t == best_t && j < best)) {
			best_t = t;
			best = j;
		}
	}
	return best < 0 ? -1 : c_i(best);
}

void write_empty(int base) {
	fans[base] = 0;
	fans[base + 1] = 0;
	fans[base + 2] = -1;
}

void build_fan(int v, int lane) {
	int base = v * FSTRIDE;
	bool in_range = v < int(pc.p0.x);
	bool is_live = in_range && sites[v].state != SITE_DEAD;
	if (in_range && !is_live && lane == 0) {
		write_empty(base);
	}
	vec2 pv = is_live ? sites[v].pos : vec2(0.0);
	vec2 hi = vec2(pc.p1.y, 1.0);
	gather(v, is_live, pv, lane, ivec2(pc.p0.yz), pc.p0.w, hi);

	// Lane 0 keeps the fan; the other lanes only score candidates.
	int first = -1;
	int ccw[FMAX];
	int n_ccw = 0;
	int cw[FMAX];
	int n_cw = 0;
	int flags = 0;
	if (lane == 0) {
		int phase = PHASE_DONE;
		if (is_live) {
			float first_d = 1.0e30;
			for (int s = 0; s < SECTORS; s++) {
				if (c_n(s) > 0 && c_d(s * KS) < first_d) {
					first_d = c_d(s * KS);
					first = c_i(s * KS);
				}
			}
			if (first < 0) {
				write_empty(base);
			} else {
				ccw[0] = first;
				n_ccw = 1;
				phase = PHASE_CCW;
			}
		}
		s_cur[g_vl] = first;
		s_phase[g_vl] = phase;
	}
	barrier();
	while (true) {
		bool any_left = false;
		for (int vl = 0; vl < VPG; vl++) {
			any_left = any_left || s_phase[vl] != PHASE_DONE;
		}
		if (!any_left) {
			break;
		}
		int phase = s_phase[g_vl];
		if (phase != PHASE_DONE) {
			int cur = s_cur[g_vl];
			wrap_share(lane, sites[cur].pos - pv, phase == PHASE_CCW ? 1.0 : -1.0, cur);
		}
		barrier();
		if (lane == 0 && phase != PHASE_DONE) {
			int next = wrap_best();
			bool finish = false;
			if (phase == PHASE_CCW) {
				bool seen = false;
				for (int k = 0; k < n_ccw; k++) {
					seen = seen || ccw[k] == next;
				}
				if (next < 0) {
					// Open: the other way round from the first.
					phase = PHASE_CW;
					s_cur[g_vl] = first;
					finish = n_ccw >= FMAX;
				} else if (next == first) {
					flags |= FAN_CLOSED;
					finish = true;
				} else if (seen || n_ccw == FMAX) {
					flags |= FAN_TRUNCATED;
					finish = true;
				} else {
					ccw[n_ccw++] = next;
					s_cur[g_vl] = next;
				}
			} else {
				bool seen = false;
				for (int k = 0; k < n_ccw; k++) {
					seen = seen || ccw[k] == next;
				}
				for (int k = 0; k < n_cw; k++) {
					seen = seen || cw[k] == next;
				}
				if (next < 0) {
					finish = true;
				} else if (seen) {
					flags |= FAN_TRUNCATED;
					finish = true;
				} else {
					cw[n_cw++] = next;
					s_cur[g_vl] = next;
					finish = n_cw + n_ccw >= FMAX;
				}
			}
			if (finish) {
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
				phase = PHASE_DONE;
			}
			s_phase[g_vl] = phase;
		}
		barrier();
	}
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
	if (int(pc.p1.x) == 0) {
		g_vl = int(gl_LocalInvocationID.x) / TPV;
		build_fan(int(gl_WorkGroupID.x) * VPG + g_vl, int(gl_LocalInvocationID.x) % TPV);
	} else {
		check_fan(int(gl_GlobalInvocationID.x));
	}
}
