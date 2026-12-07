#[compute]
#version 450

// The gradient of the partition's energy with respect to each site, summed over the fit
// samples near cell boundaries, and each cell's residual and removal cost.
//
// The energy is E = sum over samples of |q(p) - fill(p)|^2, the error of each sample under
// its cell's fill, minus edge_weight times the edge strength of the samples the boundaries
// pass through. A sample p in cell i, whose second-nearest site is j, lies at a distance t
// from the i | j boundary (the power bisector). The boundary is treated as soft over a band
// of half-width h: moving it towards p by dt hands about k(t) dt of p to j, with
// k(t) = (1 - t/h) / h. That changes E by (e_j - e_i) k(t) dt, and the boundary moves when
// the sites do: dt/ds_i = (p - s_i) / L and dt/ds_j = -(p - s_j) / L, L = |s_j - s_i|. So a
// cell grows where its fill matches better than the neighbour's, and its boundary is
// pulled towards edge samples within the band. Summed over the band, this is the line
// integral along each boundary that the exact gradient is.
//
// Every sample also adds its error to its cell's residual (where splitting would help most)
// and e_j - e_i to its cell's removal cost (what E would gain if the cell were gone and its
// samples went to their second-nearest cells): the merit of keeping the cell.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, band half-width h (height units), edge_weight

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer IdBuffer {
	ivec4 ids[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 3, std430) restrict buffer StatsBuffer {
	int stats[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void add_grad(int site, vec2 g) {
	int base = site * STATS_STRIDE + ST_GRAD;
	atomicAdd(stats[base], fixed_clamped(g.x, G_S));
	atomicAdd(stats[base + 1], fixed_clamped(g.y, G_S));
}

// As in voronoi_stats.glsl, the residual and removal cost of the group's first sample's cell
// are summed in shared memory first, to spare the atomics on its two addresses.
shared int s_leader;
shared int s_sum[2];

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 s = ivec2(gl_GlobalInvocationID.xy);
	uint lt = gl_LocalInvocationIndex;
	if (lt < 2u) {
		s_sum[lt] = 0;
	}
	bool inside = all(lessThan(s, fit));
	int idx = s.y * fit.x + s.x;
	ivec4 id = inside ? ids[idx] : ivec4(-1);
	int i = id.x;
	int j = id.y;
	if (lt == 0u) {
		s_leader = i;
	}
	barrier();
	vec2 p = (vec2(s) + 0.5) / pc.p0.y;
	vec4 sample_ = inside ? samples[idx] : vec4(0.0);
	float ei = 0.0, ej = 0.0;
	bool has_j = false;
	if (i >= 0) {
		vec3 di = sample_.rgb - fill_eval(fills[i], p);
		ei = dot(di, di);
		has_j = j >= 0 && fills[j].a.w >= 0.0;
		if (has_j) {
			vec3 dj = sample_.rgb - fill_eval(fills[j], p);
			ej = dot(dj, dj);
		}
		int residual = fixed_clamped(ei, G_S);
		int removal = has_j ? fixed_clamped(ej - ei, G_S) : 0;
		if (i == s_leader) {
			atomicAdd(s_sum[0], residual);
			atomicAdd(s_sum[1], removal);
		} else {
			atomicAdd(stats[i * STATS_STRIDE + ST_RESIDUAL], residual);
			atomicAdd(stats[i * STATS_STRIDE + ST_REMOVAL], removal);
		}
	}
	barrier();
	if (lt < 2u && s_leader >= 0) {
		atomicAdd(stats[s_leader * STATS_STRIDE + ST_RESIDUAL + int(lt)], s_sum[lt]);
	}
	if (!has_j) {
		return;
	}
	float h = pc.p0.z;
	float l = max(length(sites[j].pos - sites[i].pos), 1.0e-6);
	float t = (intBitsToFloat(id.w) - intBitsToFloat(id.z)) / (2.0 * l);
	if (t >= h) {
		return;
	}
	// dE/dt: the colour term, and the edge term, -edge_weight * edge * k(t), whose
	// derivative is edge_weight * edge / h^2.
	float k = (1.0 - t / h) / h;
	float de_dt = -(ej - ei) * k + pc.p0.w * sample_.w / (h * h);
	vec2 dti = (p - sites[i].pos) / l;
	vec2 dtj = -(p - sites[j].pos) / l;
	add_grad(i, de_dt * dti);
	add_grad(j, de_dt * dtj);
}
