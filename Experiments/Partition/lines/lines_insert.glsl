#[compute]
#version 450

// For every fit sample: its region's signature (the XOR of the keys of the lines on at the
// sample, lines_inc.glslinc), and the region's slot in this frame's hash table, claimed
// here if no sample has claimed it yet. While a line fades in or out (crossfade), the
// sample also claims the slot of its merged region: the region it would be in without that
// line, keyed by the signature without the line's key, offset by the line's merge key so
// that it is not taken for the region on the line's negative side.
//
// Each slot also gets:
//   - its anchor, the sample of least index in the region (the statistics are summed
//     relative to it, so they stay small; atomicMax of the index's complement);
//   - the keys the solve pass looks its last fill up by: the region's own signature, or
//     the merged region of the line that finished dying last frame (it is what this
//     region was a frame ago), and, failing that, the region it was cut from by a line
//     born this frame.
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, table mask, -

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 3, std430) restrict buffer KeyBuffer {
	uint keys[];
};

#define TABLE_INSERT
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer PackedBuffer {
	PLine packed[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer ControlBuffer {
	uint control[];
};
layout(set = 0, binding = 2, std430) restrict writeonly buffer IdBuffer {
	uvec4 ids[];
};
layout(set = 0, binding = 4, std430) restrict writeonly buffer AuxBuffer {
	uvec4 aux[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/lines/lines_shared.glslinc"

uint claim(uvec2 k, uvec2 prev, uvec2 fallback, uint idx, uint mask) {
	bool created;
	uint s = table_insert(k, mask, created);
	if (s != NONE) {
		if (~idx > keys[4u * s + 2u]) {
			atomicMax(keys[4u * s + 2u], ~idx);
		}
		if (created) {
			aux[s] = uvec4(prev, fallback);
		}
	}
	return s;
}

// Most of a workgroup's samples are in the region of its first sample (the one of least
// index, so its anchor too): they take that sample's slots rather than each claiming them.
shared uvec2 s_sig0;
shared uvec2 s_slot0;
shared bool s_has0;

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 sp = ivec2(gl_GlobalInvocationID.xy);
	uint t = gl_LocalInvocationIndex;
	uint count = control[CTL_COUNT];
	uint f = control[CTL_TRANSITION];
	uint y = control[CTL_YOUNGEST];
	load_lines(count, t, 64u);
	bool inside = all(lessThan(sp, fit));
	uint mask = uint(pc.p0.z);
	uint idx = uint(sp.y * fit.x + sp.x);
	vec2 p = (vec2(sp) + 0.5) / pc.p0.y;
	uvec2 sig = SIG_BASE;
	bool on_f = false, on_y = false;
	for (uint i = 0u; i < count; i++) {
		bool on = line_on(i, line_du(s_g[i], p));
		if (on) {
			sig ^= s_k[i].xy;
		}
		on_f = on_f || (on && i == f);
		on_y = on_y || (on && i == y);
	}
	uvec2 prev = control[CTL_DIED] != 0u ? sig ^ uvec2(control[CTL_DIED_MKEY], control[CTL_DIED_MKEY + 1]) : sig;
	uvec2 fallback = on_y ? sig ^ s_k[y].xy : sig;
	uvec2 base = on_f ? sig ^ s_k[f].xy : sig;
	uvec2 msig = f != NONE ? base ^ s_k[f].zw : uvec2(0u);

	uvec2 slots = uvec2(NONE);
	if (t == 0u) {
		s_has0 = inside;
		s_sig0 = sig;
		if (inside) {
			slots.x = claim(sig, prev, fallback, idx, mask);
			if (f != NONE) {
				slots.y = claim(msig, msig, base, idx, mask);
			}
		}
		s_slot0 = slots;
	}
	barrier();
	if (!inside) {
		return;
	}
	if (t != 0u) {
		if (s_has0 && sig == s_sig0) {
			// The same lines on, so the same merged region too.
			slots = s_slot0;
		} else {
			slots.x = claim(sig, prev, fallback, idx, mask);
			if (f != NONE) {
				slots.y = claim(msig, msig, base, idx, mask);
			}
		}
	}
	ids[idx] = uvec4(slots, sig);
}
