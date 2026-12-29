#[compute]
#version 450

// Shows the layer in place of the frame.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"

layout(set = 0, binding = 5) uniform sampler2D layer;
// See medium_depth.glsl; one texel when no setting asks for the depth.
layout(set = 0, binding = 6) uniform sampler2D depth_field;

#define CELL int(pc.p0.x)
#define AMOUNT pc.p0.y
// Lightens what is frozen, most at the growing edge; 0 but for the frost.
#define SHINE pc.p0.z
// 0 the layer, 1 how strongly pixels move, 2 which way the depth sends them.
#define VIEW int(pc.p0.w)

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(pc.raster_size)))) {
		return;
	}
	vec4 own = texelFetch(color_copy, pixel, 0);
	vec4 cell = texelFetch(layer, pixel / CELL, 0);
	if (SHINE > 0.0 && cell.a > 0.5) {
		cell.rgb *= 1.0 + SHINE * (0.35 + exp(-cell.a / 20.0));
	}
	if (VIEW > 0) {
		vec4 depth = texelFetch(depth_field, min(pixel / CELL, textureSize(depth_field, 0) - 1), 0);
		vec3 told = VIEW == 1 ? vec3(depth.z * depth.z) : vec3(0.5 + 0.5 * depth.xy, 0.2) * min(length(depth.xy), 1.0);
		imageStore(color, pixel, vec4(told, own.a));
		return;
	}
	vec3 shown = max(oklab_to_linear(cell.rgb), vec3(0.0));
	imageStore(color, pixel, vec4(mix(own.rgb, shown, AMOUNT), own.a));
}
