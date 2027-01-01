#[compute]
#version 450

// Moves the snakes and paints their way straight into the layer. Each takes the colour of the frame
// where it starts, and crawls until its length is used up. Where two cross, the one the GPU ran
// last is on top.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

// The depth_field of the frame before.
layout(set = 0, binding = 5) uniform sampler2D depth_before;

struct Snake {
	vec2 place;
	float heading; // radians
	float left; // cells still to go
	vec3 colour;
	float own; // a random number of its own
};

layout(set = 0, binding = 3, std430) restrict buffer Snakes {
	Snake snakes[];
};

#define COUNT int(pc.a.x)
#define PATTERN int(pc.a.y)
#define RADIUS (0.5 * pc.a.z)
#define LENGTH pc.a.w
#define STEPS int(pc.b.x)
#define RIM pc.b.y
// Cells between two turns, or along a wave.
#define TURN pc.b.z
// Whether the strength differs from place to place.
#define BY_DEPTH (pc.d.w > 0.5)

const int CORNERS = 0;
const int WAVES = 1;
const int SPIRALS = 2;
const int SAME_COLOUR = 3;
const int ALONG_DEPTH = 4;
const float QUARTER = 1.57079632679;

vec2 towards(float angle) {
	return vec2(cos(angle), sin(angle));
}

void paint(vec2 place, vec2 ahead, vec3 colour) {
	int reach = int(ceil(RADIUS));
	ivec2 middle = ivec2(floor(place));
	for (int y = -reach; y <= reach; y++) {
		for (int x = -reach; x <= reach; x++) {
			ivec2 cell = middle + ivec2(x, y);
			vec2 off = vec2(cell) + 0.5 - place;
			float far = length(off);
			// Only what is ahead, or the darker rim would run across the body behind.
			if (inside(cell) && !calm(cell) && far <= max(RADIUS, 0.75) && dot(off, ahead) >= -0.75) {
				float rim = RADIUS > 1.4 && far > RADIUS - 1.0 ? 1.0 - RIM : 1.0;
				imageStore(fresh, cell, vec4(colour * rim, 0.0));
			}
		}
	}
}

void main() {
	int id = int(gl_GlobalInvocationID.x);
	if (id >= COUNT) {
		return;
	}
	Snake s = snakes[id];
	if (turned() && s.left > 0.0) {
		// Goes along with the layer.
		float near = moved() ? texelFetch(depth_before, ivec2(floor(s.place)), 0).w : 0.0;
		vec2 ahead = turn_place(turn_through(camera.forth, s.place + towards(s.heading), near));
		s.place = turn_place(turn_through(camera.forth, s.place, near));
		ahead -= s.place;
		if (!inside(ivec2(floor(s.place)))) {
			s.left = 0.0;
		} else if (dot(ahead, ahead) > 1.0e-6) {
			s.heading = atan(ahead.y, ahead.x);
		}
	}
	if (s.left <= 0.0) {
		vec3 r = random3(ivec2(id, 0), pc.seed);
		vec3 q = random3(ivec2(id, 1), pc.seed);
		s.place = r.xy * vec2(pc.size);
		s.heading = PATTERN == CORNERS ? floor(r.z * 4.0) * QUARTER : r.z * 4.0 * QUARTER;
		// Those of the first frame are at different points of their lives.
		s.left = LENGTH * (0.5 + q.x);
		s.own = q.y;
		s.colour = frame_at(ivec2(s.place));
		// Fewer start where movement is weak. The others try again in the next frame.
		if (BY_DEPTH && q.z >= strength_at(ivec2(s.place))) {
			s.left = 0.0;
		}
	}
	for (int i = 0; i < STEPS && s.left > 0.0; i++) {
		vec3 dice = random3(ivec2(id, 2 + i), pc.seed);
		float gone = LENGTH * 1.5 - s.left;
		if (BY_DEPTH) {
			if (calm(ivec2(s.place))) {
				s.left = 0.0;
				break;
			}
			if (dice.z >= strength_at(ivec2(s.place))) {
				continue;
			}
		}
		if (PATTERN == CORNERS) {
			if (dice.x < 1.0 / max(TURN, 1.0)) {
				s.heading += dice.y < 0.5 ? QUARTER : -QUARTER;
			}
		} else if (PATTERN == WAVES) {
			s.heading += cos(6.2831853 * (gone / (TURN * 2.0) + s.own)) * 4.0 / TURN;
		} else if (PATTERN == SPIRALS) {
			// Winds outwards: the longer it has gone, the wider the turn, a body's width a round.
			float wide = RADIUS + sqrt(max(gone, 0.0) * (2.0 * RADIUS + 1.0) / 3.14159265);
			s.heading += (s.own < 0.5 ? 1.0 : -1.0) / max(wide, 1.0);
		} else if (PATTERN == ALONG_DEPTH) {
			// Turns towards the way of the depth's slope, and goes straight on where there is none.
			vec2 way = depth_at(ivec2(s.place)).xy;
			if (dot(way, way) > 0.01) {
				vec2 now = towards(s.heading);
				s.heading += clamp(atan(now.x * way.y - now.y * way.x, dot(now, way)), -0.5, 0.5);
			}
		} else {
			// Where the frame's colour is nearest its own, of ahead and either side.
			float look = 2.0 * RADIUS + 3.0;
			float best = 1.0e9;
			float turn = 0.0;
			for (int k = -1; k <= 1; k++) {
				float angle = float(k) * 0.6;
				ivec2 at = ivec2(floor(s.place + towards(s.heading + angle) * look));
				float differs = inside(at) ? distance(frame_at(at), s.colour) : 9.0;
				differs += 0.03 * random3(ivec2(id, 100 + k), pc.seed + uint(i)).x + (k == 0 ? 0.0 : 0.01);
				if (differs < best) {
					best = differs;
					turn = angle;
				}
			}
			s.heading += best > 0.15 ? (s.own < 0.5 ? 1.0 : -1.0) * 0.8 : turn * 0.5;
		}
		vec2 ahead = towards(s.heading);
		s.place += ahead;
		s.left -= 1.0;
		if (any(lessThan(s.place, vec2(0.0))) || any(greaterThanEqual(s.place, vec2(pc.size)))) {
			s.left = 0.0;
		} else {
			paint(s.place, ahead, s.colour);
		}
	}
	snakes[id] = s;
}
