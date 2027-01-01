#[compute]
#version 450

// A step of the frost: a cell freezes when exactly one of its six neighbours is frozen, which
// grows snowflakes (Packard's rule), and takes that one's colour. It does so only where the frame
// has a colour like it, so crystals stop at the edges of things. Rows are half a cell apart in turn, as
// in a honeycomb.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"

#define TOLERANCE pc.a.x
// Only cells frozen less long ago than this let others freeze, so a melting crystal does not
// grow back into itself.
#define EDGE_AGE pc.a.y

void main() {
	ivec2 cell = ivec2(gl_GlobalInvocationID.xy);
	if (!inside(cell)) {
		return;
	}
	vec4 own = old_at(cell);
	if (own.a < 0.5) {
		int left = (cell.y & 1) == 0 ? -1 : 0;
		ivec2 around[6] = ivec2[](ivec2(-1, 0), ivec2(1, 0), ivec2(left, -1), ivec2(left + 1, -1),
				ivec2(left, 1), ivec2(left + 1, 1));
		int frozen = 0;
		vec4 from = vec4(0.0);
		for (int i = 0; i < 6; i++) {
			ivec2 q = cell + around[i];
			vec4 other = inside(q) && joined(cell, q) ? texelFetch(old, q, 0) : vec4(0.0);
			if (other.a > 0.5) {
				frozen++;
				from = other;
			}
		}
		if (frozen == 1 && from.a <= EDGE_AGE && distance(from.rgb, frame_at(cell)) < TOLERANCE
				&& random3(cell, pc.seed).x < strength_at(cell)) {
			own = vec4(from.rgb, 1.0);
		}
	}
	imageStore(fresh, cell, own);
}
