#[compute]
#version 450

// One step for each vertex, from the sums of delaunay_stats.glsl:
//   - its colour: a damped Jacobi step of the least-squares fit of the piecewise-linear
//     fill, c_v += rate * sum lambda_v r / sum lambda_v. The fit's normal matrix
//     M_uv = sum lambda_u lambda_v is sparse; solving it every frame is not needed, a step
//     a frame converges over frames, and the colours drift rather than jump. The divisor is
//     the row sum of M (sum lambda_v) rather than its diagonal (sum lambda_v^2): the step
//     never overshoots, where the diagonal's doubles a uniform error and overshoots.
//   - its position: a normalised descent step down the gradient of the energy, as the
//     Voronoi partition's (voronoi_update.glsl): the running mean of the gradient over the
//     root of its running mean square, times `speed`, never more than `speed`, which
//     scales with the vertex's mean edge length within 4x either way. To the gradient is
//     added a regulariser against slivers: every angle of the vertex's triangles under
//     `min_angle` costs (min_angle - angle)^2, which pushes the vertex to open it.
//   - sides and corners: a vertex on a side of the frame slides along it; corners stay.
//   - a dying vertex moves onto its target, colour included, a share 1 / (frames left) a
//     frame, and its slot is freed on the frame it gets there.
// A vertex whose colour was never set (the first frame) takes the fit sample under it.
//
// One thread per vertex slot. Push constant:
//   p0: vertex slots, sample area, speed (height units a frame), colour rate
//   p1: momentum, mean-square smoothing, grad_floor, sliver weight
//   p2: aspect ratio, typical edge length (height units), margin from the sides, fit width
//   p3: fit height, min_angle (radians), adapt (0 or 1)

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#define COLOR_PRIOR 1.0

#define HAS_FANS
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 1, std430) restrict buffer InfoBuffer {
	ivec4 infos[];
};
layout(set = 0, binding = 2, std430) restrict buffer ColorBuffer {
	vec4 colors[];
};
layout(set = 0, binding = 3, std430) restrict readonly buffer AccBuffer {
	int acc[];
};
layout(set = 0, binding = 4, std430) restrict readonly buffer FanBuffer {
	int fans[];
};
layout(set = 0, binding = 5, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

#include "res://Experiments/Partition/delaunay/delaunay_inc.glslinc"

// The unit vector across the ray from o to x, on the side away from y.
vec2 away(vec2 o, vec2 x, vec2 y) {
	vec2 n = normalize(rot90(x - o));
	return dot(n, y - o) > 0.0 ? -n : n;
}

float angle_at(vec2 o, vec2 x, vec2 y) {
	vec2 a = normalize(x - o), b = normalize(y - o);
	return acos(clamp(dot(a, b), -1.0, 1.0));
}

void main() {
	int v = int(gl_GlobalInvocationID.x);
	if (v >= int(pc.p0.x)) {
		return;
	}
	Site site = sites[v];
	if (site.state == SITE_DEAD) {
		return;
	}
	site.age += 1.0;
	ivec4 info = infos[v];
	vec4 col = colors[v];
	int base = v * ASTRIDE;
	vec2 hi = vec2(pc.p2.x, 1.0);

	if (col.w < 0.0) {
		ivec2 fit = ivec2(pc.p2.w, pc.p3.x);
		ivec2 s = clamp(ivec2(site.pos * pc.p3.x), ivec2(0), fit - 1);
		col = vec4(samples[s.y * fit.x + s.x].rgb, 1.0);
	} else {
		// The Jacobi step, with a weak pull towards the mean of the neighbours' colours worth
		// COLOR_PRIOR samples: a vertex whose triangles hold no samples (a tight cluster left
		// where an object was, its triangles needles between the samples) takes its
		// neighbours' colour rather than keeping a stale one, while a vertex with samples
		// hardly feels it.
		float w = float(acc[base + A_W]) / W_S;
		vec3 r = vec3(acc[base + A_R], acc[base + A_R + 1], acc[base + A_R + 2]) / W_S;
		int nf = fan_count(v);
		vec3 mean = vec3(0.0);
		int counted = 0;
		for (int k = 0; k < nf; k++) {
			vec4 cn = colors[fan_at(v, k)];
			if (cn.w >= 0.0) {
				mean += cn.rgb;
				counted++;
			}
		}
		float prior = counted > 0 ? COLOR_PRIOR : 0.0;
		if (counted > 0) {
			r += prior * (mean / float(counted) - col.rgb);
		}
		if (w + prior > 0.0) {
			col.rgb = clamp(col.rgb + pc.p0.w * r / max(w + prior, 1.0), vec3(0.0), vec3(0.995));
		}
	}

	if (site.state == SITE_DYING) {
		int u = info.y;
		int left = max(info.z, 1);
		if (u >= 0 && sites[u].state != SITE_DEAD) {
			site.pos += (sites[u].pos - site.pos) / float(left);
			col.rgb += (colors[u].rgb - col.rgb) / float(left);
		}
		info.z = left - 1;
		if (info.z <= 0) {
			site.state = SITE_DEAD;
			col.w = -1.0;
		}
		sites[v] = site;
		infos[v] = info;
		colors[v] = col;
		return;
	}
	colors[v] = col;
	if (info.x == KIND_CORNER || pc.p3.z < 0.5) {
		sites[v] = site;
		return;
	}

	vec2 g = vec2(acc[base + A_GRAD], acc[base + A_GRAD + 1]) / GRAD_S * pc.p0.y;
	// The sliver term, and the vertex's mean edge length, from its fan.
	int n = fan_count(v);
	int nt = fan_triangles(v);
	float typical = pc.p2.y;
	float min_angle = pc.p3.y;
	float edge_sum = 0.0;
	vec2 gs = vec2(0.0);
	for (int k = 0; k < n; k++) {
		edge_sum += length(sites[fan_at(v, k)].pos - site.pos);
	}
	for (int k = 0; k < nt; k++) {
		vec2 pa = sites[fan_at(v, k)].pos;
		vec2 pb = sites[fan_at(v, (k + 1) % n)].pos;
		vec2 pv = site.pos;
		float la = length(pa - pv), lb = length(pb - pv);
		if (la < 1.0e-7 || lb < 1.0e-7 || length(pb - pa) < 1.0e-7) {
			continue;
		}
		// d angle / d v at each corner. At a, the angle opens as v turns about a away from
		// b, at 1 / |v - a| per unit; likewise at b. At v, the angle is that between the rays
		// to a and b, which opens as a and b turn away from each other, so moving v itself
		// is minus the sum of moving them.
		float th_v = angle_at(pv, pa, pb);
		float th_a = angle_at(pa, pv, pb);
		float th_b = angle_at(pb, pv, pa);
		vec2 d_v = -(away(pv, pa, pb) / la + away(pv, pb, pa) / lb);
		vec2 d_a = away(pa, pv, pb) / la;
		vec2 d_b = away(pb, pv, pa) / lb;
		if (th_v < min_angle) gs -= 2.0 * (min_angle - th_v) / min_angle * d_v;
		if (th_a < min_angle) gs -= 2.0 * (min_angle - th_a) / min_angle * d_a;
		if (th_b < min_angle) gs -= 2.0 * (min_angle - th_b) / min_angle * d_b;
	}
	// In the colour energy's units: a typical triangle's area times the weight.
	g += pc.p1.w * typical * typical * gs;

	if (info.x == KIND_LEFT || info.x == KIND_RIGHT) {
		g.x = 0.0;
	} else if (info.x == KIND_TOP || info.x == KIND_BOTTOM) {
		g.y = 0.0;
	}
	site.m = mix(g, site.m, pc.p1.x);
	site.v = mix(dot(g, g), site.v, pc.p1.y);
	float local = n > 0 ? edge_sum / float(n) : typical;
	float speed = pc.p0.z * clamp(local / typical, 0.25, 4.0);
	vec2 step = speed * site.m / max(sqrt(site.v), pc.p1.z);
	float len = length(step);
	if (len > speed) {
		step *= speed / len;
	}
	vec2 pos = site.pos - step;
	float margin = pc.p2.z;
	if (info.x == KIND_FREE) {
		pos = clamp(pos, vec2(margin), hi - margin);
	} else {
		// A side vertex stays on its side, and off the corners.
		pos = clamp(pos, vec2(0.0), hi);
		if (info.x == KIND_LEFT) pos.x = 0.0;
		if (info.x == KIND_RIGHT) pos.x = hi.x;
		if (info.x == KIND_TOP) pos.y = 0.0;
		if (info.x == KIND_BOTTOM) pos.y = 1.0;
		if (info.x == KIND_LEFT || info.x == KIND_RIGHT) pos.y = clamp(pos.y, margin, 1.0 - margin);
		else pos.x = clamp(pos.x, margin, hi.x - margin);
	}
	site.pos = pos;
	sites[v] = site;
}
