#[compute]
#version 450

// Moves the kept picture along with a turn of the camera (camera_turn.gd).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Medium/camera_turn.glslinc"

layout(rgba16f, set = 0, binding = 0) uniform restrict readonly image2D kept;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D moved;

layout(push_constant, std430) uniform PushConstant {
	vec4 turn[3];
	vec4 size;
} pc;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.size.xy);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	ivec2 from = turn_cell(pixel, pc.turn);
	bool seen = all(greaterThanEqual(from, ivec2(0))) && all(lessThan(from, size));
	// A strength below any other makes pixel_crawl_step.glsl take what has come into view from the frame.
	imageStore(moved, pixel, seen ? imageLoad(kept, from) : vec4(0.0, 0.0, 0.0, -1.0));
}
