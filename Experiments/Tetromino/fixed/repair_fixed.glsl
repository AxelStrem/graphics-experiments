#[compute]
#version 450

// The repair pass of the fixed-colour mosaic: the window search of dynamic/repair.glsl with
// a different cost. Every piece type has one fixed colour, so the shapes are chosen for how
// well their type's colour matches the cells under them, and a 1-cell filler stands in where
// no tetromino fits. One thread per window of WIN x WIN cells; windows are disjoint and
// offset by a different amount every frame, and only the pieces lying entirely inside a
// window are re-tiled, so threads never write the same cell (see repair.glsl).
//
// The cost of a tiling of a window's free cells, summed over its pieces:
//   - the distance in Oklab (its L axis scaled by lightness_weight) from each cell's colour
//     (cells.glsl), its chroma scaled by match_chroma, to the colour of the piece's type;
//   - for a filler, filler_cost, plus the distance to the colour it is drawn in: the filler
//     colour under FILLER_FIXED, the nearest type's under FILLER_NEAREST, none under
//     FILLER_SCENE;
//   - edge_weight times the edge strength across the cell pairs a piece joins, so boundaries
//     still prefer silhouettes;
//   - change_cost for a piece that is not in the current tiling.
// A tiling is taken only if it costs at least accept_margin less than the current one, and
// only while fewer than max_changes windows have changed this frame.
//
// It is a separate file from repair.glsl rather than a variant of it: the cost, its lower
// bound and the filler change most of the search, and the dynamic effect keeps its shader.

#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/fixed/tetromino_fixed.glslinc"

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
// Per cell, its colour on screen in Oklab (cells.glsl).
layout(set = 0, binding = 3, std430) restrict readonly buffer CellsBuffer {
	vec4 cells_buf[];
};
// The colour table: two vec4 of parameters, then the 7 types' colours and the filler's,
// display-linear.
layout(set = 0, binding = 4, std430) restrict readonly buffer FixedBuffer {
	vec4 fixed_header;
	vec4 fixed_match;
	vec4 fixed_buf[];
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
	float edge_weight;
	float filler_cost;
	float lightness_weight;
	int filler_mode;
	int max_steps;        // search steps per window, a bound on the worst case
	int max_fillers;      // fillers per window
	float match_chroma;   // the cells' chroma is scaled by this before matching
	float reserved0;      // the push constant is a multiple of 16 bytes
	float reserved1;
	float reserved2;
} pc;

const int WIN = 4;
const int WIN_CELLS = WIN * WIN;
// The 19 tetrominoes and the filler.
const int SHAPES = 20;
// The cells of a window that are not in its last column, as a bit mask.
const uint RIGHT_OK = 0x7777u;

// The tables in workgroup memory (see repair.glsl). place_s holds, for each shape and each
// cell of the window as its anchor, the cells the shape covers there as a bit mask, or 0 where
// it does not fit in the window.
shared ivec2 cells_s[80];
shared uint place_s[SHAPES * WIN_CELLS];
shared vec3 type_lab_s[FIXED_COLOURS];

void load_tables() {
	uint t = gl_LocalInvocationIndex;
	uint threads = gl_WorkGroupSize.x;
	for (uint i = t; i < 80u; i += threads) {
		cells_s[i] = i < 76u ? TETROMINO_CELLS[i] : ivec2(0);
	}
	if (t < uint(FIXED_COLOURS)) {
		type_lab_s[t] = oklab(fixed_buf[t].rgb);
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

// The shapes of each type, in TETROMINO_CELLS order: the first, and how many.
const int TYPE_FIRST[FIXED_COLOURS] = int[](0, 2, 3, 7, 9, 11, 15, FILLER_SHAPE);
const int TYPE_SHAPES[FIXED_COLOURS] = int[](2, 1, 4, 2, 2, 4, 4, 1);

// What each cell of the window costs in a piece of each type, the filler being type 7,
// worked out once per window rather than in every node of the search: half floats, two
// types to a uint, cell i's types 2k and 2k + 1 in word i * 4 + k. The same table in
// workgroup memory, a column per thread, was no faster.
uint cost_r[WIN_CELLS * 4];

float cost_of(int i, int type) {
	vec2 h = unpackHalf2x16(cost_r[i * 4 + (type >> 1)]);
	return (type & 1) != 0 ? h.y : h.x;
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

	float edge_r[WIN_CELLS];
	float edge_b[WIN_CELLS];
	// The least any cell can cost, whatever piece it is in: the search's lower bound.
	float min_cost[WIN_CELLS];
	uint bytes[WIN_CELLS];
	for (int i = 0; i < WIN_CELLS; i++) {
		int idx = cell_index(origin, i);
		vec2 e = edges_buf[idx] * pc.edge_weight;
		edge_r[i] = (i % WIN) < WIN - 1 ? e.x : 0.0;
		edge_b[i] = (i / WIN) < WIN - 1 ? e.y : 0.0;
		bytes[i] = state_buf[idx] & 0xffu;
		vec3 lab = cells_buf[idx].xyz;
		float c[FIXED_COLOURS];
		float m = 1e9;
		for (int t = 0; t < FILLER_TYPE; t++) {
			c[t] = match_distance(lab, type_lab_s[t], pc.lightness_weight, pc.match_chroma);
			m = min(m, c[t]);
		}
		if (pc.filler_mode == FILLER_SCENE) {
			c[FILLER_TYPE] = pc.filler_cost;
		} else if (pc.filler_mode == FILLER_NEAREST) {
			c[FILLER_TYPE] = pc.filler_cost + m;
		} else {
			c[FILLER_TYPE] = pc.filler_cost + match_distance(lab, type_lab_s[FILLER_TYPE],
					pc.lightness_weight, pc.match_chroma);
		}
		// Every cost the search sees is the rounded one, the bound included, so that the
		// bound stays a bound and the current tiling is costed as any other.
		float lowest = 1e9;
		for (int k = 0; k < 4; k++) {
			uint word = packHalf2x16(vec2(c[2 * k], c[2 * k + 1]));
			cost_r[i * 4 + k] = word;
			vec2 h = unpackHalf2x16(word);
			lowest = min(lowest, min(h.x, h.y));
		}
		min_cost[i] = lowest;
	}

	// The pieces inside the window. anchors[i] is the window-local position of the anchor of
	// cell i's piece, which may be outside the window.
	uint free_mask = 0u;
	ivec2 anchors[WIN_CELLS];
	for (int i = 0; i < WIN_CELLS; i++) {
		anchors[i] = ivec2(i % WIN, i / WIN) - cells_s[int(bytes[i] & 31u) * 4 + int(bytes[i] >> 5)];
	}
	for (int i = 0; i < WIN_CELLS; i++) {
		int shape = int(bytes[i] & 31u);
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

	// The cost of the current tiling of the free cells, and the least any tiling could cost.
	float current = 0.0;
	float bound = 0.0;
	for (int i = 0; i < WIN_CELLS; i++) {
		if ((free_mask & (1u << uint(i))) == 0u) {
			continue;
		}
		current += cost_of(i, piece_type(int(bytes[i] & 31u)));
		bound += min_cost[i];
		if ((i % WIN) < WIN - 1 && (free_mask & (1u << uint(i + 1))) != 0u && anchors[i] == anchors[i + 1]) {
			current += edge_r[i];
		}
		if ((i / WIN) < WIN - 1 && (free_mask & (1u << uint(i + WIN))) != 0u && anchors[i] == anchors[i + WIN]) {
			current += edge_b[i];
		}
	}
	// Even the best conceivable tiling could not beat it by the margin: most windows, once
	// the tiling has settled.
	if (current - bound < pc.accept_margin) {
		return;
	}

	// For each free cell, the order in which the search tries the types on it as an anchor:
	// cheapest first, 3 bits a type, rank r at bits 3r. Ties go to the lower type.
	uint order[WIN_CELLS];
	for (int i = 0; i < WIN_CELLS; i++) {
		uint o = 0u;
		if ((free_mask & (1u << uint(i))) != 0u) {
			float c[FIXED_COLOURS];
			for (int t = 0; t < FIXED_COLOURS; t++) {
				c[t] = cost_of(i, t);
			}
			for (int t = 0; t < FIXED_COLOURS; t++) {
				int rank = 0;
				for (int u = 0; u < FIXED_COLOURS; u++) {
					rank += (c[u] < c[t] || (c[u] == c[t] && u < t)) ? 1 : 0;
				}
				o |= uint(t) << uint(3 * rank);
			}
		}
		order[i] = o;
	}

	// Depth-first search over the tilings of the free cells, as in repair.glsl: the first free
	// cell in scan order is the anchor of the next piece, tried with each type in its order,
	// and each shape of the type in turn. A branch is cut when what it has cost so far plus
	// the least its remaining cells could cost is no better than the best tiling found, which
	// starts at the current cost less the margin. Trying the cheapest types first finds a
	// good tiling early, so that the bound cuts from the start. And a type whose cost on the
	// anchor cell alone already loses cannot win with any of its shapes, nor can any type
	// after it, which costs at least as much there: the node is done. max_steps bounds the
	// search; whatever it has found by then is a whole tiling, and as good as any it found.
	float best = current - pc.accept_margin;
	int best_count = 0;
	int best_shape[WIN_CELLS];
	int best_pos[WIN_CELLS];

	int depth = 0;
	uint rem[WIN_CELLS + 1];
	// Where the node is in its list: the type's rank * 4 + the shape within the type.
	int next[WIN_CELLS + 1];
	float acc[WIN_CELLS + 1];
	float rest[WIN_CELLS + 1];   // the lower bound of the cells in rem
	int fillers[WIN_CELLS + 1];
	int pick_shape[WIN_CELLS];
	int pick_pos[WIN_CELLS];
	rem[0] = free_mask;
	next[0] = 0;
	acc[0] = 0.0;
	rest[0] = bound;
	fillers[0] = 0;
	int steps = 0;
	while (depth >= 0 && steps < pc.max_steps) {
		steps++;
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
		int code = next[depth];
		if (code >= FIXED_COLOURS * 4) {
			depth--;
			continue;
		}
		int first = findLSB(rem[depth]);
		int rank = code >> 2;
		int k = code & 3;
		int type = int((order[first] >> uint(3 * rank)) & 7u);
		if (k == 0) {
			// Its shapes cost at least this on the anchor, and the least on their other cells.
			if (acc[depth] + cost_of(first, type) + rest[depth] - min_cost[first] >= best) {
				depth--;
				continue;
			}
			if (type == FILLER_TYPE && fillers[depth] >= pc.max_fillers) {
				next[depth] = code + 4;
				continue;
			}
		}
		next[depth] = k + 1 < TYPE_SHAPES[type] ? code + 1 : code + 4 - k;
		int shape = TYPE_FIRST[type] + k;
		uint mask = place_s[shape * WIN_CELLS + first];
		if (mask == 0u || (mask & rem[depth]) != mask) {
			continue;
		}
		float cost = 0.0;
		float lower = 0.0;
		uint bits = mask;
		while (bits != 0u) {
			int i = findLSB(bits);
			cost += cost_of(i, type);
			lower += min_cost[i];
			bits &= bits - 1u;
		}
		// The edges the piece joins its cells across: a cell and the one right of it, or
		// below it, both in the piece.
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
		if (bytes[first] != uint(shape)) {
			cost += pc.change_cost;
		}
		float total = acc[depth] + cost;
		float remaining = rest[depth] - lower;
		if (total + remaining >= best) {
			continue;
		}
		pick_shape[depth] = shape;
		pick_pos[depth] = first;
		depth++;
		rem[depth] = rem[depth - 1] & ~mask;
		next[depth] = 0;
		acc[depth] = total;
		rest[depth] = remaining;
		fillers[depth] = fillers[depth - 1] + (shape == FILLER_SHAPE ? 1 : 0);
	}

	if (best_count == 0) {
		return;
	}
	if (atomicAdd(changes, 1u) >= uint(pc.max_changes)) {
		return;
	}
	uint stamp = uint(pc.frame & 0xffffff) << 8;
	for (int p = 0; p < best_count; p++) {
		int shape = best_shape[p];
		ivec2 anchor = ivec2(best_pos[p] % WIN, best_pos[p] / WIN);
		// The filler's four table entries are the same cell: it is written once, as cell 0.
		int n = shape == FILLER_SHAPE ? 1 : 4;
		for (int j = 0; j < n; j++) {
			ivec2 c = anchor + cells_s[shape * 4 + j];
			state_buf[cell_index(origin, c.y * WIN + c.x)] = stamp | uint(shape) | (uint(j) << 5);
		}
	}
}
