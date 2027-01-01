#[compute]
#version 450

// Moves the points of the cells. A point rests, picks a new place not too far off and goes there, straight or in a
// bend, while its colour changes evenly to what the frame has at the end of the way, whatever lies between.
// Then it hands the points on as sites for the search in medium_cells_fill.glsl.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"
#include "res://Experiments/Medium/medium_cells.glslinc"

// The depth_field of the frame before.
layout(set = 0, binding = 5) uniform sampler2D depth_before;

#define COUNT int(pc.a.x)
#define MOVE_DISTANCE pc.a.y
#define TRAVEL_SECONDS max(pc.a.z, 0.001)
#define REST_SECONDS pc.a.w
#define CURVE pc.b.x
#define COLOUR_SPEED pc.b.y
#define REFRESH pc.b.z
#define GRADIENT (pc.b.w > 0.5)
#define EVENNESS pc.c.x
// Seconds since the frame before, times the speed.
#define PASSED pc.c.y
// What a new point's colour is: 1 the frame's, 2 black, 3 the mean of the whole frame. Below 0 when the layer goes on.
#define START abs(int(pc.c.z))
#define STARTS (pc.c.z > 0.0)

const float TAU = 6.28318530718;
const float GROW_SECONDS = 0.6;
// How much of a change of the scene at the end of its way a point takes note of in a frame.
const float NOTICE = 0.1;
const int TAPS = 32;
const int TRIES = 8;

// The frame round a place, as far as a cell of the usual size reaches: its mean, or the plane that fits it best.
float[9] ink_at(vec2 place) {
	float reach = 0.56 * spacing_of(COUNT);
	vec3 colours[TAPS];
	vec2 offs[TAPS];
	vec3 mean = vec3(0.0);
	vec2 centre = vec2(0.0);
	int taken = 0;
	for (int i = 0; i < TAPS; i++) {
		// A sunflower's seeds cover the disc evenly.
		float angle = float(i) * 2.39996323;
		vec2 off = reach * sqrt((float(i) + 0.5) / float(TAPS)) * vec2(cos(angle), sin(angle));
		ivec2 cell = ivec2(floor(place + off));
		if (inside(cell)) {
			colours[taken] = frame_at(cell);
			offs[taken] = off;
			mean += colours[taken];
			centre += off;
			taken++;
		}
	}
	if (taken == 0) {
		mean = frame_at(ivec2(floor(place)));
	} else {
		mean /= float(taken);
		centre /= float(taken);
	}
	vec3 x = vec3(0.0);
	vec3 y = vec3(0.0);
	if (GRADIENT && taken > 0) {
		// A little is added to the spread, so that few places at the screen's edge give no steep slope.
		vec3 spread = vec3(0.05, 0.0, 0.05) * reach * reach * float(taken);
		vec3 by_x = vec3(0.0);
		vec3 by_y = vec3(0.0);
		for (int i = 0; i < taken; i++) {
			vec2 d = offs[i] - centre;
			spread += vec3(d.x * d.x, d.x * d.y, d.y * d.y);
			by_x += d.x * (colours[i] - mean);
			by_y += d.y * (colours[i] - mean);
		}
		float whole = max(spread.x * spread.z - spread.y * spread.y, 1.0e-6);
		x = (spread.z * by_x - spread.y * by_y) / whole;
		y = (spread.x * by_y - spread.y * by_x) / whole;
		mean -= x * centre.x + y * centre.y;
	}
	return float[9](mean.x, mean.y, mean.z, x.x, x.y, x.z, y.x, y.y, y.z);
}

// The colour a point has when it first appears.
float[9] first_ink(vec2 place) {
	if (START == 1) {
		return ink_at(place);
	}
	vec3 mean = vec3(0.0);
	if (START == 3) {
		for (int i = 0; i < 64; i++) {
			mean += frame_at((ivec2(i % 8, i / 8) * 2 + 1) * pc.size / 16) / 64.0;
		}
	}
	return float[9](mean.x, mean.y, mean.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
}

// The places a point can choose from, and how far each is from the nearest place that another point has or is
// going to. One walk over the points serves all the places: a walk for each took most of the effect's time.
// It reads the sites, which are a fifth of the size of the points and hold where each is going in `m`.
vec2 choices[2 * TRIES];
float rooms[2 * TRIES];

void find_rooms(int count, int id) {
	for (int i = 0; i < count; i++) {
		rooms[i] = 1.0e12;
	}
	for (int k = 0; k < COUNT; k++) {
		if (k != id && sites[k].state != SITE_DEAD) {
			vec2 to = sites[k].m;
			for (int i = 0; i < count; i++) {
				vec2 d = to - choices[i];
				rooms[i] = min(rooms[i], dot(d, d));
			}
		}
	}
}

// Turns back at the screen's edges what lies beyond them, as clamping would crowd the points there.
vec2 folded(vec2 place) {
	vec2 size = vec2(pc.size);
	place = abs(place);
	place = size - abs(size - place);
	return clamp(place, vec2(0.5), size - 0.5);
}

// Of a few random places near this one, the one with the most room, as far as evenness counts.
vec2 next_place(vec2 place, int id) {
	float worth[TRIES];
	for (int i = 0; i < TRIES; i++) {
		vec3 r = random3(ivec2(id, 10 + i), pc.seed);
		float angle = r.x * TAU;
		choices[i] = folded(place + MOVE_DISTANCE * sqrt(r.y) * vec2(cos(angle), sin(angle)));
		worth[i] = r.z;
	}
	if (EVENNESS <= 0.0) {
		return choices[0];
	}
	find_rooms(TRIES, id);
	int best = 0;
	for (int i = 0; i < TRIES; i++) {
		worth[i] = mix(worth[i], sqrt(rooms[i]) / spacing_of(COUNT), EVENNESS);
		if (worth[i] > worth[best]) {
			best = i;
		}
	}
	return choices[best];
}

// A place for a point that appears while the others are there: where there is most room. When the camera turns, that is
// at the side across from where points leave, so half the tries are made there.
vec2 free_place(vec2 left_at, int id) {
	vec2 size = vec2(pc.size);
	vec2 across = left_at - size * floor(left_at / size);
	for (int i = 0; i < 2 * TRIES; i++) {
		vec3 r = random3(ivec2(id, 30 + i), pc.seed);
		choices[i] = i < TRIES ? r.xy * size : folded(across + (r.xy - 0.5) * 3.0 * spacing_of(COUNT));
	}
	find_rooms(2 * TRIES, id);
	int best = 0;
	for (int i = 1; i < 2 * TRIES; i++) {
		if (rooms[i] > rooms[best]) {
			best = i;
		}
	}
	return choices[best];
}

void settle(inout Point p, vec2 place) {
	p.from = place;
	p.by = place;
	p.to = place;
	p.place = place;
	p.gone = 1.0;
	p.turning = 1.0;
	p.alive = 1.0;
	p.ink = first_ink(place);
	p.ink_from = p.ink;
	p.ink_to = p.ink;
}

// Where the scene at a place has gone since the frame before.
vec2 along(vec2 place) {
	ivec2 cell = clamp(ivec2(floor(place)), ivec2(0), pc.size - 1);
	float near = moved() ? texelFetch(depth_before, min(cell, textureSize(depth_before, 0) - 1), 0).w : 0.0;
	return turn_place(turn_through(camera.forth, place, near));
}

bool on_screen(vec2 place) {
	return inside(ivec2(floor(place)));
}

// Too far off the screen to come from, as what is behind the camera is.
bool lost(vec2 place) {
	return any(greaterThan(abs(place), 4.0 * vec2(pc.size)));
}

void main() {
	int id = int(gl_GlobalInvocationID.x);
	if (id >= points.length()) {
		return;
	}
	Point p = points[id];
	if (id >= COUNT) {
		points[id].alive = 0.0;
		sites[id].state = SITE_DEAD;
		return;
	}
	vec3 dice = random3(ivec2(id, 0), pc.seed);
	vec3 more = random3(ivec2(id, 1), pc.seed);
	if (STARTS) {
		// Roberts' R2 sequence is even for any number of points.
		vec2 place = fract(0.5 + float(id) * vec2(0.7548776662, 0.5698402910)) * vec2(pc.size);
		place += (dice.xy - 0.5) * spacing_of(COUNT) * mix(8.0, 0.6, EVENNESS);
		settle(p, folded(place));
		p.grown = 1.0;
		// Not all leave at once.
		p.rest = more.x * (REST_SECONDS + TRAVEL_SECONDS);
	} else if (p.alive < 0.5) {
		settle(p, free_place(more.yz * vec2(pc.size), id));
		p.grown = 0.0;
		p.rest = REST_SECONDS * (0.5 + more.x);
	} else if (turned()) {
		// Goes along with the scene.
		p.from = along(p.from);
		p.by = along(p.by);
		p.to = along(p.to);
		p.place = along(p.place);
		if (lost(p.from) || lost(p.by) || lost(p.to) || !(on_screen(p.to) || on_screen(p.place))) {
			settle(p, free_place(p.place, id));
			p.grown = 0.0;
			p.rest = REST_SECONDS * (0.5 + more.x);
		} else if (!on_screen(p.to)) {
			// What it was going to is out of view: it goes elsewhere.
			p.gone = 1.0;
			p.rest = 0.0;
		}
	}

	// Slower where movement is weak, but nobody stops on the way.
	float strength = strength_at(ivec2(floor(clamp(p.place, vec2(0.0), vec2(pc.size) - 1.0)))) * PEAK;
	float passed = PASSED * (p.gone < 1.0 ? max(strength, 0.25) : strength);
	p.grown = min(p.grown + PASSED / GROW_SECONDS, 1.0);
	if (p.gone >= 1.0) {
		p.rest -= passed;
		if (p.rest <= 0.0 && passed > 0.0) {
			p.from = p.place;
			p.to = next_place(p.place, id);
			vec2 way = p.to - p.from;
			float bend = CURVE * (dice.x < 0.5 ? -1.0 : 1.0) * (0.5 + 0.5 * dice.y);
			p.by = 0.5 * (p.from + p.to) + bend * vec2(-way.y, way.x);
			p.gone = 0.0;
			p.turning = 0.0;
			p.ink_from = p.ink;
			p.ink_to = ink_at(p.to);
			p.rest = REST_SECONDS * (0.5 + more.x);
		}
	}
	if (p.gone < 1.0) {
		p.gone = min(p.gone + passed / TRAVEL_SECONDS, 1.0);
	}
	float t = smoothstep(0.0, 1.0, p.gone);
	p.place = mix(mix(p.from, p.by, t), mix(p.by, p.to, t), t);

	// The scene where it ends up can change on the way. That is followed, but softly, as cells would flash otherwise
	// when something passes there.
	if (p.turning < 1.0) {
		p.turning = min(p.turning + passed * COLOUR_SPEED / TRAVEL_SECONDS, 1.0);
		float[9] goal = ink_at(p.to);
		for (int i = 0; i < 9; i++) {
			p.ink_to[i] = mix(p.ink_to[i], goal[i], NOTICE);
			p.ink[i] = mix(p.ink_from[i], p.ink_to[i], p.turning);
		}
	} else if (REFRESH > 0.0) {
		float[9] goal = ink_at(p.to);
		for (int i = 0; i < 9; i++) {
			p.ink[i] = mix(p.ink[i], goal[i], REFRESH);
		}
	}
	points[id] = p;

	float small = 1.5 * (1.0 - p.grown) * spacing_of(COUNT);
	sites[id] = Site(p.place, p.to, 0.0, -small * small, 0.0, SITE_ALIVE);
}
