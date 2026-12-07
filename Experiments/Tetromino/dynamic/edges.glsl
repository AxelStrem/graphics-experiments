#[compute]
#version 450

// Measures, for every cell, how strongly the surface breaks between the cell and the one
// to its right, and the one below it, from the depth buffer (and optionally the normals).
// A silhouette is rarely on a cell border, so the test is made between the cells' centres,
// a cell apart, not between the two pixels at the border: if the surface seen at the two
// centres differs, the piece boundary belongs between them. A few rows (or columns) of
// centres are tested, and the strength is the fraction that break, smoothed over time so
// depth noise and thin geometry do not make pieces flicker.
//
// One thread per cell. Parameters in the push constant (see postfx_inc.glslinc):
//   p0: cell size in pixels, grid width, grid height, depth_edge
//   p1: normal_edge, samples per boundary, smoothing

#include "res://PostFX/postfx_inc.glslinc"

layout(set = 0, binding = 5, std430) restrict buffer EdgesBuffer {
	vec2 edges_buf[];
};

#define CELL_PX      int(pc.p0.x)
#define GRID         ivec2(pc.p0.yz)
#define DEPTH_EDGE   pc.p0.w
#define NORMAL_EDGE  pc.p1.x
#define SAMPLES      int(pc.p1.y)
#define SMOOTHING    pc.p1.z

// Disparity (1 / distance) is linear in screen space along a plane, so a plane has no
// second difference whatever its slope; the sky has disparity 0.
float disparity(ivec2 p) {
	// Cells of the grid beyond the frame read its last row or column, so they show no edges.
	p = clamp(p, ivec2(0), ivec2(pc.raster_size) - 1);
	float d = postfx_depth_at(p);
	return postfx_is_sky(d) ? 0.0 : 1.0 / postfx_linear_depth(p, d);
}

// Whether the surfaces at the pixels a and b = a + step differ, step being a cell. A plane
// extrapolated from one side across to the other has to miss on both sides: one side's
// alone is also off when a surface ends against a more distant one.
float boundary(ivec2 a, ivec2 step) {
	ivec2 b = a + step;
	float ia = disparity(a);
	float ib = disparity(b);
	float e1 = abs(ib - (2.0 * ia - disparity(a - step)));
	float e2 = abs(ia - (2.0 * ib - disparity(b + step)));
	float jump = min(e1, e2) / max(max(ia, ib), 1.0e-6);
	if (jump > DEPTH_EDGE) {
		return 1.0;
	}
	if (NORMAL_EDGE > 0.0 && ia > 0.0 && ib > 0.0) {
		if (1.0 - dot(postfx_normal_at(a), postfx_normal_at(b)) > NORMAL_EDGE) {
			return 1.0;
		}
	}
	return 0.0;
}

void main() {
	// pc.reserved is the frame counter, never negative. The reference keeps the bindings of
	// postfx_inc.glslinc this shader does not otherwise use in the compiled shader, so the
	// uniform set PostFXEffect builds matches it.
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0));
	}
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(cell, GRID))) {
		return;
	}
	int cs = CELL_PX;
	int n = max(SAMPLES, 1);
	vec2 strength = vec2(0.0);
	for (int i = 0; i < n; i++) {
		int o = int((float(i) + 0.5) * float(cs) / float(n));
		// The centre of the cell and of the one right of it, at a row o of the cell; and the
		// same down a column.
		strength.x += boundary(cell * cs + ivec2(cs / 2, o), ivec2(cs, 0));
		strength.y += boundary(cell * cs + ivec2(o, cs / 2), ivec2(0, cs));
	}
	strength /= float(n);
	int idx = cell.y * GRID.x + cell.x;
	edges_buf[idx] = mix(strength, edges_buf[idx], SMOOTHING);
}
