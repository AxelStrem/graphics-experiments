#[compute]
#version 450

// Works out, for each cell of the layer, what its behaviours need to know of the scene's depth:
//   xy  the way that pixels go which move by depth, 1 long at the usual speed
//   z   how strongly they move, from 0 to 1, 1 the strongest on the screen (depth_strength.glslinc)
//   w   1 / distance, which on a flat surface changes evenly across the screen; 0 for the sky, so that
//       ground does not run on into it at the horizon
//
// The way comes from a grid of log distances, which may be blurred first. pc.p1.x says which part this is:
// 0 fills the grid, 1 and 2 blur it along x and y, 3 writes the result.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Medium/depth_strength.glslinc"

layout(set = 0, binding = 5) uniform sampler2D grid_in;
layout(r32f, set = 0, binding = 6) uniform restrict writeonly image2D grid_out;
layout(rgba16f, set = 0, binding = 7) uniform restrict writeonly image2D result;

#define CELL int(pc.p0.x)
#define STAGE int(pc.p1.x)
// Pixels along a square of the grid: a cell, or more for a wide blur.
#define SQUARE int(pc.p1.y)
// The blur's standard deviation, in squares.
#define SIGMA pc.p1.z
// 0 farther, 1 nearer, 2 around.
#define WAY int(pc.p1.w)
#define SPAN pc.p2.xy
#define BY_DEPTH pc.p2.z
#define BOOST pc.p2.w
#define SLOPE_SPEED pc.p3.x
#define WAVE pc.p3.y
#define WAVE_LENGTH pc.p3.z
#define WAVE_TIME pc.p3.w

ivec2 grid_size() {
	return (ivec2(pc.raster_size) + SQUARE - 1) / SQUARE;
}

float grid_at(ivec2 p) {
	return texelFetch(grid_in, clamp(p, ivec2(0), grid_size() - 1), 0).r;
}

// The slope of the grid at a place in it, as of a smooth surface through 3 x 3 squares (a
// quadratic B-spline). Mixing four squares evenly would turn its direction at every square's edge.
vec2 slope_at(vec2 place) {
	ivec2 middle = ivec2(floor(place));
	vec2 f = place - vec2(middle) - 0.5;
	vec2 weight[3] = vec2[](0.5 * (0.5 - f) * (0.5 - f), 0.75 - f * f, 0.5 * (0.5 + f) * (0.5 + f));
	vec2 change[3] = vec2[](f - 0.5, -2.0 * f, f + 0.5);
	vec2 slope = vec2(0.0);
	for (int y = 0; y < 3; y++) {
		for (int x = 0; x < 3; x++) {
			float value = grid_at(middle + ivec2(x, y) - 1);
			slope += value * vec2(change[x].x * weight[y].y, weight[x].x * change[y].y);
		}
	}
	return slope;
}

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	if (STAGE < 3) {
		if (any(greaterThanEqual(at, grid_size()))) {
			return;
		}
		float value = 0.0;
		if (STAGE == 0) {
			// Up to 4 x 4 pixels spread over the square.
			int n = clamp(SQUARE / CELL, 1, 4);
			for (int i = 0; i < n * n; i++) {
				value += log_distance_at(at * SQUARE + (ivec2(i % n, i / n) * 2 + 1) * SQUARE / (2 * n));
			}
			value /= float(n * n);
		} else {
			ivec2 along = STAGE == 1 ? ivec2(1, 0) : ivec2(0, 1);
			int reach = int(ceil(SIGMA * 2.5));
			float sum = 0.0;
			for (int i = -reach; i <= reach; i++) {
				float w = exp(-0.5 * float(i * i) / (SIGMA * SIGMA));
				value += w * grid_at(at + along * i);
				sum += w;
			}
			value /= sum;
		}
		imageStore(grid_out, at, vec4(value));
		return;
	}
	ivec2 size = (ivec2(pc.raster_size) + CELL - 1) / CELL;
	if (any(greaterThanEqual(at, size))) {
		return;
	}
	ivec2 pixel = at * CELL + CELL / 2;
	float far = log_distance_at(pixel);

	// For a pixel of a 1080-high frame, so that the size of the frame makes no difference.
	vec2 slope = slope_at((vec2(at) + 0.5) * float(CELL) / float(SQUARE)) / float(SQUARE) * pc.raster_size.y / 1080.0;
	float steep = length(slope);
	vec2 way = steep > 0.0 ? slope / steep : vec2(0.0);
	way = WAY == 0 ? way : WAY == 1 ? -way : vec2(-way.y, way.x);
	// What has no slope to speak of rests: the sky, or a wall seen square on. Open ground halfway down
	// the frame has about 0.005, which is the usual speed when the slope counts.
	float pace = smoothstep(0.0001, 0.0006, steep) * mix(1.0, min(steep / 0.005, 4.0), SLOPE_SPEED);

	float strength = strength_for(far, SPAN, BY_DEPTH, BOOST);
	if (WAVE > 0.0) {
		float crest = 0.5 + 0.5 * cos(6.2831853 * (far / WAVE_LENGTH - WAVE_TIME));
		strength *= mix(1.0, crest * crest * crest, WAVE);
	}
	float nearness = postfx_is_sky(postfx_depth_at(pixel)) ? 0.0 : exp2(-far);
	imageStore(result, at, vec4(way * pace, strength, nearness));
}
