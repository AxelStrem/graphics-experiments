#[compute]
#version 450

// Shows the picture the crawl keeps.

#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/PixelSort/crawl/pixel_crawl.glslinc"

layout(rgba16f, set = 0, binding = 5) uniform restrict readonly image2D kept;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(pc.raster_size)))) {
		return;
	}
	vec4 own = texelFetch(color_copy, pixel, 0);
	imageStore(color, pixel, vec4(mix(own.rgb, imageLoad(kept, pixel).rgb, AMOUNT), own.a));
}
