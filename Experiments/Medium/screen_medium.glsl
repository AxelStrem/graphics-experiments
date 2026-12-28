#[compute]
#version 450

// Shows the layer in place of the frame.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"

layout(set = 0, binding = 5) uniform sampler2D layer;

#define CELL int(pc.p0.x)
#define AMOUNT pc.p0.y
// Lightens what is frozen, most at the growing edge; 0 but for the frost.
#define SHINE pc.p0.z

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
	vec3 shown = max(oklab_to_linear(cell.rgb), vec3(0.0));
	imageStore(color, pixel, vec4(mix(own.rgb, shown, AMOUNT), own.a));
}
