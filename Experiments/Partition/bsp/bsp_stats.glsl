#[compute]
#version 450

// For every fit sample: the leaf it is in, found by descending the tree, and its share of
// the leaf's statistics (partition_fit.glslinc's first 15 fields, positions relative to the
// leaf's centroid), added with atomics. When the leaf's parent is a twig, the sample adds
// the same to the twig's slot: the fit of the region the twig's split would leave if it
// died. The leaf and the twig go to `ids` for the gradient pass.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, -, -

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer InfoBuffer {
	NInfo info[];
};
layout(set = 0, binding = 3, std430) restrict writeonly buffer IdBuffer {
	uvec4 ids[];
};
layout(set = 0, binding = 4, std430) restrict buffer StatsBuffer {
	int stats[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/bsp/bsp_tree.glslinc"

// As in voronoi_stats.glsl: with few leaves most of a workgroup's samples fall in one,
// and their atomics on its few addresses would serialise. So the samples in the leaf (and
// the twig) of the group's first sample sum their share in shared memory first, and one
// thread per field adds the group's total.
shared uint s_leader[2];
shared int s_sum[30];

void fields(vec3 q, vec2 d, out int v[15]) {
	v[0] = 1;
	v[1] = int(round(d.x * POS_S));
	v[2] = int(round(d.y * POS_S));
	v[3] = int(round(d.x * d.x * POS2_S));
	v[4] = int(round(d.x * d.y * POS2_S));
	v[5] = int(round(d.y * d.y * POS2_S));
	for (int c = 0; c < 3; c++) {
		v[6 + c] = int(round(q[c] * Q_S));
		v[9 + c] = int(round(q[c] * d.x * QP_S));
		v[12 + c] = int(round(q[c] * d.y * QP_S));
	}
}

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 sp = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	if (t < 30u) {
		s_sum[t] = 0;
	}
	bool inside = all(lessThan(sp, fit));
	int idx = sp.y * fit.x + sp.x;
	vec2 p = (vec2(sp) + 0.5) / pc.p0.y;
	uvec2 id = uvec2(NONE);
	if (inside) {
		id.x = bsp_descend(0u, p);
		uint parent = tree[id.x].k.z;
		if (parent != NONE && tnode_twig(tree[parent].k)) {
			id.y = parent;
		}
		ids[idx] = uvec4(id, 0u, 0u);
	}
	if (t == 0u) {
		s_leader[0] = id.x;
		s_leader[1] = id.y;
	}
	barrier();
	vec3 q = inside ? samples[idx].rgb : vec3(0.0);
	int v[15];
	for (int r = 0; r < 2; r++) {
		uint slot = id[r];
		if (slot == NONE) {
			continue;
		}
		fields(q, p - info[slot].f.xy, v);
		int base = int(slot) * LSTRIDE;
		for (int f = 0; f < 15; f++) {
			if (slot == s_leader[r]) {
				atomicAdd(s_sum[15 * r + f], v[f]);
			} else {
				atomicAdd(stats[base + f], v[f]);
			}
		}
	}
	barrier();
	uint r = t / 15u;
	if (t < 30u && s_leader[r] != NONE) {
		atomicAdd(stats[int(s_leader[r]) * LSTRIDE + int(t - 15u * r)], s_sum[t]);
	}
}
