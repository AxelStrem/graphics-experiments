#[compute]
#version 450

// Carries each site along with what is under it on screen, by the frame's motion vectors,
// so that cells keep to the objects they were fitted to as the camera moves, and the
// gradient descent only has to correct what the motion does not explain. Without it the
// cells stay put in screen space and chase the edges at no more than `speed` a frame.
//
// Godot's motion vector is the previous frame's screen position minus this frame's, in UV
// units (servers/.../scene_forward_clustered.glsl): the content that was at the site's
// position last frame is now at about pos - motion. The sky has no motion vectors, so
// cells over it stay where they are.
//
// A site carried out of the frame (by more than a margin) goes with what it was fitted to:
// it starts dying, so its cell shrinks away at the border, and voronoi_spawn.glsl splits
// another cell to make up the count. Kept at the border instead, such sites would pile up
// there, with cells that reach far into the frame and slow every search.
//
// One thread per site slot. Push constant: p0: site slots, aspect ratio, largest step
// (height units), margin (height units).

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1) uniform sampler2D velocity_tex;
layout(set = 0, binding = 2, std430) restrict buffer FillBuffer {
	Fill fills[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void main() {
	int k = int(gl_GlobalInvocationID.x);
	if (k >= int(pc.p0.x) || sites[k].state == SITE_DEAD) {
		return;
	}
	float aspect = pc.p0.y;
	vec2 pos = sites[k].pos;
	vec2 uv = pos / vec2(aspect, 1.0);
	ivec2 size = textureSize(velocity_tex, 0);
	ivec2 pix = clamp(ivec2(uv * vec2(size)), ivec2(0), size - 1);
	vec2 motion = texelFetch(velocity_tex, pix, 0).xy * vec2(aspect, 1.0);
	float len = length(motion);
	if (len > pc.p0.z) {
		motion *= pc.p0.z / len;
	}
	float margin = pc.p0.w;
	pos -= motion;
	// The fill is placed by its centroid, and goes along with the site.
	fills[k].b.xy -= motion;
	if (any(lessThan(pos, vec2(-margin))) || any(greaterThan(pos, vec2(aspect, 1.0) + margin))) {
		if (sites[k].state == SITE_ALIVE) {
			sites[k].state = SITE_DYING;
			sites[k].age = 0.0;
		}
	}
	sites[k].pos = clamp(pos, vec2(-margin), vec2(aspect, 1.0) + margin);
}
