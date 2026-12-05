#[compute]
#version 450

// Copies the frame into PostFXEffect's colour copy. The renderer's colour buffer has no
// copy-from usage, so RenderingDevice.texture_copy cannot read it, but a compute pass can.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict readonly image2D src;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, imageSize(src)))) {
		return;
	}
	imageStore(dst, pixel, imageLoad(src, pixel));
}
