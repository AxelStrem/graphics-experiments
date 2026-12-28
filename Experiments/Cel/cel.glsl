#[compute]
#version 450

// Cel shading as a post-process: the frame's brightness quantised into bands, hue kept,
// and dark outlines where depth or normals break. See cel_effect.gd for the parameters.

#include "res://PostFX/postfx_inc.glslinc"

#define BANDS           pc.p0.x
#define BAND_SOFTNESS   pc.p0.y
#define SATURATION      pc.p0.z
#define MODE            int(pc.p0.w)
#define OUTLINE_WIDTH   pc.p1.x
#define DEPTH_THRESHOLD pc.p1.y
#define NORMAL_THRESHOLD pc.p1.z
#define FADE_START      pc.p1.w
#define FADE_END        pc.p2.x
#define OUTLINE_COLOR   pc.p2.yzw
#define NORMALS_FROM_DEPTH (pc.p3.x > 0.5)

const float SKY_DISTANCE = 1.0e6;

vec3 cel_normal_at(ivec2 pixel) {
	return NORMALS_FROM_DEPTH ? postfx_normal_from_depth(pixel) : postfx_normal_at(pixel);
}

float distance_at(ivec2 pixel) {
	float raw = postfx_depth_at(pixel);
	return postfx_is_sky(raw) ? SKY_DISTANCE : postfx_linear_depth(pixel, raw);
}

// Brightness quantised into bands. HDR luminance is first squashed into [0, 1) with
// l / (1 + l), so highlights above 1 still fall in the top band rather than being
// clipped, then taken to gamma space, so the bands are spaced as the eye sees them and
// the dark ones are not lifted to grey. Each band takes the brightness at its middle.
const float BAND_GAMMA = 2.2;

vec3 band(vec3 c) {
	float l = postfx_luma(c);
	if (l <= 1.0e-5 || BANDS < 1.0) {
		return c;
	}
	float p = pow(l / (1.0 + l), 1.0 / BAND_GAMMA);
	float f = p * BANDS;
	float i = floor(f);
	// A narrow ramp at each band edge instead of a hard step, against stair-stepping.
	float step_t = smoothstep(1.0 - BAND_SOFTNESS, 1.0, fract(f));
	float q = pow(clamp((i + step_t + 0.5) / BANDS, 0.0, 0.95), BAND_GAMMA);
	float l_q = q / (1.0 - q);
	vec3 result = c * (l_q / l);
	float lr = postfx_luma(result);
	return max(mix(vec3(lr), result, SATURATION), vec3(0.0));
}

// 0..1: how strongly this pixel lies on an outline.
float edge(ivec2 pixel, float raw_center) {
	int w = max(int(OUTLINE_WIDTH + 0.5), 1);
	ivec2 dx = ivec2(w, 0);
	ivec2 dy = ivec2(0, w);
	float zc = postfx_linear_depth(pixel, raw_center);
	float zl = distance_at(pixel - dx);
	float zr = distance_at(pixel + dx);
	float zu = distance_at(pixel - dy);
	float zd = distance_at(pixel + dy);

	// The second difference of depth, relative to the distance: zero on any flat plane,
	// however steeply it is seen, so slanted ground does not fill with lines; large at a
	// silhouette or a crease. Only a neighbour farther than the centre draws the line, so
	// the outline sits on the near object, one line wide.
	float d2 = max(zl + zr - 2.0 * zc, 0.0) + max(zu + zd - 2.0 * zc, 0.0);
	float depth_edge = smoothstep(DEPTH_THRESHOLD, DEPTH_THRESHOLD * 2.0, min(d2, zc) / zc);

	vec3 nc = cel_normal_at(pixel);
	float min_dot = 1.0;
	ivec2 offsets[4] = ivec2[](-dx, dx, -dy, dy);
	float zs[4] = float[](zl, zr, zu, zd);
	for (int k = 0; k < 4; k++) {
		if (zs[k] < SKY_DISTANCE) {
			min_dot = min(min_dot, dot(nc, cel_normal_at(pixel + offsets[k])));
		}
	}
	float normal_edge = smoothstep(NORMAL_THRESHOLD, NORMAL_THRESHOLD * 1.5, 1.0 - min_dot);

	float fade = 1.0 - smoothstep(FADE_START, FADE_END, zc);
	return max(depth_edge, normal_edge) * fade;
}

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(pc.raster_size)))) {
		return;
	}
	vec4 c = imageLoad(color, pixel);
	if (MODE == 1) {
		// Pass-through: proves the plumbing leaves the frame as it was.
		imageStore(color, pixel, c);
		return;
	}
	float raw = postfx_depth_at(pixel);
	bool sky = postfx_is_sky(raw);
	float e = sky ? 0.0 : edge(pixel, raw);
	vec3 result;
	if (MODE == 2) {
		result = vec3(1.0 - e);
	} else if (MODE == 3) {
		result = sky ? vec3(0.0) : cel_normal_at(pixel) * 0.5 + 0.5;
	} else {
		result = mix(band(c.rgb), OUTLINE_COLOR, e);
	}
	imageStore(color, pixel, vec4(result, c.a));
}
