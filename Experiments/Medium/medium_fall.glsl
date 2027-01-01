#[compute]
#version 450

// Grains that come loose, fall and pile up: see medium_enter.glsl for the states of a cell. pc.a.x
// says which half of a step: 0 falls by a cell, 1 and 2 move sideways, pairing a cell with the one on either side.
// Each cell works out what comes to it and what leaves it by the same rule as its neighbour does.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

#define TRAIL pc.a.y
#define UNEVEN pc.a.z
#define SCATTER pc.a.w
#define DOWN ivec2(pc.b.xy)

int state(ivec2 p) {
	return int(old_at(p).a + 0.5);
}

// Whether a grain can go no lower than p: at the edge, or on what holds still or is another surface.
bool ground(ivec2 p) {
	return !inside(p + DOWN) || calm(p + DOWN) || !joined(p, p + DOWN);
}

bool falls(ivec2 p) {
	return inside(p) && !ground(p) && state(p) == 1 && state(p + DOWN) == 0
			&& random3(p, pc.seed).x >= UNEVEN * 0.95 && random3(p, pc.seed).z < strength_at(p);
}

vec4 sideways(ivec2 cell, int parity) {
	ivec2 side = abs(DOWN.yx);
	int along = side.x != 0 ? cell.x : cell.y;
	bool first = ((along + parity) & 1) == 0;
	ivec2 a = first ? cell : cell - side;
	ivec2 b = a + side;
	vec4 own = old_at(cell);
	if (!inside(a) || !inside(b)) {
		return own;
	}
	int at_a = state(a);
	int at_b = state(b);
	if ((at_a == 0) == (at_b == 0) || calm(a) || calm(b) || !joined(a, b)) {
		return own;
	}
	ivec2 grain = at_a != 0 ? a : b;
	ivec2 free = at_a != 0 ? b : a;
	float dice = random3(a, pc.seed).y;
	if (state(grain) == 1) {
		return dice < SCATTER * 0.5 * strength_at(grain) ? old_at(first ? b : a) : own;
	}
	// A settled grain slides off a slope: its neighbour is free, and so is the place under it.
	if (!ground(free) && state(free + DOWN) == 0 && dice < 0.5) {
		vec4 other = old_at(first ? b : a);
		return vec4(other.rgb, other.a > 0.5 ? 1.0 : 0.0);
	}
	return own;
}

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	if (pc.a.x > 0.5) {
		imageStore(fresh, cell, sideways(cell, int(pc.a.x)));
		return;
	}
	vec4 own = old_at(cell);
	int here = state(cell);
	if (here == 0) {
		if (falls(cell - DOWN)) {
			own = old_at(cell - DOWN);
		}
	} else if (falls(cell)) {
		// It leaves its colour behind, or changes places with what it falls into.
		bool leaves = random3(cell, pc.seed).y < TRAIL;
		own = vec4(leaves ? own.rgb : old_at(cell + DOWN).rgb, 0.0);
	} else {
		bool held = ground(cell) || state(cell + DOWN) == 2;
		if (here == 1 && held) {
			own.a = 2.0;
		} else if (here == 2 && !held) {
			own.a = 1.0;
		}
	}
	imageStore(fresh, cell, own);
}
