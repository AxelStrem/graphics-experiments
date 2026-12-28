#[compute]
#version 450

// Counts what is wrong with a finished sort, for PIXELSORT_CHECK. Run with stage 0, which
// counts how often each pixel is in the result, then with stage 1, which counts the faults.

layout(local_size_x = 256) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer Values { uint values[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer Grains { uint grains[]; }; // the grain in the low 20 bits
layout(set = 0, binding = 3, std430) restrict readonly buffer Path { uint path[]; };
layout(set = 0, binding = 4, std430) restrict buffer Seen { uint seen[]; };
layout(set = 0, binding = 5, std430) restrict buffer Faults {
	uint not_once;     // pixels that are not in the result exactly once
	uint disorder;     // keys lower than the one before
	uint wrong_grain;  // keys whose grain is not their pixel's
	uint mismatch;     // places whose grain is not the grain of the colour they get
};

layout(push_constant, std430) uniform PushConstant {
	uint count;
	uint offset;      // of the result in keys and values
	uint key_bits;    // below the grain's number
	uint stage;       // + 2 when path[] is ready to compare with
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
	if (value >= pc.count || key >> pc.key_bits != (grains[value] & 0xfffffu)) {
		atomicAdd(wrong_grain, 1u);
	} else if (pc.stage >= 2u && ((grains[path[i]] ^ grains[value]) & 0xfffffu) != 0u) {
		atomicAdd(mismatch, 1u);
	}
}
