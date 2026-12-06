#[compute]
#version 450

// Tetromino mosaic: the frame tiled with tetrominoes, each one flat colour, the average of
// the frame under it, with a Tetris-block bevel at its edges. The tiling is fixed in
// screen space: a generated torus of pieces (tetromino_tiling.glslinc) repeated over the
// screen. See tetromino_effect.gd for the parameters.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"

#define CELL_PX       pc.p0.x
#define SAMPLES       int(pc.p0.y)
#define LEVELS        pc.p0.z
#define SATURATION    pc.p0.w
#define PIECE_JITTER  pc.p1.x
#define DETAIL        pc.p1.y
#define BEVEL         pc.p1.z
#define BEVEL_PX      pc.p1.w
#define GAP           pc.p2.x
#define CELL_LINES    pc.p2.y
#define MODE          int(pc.p2.z)

const int MODE_TETROMINO = 0;
const int MODE_PASS_THROUGH = 1;
const int MODE_PIECES = 2;
const int MODE_CELLS = 3;

// Sizes are given for a 1080-pixel-high frame and scale with the frame, so an editor
// viewport shows the same pieces as the capture, only smaller.
float frame_scale() {
	return pc.raster_size.y / 1080.0;
}

// The tables in workgroup memory. Indexed by a value computed per pixel, the const arrays
// themselves end up in per-thread local memory, which made the lookups cost more than the
// rest of the pass together; read from shared memory they are cheap.
shared uint tiling_s[TILING_SIZE * TILING_SIZE / 4];
shared ivec2 cells_s[76];

void load_tables() {
	uint t = gl_LocalInvocationIndex;
	uint threads = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
	for (uint i = t; i < uint(TILING_SIZE * TILING_SIZE / 4); i += threads) {
		tiling_s[i] = TILING[i];
	}
	for (uint i = t; i < 76u; i += threads) {
		cells_s[i] = TETROMINO_CELLS[i];
	}
	barrier();
}

// The shape of the piece covering a cell, and the screen cell of the piece's anchor (its
// first cell in scan order). Cells are in screen space, unwrapped; only the lookup wraps.
void piece_at(ivec2 cell, out int shape, out ivec2 anchor) {
	ivec2 p = ivec2(uint(cell.x) % uint(TILING_SIZE), uint(cell.y) % uint(TILING_SIZE));
	// The modulo of a negative int: the uint cast wraps it, and TILING_SIZE divides 2^32.
	int i = p.y * TILING_SIZE + p.x;
	uint b = (tiling_s[i >> 2] >> (8 * (i & 3))) & 0xffu;
	shape = int(b & 31u);
	int k = int(b >> 5);
	anchor = cell - cells_s[shape * 4 + k];
}

ivec2 anchor_at(ivec2 cell) {
	int shape;
	ivec2 anchor;
	piece_at(cell, shape, anchor);
	return anchor;
}

float hash(ivec2 v) {
	uint h = uint(v.x) * 0x8da6b343u ^ uint(v.y) * 0xd8163841u;
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return float(h & 0xffffu) / 65535.0;
}

vec3 frame_at(ivec2 pixel) {
	pixel = clamp(pixel, ivec2(0), ivec2(pc.raster_size) - 1);
	return texelFetch(color_copy, pixel, 0).rgb;
}

// The mean of the frame over one cell, from samples x samples points spread evenly in it.
vec3 cell_mean(ivec2 cell, int cs, int samples) {
	vec3 sum = vec3(0.0);
	for (int j = 0; j < samples; j++) {
		for (int i = 0; i < samples; i++) {
			ivec2 o = ivec2((vec2(i, j) + 0.5) * float(cs) / float(samples));
			sum += frame_at(cell * cs + o);
		}
	}
	return sum / float(samples * samples);
}

// Posterised per channel in gamma space, after squashing HDR into [0, 1) with c / (1 + c),
// as cel.glsl does with brightness: the levels are spaced as the eye sees them.
vec3 posterise(vec3 c) {
	if (LEVELS < 2.0) {
		return c;
	}
	vec3 p = pow(c / (1.0 + c), vec3(1.0 / 2.2));
	p = (floor(p * LEVELS) + 0.5) / LEVELS;
	vec3 q = pow(clamp(p, 0.0, 0.95), vec3(2.2));
	return q / (1.0 - q);
}

void main() {
	// Before any thread returns: every thread of the group must reach the barrier.
	load_tables();
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(pc.raster_size)))) {
		return;
	}
	vec4 c = imageLoad(color, pixel);
	if (MODE == MODE_PASS_THROUGH) {
		// Proves the plumbing leaves the frame as it was.
		imageStore(color, pixel, c);
		return;
	}

	int cs = max(int(CELL_PX * frame_scale() + 0.5), 2);
	int samples = clamp(SAMPLES, 1, 4);
	ivec2 cell = pixel / cs;
	ivec2 f = pixel - cell * cs;

	if (MODE == MODE_CELLS) {
		// Plain square pixelation over the same cells, for comparison.
		imageStore(color, pixel, vec4(cell_mean(cell, cs, samples), c.a));
		return;
	}

	int shape;
	ivec2 anchor;
	piece_at(cell, shape, anchor);

	vec3 piece;
	if (MODE == MODE_PIECES) {
		// A random colour per piece, to check the tiling: no gaps, no overlaps, no seam.
		piece = vec3(hash(anchor), hash(anchor + ivec2(17, 0)), hash(anchor + ivec2(0, 29)));
		piece = piece * piece;
	} else {
		piece = vec3(0.0);
		for (int j = 0; j < 4; j++) {
			piece += cell_mean(anchor + cells_s[shape * 4 + j], cs, samples);
		}
		piece *= 0.25;
		piece = posterise(piece);
		float l = postfx_luma(piece);
		piece = max(mix(vec3(l), piece, SATURATION), vec3(0.0));
		// A little brightness of its own per piece, so neighbours of one flat colour still
		// read as separate pieces.
		piece *= 1.0 + PIECE_JITTER * (hash(anchor) * 2.0 - 1.0);
		// Some of the frame's own detail kept inside the piece, as relative brightness.
		float lp = postfx_luma(c.rgb);
		float lm = postfx_luma(piece);
		if (lm > 1.0e-4) {
			piece *= mix(1.0, clamp(lp / lm, 0.25, 4.0), DETAIL);
		}
	}

	// Which sides of this cell face another piece. The bevel follows the piece's outline:
	// lit on its top and left edges, shaded on its bottom and right, as if lit from the
	// top left; diagonal neighbours give the inner corners of L, J, S, Z and T pieces.
	bool l_out = anchor_at(cell + ivec2(-1, 0)) != anchor;
	bool r_out = anchor_at(cell + ivec2(1, 0)) != anchor;
	bool t_out = anchor_at(cell + ivec2(0, -1)) != anchor;
	bool b_out = anchor_at(cell + ivec2(0, 1)) != anchor;
	bool tl_out = anchor_at(cell + ivec2(-1, -1)) != anchor;
	bool tr_out = anchor_at(cell + ivec2(1, -1)) != anchor;
	bool bl_out = anchor_at(cell + ivec2(-1, 1)) != anchor;
	bool br_out = anchor_at(cell + ivec2(1, 1)) != anchor;

	float s = frame_scale();
	float bw = max(BEVEL_PX * s, 0.0);
	float dl = float(f.x) + 0.5;
	float dr = float(cs - f.x) - 0.5;
	float dt = float(f.y) + 0.5;
	float db = float(cs - f.y) - 0.5;

	// The distance to the nearest lit and the nearest shaded stretch of the outline. An
	// inner corner, where the cell's two neighbours on that side are of its own piece but
	// the diagonal one is not, is lit or shaded as the edge whose line is nearer: those
	// two meet there, a lit one and a shaded one at the top right and bottom left.
	const float FAR = 1.0e9;
	float lit_d = min(l_out ? dl : FAR, t_out ? dt : FAR);
	float shade_d = min(r_out ? dr : FAR, b_out ? db : FAR);
	if (tl_out) {
		lit_d = min(lit_d, max(dl, dt));
	}
	if (br_out) {
		shade_d = min(shade_d, max(dr, db));
	}
	if (tr_out && !t_out && !r_out) {
		if (dt < dr) {
			lit_d = min(lit_d, max(dr, dt));
		} else {
			shade_d = min(shade_d, max(dr, dt));
		}
	}
	if (bl_out && !b_out && !l_out) {
		if (dl < db) {
			lit_d = min(lit_d, max(dl, db));
		} else {
			shade_d = min(shade_d, max(dl, db));
		}
	}
	float edge_d = min(lit_d, shade_d);

	vec3 result = piece;
	if (edge_d < bw) {
		result *= lit_d <= shade_d ? 1.0 + BEVEL : 1.0 - BEVEL;
	}
	// A dark line one pixel wide (at 1080) round each piece, on its outer pixels.
	float gw = max(s, 1.0);
	if (edge_d < gw) {
		result *= 1.0 - GAP;
	} else if ((dl < gw && !l_out) || (dt < gw && !t_out)) {
		// The seam between two cells of one piece, on the left and top of the cell only,
		// so it is one pixel wide.
		result *= 1.0 - CELL_LINES;
	}
	imageStore(color, pixel, vec4(max(result, vec3(0.0)), c.a));
}
