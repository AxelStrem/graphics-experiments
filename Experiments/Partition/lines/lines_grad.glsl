#[compute]
#version 450

// The gradient of the partition's energy with respect to each line, and each line's
// removal cost, summed over the fit samples near the lines; and each sample's own error,
// for the Hough pass.
//
// The energy is the Voronoi partition's (voronoi_grad.glsl): E = sum over samples of
// |q(p) - fill(p)|^2, minus edge_weight times the edge strength of the samples the lines
// pass through. A sample at distance t from line k, inside a band of half-width h, would go
// to the region across the line (its signature XOR the line's key) if the line came
// t nearer; the line is treated as soft over the band, handing the sample across at a rate
// (1 - t/h) / h. So dE/dt = -(e_across - e_own)(1 - t/h)/h + edge_weight * edge / h^2.
// With d = dot(p - c, n) - rho the signed distance and sigma its sign, t = |d|, so
// dt/drho = -sigma; and turning the line by phi about the middle of its chord across the
// frame, u_mid, moves it at the sample by (u - u_mid) phi, so dt/dphi = sigma (u - u_mid).
// Summed over the band, these are the line integrals the exact gradients are.
//
// The removal cost of a line is the sum over its band of e_across - e_own: what the energy
// would gain, near the line, if the regions either side of it were one (estimated with the
// other side's fill), per unit of the band's width.
//
// The sums are scaled by h, so that each sample's share is of order 1 before the fixed
// point (lines_update.glsl takes it out again), and gathered in shared memory per
// workgroup before one atomic per line and field.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, band half-width h (height units), edge_weight
//   p1: table mask, -, -, -

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 4, std430) restrict readonly buffer KeyBuffer {
	uint keys[];
};

#define TABLE_KEYS
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer IdBuffer {
	uvec4 ids[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer PackedBuffer {
	PLine packed[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer ControlBuffer {
	uint control[];
};
layout(set = 0, binding = 5, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 6, std430) restrict buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 7, std430) restrict writeonly buffer ErrorBuffer {
	vec4 errors[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/lines/lines_shared.glslinc"

shared float s_mid[MAXL];
// Per line: the rho gradient, the rotation gradient, the removal cost, the band count.
shared int s_acc[4 * MAXL];

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 sp = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	uint count = control[CTL_COUNT];
	for (uint i = t; i < count; i += 64u) {
		s_mid[i] = packed[i].h.x;
		s_acc[4u * i] = 0;
		s_acc[4u * i + 1u] = 0;
		s_acc[4u * i + 2u] = 0;
		s_acc[4u * i + 3u] = 0;
	}
	load_lines(count, t, 64u);

	bool inside = all(lessThan(sp, fit));
	int idx = sp.y * fit.x + sp.x;
	uvec4 id = inside ? ids[idx] : uvec4(NONE);
	if (id.x != NONE && fills[id.x].a.w >= 0.0) {
		vec2 p = (vec2(sp) + 0.5) / pc.p0.y;
		vec4 sample_ = samples[idx];
		vec3 dq = sample_.rgb - fill_eval(fills[id.x], p);
		float e_own = dot(dq, dq);
		float h = pc.p0.z;
		uint mask = uint(pc.p1.x);
		float nearest = 1.0e6;
		for (uint i = 0u; i < count; i++) {
			vec2 du = line_du(s_g[i], p);
			float dist = abs(du.x);
			nearest = min(nearest, dist);
			if (dist >= h) {
				continue;
			}
			uint other = table_find(id.zw ^ s_k[i].xy, mask);
			if (other == NONE || fills[other].a.w < 0.0) {
				continue;
			}
			vec3 dqo = sample_.rgb - fill_eval(fills[other], p);
			float e_other = dot(dqo, dqo);
			float sigma = du.x > 0.0 ? 1.0 : -1.0;
			// dE/dt times h.
			float de_dt = -(e_other - e_own) * (1.0 - dist / h) + pc.p0.w * sample_.w / h;
			atomicAdd(s_acc[4u * i], fixed_clamped(-sigma * de_dt, G_S));
			atomicAdd(s_acc[4u * i + 1u], fixed_clamped(sigma * (du.y - s_mid[i]) * de_dt, G_S));
			atomicAdd(s_acc[4u * i + 2u], fixed_clamped(e_other - e_own, G_S));
			atomicAdd(s_acc[4u * i + 3u], 1);
		}
		errors[idx] = vec4(e_own, nearest, 0.0, 0.0);
	} else if (inside) {
		errors[idx] = vec4(0.0, 1.0e6, 0.0, 0.0);
	}
	barrier();
	for (uint i = t; i < count; i += 64u) {
		if (s_acc[4u * i + 3u] == 0) {
			continue;
		}
		int slot = int(s_e[i].w);
		for (int f = 0; f < 4; f++) {
			atomicAdd(grads[4 * slot + f], s_acc[4u * i + uint(f)]);
		}
	}
}
