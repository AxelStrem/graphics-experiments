#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// Draws the line partition: every pixel finds its region's signature by testing which side
// of every live line it is on (lines_inc.glslinc), looks the region up in this frame's
// table, and takes its fill (flat or a 1D gradient, partition_fit.glslinc). Then:
//   - within aa_px of the nearest line, it is blended with the region across that line,
//     so the boundaries are anti-aliased;
//   - while a line is born or dies, it is blended with its merged region (the region
//     without that line): with CROSSFADE by the line's alpha, the same everywhere; with GROW
//     by how far the pixel is beyond the ends of the segment the line has grown to, so
//     that the line reads as a crack running across the frame;
//   - an optional ink line is drawn along every line, its width scaled by its alpha (with
//     GROW, along the segment the line has grown to).
// A region too small to hold a fit sample is not in the table: the pixel takes the region
// across the nearest line, or the one after it, and failing both stays as it was.
//
// The cost per pixel is the loop over the lines: a dot product, a test, an XOR and the
// nearest-two bookkeeping each.
//
// Parameters (LinesEffect._get_params):
//   p0: table mask, view, ink width (px), ink darkening
//   p1: fit grid width, height, anti-aliasing width (px), saturation
//   p2: aspect ratio, softness of a growing segment's ends (height units)
//   p3: fill style (partition_fill_style.glslinc)

layout(set = 0, binding = 7, std430) restrict readonly buffer KeyBuffer {
	uint keys[];
};

#define TABLE_KEYS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#define FILL_STYLE_PARAMS pc.p3
#include "res://Experiments/Partition/partition_fill_style.glslinc"
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer PackedBuffer {
	PLine packed[];
};
layout(set = 0, binding = 6, std430) restrict readonly buffer ControlBuffer {
	uint control[];
};
layout(set = 0, binding = 8, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 9, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 10, std430) restrict readonly buffer ErrorBuffer {
	vec4 errors[];
};
layout(set = 0, binding = 11, std430) restrict readonly buffer HoughBuffer {
	int hough[];
};

#include "res://Experiments/Partition/lines/lines_shared.glslinc"

// LinesEffect.View
#define VIEW_NONE 0
#define VIEW_PASS_THROUGH 1
#define VIEW_REGIONS 2
#define VIEW_LINES 3
#define VIEW_HOUGH 4
#define VIEW_EDGES 5
#define VIEW_RESIDUAL 6

vec3 region_colour(uvec2 sig) {
	uint h = key_hash(sig);
	return to_q(vec3(h & 255u, (h >> 8) & 255u, (h >> 16) & 255u) / 255.0);
}

// The region's colour in the fitting space, or its debug colour.
vec3 region_q(uint slot, uvec2 sig, vec2 p, bool regions) {
	return regions ? region_colour(sig | uvec2(1u)) : fill_styled(fills[slot], p);
}

uint find_solved(uvec2 sig, uint mask) {
	uint s = table_find(sig, mask);
	return s != NONE && fills[s].a.w >= 0.0 ? s : NONE;
}

void main() {
	ivec2 pix = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	uint count = control[CTL_COUNT];
	load_lines(count, gl_LocalInvocationIndex, 64u);
	if (any(greaterThanEqual(pix, size))) {
		return;
	}
	int view = int(pc.p0.y);
	// Keeps the bindings this shader reads only in some views in the compiled shader, so the
	// uniform set PostFXEffect builds matches it.
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0) + texelFetch(depth_tex, ivec2(0), 0)
				+ texelFetch(normal_tex, ivec2(0), 0) + scene.projection_matrix[0]
				+ vec4(samples[0].x + errors[0].x + float(hough[0])));
	}
	if (view == VIEW_PASS_THROUGH) {
		return;
	}
	float h = pc.raster_size.y;
	vec2 p = (vec2(pix) + 0.5) / h;
	uint f = control[CTL_TRANSITION];
	float ink_px = pc.p0.z;

	uvec2 sig = SIG_BASE;
	uint n1 = NONE, n2 = NONE;
	float d1 = 1.0e6, d2 = 1.0e6;
	// The loop is what grows with the line count, so it does no more than a line needs:
	// the side, and the nearest two lines.
	for (uint i = 0u; i < count; i++) {
		vec4 g = s_g[i];
		float d = dot(p, g.xy) - g.z;
		if (d > 0.0) {
			sig ^= s_k[i].xy;
		}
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
	}
	// The line being born or dying: its side, and how far past the ends of the segment it
	// has grown to (0 within it, and for whole lines).
	bool on_f = false;
	float beyond_f = 0.0;
	if (f != NONE && f < count) {
		vec2 du = line_du(s_g[f], p);
		on_f = du.x > 0.0;
		beyond_f = max(max(s_e[f].x - du.y, du.y - s_e[f].y), 0.0);
	}
	// Ink from the nearest two lines: only the line being born or dying is a segment, or
	// has an alpha below 1, so when it is nearest but not there the next line still inks.
	float ink = 0.0;
	if (ink_px > 0.0) {
		for (int c = 0; c < 2; c++) {
			uint i = c == 0 ? n1 : n2;
			if (i == NONE) {
				continue;
			}
			float d = c == 0 ? d1 : d2;
			float dist = (i == f ? length(vec2(beyond_f, d)) : d) * h;
			ink = max(ink, s_e[i].z * (1.0 - smoothstep(0.5 * ink_px - 0.5, 0.5 * ink_px + 0.5, dist)));
		}
	}

	uint mask = uint(pc.p0.x);
	uint slot = find_solved(sig, mask);
	uvec2 key = sig;
	if (slot == NONE && n1 != NONE) {
		key = sig ^ s_k[n1].xy;
		slot = find_solved(key, mask);
	}
	if (slot == NONE && n2 != NONE) {
		key = sig ^ s_k[n2].xy;
		slot = find_solved(key, mask);
	}
	if (slot == NONE) {
		return;
	}
	bool regions = view == VIEW_REGIONS;
	vec3 q = region_q(slot, key, p, regions);
	float aa = max(pc.p1.z, 1.0e-3);
	float d1_px = d1 * h;
	if (n1 != NONE && d1_px < aa && key == sig) {
		uvec2 across = sig ^ s_k[n1].xy;
		uint other = find_solved(across, mask);
		if (other != NONE) {
			q = mix(region_q(other, across, p, regions), q, clamp(0.5 + d1_px / aa, 0.5, 1.0));
		}
	}
	if (f != NONE && f < count) {
		uvec2 base = on_f ? sig ^ s_k[f].xy : sig;
		uvec2 msig = base ^ s_k[f].zw;
		uint merged = find_solved(msig, mask);
		if (merged != NONE) {
			float alpha = s_e[f].z * (1.0 - smoothstep(0.0, pc.p2.y, beyond_f));
			q = mix(region_q(merged, msig, p, regions), q, alpha);
		}
	}

	vec3 c = from_q(q);
	float sat = pc.p1.w;
	if (sat != 1.0) {
		float l = postfx_luma(c);
		c = max(mix(vec3(l), c, sat), vec3(0.0));
	}
	c *= 1.0 - pc.p0.w * ink;

	ivec2 fit = ivec2(pc.p1.xy);
	ivec2 s = clamp(ivec2(p * pc.p1.y), ivec2(0), fit - 1);
	if (view == VIEW_EDGES || view == VIEW_RESIDUAL) {
		float v = view == VIEW_EDGES ? samples[s.y * fit.x + s.x].w
				: clamp(errors[s.y * fit.x + s.x].x / 0.03, 0.0, 1.0);
		c = mix(c * 0.5, vec3(4.0, 0.1, 0.05), v);
	} else if (view == VIEW_LINES) {
		c *= 0.5;
		for (uint i = 0u; i < count; i++) {
			vec2 du = line_du(s_g[i], p);
			vec4 e = s_e[i];
			float off = max(max(e.x - du.y, du.y - e.y), 0.0);
			if (length(vec2(off, du.x)) * h < 1.5) {
				uint state = uint(packed[i].h.y);
				c = state == LINE_BORN ? vec3(0.2, 4.0, 0.3) : state == LINE_DYING ? vec3(4.0, 0.2, 0.1) : vec3(4.0);
			}
		}
	} else if (view == VIEW_HOUGH) {
		// The accumulator over the frame: theta across, rho down, and the live lines on it.
		float aspect = pc.p2.x;
		int tb = clamp(int(p.x / aspect * float(HOUGH_T)), 0, HOUGH_T - 1);
		int rb = clamp(int(p.y * float(HOUGH_R)), 0, HOUGH_R - 1);
		float v = float(hough[2 * (tb * HOUGH_R + rb)]) / H_S;
		c = vec3(log2(1.0 + 200.0 * v) / 8.0) * vec3(1.0, 0.8, 0.5);
		float r_max = 0.5 * sqrt(aspect * aspect + 1.0);
		vec2 centre = vec2(0.5 * aspect, 0.5);
		for (uint i = 0u; i < count; i++) {
			float theta = atan(s_g[i].y, s_g[i].x);
			float rho = s_g[i].z - dot(centre, s_g[i].xy);
			vec2 at = vec2(theta / PI * aspect, (rho + r_max) / (2.0 * r_max));
			if (length(at - p) * h < 4.0) {
				c = vec3(0.2, 2.0, 4.0);
			}
		}
	}
	imageStore(color, pix, vec4(c, 1.0));
}
