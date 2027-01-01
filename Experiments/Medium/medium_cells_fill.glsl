#[compute]
#version 450

// Paints the layer with the cells round the points of medium_cells.glsl, each in its point's colour, and the
// gaps between them, which are equally wide everywhere.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"
#include "res://Experiments/Medium/medium_cells.glslinc"

layout(set = 0, binding = 8, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};

#define HAS_BUCKETS
#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"

#define COUNT int(pc.a.x)
#define BUCKETS Grid(ivec2(pc.a.yz), pc.a.w, COUNT)
#define GAP pc.b.x
// 0 black, 1 the scene, 2 the cell's colour, darker.
#define GAP_LOOK int(pc.b.y)
#define GRADIENT (pc.b.z > 0.5)

void consider_border(vec2 p, ivec2 b, Grid grid, int i, float gi, inout float least) {
	if (any(lessThan(b, ivec2(0))) || any(greaterThanEqual(b, grid.size))) {
		return;
	}
	int nb = grid.size.x * grid.size.y;
	int bucket = b.y * grid.size.x + b.x;
	for (uint e = buckets[nb + bucket]; e < buckets[nb + bucket + 1]; e++) {
		int k = int(buckets[2 * nb + 1 + int(e)]);
		if (k != i && sites[k].state != SITE_DEAD) {
			least = min(least, bisector_distance(gi, power_dist(p, k), i, k));
		}
	}
}

// The distance to the nearest border of the cell, or `least` if none is as near. The second nearest point's border is
// not always the nearest one, so all points are looked at that are near enough to have one.
float border_distance(vec2 p, Grid grid, int i, float gi, float least) {
	float own = distance(p, sites[i].pos);
	ivec2 middle = clamp(ivec2(floor(p / grid.side)), ivec2(0), grid.size - 1);
	int most = max(grid.size.x, grid.size.y);
	for (int r = 0; r <= most; r++) {
		// Points in this ring are at least so far away, and their borders then no nearer than this.
		float away = max(float(r - 1), 0.0) * grid.side;
		if (away * away - gi > least * 2.0 * (away + own)) {
			break;
		}
		for (int y = -r; y <= r; y++) {
			int across = abs(y) == r ? 1 : max(2 * r, 1);
			for (int x = -r; x <= r; x += across) {
				consider_border(p, middle + ivec2(x, y), grid, i, gi, least);
			}
		}
	}
	return least;
}

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	vec2 p = vec2(cell) + 0.5;
	Grid grid = BUCKETS;
	int i;
	int j;
	float gi;
	float gj;
	nearest_two_grid(p, grid, i, j, gi, gj);
	vec3 seen = frame_at(cell);
	if (i < 0) {
		imageStore(fresh, cell, vec4(seen, 0.0));
		return;
	}
	vec3 own = vec3(points[i].ink[0], points[i].ink[1], points[i].ink[2]);
	if (GRADIENT) {
		// Beyond where the slope was taken the colour stays as it is there, or long cells would run into colours
		// that the scene does not have.
		vec2 off = p - sites[i].pos;
		off *= min(1.0, 0.5 * spacing_of(COUNT) / max(length(off), 1.0e-3));
		own += off.x * vec3(points[i].ink[3], points[i].ink[4], points[i].ink[5])
				+ off.y * vec3(points[i].ink[6], points[i].ink[7], points[i].ink[8]);
		own.x = max(own.x, 0.0);
	}
	if (GAP > 0.0) {
		float half_gap = 0.5 * GAP;
		float away = border_distance(p, grid, i, gi, half_gap + 1.0);
		vec3 between = GAP_LOOK == 0 ? vec3(0.0) : (GAP_LOOK == 1 ? seen : own * 0.55);
		// Softened over a cell of the layer; a gap narrower than one is fainter instead.
		own = mix(between, own, clamp(away - half_gap + 0.5, max(1.0 - GAP, 0.0), 1.0));
	}
	// Where movement is weak the scene is seen as it is.
	own = mix(seen, own, min(strength_at(cell) * PEAK, 1.0));
	imageStore(fresh, cell, vec4(own, 0.0));
}
