#[compute]
#version 450

// A diagnostic of the fixed-colour mosaic, run only when TETROMINO_TILING_COST is set (see
// tetromino_fixed_effect.gd): what the tiling as it stands costs in colour, summed over the
// grid, the measure the repair search minimises less its edge and change terms. Each cell
// costs its distance to the colour of its piece's type, or for a filler what the repair pass
// charges it (filler_cost, plus the distance to the colour it is drawn in). One thread per
// cell; the sums are fixed point, in 1/4096, and the fillers are counted.

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/fixed/tetromino_fixed.glslinc"

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer StateBuffer {
	uint state_buf[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer CellsBuffer {
	vec4 cells_buf[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer FixedBuffer {
	vec4 fixed_header;
	vec4 fixed_match;
	vec4 fixed_buf[];
};
// The colour cost, the cost of the fillers alone, and the number of fillers.
layout(set = 0, binding = 3, std430) restrict buffer SumBuffer {
	uint sum_cost;
	uint sum_filler_cost;
	uint sum_fillers;
	uint sum_cells;
};

layout(push_constant, std430) uniform PushConstant {
	int cells;
	int filler_mode;
	float filler_cost;
	float lightness_weight;
	float match_chroma;
	float reserved0;
	float reserved1;
	float reserved2;
} pc;

const float FIXED_ONE = 4096.0;

void main() {
	int i = int(gl_GlobalInvocationID.x);
	if (i >= pc.cells) {
		return;
	}
	vec3 lab = cells_buf[i].xyz;
	int type = piece_type(int(state_buf[i] & 31u));
	float cost;
	if (type != FILLER_TYPE) {
		cost = match_distance(lab, oklab(fixed_buf[type].rgb), pc.lightness_weight, pc.match_chroma);
	} else if (pc.filler_mode == FILLER_SCENE) {
		cost = pc.filler_cost;
	} else if (pc.filler_mode == FILLER_NEAREST) {
		float m = 1e9;
		for (int t = 0; t < FILLER_TYPE; t++) {
			m = min(m, match_distance(lab, oklab(fixed_buf[t].rgb), pc.lightness_weight, pc.match_chroma));
		}
		cost = pc.filler_cost + m;
	} else {
		cost = pc.filler_cost + match_distance(lab, oklab(fixed_buf[FILLER_TYPE].rgb), pc.lightness_weight,
				pc.match_chroma);
	}
	uint fixed_cost = uint(cost * FIXED_ONE + 0.5);
	atomicAdd(sum_cost, fixed_cost);
	atomicAdd(sum_cells, 1u);
	if (type == FILLER_TYPE) {
		atomicAdd(sum_filler_cost, fixed_cost);
		atomicAdd(sum_fillers, 1u);
	}
}
