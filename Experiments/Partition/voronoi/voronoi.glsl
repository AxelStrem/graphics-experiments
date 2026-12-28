#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// Draws the Voronoi partition: every pixel takes its cell's fill (flat or a 1D gradient,
// partition_fit.glslinc), blended with the neighbouring cell's over a pixel or two at the
// boundary so edges are anti-aliased, with an optional dark line along the boundaries.
// The cell is found by the method chosen (voronoi_search.glslinc, or the jump-flood buffer).
//
// Parameters (VoronoiEffect._get_params):
//   p0: site slots, bucket grid width, height, bucket side
//   p1: method, view, line width (px), line darkening
//   p2: fit grid width, height, anti-aliasing width (px), saturation
//   p3: fill style (partition_fill_style.glslinc)

#define HAS_BUCKETS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#define FILL_STYLE_PARAMS pc.p3
#include "res://Experiments/Partition/partition_fill_style.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 6, std430) restrict readonly buffer FillBuffer {
	Fill fills[];
};
layout(set = 0, binding = 7, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};
layout(set = 0, binding = 8, std430) restrict readonly buffer JfaBuffer {
	uint jfa[];
};
layout(set = 0, binding = 9, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 10, std430) restrict readonly buffer StatsBuffer {
	int stats[];
};

#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"

// VoronoiEffect.View
#define VIEW_NONE 0
#define VIEW_PASS_THROUGH 1
#define VIEW_CELLS 2
#define VIEW_EDGES 3
#define VIEW_RESIDUAL 4
#define VIEW_SITES 5

vec3 cell_colour(int i) {
	uint h = hash_u(uint(i) * 2654435761u + 12345u);
	return vec3(h & 255u, (h >> 8) & 255u, (h >> 16) & 255u) / 255.0;
}

// The nearest site from the jump-flood buffer, and the second from the pixels round it.
void nearest_two_jfa(ivec2 pix, vec2 p, out int i, out int j, out float gi, out float gj) {
	ivec2 size = ivec2(pc.raster_size);
	i = int(jfa[pix.y * size.x + pix.x]) - 1;
	j = -1;
	gi = 1.0e30;
	gj = 1.0e30;
	if (i < 0) {
		return;
	}
	gi = power_dist(p, i);
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			ivec2 q = clamp(pix + ivec2(dx, dy), ivec2(0), size - 1);
			int k = int(jfa[q.y * size.x + q.x]) - 1;
			if (k < 0 || k == i || k == j || sites[k].state == SITE_DEAD) {
				continue;
			}
			float g = power_dist(p, k);
			if (g < gj) {
				gj = g;
				j = k;
			}
		}
	}
	// The neighbour may be nearer than the pixel's own entry, where jump flooding erred.
	if (j >= 0 && gj < gi) {
		int ti = i; i = j; j = ti;
		float tg = gi; gi = gj; gj = tg;
	}
}

void main() {
	ivec2 pix = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pix, size))) {
		return;
	}
	int view = int(pc.p1.y);
	// Keeps the bindings this shader reads only in some views in the compiled shader, so the
	// uniform set PostFXEffect builds matches it.
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0) + texelFetch(depth_tex, ivec2(0), 0)
				+ texelFetch(normal_tex, ivec2(0), 0) + scene.projection_matrix[0] + vec4(samples[0].x + float(stats[0] + int(jfa[0]))));
	}
	if (view == VIEW_PASS_THROUGH) {
		return;
	}
	float h = pc.raster_size.y;
	vec2 p = (vec2(pix) + 0.5) / h;
	int method = int(pc.p1.x);
	int i, j;
	float gi, gj;
	if (method == METHOD_JFA) {
		nearest_two_jfa(pix, p, i, j, gi, gj);
	} else if (method == METHOD_BRUTE) {
		nearest_two_brute(p, int(pc.p0.x), i, j, gi, gj);
	} else {
		nearest_two_grid(p, Grid(ivec2(pc.p0.yz), pc.p0.w, int(pc.p0.x)), i, j, gi, gj);
	}
	if (i < 0 || fills[i].a.w < 0.0) {
		return;
	}
	vec3 qi = fill_styled(fills[i], p);
	if (view == VIEW_CELLS) {
		qi = to_q(cell_colour(i));
	}
	vec3 q = qi;
	float t_px = 1.0e6;
	if (j >= 0 && fills[j].a.w >= 0.0) {
		t_px = bisector_distance(gi, gj, i, j) * h;
		float aa = max(pc.p2.z, 1.0e-3);
		// Beyond half the blend width the neighbour has no weight, and a styled fill costs
		// enough (PALETTE most) not to evaluate it for nothing.
		if (t_px < 0.5 * aa) {
			vec3 qj = view == VIEW_CELLS ? to_q(cell_colour(j)) : fill_styled(fills[j], p);
			q = mix(qj, qi, clamp(0.5 + t_px / aa, 0.5, 1.0));
		}
	}
	vec3 c = from_q(q);
	float sat = pc.p2.w;
	if (sat != 1.0) {
		float l = postfx_luma(c);
		c = max(mix(vec3(l), c, sat), vec3(0.0));
	}
	float line_px = pc.p1.z;
	if (line_px > 0.0) {
		float on_line = 1.0 - smoothstep(0.5 * line_px - 0.5, 0.5 * line_px + 0.5, t_px);
		c *= 1.0 - pc.p1.w * on_line;
	}
	if (view == VIEW_EDGES || view == VIEW_RESIDUAL) {
		float v;
		if (view == VIEW_EDGES) {
			ivec2 fit = ivec2(pc.p2.xy);
			ivec2 s = clamp(ivec2(p * pc.p2.y), ivec2(0), fit - 1);
			v = samples[s.y * fit.x + s.x].w;
		} else {
			int n = max(stats[i * STATS_STRIDE + ST_N], 1);
			// Mean error per sample, as a fraction of a q error of 0.1 per channel.
			v = clamp(float(stats[i * STATS_STRIDE + ST_RESIDUAL]) / G_S / float(n) / 0.03, 0.0, 1.0);
		}
		c = mix(c * 0.5, vec3(4.0, 0.1, 0.05), v);
	}
	if (view == VIEW_SITES && length(p - sites[i].pos) * h < 3.0) {
		c = sites[i].state == SITE_DYING ? vec3(4.0, 0.2, 0.1) : vec3(4.0);
	}
	imageStore(color, pix, vec4(c, 1.0));
}
