#[compute]
#version 450

// Between the two sorts: the pixels lie in order of colour, and each gets its run as its new
// key. The second sort then gathers the runs and keeps the order of colour in each.

layout(local_size_x = 256) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Runs { uint runs[]; };
layout(set = 0, binding = 1, std430) restrict writeonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer Values { uint values[]; };

layout(push_constant, std430) uniform PushConstant {
	uint count;
	uint pad0;
	uint pad1;
	uint pad2;
} pc;

void main() {
	uint i = gl_GlobalInvocationID.y * 65536u + gl_GlobalInvocationID.x;
	if (i < pc.count) {
		keys[i] = runs[values[i]] & 0x7fffffffu;
	}
}
