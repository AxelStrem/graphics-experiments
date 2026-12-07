#[compute]
#version 450

// The first pass of the screen-partition effects, shared by them all: for every fit sample
// (a coarse grid over the frame, of fit_h rows whatever the resolution), its colour in the
// fitting space (q, see partition_fit.glslinc) and its edge strength. The regions are
// fitted to these samples, not to the pixels, so the fit costs the same at any resolution.
//
// The edge strength is what makes region boundaries settle on object outlines even where
// the colours either side are alike. A sample is on an edge when the depth breaks between
// it and a neighbouring sample (the plane-extrapolation test of the dynamic tetromino's
// edges.glsl, made on disparity), optionally when the normals turn, or when the colour
// changes. It is smoothed over time, so depth noise does not make boundaries twitch.
//
// One thread per sample. Parameters:
//   p0: fit grid width, height, pixels per sample, -
//   p1: depth_edge, normal_edge, color_edge (0 off), edge_smoothing

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Partition/partition_fit.glslinc"

layout(set = 0, binding = 5, std430) restrict buffer SampleBuffer {
	vec4 samples[];
};

#define FIT_GRID   ivec2(pc.p0.xy)
#define BLOCK      pc.p0.z
#define DEPTH_EDGE pc.p1.x
#define NORMAL_EDGE pc.p1.y
#define COLOR_EDGE pc.p1.z
#define SMOOTHING  pc.p1.w

float disparity(ivec2 p) {
	p = clamp(p, ivec2(0), ivec2(pc.raster_size) - 1);
	float d = postfx_depth_at(p);
	return postfx_is_sky(d) ? 0.0 : 1.0 / postfx_linear_depth(p, d);
}

vec3 q_at(ivec2 p) {
	p = clamp(p, ivec2(0), ivec2(pc.raster_size) - 1);
	return to_q(imageLoad(color, p).rgb);
}

// How strongly the surface breaks between the pixels a and a + step (see edges.glsl).
float boundary(ivec2 a, ivec2 step) {
	ivec2 b = a + step;
	float ia = disparity(a);
	float ib = disparity(b);
	float e1 = abs(ib - (2.0 * ia - disparity(a - step)));
	float e2 = abs(ia - (2.0 * ib - disparity(b + step)));
	float jump = min(e1, e2) / max(max(ia, ib), 1.0e-6);
	float edge = jump > DEPTH_EDGE ? 1.0 : 0.0;
	if (NORMAL_EDGE > 0.0 && ia > 0.0 && ib > 0.0) {
		if (1.0 - dot(postfx_normal_at(a), postfx_normal_at(b)) > NORMAL_EDGE) {
			edge = 1.0;
		}
	}
	if (COLOR_EDGE > 0.0) {
		edge = max(edge, clamp(length(q_at(a) - q_at(b)) / COLOR_EDGE, 0.0, 1.0));
	}
	return edge;
}

void main() {
	// Keeps the bindings of postfx_inc.glslinc this shader does not otherwise read in the
	// compiled shader, so the uniform set PostFXEffect builds matches it (see edges.glsl).
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0));
	}
	ivec2 s = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(s, FIT_GRID))) {
		return;
	}
	// The mean colour of the sample's block, from up to 4 x 4 points spread over it.
	int k = clamp(int(ceil(BLOCK)), 1, 4);
	vec3 q = vec3(0.0);
	for (int y = 0; y < k; y++) {
		for (int x = 0; x < k; x++) {
			vec2 p = (vec2(s) + (vec2(x, y) + 0.5) / float(k)) * BLOCK;
			q += q_at(ivec2(p));
		}
	}
	q /= float(k * k);

	ivec2 centre = ivec2((vec2(s) + 0.5) * BLOCK);
	int step = max(int(BLOCK + 0.5), 1);
	float edge = max(max(boundary(centre, ivec2(step, 0)), boundary(centre, ivec2(-step, 0))),
			max(boundary(centre, ivec2(0, step)), boundary(centre, ivec2(0, -step))));
	int idx = s.y * FIT_GRID.x + s.x;
	samples[idx] = vec4(q, mix(edge, samples[idx].w, SMOOTHING));
}
