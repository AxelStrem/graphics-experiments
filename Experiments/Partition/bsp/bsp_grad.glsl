#[compute]
#version 450

// The gradient of the partition's energy with respect to each split's line, each twig's
// removal cost, and each leaf's residual and best seed for a split, summed over the fit
// samples; and each sample's own error, for the RESIDUAL view.
//
// The energy and its gradient are the line partition's (lines_grad.glsl), but a split's
// line only bounds its own region: a sample counts towards a split's gradient only if it
// is in the split's region (its path passes the split) and within the band of half-width h
// round its line. The region across the line at the sample is the leaf reached by taking
// the split's other branch, so
//   dE/dt = -(e_across - e_own)(1 - t/h)/h + edge_weight * edge / h^2,
// with dt/drho = -sigma and dt/dphi = sigma (u - u_mid), u_mid the middle of the line's
// chord inside its region (bsp_geometry.glsl).
//
// A twig's removal cost is the energy its samples would gain if its two leaves were one,
// filled by the twig's own fit: the sum over them of e_twig - e_own. A leaf's residual is
// the sum of its samples' errors. Its seed is the sample where a new split would help most:
// the one of greatest error times how clearly it is on a colour edge (the structure tensor
// of the three channels, as lines_hough.glsl reads it), away from the lines already there.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, band half-width h (height units), edge_weight
//   p1: the colour gradient (per sample) that makes a clear edge, -, -, -

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer IdBuffer {
	uvec4 ids[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer GeoBuffer {
	vec4 geo[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 5, std430) restrict buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 6, std430) restrict writeonly buffer ErrorBuffer {
	vec4 errors[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/bsp/bsp_tree.glslinc"

// The splits on a sample's path whose band it is in: few, since bands rarely overlap.
#define MAX_BAND 8

// The leaf and twig of the group's first sample sum their residual, removal cost and
// seed in shared memory first, as the stats pass does (see bsp_stats.glsl).
shared uint s_leader[2];
shared int s_residual;
shared int s_count;
shared int s_removal;
shared uint s_seed;

vec3 q_at(ivec2 s, ivec2 fit) {
	s = clamp(s, ivec2(0), fit - 1);
	return samples[s.y * fit.x + s.x].rgb;
}

float err(uint slot, vec3 q, vec2 p) {
	vec3 d = q - fill_eval(fills[slot], p);
	return dot(d, d);
}

bool solved(uint slot) {
	return slot != NONE && fills[slot].a.w >= 0.0;
}

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 sp = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	bool inside = all(lessThan(sp, fit));
	int idx = sp.y * fit.x + sp.x;
	uvec4 id = inside ? ids[idx] : uvec4(NONE);
	if (t == 0u) {
		s_leader[0] = id.x;
		s_leader[1] = id.y;
		s_residual = 0;
		s_count = 0;
		s_removal = 0;
		s_seed = 0u;
	}
	barrier();
	if (inside && solved(id.x)) {
		vec2 p = (vec2(sp) + 0.5) / pc.p0.y;
		vec4 sample_ = samples[idx];
		float e_own = err(id.x, sample_.rgb, p);
		float h = pc.p0.z;

		// The path again, keeping the splits whose band the sample is in.
		uint band[MAX_BAND];
		vec2 band_du[MAX_BAND];
		int nb = 0;
		float nearest = 1.0e6;
		uint i = 0u;
		for (int k = 0; k <= MAXDEPTH; k++) {
			uvec4 c = tree[i].k;
			if (c.x == NONE) {
				break;
			}
			vec2 du = line_du(tree[i].g, p);
			float dist = abs(du.x);
			nearest = min(nearest, dist);
			if (dist < h && nb < MAX_BAND) {
				band[nb] = i;
				band_du[nb] = du;
				nb++;
			}
			i = du.x > 0.0 ? c.y : c.x;
		}
		for (int b = 0; b < nb; b++) {
			uint n = band[b];
			uvec4 c = tree[n].k;
			// A growing split that is dying holds still while it retracts.
			if (tnode_state(c) == NODE_DYING) {
				continue;
			}
			vec2 du = band_du[b];
			uint across = bsp_descend(du.x > 0.0 ? c.x : c.y, p);
			if (!solved(across)) {
				continue;
			}
			float e_other = err(across, sample_.rgb, p);
			float dist = abs(du.x);
			float sigma = du.x > 0.0 ? 1.0 : -1.0;
			// dE/dt times h.
			float de_dt = -(e_other - e_own) * (1.0 - dist / h) + pc.p0.w * sample_.w / h;
			atomicAdd(grads[GSTRIDE * n + G_RHO], fixed_clamped(-sigma * de_dt, G_S));
			atomicAdd(grads[GSTRIDE * n + G_PHI], fixed_clamped(sigma * (du.y - geo[n].x) * de_dt, G_S));
			atomicAdd(grads[GSTRIDE * n + G_BAND], 1);
		}

		// The leaf's residual and seed.
		int res = fixed_clamped(e_own, R_S);
		vec3 gx = 0.5 * (q_at(sp + ivec2(1, 0), fit) - q_at(sp - ivec2(1, 0), fit));
		vec3 gy = 0.5 * (q_at(sp + ivec2(0, 1), fit) - q_at(sp - ivec2(0, 1), fit));
		float jxx = dot(gx, gx), jxy = dot(gx, gy), jyy = dot(gy, gy);
		float lambda = 0.5 * (jxx + jyy + sqrt(max((jxx - jyy) * (jxx - jyy) + 4.0 * jxy * jxy, 0.0)));
		float w = e_own * smoothstep(0.0, pc.p1.x, sqrt(lambda)) * smoothstep(h, 2.0 * h, nearest);
		// 13 bits of weight over 18 of index, so the packed seed is a positive int.
		uint wq = min(uint(sqrt(max(w, 0.0) / 4.0) * 8191.0), 8191u);
		uint seed = wq == 0u ? 0u : (wq << SEED_BITS) | uint(idx);
		if (id.x == s_leader[0]) {
			atomicAdd(s_residual, res);
			atomicAdd(s_count, 1);
			atomicMax(s_seed, seed);
		} else {
			atomicAdd(grads[GSTRIDE * id.x + G_RESIDUAL], res);
			atomicAdd(grads[GSTRIDE * id.x + G_COUNT], 1);
			if (seed != 0u) {
				atomicMax(grads[GSTRIDE * id.x + G_SEED], int(seed));
			}
		}
		// The twig's removal cost.
		if (solved(id.y)) {
			int rem = fixed_clamped(err(id.y, sample_.rgb, p) - e_own, R_S);
			if (id.y == s_leader[1]) {
				atomicAdd(s_removal, rem);
			} else {
				atomicAdd(grads[GSTRIDE * id.y + G_REMOVAL], rem);
			}
		}
		errors[idx] = vec4(e_own, nearest, 0.0, 0.0);
	} else if (inside) {
		errors[idx] = vec4(0.0, 1.0e6, 0.0, 0.0);
	}
	barrier();
	if (t == 0u && s_leader[0] != NONE) {
		int base = GSTRIDE * int(s_leader[0]);
		atomicAdd(grads[base + G_RESIDUAL], s_residual);
		atomicAdd(grads[base + G_COUNT], s_count);
		if (s_seed != 0u) {
			atomicMax(grads[base + G_SEED], int(s_seed));
		}
	}
	if (t == 1u && s_leader[1] != NONE) {
		atomicAdd(grads[GSTRIDE * int(s_leader[1]) + G_REMOVAL], s_removal);
	}
}
