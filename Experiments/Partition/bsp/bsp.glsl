#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// Draws the BSP partition: every pixel descends the tree to its leaf, a test per split on
// its path, and takes the leaf's fill (flat or a 1D gradient, partition_fit.glslinc). On
// the way it keeps the two nearest lines of its path; those are the boundaries of its
// leaf, since a convex region's edges all lie on the lines of its path. Then:
//   - within aa_px of the nearest line, it is blended with the leaf across that line (the
//     other branch of that split, descended from there), so boundaries are anti-aliased;
//   - when the last split on its path is being born or dying, it is blended with that
//     split's own fill (the twig's, the region without the split): with CROSSFADE by the
//     split's alpha, with GROW by how far the pixel is beyond the ends of the segment the
//     split's line has grown to, so that the line reads as a crack running across its
//     region;
//   - an optional ink line is drawn along the nearest lines, scaled by alpha (with GROW,
//     along the segment grown so far). A line only ever inks inside its own region.
// A leaf with no fill yet takes its parent's, if that is a twig, and failing that the
// pixel stays as it was.
//
// The cost per pixel is the descent: a dot product, a test and the nearest-two
// bookkeeping per level, so it grows with the depth of the tree, not with the leaf count.
//
// Parameters (BspEffect._get_params):
//   p0: view, ink width (px), ink darkening, anti-aliasing width (px)
//   p1: fit grid width, height, saturation, softness of a growing segment's ends (height units)
//   p3: fill style (partition_fill_style.glslinc)

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#define FILL_STYLE_PARAMS pc.p3
#include "res://Experiments/Partition/partition_fill_style.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer TreeBuffer {
	TNode tree[];
};
layout(set = 0, binding = 6, std430) restrict readonly buffer InfoBuffer {
	NInfo info[];
};
layout(set = 0, binding = 7, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 8, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 9, std430) restrict readonly buffer ErrorBuffer {
	vec4 errors[];
};

#include "res://Experiments/Partition/bsp/bsp_tree.glslinc"

// BspEffect.View
#define VIEW_NONE 0
#define VIEW_PASS_THROUGH 1
#define VIEW_REGIONS 2
#define VIEW_LINES 3
#define VIEW_EDGES 4
#define VIEW_RESIDUAL 5

uint hash_u(uint x) {
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}

bool solved(uint slot) {
	return slot != NONE && fills[slot].a.w >= 0.0;
}

// The slot whose fill a leaf is drawn with: its own, or its parent's while it has none.
uint fill_slot(uint leaf) {
	if (solved(leaf)) {
		return leaf;
	}
	uint parent = tree[leaf].k.z;
	return solved(parent) ? parent : NONE;
}

// The leaf's colour in the fitting space, or its debug colour.
vec3 leaf_q(uint leaf, uint slot, vec2 p, bool regions) {
	if (regions) {
		uint h = hash_u(leaf * 0x9e3779b1u + 0x632be5abu);
		return to_q(vec3(h & 255u, (h >> 8) & 255u, (h >> 16) & 255u) / 255.0);
	}
	return fill_styled(fills[slot], p);
}

void main() {
	ivec2 pix = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pix, size))) {
		return;
	}
	int view = int(pc.p0.x);
	// Keeps the bindings this shader reads only in some views in the compiled shader, so the
	// uniform set PostFXEffect builds matches it.
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0) + texelFetch(depth_tex, ivec2(0), 0)
				+ texelFetch(normal_tex, ivec2(0), 0) + scene.projection_matrix[0]
				+ vec4(samples[0].x + errors[0].x));
	}
	if (view == VIEW_PASS_THROUGH) {
		return;
	}
	float h = pc.raster_size.y;
	vec2 p = (vec2(pix) + 0.5) / h;
	float ink_px = pc.p0.y;

	// The descent, keeping the nearest two lines of the path and the last split.
	uint i = 0u;
	uint n1 = NONE, n2 = NONE;
	float d1 = 1.0e6, d2 = 1.0e6;
	uint last = NONE;
	vec2 last_du = vec2(0.0);
	for (int k = 0; k <= MAXDEPTH; k++) {
		uvec4 c = tree[i].k;
		if (c.x == NONE) {
			break;
		}
		vec4 g = tree[i].g;
		float d = dot(p, g.xy) - g.z;
		float a = abs(d);
		if (a < d2) {
			if (a < d1) {
				d2 = d1;
				n2 = n1;
				d1 = a;
				n1 = i;
			} else {
				d2 = a;
				n2 = i;
			}
		}
		last = i;
		last_du.x = d;
		i = d > 0.0 ? c.y : c.x;
	}
	uint leaf = i;
	// The split in transition, if it is the last on the path: how far the pixel is past
	// the ends of its segment (0 within it, and for a whole line).
	uint f = NONE;
	float beyond_f = 0.0;
	if (last != NONE && tnode_transition(tree[last].k)) {
		f = last;
		last_du = line_du(tree[f].g, p);
		vec4 e = info[f].e;
		beyond_f = max(max(e.x - last_du.y, last_du.y - e.y), 0.0);
	}
	float ink = 0.0;
	if (ink_px > 0.0) {
		for (int c = 0; c < 2; c++) {
			uint n = c == 0 ? n1 : n2;
			if (n == NONE) {
				continue;
			}
			float d = c == 0 ? d1 : d2;
			float dist = (n == f ? length(vec2(beyond_f, d)) : d) * h;
			ink = max(ink, info[n].e.z * (1.0 - smoothstep(0.5 * ink_px - 0.5, 0.5 * ink_px + 0.5, dist)));
		}
	}

	uint slot = fill_slot(leaf);
	if (slot == NONE) {
		return;
	}
	bool regions = view == VIEW_REGIONS;
	vec3 q = leaf_q(leaf, slot, p, regions);
	float aa = max(pc.p0.w, 1.0e-3);
	float d1_px = d1 * h;
	if (n1 != NONE && d1_px < aa) {
		uvec4 c = tree[n1].k;
		bool pos = dot(p, tree[n1].g.xy) > tree[n1].g.z;
		uint across = bsp_descend(pos ? c.x : c.y, p);
		uint other = fill_slot(across);
		if (other != NONE) {
			q = mix(leaf_q(across, other, p, regions), q, clamp(0.5 + d1_px / aa, 0.5, 1.0));
		}
	}
	if (f != NONE && solved(f)) {
		float alpha = info[f].e.z * (1.0 - smoothstep(0.0, pc.p1.w, beyond_f));
		q = mix(leaf_q(f, f, p, regions), q, alpha);
	}

	vec3 col = from_q(q);
	float sat = pc.p1.z;
	if (sat != 1.0) {
		float l = postfx_luma(col);
		col = max(mix(vec3(l), col, sat), vec3(0.0));
	}
	col *= 1.0 - pc.p0.z * ink;

	ivec2 fit = ivec2(pc.p1.xy);
	ivec2 s = clamp(ivec2(p * pc.p1.y), ivec2(0), fit - 1);
	if (view == VIEW_EDGES || view == VIEW_RESIDUAL) {
		float v = view == VIEW_EDGES ? samples[s.y * fit.x + s.x].w
				: clamp(errors[s.y * fit.x + s.x].x / 0.03, 0.0, 1.0);
		col = mix(col * 0.5, vec3(4.0, 0.1, 0.05), v);
	} else if (view == VIEW_LINES) {
		col *= 0.5;
		for (int c = 0; c < 2; c++) {
			uint n = c == 0 ? n1 : n2;
			if (n == NONE) {
				continue;
			}
			float d = c == 0 ? d1 : d2;
			if ((n == f ? length(vec2(beyond_f, d)) : d) * h < 1.5) {
				uint state = tnode_state(tree[n].k);
				col = state == NODE_BORN ? vec3(0.2, 4.0, 0.3) : state == NODE_DYING ? vec3(4.0, 0.2, 0.1) : vec3(4.0);
			}
		}
	}
	imageStore(color, pix, vec4(col, 1.0));
}
