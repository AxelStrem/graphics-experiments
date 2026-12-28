#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// The colour of every cell as it looks on screen, for the fixed-colour repair pass: the mean
// of the frame over the cell, through the scene's tonemapper, in Oklab, smoothed over frames
// so that noise and shimmer do not make pieces flip. One thread per cell of the grid; the
// cells beyond the frame read its last row or column.
//
// Parameters in the push constant (see postfx_inc.glslinc):
//   p0: cell size in pixels, grid width, grid height, samples per axis
//   p1: smoothing

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"

layout(set = 0, binding = 5, std430) restrict buffer CellsBuffer {
	vec4 cells_buf[];
};
// The effect's colour table (see tetromino_fixed_effect.gd): only the header is read here.
layout(set = 0, binding = 6, std430) restrict readonly buffer FixedBuffer {
	// exposure, ACES white after the curve, shade, filler_mode
	vec4 fixed_header;
	vec4 fixed_match;
	vec4 fixed_buf[];
};

#define CELL_PX      int(pc.p0.x)
#define GRID         ivec2(pc.p0.yz)
#define SAMPLES      int(pc.p0.w)
#define SMOOTHING    pc.p1.x

void main() {
	// pc.reserved is the frame counter, never negative. The reference keeps the bindings of
	// postfx_inc.glslinc this shader does not otherwise use in the compiled shader, so the
	// uniform set PostFXEffect builds matches it (as in edges.glsl).
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(depth_tex, ivec2(0), 0) + texelFetch(normal_tex, ivec2(0), 0)
				+ scene.projection_matrix[0]);
	}
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(cell, GRID))) {
		return;
	}
	int cs = CELL_PX;
	int n = clamp(SAMPLES, 1, 4);
	vec3 sum = vec3(0.0);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			ivec2 p = cell * cs + ivec2((vec2(i, j) + 0.5) * float(cs) / float(n));
			p = clamp(p, ivec2(0), ivec2(pc.raster_size) - 1);
			sum += texelFetch(color_copy, p, 0).rgb;
		}
	}
	vec3 lab = oklab(aces_tonemap(sum / float(n * n), fixed_header.x, fixed_header.y));
	int idx = cell.y * GRID.x + cell.x;
	// w is 1 once the cell has been measured: the first measurement is taken whole.
	vec4 prev = cells_buf[idx];
	cells_buf[idx] = vec4(prev.w > 0.0 ? mix(lab, prev.xyz, SMOOTHING) : lab, 1.0);
}
