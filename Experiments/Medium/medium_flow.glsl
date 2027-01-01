#[compute]
#version 450

// Moves the whole layer: pc.a.x 0 slides it one way, each column at a speed of its own, 1 stirs
// it along a flow of slowly turning eddies, 2 moves it along the slope of the scene's depth
// (medium_depth.glsl). A cell takes the colour from where the flow comes
// from, the nearest one, unmixed.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

// Cells a frame.
#define SPEED pc.a.y
#define UNEVEN pc.a.z
#define BAND int(pc.a.w)
#define DOWN ivec2(pc.b.xy)
// Slides: how far the frames have come, in cells at full speed. Eddies: seconds or so.
#define TIME pc.b.z
#define EDDY pc.c.x
// How far the camera's turns have moved the scene, in cells: the eddies go along.
#define DRIFT pc.c.yz
// Whether the strength differs from place to place.
#define BY_DEPTH (pc.d.w > 0.5)

// The height of a hilly field, whose contours the flow runs along.
float hill(vec2 p, float time) {
	float sum = 0.0;
	for (int octave = 0; octave < 2; octave++) {
		vec2 cell = floor(p);
		vec2 f = p - cell;
		f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
		float corner[4];
		for (int i = 0; i < 4; i++) {
			// Each corner goes up and down at its own pace.
			vec3 r = random3(ivec2(cell) + ivec2(i & 1, i >> 1) + 4096, 77u + uint(octave));
			corner[i] = sin(6.2831853 * r.x + time * (0.4 + r.y));
		}
		sum += mix(mix(corner[0], corner[1], f.x), mix(corner[2], corner[3], f.x), f.y) / float(1 + octave);
		p = p * 2.03 + 17.0;
	}
	return sum;
}

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	ivec2 from;
	vec2 way = vec2(0.0);
	// One rounding for all cells, another each frame: neighbours keep together, and
	// a flow slower than a cell a frame moves them now and then.
	vec2 rounding = random3(ivec2(1), pc.seed).xy;
	if (pc.a.x < 0.5) {
		int column = (DOWN.x != 0 ? cell.y : cell.x) / max(BAND, 1);
		float pace = 1.0 - UNEVEN * random3(ivec2(column, 3), 5u).x;
		// Whole cells, that add up to the pace over the frames.
		int moved = int(floor(TIME * pace) - floor((TIME - SPEED) * pace));
		from = cell - DOWN * moved;
		if (BY_DEPTH) {
			// Those sums would jump wherever the depth changes, so here each frame's way is rounded
			// by itself, for each column at another time.
			way = vec2(DOWN) * SPEED * pace;
			rounding = random3(ivec2(column, 4), pc.seed).xx;
		}
	} else if (pc.a.x > 1.5) {
		way = depth_at(cell).xy * SPEED;
	} else {
		vec2 p = (vec2(cell) - DRIFT) / EDDY;
		const float d = 0.05;
		float here = hill(p, TIME);
		vec2 slope = vec2(hill(p + vec2(d, 0.0), TIME) - here, hill(p + vec2(0.0, d), TIME) - here) / d;
		way = vec2(slope.y, -slope.x) * 0.5 * SPEED;
	}
	if (pc.a.x > 0.5 || BY_DEPTH) {
		float strength = strength_at(cell);
		from = cell - ivec2(floor(way * strength + rounding));
		// Nor is anything taken from where things hold still, or from another surface.
		float there = inside(from) ? strength_at(from) : strength;
		if (there < strength) {
			from = cell - ivec2(floor(way * there + rounding));
		}
		if (inside(from) && !joined(from, cell)) {
			from = cell;
		}
	}
	// What comes in from beyond the edge is the frame there.
	imageStore(fresh, cell, inside(from) ? old_at(from) : vec4(frame_at(cell), 0.0));
}
