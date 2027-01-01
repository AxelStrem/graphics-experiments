#[compute]
#version 450

// The first pass of a frame: lets some of the frame's pixels into the layer, each into its own
// place, and starts the layer. What is in it moves along when the camera turns or moves. Then what passes
// with time, by behaviour. The fourth channel of a cell is, for
//   FALL       0 at rest, 1 falling, 2 settled
//   HUE_WARS   its kind
//   FROST      0 not frozen, or the frames since it froze, from 1
// and 0 for the others.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"
#include "res://Experiments/Medium/medium_hues.glslinc"
#include "res://Experiments/Medium/depth_entry.glslinc"

// The depth_field of the frame before.
layout(set = 0, binding = 5) uniform sampler2D depth_before;

#define ENTRY pc.a.x
#define ENTRY_SIZE int(pc.a.y)
#define CATCH_UP pc.a.z
// What the layer starts with, and what comes into view later: 1 the frame, 2 black, 3 the frame blurred to
// nothing. Below 0 when the layer goes on.
#define START abs(int(pc.a.w))
#define STARTS (pc.a.w > 0.0)
#define BEHAVIOUR int(pc.b.x)
// Whether more is let in where movement is weak, so that what holds still looks as it is.
#define CLEARS (pc.d.z > 0.5)
// Whether the strength differs from place to place.
#define BY_DEPTH (pc.d.w > 0.5)

// What is in a cell before anything has got in.
vec4 first_of(ivec2 cell) {
	vec4 own = vec4(0.0);
	if (START == 3) {
		// The mean of 64 places all over the frame, the same for every cell.
		for (int i = 0; i < 64; i++) {
			own.rgb += frame_at((ivec2(i % 8, i / 8) * 2 + 1) * pc.size / 16) / 64.0;
		}
	}
	// Cells of no kind yet, so that the wars have sides from the start.
	own.a = BEHAVIOUR == HUE_WARS ? floor(random3(cell, pc.seed).x * pc.b.y) : 0.0;
	return own;
}

// 1 / distance of a cell in the frame before.
float near_before(ivec2 p) {
	return texelFetch(depth_before, clamp(p, ivec2(0), textureSize(depth_before, 0) - 1), 0).w;
}

// Makes sure that `from` was the same thing, `near` being 1 / the distance it must have had. At an
// edge the cell beside it may be. False when it was hidden: all there was nearer.
bool find_before(inout ivec2 from, float near) {
	float there = near_before(from);
	if (abs(there - near) <= 0.1 * max(there, near)) {
		return true;
	}
	float least = there;
	float off = abs(there - near);
	ivec2 best = from;
	for (int i = 0; i < 9; i++) {
		ivec2 p = from + ivec2(i % 3, i / 3) - 1;
		if (!inside(p)) {
			continue;
		}
		there = near_before(p);
		least = min(least, there);
		if (abs(there - near) < off) {
			off = abs(there - near);
			best = p;
		}
	}
	from = best;
	return near >= 0.9 * least;
}

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	// The renderer's ambient occlusion darkens the last column of the frame. In a turn such columns would
	// move in and stay as lines, so then the edge takes the colours beside it.
	vec3 seen = frame_at(turned() ? clamp(cell, ivec2(1), pc.size - 2) : cell);
	// Where what is here now was a frame before.
	ivec2 from = cell;
	// 1 / the distance it had then, if it has not moved by itself.
	float near = moved() || OUTLINE > 0.0 ? depth_at(cell).w : 0.0;
	if (turned()) {
		vec3 q = turn_through(camera.back, vec2(cell) + 0.5, moved() ? near : 0.0);
		from = turn_cell(q);
		near = moved() ? near / max(q.z, 0.01) : near;
	}
	bool revealed = !inside(from) || (moved() && !find_before(from, near));
	vec4 own = STARTS ? first_of(cell) : old_at(from);
	bool enters = STARTS && START == 1;
	// Grains on their way, and frozen cells, are not replaced.
	bool taken = (BEHAVIOUR == FALL || BEHAVIOUR == FROST) && own.a > 0.5;
	float strength = min(strength_at(cell) * PEAK, 1.0);
	float usual = CLEARS ? entry_for(ENTRY, strength) : ENTRY;
	float entry = usual;
	if (CLEARS && !STARTS && (OUTLINE > 0.0 || BY_DEPTH)) {
		vec4 now = depth_at(cell);
		vec4 before = texelFetch(depth_before, clamp(from, ivec2(0), textureSize(depth_before, 0) - 1), 0);
		// When something else has come to be here, the pixels of what was here do not stay behind.
		bool other = OUTLINE > 0.0 && abs(near - before.w) > OUTLINE * min(near, before.w);
		// Nor do those of something near that held still and has moved out of the way.
		bool freed = BY_DEPTH && random3(cell, pc.seed + 9u).x < (now.z - before.z) * PEAK * 3.0;
		if (other || freed) {
			entry = 1.0;
			own.a = 0.0;
			taken = false;
		}
	}
	// But where movement is weak they would stay for good, so there they dissolve.
	if (CLEARS && taken && random3(cell, pc.seed + 8u).x < pow(1.0 - strength, 4.0)) {
		taken = false;
		own.a = 0.0;
	}
	// What a turn or a movement has just brought into view is not in the layer yet.
	if (!STARTS && revealed) {
		entry = START == 1 ? 1.0 : usual;
		own = first_of(cell);
		taken = false;
	}
	if (!enters && !taken) {
		// The more a cell differs from the frame, the likelier it is let in.
		float share = entry * (1.0 + CATCH_UP * 20.0 * distance(own.rgb, seen));
		// A clump enters or stays out as one unless its cells' chances differ.
		enters = drawn(cell, entry >= 1.0 ? 1.0 : min(share, 0.99), ENTRY_SIZE, pc.seed);
	}
	if (enters) {
		own.rgb = seen;
		if (BEHAVIOUR == HUE_WARS) {
			own.a = float(kind_of(seen, int(pc.b.y), pc.b.z, pc.b.w > 0.5));
		} else {
			own.a = 0.0;
		}
	}
	if (BEHAVIOUR == FALL) {
		if (own.a < 0.5) {
			own.a = drawn(cell, pc.b.y * strength_at(cell) * PEAK, ENTRY_SIZE, pc.seed + 5u) ? 1.0 : 0.0;
		} else if (own.a > 1.5 && random3(cell, pc.seed + 6u).x < pc.b.z) {
			own.a = 0.0;
		}
	} else if (BEHAVIOUR == FROST) {
		if (own.a > 0.5) {
			own.a = own.a >= pc.b.z ? 0.0 : own.a + 1.0;
		} else if (random3(cell, pc.seed + 6u).x < pc.b.y * strength_at(cell) * PEAK) {
			own = vec4(seen, 1.0);
		}
	}
	imageStore(fresh, cell, own);
}
