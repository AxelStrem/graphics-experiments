#[compute]
#version 450

// Re-tiles small windows of the grid where a piece straddles an edge, changing as few as
// it can. One thread per window of WIN x WIN cells. The windows are disjoint, and offset
// by a different amount every frame, so every boundary between cells is inside a window
// some of the time.
//
// In a window, the pieces lying entirely inside it are free: their cells are re-tiled
// as a whole by searching every tiling of those cells with tetrominoes, for the one of least
// cost. The pieces straddling the window's border stay as they are, and no other window
// touches the cells of a free piece, so threads never write the same cell and never read
// what another writes.
//
// The cost of a tiling is the edge strength summed over the cell pairs a piece joins,
// plus change_cost for every piece that is not already in the current tiling. A tiling is
// taken only if it costs at least accept_margin less than the current one, and only while
// fewer than max_changes windows have been changed this frame.

#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

// One uint per cell: the piece byte (shape | cell index << 5) in the low 8 bits, and the
// frame of the last change above them.
layout(set = 0, binding = 0, std430) restrict buffer StateBuffer {
	uint state_buf[];
};
// Per cell, the strength of the boundary to its right (x) and below it (y).
layout(set = 0, binding = 1, std430) restrict readonly buffer EdgesBuffer {
	vec2 edges_buf[];
};
layout(set = 0, binding = 2, std430) restrict buffer CounterBuffer {
	uint changes;
};

layout(push_constant, std430) uniform PushConstant {
	ivec2 grid;
	ivec2 offset;         // where the first window starts, 0 to WIN - 1 in each direction
	int frame;
	int max_changes;
	int perm_a;           // windows are visited in the order (i * perm_a + perm_b) % count
	int perm_b;
	float change_cost;
	float accept_margin;
	float reserved0;
	float reserved1;
} pc;

const int WIN = 4;
const int WIN_CELLS = WIN * WIN;
const int SHAPES = 19;
// The cells of a window that are not in its last column, as a bit mask.
const uint RIGHT_OK = 0x7777u;

// The tables in workgroup memory, as in tetromino_mosaic.glslinc: indexed by a value computed
// per thread, the const array would be copied to every thread's local memory. place_s holds,
// for each shape and each cell of the window as its anchor, the cells the shape covers there
// as a bit mask, or 0 where it does not fit in the window.
shared ivec2 cells_s[76];
shared uint place_s[SHAPES * WIN_CELLS];

void load_tables() {
	uint t = gl_LocalInvocationIndex;
	uint threads = gl_WorkGroupSize.x;
	for (uint i = t; i < 76u; i += threads) {
		cells_s[i] = TETROMINO_CELLS[i];
	}
	barrier();
	for (uint i = t; i < uint(SHAPES * WIN_CELLS); i += threads) {
		int shape = int(i) / WIN_CELLS;
		ivec2 anchor = ivec2(int(i) % WIN, (int(i) % WIN_CELLS) / WIN);
		uint mask = 0u;
		for (int j = 0; j < 4; j++) {
			ivec2 c = anchor + cells_s[shape * 4 + j];
			if (any(lessThan(c, ivec2(0))) || any(greaterThanEqual(c, ivec2(WIN)))) {
				mask = 0u;
				break;
			}
			mask |= 1u << uint(c.y * WIN + c.x);
		}
		place_s[i] = mask;
	}
	barrier();
}

int cell_index(ivec2 origin, int local) {
	ivec2 c = (origin + ivec2(local % WIN, local / WIN)) % pc.grid;
	return c.y * pc.grid.x + c.x;
}

void main() {
	// Before any thread returns: every thread of the group must reach the barriers.
	load_tables();
	ivec2 windows = pc.grid / WIN;
	int count = windows.x * windows.y;
	int lin = int(gl_GlobalInvocationID.x);
	if (lin >= count) {
		return;
	}
	int w = int((uint(lin) * uint(pc.perm_a) + uint(pc.perm_b)) % uint(count));
	ivec2 origin = pc.offset + ivec2(w % windows.x, w / windows.x) * WIN;

	// The edge strengths first: the current cost cannot be more than their sum, so a window
	// with little edge in it is done before its state is read, which is most of them.
	float edge_r[WIN_CELLS];
	float edge_b[WIN_CELLS];
	float edge_sum = 0.0;
	for (int i = 0; i < WIN_CELLS; i++) {
		vec2 e = edges_buf[cell_index(origin, i)];
		edge_r[i] = (i % WIN) < WIN - 1 ? e.x : 0.0;
		edge_b[i] = (i / WIN) < WIN - 1 ? e.y : 0.0;
		edge_sum += edge_r[i] + edge_b[i];
	}
	if (edge_sum < pc.accept_margin) {
		return;
	}

	// The pieces inside the window. anchors[i] is the window-local position of the anchor of
	// cell i's piece, which may be outside the window.
	uint free_mask = 0u;
	ivec2 anchors[WIN_CELLS];
	for (int i = 0; i < WIN_CELLS; i++) {
		uint b = state_buf[cell_index(origin, i)] & 0xffu;
		anchors[i] = ivec2(i % WIN, i / WIN) - cells_s[int(b & 31u) * 4 + int(b >> 5)];
	}
	for (int i = 0; i < WIN_CELLS; i++) {
		uint b = state_buf[cell_index(origin, i)] & 0xffu;
		int shape = int(b & 31u);
		bool inside = true;
		for (int j = 0; j < 4; j++) {
			ivec2 c = anchors[i] + cells_s[shape * 4 + j];
			inside = inside && all(greaterThanEqual(c, ivec2(0))) && all(lessThan(c, ivec2(WIN)));
		}
		if (inside) {
			free_mask |= 1u << uint(i);
		}
	}
	if (free_mask == 0u) {
		return;
	}

	// The cost of the current tiling of the free cells.
	float current = 0.0;
	for (int i = 0; i < WIN_CELLS; i++) {
		if ((free_mask & (1u << uint(i))) == 0u) {
			continue;
		}
		if ((i % WIN) < WIN - 1 && (free_mask & (1u << uint(i + 1))) != 0u && anchors[i] == anchors[i + 1]) {
			current += edge_r[i];
		}
		if ((i / WIN) < WIN - 1 && (free_mask & (1u << uint(i + WIN))) != 0u && anchors[i] == anchors[i + WIN]) {
			current += edge_b[i];
		}
	}
	// Even a tiling costing nothing could not beat it by the margin.
	if (current < pc.accept_margin) {
		return;
	}

	// Depth-first search over the tilings of the free cells: the first free cell in scan order
	// is the anchor of the next piece (every shape's first cell in scan order is its
	// (0, 0)), tried with each of the 19 shapes. Only a tiling cheaper than the best so far
	// is worth finishing, and the best so far starts at the current cost less the margin, so
	// the search is a hunt for an improvement and mostly ends in the first branches.
	float best = current - pc.accept_margin;
	int best_count = 0;
	int best_shape[4];
	int best_pos[4];

	int depth = 0;
	uint rem[5];
	int next[5];
	float acc[5];
	int pick_shape[4];
	int pick_pos[4];
	rem[0] = free_mask;
	next[0] = 0;
	acc[0] = 0.0;
	while (depth >= 0) {
		if (rem[depth] == 0u) {
			// A whole tiling, cheaper than the best: acc was pruned against it.
			best = acc[depth];
			best_count = depth;
			for (int d = 0; d < depth; d++) {
				best_shape[d] = pick_shape[d];
				best_pos[d] = pick_pos[d];
			}
			depth--;
			continue;
		}
		if (next[depth] >= SHAPES) {
			depth--;
			continue;
		}
		int shape = next[depth]++;
		int first = findLSB(rem[depth]);
		uint mask = place_s[shape * WIN_CELLS + first];
		if (mask == 0u || (mask & rem[depth]) != mask) {
			continue;
		}
		// The edges the piece joins its cells across: a cell and the one right of it, or
		// below it, both in the piece.
		float cost = 0.0;
		uint right = mask & (mask >> 1u) & RIGHT_OK;
		uint down = mask & (mask >> uint(WIN));
		while (right != 0u) {
			cost += edge_r[findLSB(right)];
			right &= right - 1u;
		}
		while (down != 0u) {
			cost += edge_b[findLSB(down)];
			down &= down - 1u;
		}
		// A piece that is not in the tiling already: the same shape anchored at the same cell.
		if ((state_buf[cell_index(origin, first)] & 0xffu) != uint(shape)) {
			cost += pc.change_cost;
		}
		float total = acc[depth] + cost;
		if (total >= best) {
			continue;
		}
		pick_shape[depth] = shape;
		pick_pos[depth] = first;
		depth++;
		rem[depth] = rem[depth - 1] & ~mask;
		next[depth] = 0;
		acc[depth] = total;
	}

	if (best_count == 0) {
		return;
	}
	if (atomicAdd(changes, 1u) >= uint(pc.max_changes)) {
		return;
	}
	uint stamp = uint(pc.frame & 0xffffff) << 8;
	for (int p = 0; p < best_count; p++) {
		ivec2 anchor = ivec2(best_pos[p] % WIN, best_pos[p] / WIN);
		for (int j = 0; j < 4; j++) {
			ivec2 c = anchor + cells_s[best_shape[p] * 4 + j];
			state_buf[cell_index(origin, c.y * WIN + c.x)] = stamp | uint(best_shape[p]) | (uint(j) << 5);
		}
	}
}
