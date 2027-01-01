#[compute]
#version 450

// A step of the hue wars, a cyclic cellular automaton: each kind beats the next one, and the last
// the first. A cell with enough neighbours of the kind that beats its own takes the
// colour of one of them, and its kind.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

#define KINDS int(pc.a.x)
#define THRESHOLD int(pc.a.y)
#define DISORDER pc.a.z

const ivec2 AROUND[8] = ivec2[](ivec2(1, 0), ivec2(1, 1), ivec2(0, 1), ivec2(-1, 1),
		ivec2(-1, 0), ivec2(-1, -1), ivec2(0, -1), ivec2(1, -1));

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	vec4 own = old_at(cell);
	int foe = (int(own.a + 0.5) + KINDS - 1) % KINDS;
	vec3 dice = random3(cell, pc.seed);
	int start = int(dice.x * 8.0);
	int foes = 0;
	vec4 winner = own;
	for (int i = 0; i < 8; i++) {
		ivec2 q = cell + AROUND[(start + i) & 7];
		if (!inside(q) || !joined(cell, q)) {
			continue;
		}
		vec4 other = texelFetch(old, q, 0);
		if (int(other.a + 0.5) == foe) {
			foes++;
			winner = other;
		}
	}
	if (foes >= THRESHOLD && dice.y >= DISORDER && dice.z < strength_at(cell)) {
		own = winner;
	}
	imageStore(fresh, cell, own);
}
