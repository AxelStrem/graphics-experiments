#[compute]
#version 450

// Counts the frame's hues for the hue wars. pc.a.x says which part: 0 counts one cell of
// each 4 x 4, 1 sums the counts up and clears them. The sums follow the frame slowly, so that
// the borders between kinds do not jump.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"
#include "res://Experiments/Medium/medium_inc.glslinc"
#include "res://Experiments/Medium/medium_hues.glslinc"

void main() {
	if (pc.a.x < 0.5) {
		ivec2 cell = ivec2(gl_GlobalInvocationID.xy) * 4 + ivec2(random3(ivec2(gl_GlobalInvocationID.xy), pc.seed).xy * 4.0);
		if (inside(cell)) {
			vec3 lab = frame_at(cell);
			atomicAdd(hues.counts[(is_grey(lab) ? BINS : 0) + int(hue_key(lab, pc.a.y) * float(BINS))], 1u);
		}
		return;
	}
	if (gl_LocalInvocationIndex > 1u) {
		return;
	}
	int start = gl_LocalInvocationIndex == 0u ? 0 : BINS;
	uint total = 0u;
	for (int i = 0; i < BINS; i++) {
		total += hues.counts[start + i];
	}
	uint sum = 0u;
	for (int i = 0; i < BINS; i++) {
		sum += hues.counts[start + i];
		hues.counts[start + i] = 0u;
		float share = total > 0u ? float(sum) / float(total) : float(i + 1) / float(BINS);
		hues.below[start + i] = mix(hues.below[start + i], share, pc.a.z);
	}
}
