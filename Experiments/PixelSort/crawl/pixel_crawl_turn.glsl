#[compute]
#version 450

// Moves the kept picture along when the camera turns or moves (camera_turn.gd).

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Medium/camera_turn.glslinc"

layout(rgba16f, set = 0, binding = 5) uniform restrict readonly image2D kept;
layout(rgba16f, set = 0, binding = 7) uniform restrict writeonly image2D moved_on;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pixel, size))) {
		return;
	}
	float near = 0.0;
	if (moved()) {
		float raw = postfx_depth_at(pixel);
		near = postfx_is_sky(raw) ? 0.0 : 1.0 / max(postfx_linear_depth(pixel, raw), 0.01);
	}
	ivec2 from = turn_cell(turn_through(camera.back, vec2(pixel) + 0.5, near));
	bool seen = all(greaterThanEqual(from, ivec2(0))) && all(lessThan(from, size));
	// A strength below any other makes pixel_crawl_step.glsl take what has come into view from the frame.
	imageStore(moved_on, pixel, seen ? imageLoad(kept, from) : vec4(0.0, 0.0, 0.0, -1.0));
}
