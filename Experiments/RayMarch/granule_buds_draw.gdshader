// Draws the granule of granule_buds.gdshaderinc: one cell of the grid on which a bud's own buds stand, seen from straight
// above the cone's face, as rays through it find it.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

#define LIFE_BUDS
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"

// How many texels wide this one is: each of its mipmaps is drawn by itself, with the buds that a pixel as wide as its texels shows.
uniform float granule_size = 512.0;
// Draws the occlusion there instead, as life_occlusion() has it, of what is this far off, against the distance from the cone's tip.
uniform bool shading = false;
uniform float shade_reach = 0.4;

void vertex() {
	now_life = vec4(1.0, 0.0, 0.0, 0.0);
}

// How dark the seams between neighbouring buds are, and how wide, in texels: as marching has them, about as wide as a pixel
// however near one is. Too narrow for the picture's texels, they would be lost in it.
uniform float seam_dark : hint_range(0.0, 1.0) = 1.0;
uniform float seam_wide = 1.6;

// How much of a seam is at `q`: where two buds are as near. Those of a few texels only have none.
float seam(vec3 q, float fine) {
	float size = 1.0;
	float along;
	float cores = bud_cone(q, along) + 0.35 * bud_size * max(along, 0.0);
	float dark = 0.0;
	for (float level = 1.0; level < 6.0; level++) {
		float wide = size * bud_size * max(along, 0.05) / fine;
		if (wide < 3.0) {
			break;
		}
		vec4 bud;
		vec4 other;
		vec2 which;
		find_buds(q, along, bud, other, which);
		// At the rim both can be the same one.
		float edge = which.x == which.y ? FAR : 0.5 * (length(q - other.xyz) / other.w - length(q - bud.xyz) / bud.w) * bud.w * size;
		q = into_bud(q, bud, which.x, level, size);
		float d = bud_cone(q, along) * size;
		// Buds that stand apart have none: there is the core between them.
		float touch = smoothstep(0.0, 0.1 * bud_size * size, cores - (d - 0.05 * size));
		dark = max(dark, (1.0 - smoothstep(0.3 * seam_wide, seam_wide, edge / fine)) * smoothstep(3.0, 10.0, wide) * touch);
		cores = min(cores, d + 0.35 * bud_size * max(along, 0.0) * size);
	}
	return dark * seam_dark;
}

// The loop of buds() from its second level on, for a cone of length 1. life_sway is 0 here.
float inside(vec3 q, float fine, out float top) {
	float size = 1.0;
	float along;
	float d = bud_cone(q, along) - 0.05;
	float cores = FAR;
	top = 1.0 - along;
	for (float level = 1.0; level < 12.0; level++) {
		float here = buds_shown(level, size, along, fine);
		here = max(here, level_shown(0.5 * (level - ceil(bud_levels)), size * bud_size * max(along, 0.05), fine) * step(ceil(bud_levels), level));
		if (here <= 0.0) {
			break;
		}
		if (level >= bud_levels && d > bud_size * size) {
			d -= 0.4 * bud_size * size;
			break;
		}
		cores = min(cores, bud_cone(q, along) * size + 0.35 * bud_size * max(along, 0.0) * size);
		vec4 bud;
		vec4 other;
		vec2 which;
		find_buds(q, along, bud, other, which);
		q = into_bud(q, bud, which.x, level, size);
		float next = (bud_cone(q, along) - 0.05) * size;
		d = mix(d, min(next, cores), here);
		top = mix(top, next < cores ? 1.0 - along : 0.0, here);
	}
	return d;
}

void fragment() {
	// A cell in the middle of the cone, away from its rim and its tip.
	float up_it = floor(0.7 / bud_way(bud_neighbours.y).y + 0.5);
	vec2 on = UV.x * bud_way(bud_neighbours.x) + (UV.y + up_it) * bud_way(bud_neighbours.y);
	float angle = on.x / cone_slope.x;
	float along = exp(-on.y);
	vec2 outward = vec2(cos(angle), sin(angle));
	vec3 foot = vec3(outward.x * along * cone_slope.x, cone_slope.y * (1.0 - along), outward.y * along * cone_slope.x);
	vec3 up = vec3(outward.x * cone_slope.y, cone_slope.x, outward.y * cone_slope.y);
	vec3 down = vec3(outward.x * cone_slope.x, -cone_slope.y, outward.y * cone_slope.x);
	// Up along the buds, as bud_slant() of granule_buds.gdshaderinc has it: one more in height is this.
	vec2 lean = vec2(cone_slope.y, cone_slope.x + 2.0 * bud_upward);
	lean /= dot(lean, cone_slope.yx);
	vec3 climb = vec3(outward.x * lean.x, lean.y, outward.y * lean.x);
	float high = 0.8 * bud_size * along;
	vec2 a = bud_way(bud_neighbours.x);
	vec2 b = bud_way(bud_neighbours.y);
	float fine = sqrt(abs(a.x * b.y - a.y * b.x)) / granule_size * along;
	float top;
	for (int i = 0; i < 400; i++) {
		float d = inside(foot + climb * high, fine, top);
		if (d < 2e-5) {
			break;
		}
		high -= d * 0.35;
	}
	vec3 hit = foot + climb * high;
	float unused;
	vec2 k = vec2(1.0, -1.0);
	float e = max(0.5 * fine, 2e-4 * along);
	vec3 n = normalize(k.xyy * inside(hit + k.xyy * e, fine, unused) + k.yyx * inside(hit + k.yyx * e, fine, unused)
			+ k.yxy * inside(hit + k.yxy * e, fine, unused) + k.xxx * inside(hit + k.xxx * e, fine, unused) + 1e-12);
	if (shading) {
		float occ = 0.0;
		float w = 1.0;
		for (int i = 1; i <= 3; i++) {
			float h = shade_reach * along * float(i * i) / 9.0 + fine;
			occ += w * max(h - inside(hit + n * h, fine, unused), 0.0) / h;
			w *= 0.75;
		}
		// Between buds, not on the bare core.
		inside(hit, fine, top);
		COLOR = vec4(clamp(occ / 2.31, 0.0, 1.0), top > 0.0 ? seam(hit, fine) : 0.0, 0.0, 1.0);
	} else {
		COLOR = vec4(high / along, dot(n, vec3(-outward.y, 0.0, outward.x)), dot(n, down), top);
	}
}
