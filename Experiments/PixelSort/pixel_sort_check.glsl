#[compute]
#version 450

// Counts what is wrong with a finished sort, for PIXELSORT_CHECK. Run with stage 0, which
// counts how often each pixel is in the result, then with stage 1, which counts the faults.

layout(local_size_x = 256) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer Values { uint values[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer Groups { uint groups[]; }; // in the low bits, of group_mask
layout(set = 0, binding = 3, std430) restrict readonly buffer Path { uint path[]; };
layout(set = 0, binding = 4, std430) restrict buffer Seen { uint seen[]; };
layout(set = 0, binding = 5, std430) restrict buffer Faults {
	uint not_once;     // pixels that are not in the result exactly once
	uint disorder;     // keys lower than the one before
	uint wrong_group;  // keys whose group is not their pixel's
	uint mismatch;     // places whose group is not the group of the colour they get
};

layout(push_constant, std430) uniform PushConstant {
	uint count;
	uint offset;      // of the result in keys and values
	uint key_bits;    // below the group's number
	uint stage;       // + 2 when path[] is ready to compare with, + 4 when place i is pixel i
	uint skip_from;   // pixels of this group and above are left out of the picture
	uint group_mask;
	uint pad0;
	uint pad1;
} pc;

void main() {
	// Dispatched in rows of 256 groups, as a 4K frame has more groups than one side may.
	uint i = gl_GlobalInvocationID.y * 65536u + gl_GlobalInvocationID.x;
	if (i >= pc.count) {
		return;
	}
	uint key = keys[pc.offset + i];
	uint value = values[pc.offset + i];
	if ((pc.stage & 1u) == 0u) {
		if (value < pc.count) {
			atomicAdd(seen[value], 1u);
		}
		return;
	}
	if (seen[i] != 1u) {
		atomicAdd(not_once, 1u);
	}
	if (i > 0u && keys[pc.offset + i - 1u] > key) {
		atomicAdd(disorder, 1u);
	}
	uint group = key >> pc.key_bits;
	if (group >= pc.skip_from) {
		return;
	}
	if (value >= pc.count || group != (groups[value] & pc.group_mask)) {
		atomicAdd(wrong_group, 1u);
	} else if (pc.stage >= 2u && group != (groups[pc.stage >= 4u ? i : path[i]] & pc.group_mask)) {
		atomicAdd(mismatch, 1u);
	}
}
