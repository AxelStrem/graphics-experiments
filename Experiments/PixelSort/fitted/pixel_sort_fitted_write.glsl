#[compute]
#version 450

// Writes the picture sorted inside fitted cells, as pixel_sort.glsl does for fixed grains.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/fitted/pixel_sort_fitted.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer Path { uint path[]; };
layout(set = 0, binding = 6, std430) restrict readonly buffer Values { uint values[]; };
layout(set = 0, binding = 7, std430) restrict readonly buffer Cells { uint cells[]; };

// VoronoiEffect.View; its other views show the cells too.
const int VIEW_NONE = 0;
const int VIEW_PASS_THROUGH = 1;

void main() {
	ivec2 at = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(at, size)) || VIEW == VIEW_PASS_THROUGH) {
		return;
	}
	int i = at.y * size.x + at.x;
	int offset = (((CELL_BITS + KEY_BITS) / 8) & 1) * size.x * size.y;
	int to = int(path[i]);
	int from = int(values[offset + i]);
	ivec2 pixel = ivec2(to % size.x, to / size.x);
	vec4 own = texelFetch(color_copy, pixel, 0);
	vec3 c = mix(own.rgb, texelFetch(color_copy, ivec2(from % size.x, from / size.x), 0).rgb, AMOUNT);
	if (VIEW != VIEW_NONE) {
		uint h = CELL_ID(cells[to]) * 2654435761u;
		c = vec3((h >> 8u) & 255u, (h >> 16u) & 255u, h >> 24u) / 255.0;
	}
	if (LINE_PX > 0.0) {
		c *= 1.0 - LINE_DARKENING * clamp(0.5 * LINE_PX + 0.5 - CELL_EDGE(cells[to]), 0.0, 1.0);
	}
	imageStore(color, pixel, vec4(c, own.a));
}
