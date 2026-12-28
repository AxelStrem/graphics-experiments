#[compute]
#version 450

// The first pass of a frame: lets some of the frame's pixels into the layer, each into its own
// place, and starts the layer. Then what passes with time, by behaviour. The fourth channel of
// a cell is, for
//   FALL       0 at rest, 1 falling, 2 settled
//   HUE_WARS   its kind
//   FROST      0 not frozen, or the frames since it froze, from 1
// and 0 for the others.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"
#include "res://Experiments/Medium/medium_hues.glslinc"

#define ENTRY pc.a.x
#define ENTRY_SIZE int(pc.a.y)
#define CATCH_UP pc.a.z
// 0 when the layer goes on; 1 starts it with a copy of the frame, 2 black, 3 the frame blurred to nothing.
#define START int(pc.a.w)
#define BEHAVIOUR int(pc.b.x)

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	vec3 seen = frame_at(cell);
	vec4 own = START == 0 ? old_at(cell) : vec4(0.0);
	bool enters = START == 1;
	if (START == 2) {
		// Cells of no kind yet, so that the wars have sides from the start.
		own.a = BEHAVIOUR == HUE_WARS ? floor(random3(cell, pc.seed).x * pc.b.y) : 0.0;
	} else if (START == 3) {
		// The mean of 64 places all over the frame, the same for every cell.
		for (int i = 0; i < 64; i++) {
			own.rgb += frame_at((ivec2(i % 8, i / 8) * 2 + 1) * pc.size / 16) / 64.0;
		}
		own.a = BEHAVIOUR == HUE_WARS ? floor(random3(cell, pc.seed).x * pc.b.y) : 0.0;
	}
	// Grains on their way, and frozen cells, are not replaced.
	bool taken = (BEHAVIOUR == FALL || BEHAVIOUR == FROST) && own.a > 0.5;
	if (START != 1 && !taken) {
		// The more a cell differs from the frame, the likelier it is let in.
		float share = ENTRY * (1.0 + CATCH_UP * 20.0 * distance(own.rgb, seen));
		// A clump enters or stays out as one unless its cells' chances differ.
		enters = drawn(cell, ENTRY >= 1.0 ? 1.0 : min(share, 0.99), ENTRY_SIZE, pc.seed);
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
			own.a = drawn(cell, pc.b.y, ENTRY_SIZE, pc.seed + 5u) ? 1.0 : 0.0;
		} else if (own.a > 1.5 && random3(cell, pc.seed + 6u).x < pc.b.z) {
			own.a = 0.0;
		}
	} else if (BEHAVIOUR == FROST) {
		if (own.a > 0.5) {
			own.a = own.a >= pc.b.z ? 0.0 : own.a + 1.0;
		} else if (random3(cell, pc.seed + 6u).x < pc.b.y) {
			own = vec4(seen, 1.0);
		}
	}
	imageStore(fresh, cell, own);
}
