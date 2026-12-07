#[compute]
#version 450

// Fills the tiling state from the generated torus (tetromino_tiling.glslinc), and clears
// the edge strengths. The grid is a multiple of the torus size in both directions, so the
// torus repeats across it with no seam.

#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict writeonly buffer StateBuffer {
	uint state_buf[];
};
layout(set = 0, binding = 1, std430) restrict writeonly buffer EdgesBuffer {
	vec2 edges_buf[];
};

layout(push_constant, std430) uniform PushConstant {
	ivec2 grid;
	ivec2 reserved;
} pc;

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(cell, pc.grid))) {
		return;
	}
	ivec2 p = cell % TILING_SIZE;
	int i = p.y * TILING_SIZE + p.x;
	uint b = (TILING[i >> 2] >> (8 * (i & 3))) & 0xffu;
	int idx = cell.y * pc.grid.x + cell.x;
	state_buf[idx] = b | (0xffffffu << 8);
	edges_buf[idx] = vec2(0.0);
}
