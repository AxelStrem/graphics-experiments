#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// Draws the Delaunay partition: every pixel finds its triangle (the nearest vertex from the
// buckets, then delaunay_inc.glslinc's walk through the fans) and takes the linear
// interpolation of its three vertex colours, with an optional dark wire along the edges.
// That fill is continuous across the edges, so it needs no anti-aliasing. FLAT instead
// fills each triangle with the mean of its three colours (its linear fill's mean), for
// facets with hard edges, anti-aliased over a pixel against the triangle across the
// nearest edge. The fill styles
// other than SMOOTH (partition_fill_style.glslinc) take each triangle's linear fill as a
// region's: its centroid, its mean colour there, and the three channels' slopes.
//
// Parameters (DelaunayEffect._get_params):
//   p0: vertex slots, bucket grid width, height, bucket side
//   p1: view, wire width (px), wire darkening, saturation
//   p2: fit grid width, height, min_age, fill mode (0 LINEAR, 1 FLAT)
//   p3: fill style (partition_fill_style.glslinc)

#define HAS_BUCKETS
#define HAS_FANS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#define FILL_STYLE_PARAMS pc.p3
#include "res://Experiments/Partition/partition_fill_style.glslinc"
#include "res://Experiments/Partition/voronoi/voronoi_sites.glslinc"

layout(set = 0, binding = 5, std430) restrict readonly buffer SiteBuffer {
	Site sites[];
};
layout(set = 0, binding = 6, std430) restrict readonly buffer ColorBuffer {
	vec4 colors[];
};
layout(set = 0, binding = 7, std430) restrict readonly buffer BucketBuffer {
	uint buckets[];
};
layout(set = 0, binding = 8, std430) restrict readonly buffer FanBuffer {
	int fans[];
};
layout(set = 0, binding = 9, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 10, std430) restrict readonly buffer InfoBuffer {
	ivec4 infos[];
};

#include "res://Experiments/Partition/voronoi/voronoi_search.glslinc"
#include "res://Experiments/Partition/delaunay/delaunay_inc.glslinc"

// DelaunayEffect.View
#define VIEW_NONE 0
#define VIEW_PASS_THROUGH 1
#define VIEW_TRIANGLES 2
#define VIEW_VERTICES 3
#define VIEW_EDGES 4
#define VIEW_RESIDUAL 5

vec3 tri_colour(ivec3 t) {
	// The same colour whichever corner the triangle was found from.
	int lo = min(t.x, min(t.y, t.z));
	int hi_ = max(t.x, max(t.y, t.z));
	int mid = t.x + t.y + t.z - lo - hi_;
	uint h = hash_u(uint(lo) * 73856093u ^ uint(mid) * 19349663u ^ uint(hi_) * 83492791u);
	return vec3(h & 255u, (h >> 8) & 255u, (h >> 16) & 255u) / 255.0;
}

// The triangle's linear fill as a region's Fill (partition_fit.glslinc), for the styles.
Fill triangle_fill(vec2 pa, vec2 pb, vec2 pc_, vec3 ca, vec3 cb, vec3 cc) {
	vec2 ga, gb, gc;
	tri_gradients(pa, pb, pc_, ga, gb, gc);
	Fill f;
	vec2 centre = (pa + pb + pc_) / 3.0;
	f.a = vec4((ca + cb + cc) / 3.0, 1.0);
	vec2 br = ca.r * ga + cb.r * gb + cc.r * gc;
	vec2 bg = ca.g * ga + cb.g * gb + cc.g * gc;
	vec2 bb = ca.b * ga + cb.b * gb + cc.b * gc;
	f.b = vec4(centre, br);
	f.c = vec4(bg, bb);
	f.d = vec4(0.0);
	// The reach: how far the triangle runs along its main slope, so the styles' two end
	// colours are its own extremes.
	vec2 dir = fill_direction(f);
	f.d.x = max(max(abs(dot(pa - centre, dir)), abs(dot(pb - centre, dir))), abs(dot(pc_ - centre, dir)));
	return f;
}

void main() {
	ivec2 pix = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = ivec2(pc.raster_size);
	if (any(greaterThanEqual(pix, size))) {
		return;
	}
	int view = int(pc.p1.x);
	// Keeps the bindings this shader reads only in some views in the compiled shader, so the
	// uniform set PostFXEffect builds matches it.
	if (pc.reserved < 0.0) {
		imageStore(color, ivec2(0), texelFetch(color_copy, ivec2(0), 0) + texelFetch(depth_tex, ivec2(0), 0)
				+ texelFetch(normal_tex, ivec2(0), 0) + scene.projection_matrix[0] + vec4(samples[0].x + float(infos[0].x)));
	}
	if (view == VIEW_PASS_THROUGH) {
		return;
	}
	float h = pc.raster_size.y;
	vec2 p = (vec2(pix) + 0.5) / h;
	int i = nearest_vertex(p, Grid(ivec2(pc.p0.yz), pc.p0.w, int(pc.p0.x)));
	ivec3 tri;
	vec3 lam;
	locate(p, i, tri, lam);
	if (tri.x < 0) {
		return;
	}
	if (tri.y < 0 || tri.z < 0) {
		tri = ivec3(tri.x);
		lam = vec3(1.0, 0.0, 0.0);
	}
	vec2 pa = sites[tri.x].pos, pb = sites[tri.y].pos, pcn = sites[tri.z].pos;
	vec3 ca = colors[tri.x].rgb, cb = colors[tri.y].rgb, cc = colors[tri.z].rgb;
	bool flat_fill = pc.p2.w > 0.5;
	vec3 q;
	if (view == VIEW_TRIANGLES) {
		q = to_q(tri_colour(tri));
	} else if (flat_fill && tri.x != tri.y) {
		q = (ca + cb + cc) / 3.0;
		// Anti-aliasing: within half a pixel of an edge, blend with the flat colour across it.
		vec2 ga, gb, gc;
		tri_gradients(pa, pb, pcn, ga, gb, gc);
		vec3 d = vec3(lam.x / max(length(ga), 1.0e-9), lam.y / max(length(gb), 1.0e-9),
				lam.z / max(length(gc), 1.0e-9)) * h;
		int k = d.x <= d.y && d.x <= d.z ? 0 : (d.y <= d.z ? 1 : 2);
		float dk = d[k];
		if (dk < 0.5) {
			// The edge opposite corner k, as b then c round the triangle, and the corner across.
			int b = tri[(k + 1) % 3], c2 = tri[(k + 2) % 3];
			int x = across(b, c2);
			if (x >= 0) {
				vec3 qx = (colors[b].rgb + colors[c2].rgb + colors[x].rgb) / 3.0;
				q = mix(qx, q, 0.5 + dk);
			}
		}
		if (int(pc.p3.x + 0.5) != FILL_SMOOTH) {
			Fill f = triangle_fill(pa, pb, pcn, ca, cb, cc);
			f.a.rgb = q;
			f.b.zw = vec2(0.0);
			f.c = vec4(0.0);
			q = fill_styled(f, p);
		}
	} else if (int(pc.p3.x + 0.5) == FILL_SMOOTH || tri.x == tri.y) {
		q = lam.x * ca + lam.y * cb + lam.z * cc;
	} else {
		q = fill_styled(triangle_fill(pa, pb, pcn, ca, cb, cc), p);
	}
	vec3 c = from_q(q);
	float sat = pc.p1.w;
	if (sat != 1.0) {
		float l = postfx_luma(c);
		c = max(mix(vec3(l), c, sat), vec3(0.0));
	}
	float wire_px = pc.p1.y;
	if ((wire_px > 0.0 || view == VIEW_TRIANGLES) && tri.x != tri.y) {
		vec2 ga, gb, gc;
		tri_gradients(pa, pb, pcn, ga, gb, gc);
		// The distance to the nearest edge: lambda_k / |grad lambda_k| for the edge opposite k.
		float d = min(min(lam.x / max(length(ga), 1.0e-9), lam.y / max(length(gb), 1.0e-9)),
				lam.z / max(length(gc), 1.0e-9)) * h;
		float width = max(wire_px, view == VIEW_TRIANGLES ? 1.0 : 0.0);
		float on_wire = 1.0 - smoothstep(0.5 * width - 0.5, 0.5 * width + 0.5, d);
		c *= 1.0 - (view == VIEW_TRIANGLES ? 0.7 : pc.p1.z) * on_wire;
	}
	if (view == VIEW_EDGES || view == VIEW_RESIDUAL) {
		float v;
		if (view == VIEW_EDGES) {
			ivec2 fit = ivec2(pc.p2.xy);
			ivec2 s = clamp(ivec2(p * pc.p2.y), ivec2(0), fit - 1);
			v = samples[s.y * fit.x + s.x].w;
		} else {
			// The pixel's own error against the fill, as a share of a q error of 0.2.
			vec3 r = to_q(imageLoad(color, pix).rgb) - (lam.x * ca + lam.y * cb + lam.z * cc);
			v = clamp(length(r) / 0.2, 0.0, 1.0);
		}
		c = mix(c * 0.5, vec3(4.0, 0.1, 0.05), v);
	}
	if (view == VIEW_VERTICES) {
		for (int k = 0; k < 3; k++) {
			int vtx = tri[k];
			if (length(p - sites[vtx].pos) * h < 3.0) {
				vec3 mark = vec3(4.0);
				if (sites[vtx].state == SITE_DYING) {
					mark = vec3(4.0, 0.2, 0.1);
				} else if (sites[vtx].age < pc.p2.z) {
					mark = vec3(0.2, 4.0, 0.2);
				} else if (infos[vtx].x != KIND_FREE) {
					mark = vec3(0.6);
				}
				c = mark;
			}
		}
	}
	imageStore(color, pix, vec4(c, 1.0));
}
