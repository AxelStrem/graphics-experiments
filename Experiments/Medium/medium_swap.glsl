#[compute]
#version 450

// Pairs all cells up, each with the one an offset away, and swaps some of the pairs. No colour
// is lost or doubled: the two cells of a pair work out the same answer from the same numbers, in the
// same order, and each takes the other's colour.
//
// Clustering swaps a pair when that puts each colour among neighbours more like it (attraction
// above 0) or less like it (below 0). The cost of a colour in a place is the sum of its squared
// distances to the neighbours there. In the difference that a swap makes, all but a product of the
// two colours' difference and the two places' difference falls away.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

// At 0 all swaps are as good as each other: plain mixing.
#define ATTRACTION pc.a.x
#define HEAT pc.a.y
#define SHARE pc.a.z
#define OFFSET ivec2(pc.b.xy)
#define PHASE int(pc.b.z)

vec3 mean_around(ivec2 place, ivec2 but) {
	vec3 sum = vec3(0.0);
	float n = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 q = place + ivec2(x, y);
			if ((x != 0 || y != 0) && q != but && inside(q)) {
				sum += texelFetch(old, q, 0).rgb;
				n += 1.0;
			}
		}
	}
	return sum / max(n, 1.0);
}

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	// Along the longer side of the offset, cells lie in bands as wide as it: those of even
	// bands pair with the next one, those of odd bands with the one before.
	ivec2 offset = OFFSET;
	int axis = abs(offset.x) >= abs(offset.y) ? 0 : 1;
	if (offset[axis] < 0) {
		offset = -offset;
	}
	bool first = (((cell[axis] + PHASE) / offset[axis]) & 1) == 0;
	ivec2 a = first ? cell : cell - offset;
	ivec2 b = a + offset;
	vec4 own = old_at(cell);
	if (inside(a) && inside(b)) {
		vec3 dice = random3(a, pc.seed);
		// The weaker of the two places decides, so that nothing gets in where things hold still.
		if (dice.x < SHARE * min(strength_at(a), strength_at(b)) && joined(a, b)) {
			float chance = 1.0;
			if (ATTRACTION != 0.0) {
				vec3 colours = old_at(a).rgb - old_at(b).rgb;
				float gain = ATTRACTION * dot(colours, mean_around(b, a) - mean_around(a, b));
				chance = HEAT > 0.0 ? 1.0 / (1.0 + exp(clamp(-gain / (HEAT * 0.01), -30.0, 30.0))) : (gain > 0.0 ? 1.0 : 0.0);
			}
			if (dice.y < chance) {
				own = old_at(first ? b : a);
			}
		}
	}
	imageStore(fresh, cell, own);
}
