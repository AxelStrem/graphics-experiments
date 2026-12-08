#[compute]
#version 450

// For every fit sample: its triangle (delaunay_inc.glslinc's locate, from the nearest
// vertex), the fill there - the three vertex colours interpolated linearly - and its share
// of the per-vertex sums (ASTRIDE), added with atomics:
//   - for the colours' Jacobi step: sum lambda_v and sum lambda_v * r, r = q - f the
//     sample's residual;
//   - for the motion: the gradient of the energy sum |r|^2 with respect to each corner's
//     position. Moving corner a with the sample held changes its coordinates by
//     d lambda_i / d a = -lambda_a grad lambda_i, so d f / d a = -lambda_a J, J the fill's
//     gradient in the triangle, and d |r|^2 / d a = 2 lambda_a J^T r. The fill is
//     continuous across the edges, so the energy has no boundary term.
//   - the edge term: a sample within `band` of one of its triangle's edges pulls that edge
//     towards it in proportion to its edge strength (an energy -w e (1 - d / band)), shared
//     between the edge's two ends by where along the edge it lies;
//   - the cost of removing a corner v, as collapsing it onto its nearest neighbour u would:
//     the change in |r|^2 with c_v replaced by c_u, |r - lambda_v (c_u - c_v)|^2 - |r|^2;
//   - the residual, the sample count and the worst sample of the corner nearest the sample
//     (the largest coordinate), for the births. A sample too near a vertex is no seed.
// It writes the fill and the error of each sample, for the births' colour and the view.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, -, vertex slots
//   p1: bucket grid width, height, bucket side, -
//   p2: band (height units), edge weight, the least distance of a seed from a vertex

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#define HAS_BUCKETS
#define HAS_FANS
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer FanBuffer {
	int fans[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer ColorBuffer {
	vec4 colors[];
};
layout(set = 0, binding = 5, std430) restrict buffer AccBuffer {
	int acc[];
};
layout(set = 0, binding = 6, std430) restrict writeonly buffer FitBuffer {
	vec4 fitted[];
};
layout(set = 0, binding = 7, std430) restrict buffer ControlBuffer {
	int control[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"
#include "res://Experiments/Partition/delaunay/delaunay_inc.glslinc"

// The workgroup's samples mostly fall in one triangle, and with few large triangles
// thousands of atomics on the same few addresses would serialise (as in the Voronoi
// partition's stats pass): the samples in the triangle of the group's first sample sum
// their share in shared memory, and one atomic per value adds the group's total.
shared ivec3 s_tri;
shared int s_acc[3 * ASTRIDE];

int fixed_grad(float v) {
	return int(clamp(v * GRAD_S, -GRAD_CLAMP, GRAD_CLAMP));
}

void add(bool lead, int corner, int vertex, int field, int value) {
	if (value == 0) {
		return;
	}
	if (lead) {
		atomicAdd(s_acc[corner * ASTRIDE + field], value);
	} else {
		atomicAdd(acc[vertex * ASTRIDE + field], value);
	}
}

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 s = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	if (t < uint(3 * ASTRIDE)) {
		s_acc[t] = 0;
	}
	bool inside = all(lessThan(s, fit));
	int idx = s.y * fit.x + s.x;
	vec2 p = (vec2(s) + 0.5) / pc.p0.y;
	ivec3 tri = ivec3(-1);
	vec3 lam = vec3(0.0);
	bool found = false;
	if (inside) {
		int i = nearest_vertex(p, Grid(ivec2(pc.p1.xy), pc.p1.z, int(pc.p0.w)));
		found = locate(p, i, tri, lam);
		if (!found && tri.x >= 0 && tri.x != tri.y) {
			atomicAdd(control[CTL_WALK_FAIL], 1);
		}
	}
	if (t == 0u) {
		s_tri = tri;
	}
	barrier();
	bool valid = tri.x >= 0 && tri.x != tri.y;
	if (valid) {
		bool lead = tri == s_tri;
		vec2 pa = sites[tri.x].pos, pb = sites[tri.y].pos, pcn = sites[tri.z].pos;
		vec3 ca = colors[tri.x].rgb, cb = colors[tri.y].rgb, cc = colors[tri.z].rgb;
		vec3 f = lam.x * ca + lam.y * cb + lam.z * cc;
		vec3 q = samples[idx].rgb;
		vec3 r = q - f;
		float err = dot(r, r);
		fitted[idx] = vec4(f, err);

		vec2 g[3];
		tri_gradients(pa, pb, pcn, g[0], g[1], g[2]);
		// J^T r = sum over corners of (c_i . r) grad lambda_i.
		vec2 jr = dot(ca, r) * g[0] + dot(cb, r) * g[1] + dot(cc, r) * g[2];
		vec2 grad[3];
		for (int k = 0; k < 3; k++) {
			grad[k] = 2.0 * lam[k] * jr;
		}
		// The edge term: the edge opposite corner k is at distance lambda_k / |grad lambda_k|.
		float band = pc.p2.x;
		float e = samples[idx].w;
		if (e > 0.0 && pc.p2.y > 0.0) {
			for (int k = 0; k < 3; k++) {
				float gl = length(g[k]);
				float dist = lam[k] / max(gl, 1.0e-9);
				if (dist < band) {
					vec2 toward = g[k] / max(gl, 1.0e-9);
					int i = (k + 1) % 3, j = (k + 2) % 3;
					float share = lam[i] / max(lam[i] + lam[j], 1.0e-6);
					float pull = pc.p2.y * e / band;
					grad[i] -= pull * share * toward;
					grad[j] -= pull * (1.0 - share) * toward;
				}
			}
		}
		vec3 cs[3] = vec3[](ca, cb, cc);
		int nearest_corner = lam.x >= lam.y && lam.x >= lam.z ? 0 : (lam.y >= lam.z ? 1 : 2);
		for (int k = 0; k < 3; k++) {
			int v = tri[k];
			add(lead, k, v, A_W, int(round(lam[k] * W_S)));
			for (int c = 0; c < 3; c++) {
				add(lead, k, v, A_R + c, int(round(lam[k] * r[c] * W_S)));
			}
			add(lead, k, v, A_GRAD, fixed_grad(grad[k].x));
			add(lead, k, v, A_GRAD + 1, fixed_grad(grad[k].y));
			int u = fan_nearest(v);
			if (u >= 0) {
				vec3 dc = colors[u].rgb - cs[k];
				vec3 r2 = r - lam[k] * dc;
				add(lead, k, v, A_REMOVAL, int(clamp((dot(r2, r2) - err) * R_S, -GRAD_CLAMP, GRAD_CLAMP)));
			}
		}
		int v = tri[nearest_corner];
		add(lead, nearest_corner, v, A_RESIDUAL, int(min(err, 3.0) * R_S));
		add(lead, nearest_corner, v, A_N, 1);
		float gap = min(min(length(p - pa), length(p - pb)), length(p - pcn));
		if (gap > pc.p2.z) {
			// 13 bits of weight over 18 of index, so the packed seed is a positive int.
			uint wq = min(uint(sqrt(err / 3.0) * 8191.0), 8191u);
			if (wq > 0u) {
				int seed = int((wq << SEED_BITS) | uint(idx));
				if (lead) {
					atomicMax(s_acc[nearest_corner * ASTRIDE + A_WORST], seed);
				} else {
					atomicMax(acc[v * ASTRIDE + A_WORST], seed);
				}
			}
		}
	} else if (inside) {
		fitted[idx] = vec4(samples[idx].rgb, 0.0);
	}
	barrier();
	if (t < uint(3 * ASTRIDE) && s_tri.x >= 0 && s_tri.x != s_tri.y) {
		int k = int(t) / ASTRIDE;
		int field = int(t) % ASTRIDE;
		int value = s_acc[t];
		if (value != 0) {
			int v = s_tri[k];
			if (field == A_WORST) {
				atomicMax(acc[v * ASTRIDE + field], value);
			} else {
				atomicAdd(acc[v * ASTRIDE + field], value);
			}
		}
	}
}
