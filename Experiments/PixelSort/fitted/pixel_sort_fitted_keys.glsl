#[compute]
#version 450

// The keys of the sort inside fitted cells, as pixel_sort_keys.glsl makes them for fixed
// grains. pc.view says which: 0 the pixel's cell and its place on the cell's spiral, and
// cells[]; 1 its cell, from cells[], and its colour.

#define HAS_BUCKETS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/fitted/pixel_sort_fitted.glslinc"
#include "res://Experiments/PixelSort/pixel_sort_colour.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer SiteBuffer { Site sites[]; };
layout(set = 0, binding = 6, std430) restrict readonly buffer BucketBuffer { uint buckets[]; };
layout(set = 0, binding = 7, std430) restrict buffer Cells { uint cells[]; };
layout(set = 0, binding = 8, std430) restrict writeonly buffer Keys { uint keys[]; };
layout(set = 0, binding = 9, std430) restrict writeonly buffer Values { uint values[]; };

#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	uint at = uint(pixel.y * size.x + pixel.x);
	values[at] = at;
	if (pc.view > 0.5) {
		keys[at] = (CELL_ID(cells[at]) << uint(KEY_BITS)) | colour_key_bits(pixel);
		return;
	}
	float h = pc.raster_size.y;
	vec2 p = (vec2(pixel) + 0.5) / h;
	int i, j;
	float gi, gj;
	nearest_two_grid(p, Grid(BUCKETS, BUCKET_SIDE, SITE_SLOTS), i, j, gi, gj);
	i = max(i, 0);
	// 0 at the site and 1 on the outline, where the two nearest sites are as far.
	float gauge = j >= 0 ? sqrt(clamp(gi / max(gj, 1.0e-12), 0.0, 1.0)) : 0.0;
	float edge_px = j >= 0 ? bisector_distance(gi, gj, i, j) * h : 255.0;
	cells[at] = uint(i) | (uint(clamp(edge_px, 0.0, 255.0) * 16.0) << 13u);
	// Along a spiral: whole turns first, then the angle.
	vec2 rel = p - sites[i].pos;
	float a = dot(rel, rel) > 0.0 ? fract(atan(rel.y, rel.x) / 6.28318530718 + 1.0) : 0.0;
	float turn = clamp(floor(gauge * TURNS - a) + 1.0, 0.0, TURNS + 1.0);
	int bits = 32 - CELL_BITS;
	uint steps = ((1u << uint(bits)) - 1u) / uint(TURNS + 2.0);
	keys[at] = (uint(i) << uint(bits)) | (uint(turn) * steps + min(uint(a * float(steps)), steps - 1u));
}
