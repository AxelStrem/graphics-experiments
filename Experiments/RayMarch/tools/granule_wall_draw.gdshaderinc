// For the trial of granules (granule_test.gd): draws a patch of a wall's real surface, seen straight on, as how much deeper it lies
// than the wall with only its coarse levels, and what its colours are made of. After what raymarch_body.gdshaderinc has before
// its vertex(); the test script puts that before it.

// The middle of the patch, its two sides and its outward normal, in the solid's own units, and how wide it is.
uniform vec3 patch_middle;
uniform mat3 patch_axes;
uniform float patch_wide;
uniform float coarse_levels;
uniform float fine_levels;
// The deepest that is kept.
uniform float granule_depth;
uniform bool coloring = false;

float patch_march(vec3 from, vec3 rd, float levels, float eps, out float ds, out vec4 trap, out int used) {
	float t = 0.0;
	used = 0;
	for (int i = 0; i < 200; i++) {
		float d = carved_distance(from + rd * t, levels, eps, ds, trap);
		used = i + 1;
		if (d < eps || t > 4.0 * granule_depth) {
			break;
		}
		t += min(d * 0.8, cell_exit(from + rd * t, rd));
	}
	return t;
}

void fragment() {
	vec2 on = (UV - 0.5) * patch_wide;
	vec3 rd = -patch_axes[2];
	vec3 from = patch_middle + patch_axes[0] * on.x + patch_axes[1] * on.y + patch_axes[2] * granule_depth;
	float eps = 0.25 * patch_wide * abs(dFdx(UV.x));
	float ds;
	vec4 trap;
	int used;
	float coarse = patch_march(from, rd, coarse_levels, eps, ds, trap, used);
	float fine = patch_march(from, rd, fine_levels, eps, ds, trap, used);
	vec3 hit = from + rd * fine;
	if (coloring) {
		COLOR = vec4(min(trap.w, 4.0), trap.y, trap.z + clamp(float(used) / 200.0, 0.0, 0.99), -ds);
	} else {
		vec2 k = vec2(1.0, -1.0);
		float e = 2.0 * eps;
		vec3 n = normalize(k.xyy * carved(hit + k.xyy * e, fine_levels) + k.yyx * carved(hit + k.yyx * e, fine_levels)
				+ k.yxy * carved(hit + k.yxy * e, fine_levels) + k.xxx * carved(hit + k.xxx * e, fine_levels) + 1e-12);
		float occ = 0.0;
		float w = 1.0;
		for (int i = 1; i <= 4; i++) {
			float h = granule_depth * float(i * i) / 16.0 + eps;
			occ += w * max(h - carved(hit + n * h, fine_levels), 0.0) / h;
			w *= 0.75;
		}
		COLOR = vec4(clamp(fine - coarse, -granule_depth, granule_depth), dot(n, patch_axes[0]), dot(n, patch_axes[1]), clamp(occ / 2.73, 0.0, 1.0));
	}
}
