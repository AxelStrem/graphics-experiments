#[compute]
#version 450

// Moves each site one step down the energy gradient that voronoi_grad.glsl summed, and
// shrinks the dying ones.
//
// The step is a normalised gradient descent: the gradient's running mean (momentum) over
// the root of its running mean square, times `speed`. A site whose gradient keeps pointing
// one way moves at `speed`, whatever the scene's contrast; one whose gradient flips about a
// minimum averages to almost nothing and stays. `grad_floor` keeps a gradient that is no
// more than noise from being scaled up to full speed. The step is never more than `speed`,
// so a boundary never jumps. `speed` is for a cell of the typical size (the frame's area
// over the target count) and scales with the cell's own size, within a factor of 4 either
// way: what reads as smooth is a boundary's motion relative to the cell, and a cell that has
// grown large, where the camera's motion has carried its neighbours away, has to move its
// boundaries a long way to fit what is under it.
//
// Lloyd regularisation adds a pull of each site towards its cell's centroid, the gradient
// of lloyd times the cell's second moment about its site: it keeps cells round and the
// sites inside them where nothing else pulls.
//
// A dying site does not move: its weight falls by death_rate a frame, so its cell shrinks
// smoothly into its neighbours, and once no sample is left in it the slot is freed. An
// alive site whose cell has emptied (squeezed out between others) is freed too.
//
// One thread per site slot. Push constant:
//   p0: site slots, sample area, speed (height units a frame), lloyd
//   p1: momentum, mean-square smoothing, grad_floor (gradient units), death_rate
//   p2: aspect ratio, margin outside the frame (height units), typical cell area

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer StatsBuffer {
	int stats[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void main() {
	int k = int(gl_GlobalInvocationID.x);
	if (k >= int(pc.p0.x)) {
		return;
	}
	Site site = sites[k];
	if (site.state == SITE_DEAD) {
		return;
	}
	site.age += 1.0;
	int base = k * STATS_STRIDE;
	int n = stats[base + ST_N];
	if (site.state == SITE_DYING) {
		site.w -= pc.p1.w;
		if (n == 0) {
			site.state = SITE_DEAD;
		}
		sites[k] = site;
		return;
	}
	if (n == 0) {
		if (site.age > 10.0) {
			site.state = SITE_DEAD;
		}
		sites[k] = site;
		return;
	}
	float area = pc.p0.y;
	vec2 g = vec2(stats[base + ST_GRAD], stats[base + ST_GRAD + 1]) / G_S * area;
	// The Lloyd term: d/ds of lloyd * sum |p - s|^2 over the cell is 2 lloyd A (s - c).
	vec2 mean_pos = site.pos + vec2(stats[base + ST_D], stats[base + ST_D + 1]) / (POS_S * float(n));
	g += 2.0 * pc.p0.w * float(n) * area * (site.pos - mean_pos);

	site.m = mix(g, site.m, pc.p1.x);
	site.v = mix(dot(g, g), site.v, pc.p1.y);
	float speed = pc.p0.z * clamp(sqrt(float(n) * area / pc.p2.z), 0.25, 4.0);
	vec2 step = speed * site.m / max(sqrt(site.v), pc.p1.z);
	float len = length(step);
	if (len > speed) {
		step *= speed / len;
	}
	// Within the margin voronoi_advect.glsl lets a site be carried outside the frame, so that
	// a site there is not pulled back in at a jump.
	site.pos = clamp(site.pos - step, vec2(-pc.p2.y), vec2(pc.p2.x, 1.0) + pc.p2.y);
	sites[k] = site;
}
