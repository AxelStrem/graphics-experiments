// For the trial of granules (granule_test.gd): fold_kaleido() with its last levels read from a picture of them, in all three
// directions. After some folds a place is in the frame of a small copy of the whole, so one picture of the whole, of
// `granule_levels` levels, stands for what every copy holds. After sdf_folds.gdshaderinc.

// The distance, and the traps: how near the orbit came to the centre, squared, and to y = 0, and which level came nearest.
// One eighth of the cell, as the first thing a fold does is to mirror it.
uniform sampler3D granule_whole : filter_linear, repeat_disable;
uniform float granule_levels = 4.0;

float granule_copy(vec3 p, out vec4 seen) {
	p = abs(p);
	vec3 inside = min(p, vec3(1.0));
	float size = float(textureSize(granule_whole, 0).x);
	seen = textureLod(granule_whole, (inside * (size - 1.0) + 0.5) / size, 0.0);
	return max(seen.r - distance(p, inside), unit_box(p));
}

float granule_fold(vec3 p, float levels, out vec4 trap) {
	if (levels <= granule_levels + 1.0) {
		return fold_distance(p, levels, trap);
	}
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	float s = 1.0;
	int n = int(ceil(levels - granule_levels));
	float part = levels - granule_levels - float(n - 1);
	float d_prev = 0.0;
	vec4 seen;
	for (int i = 0; i < n; i++) {
		if (i == n - 1 && part < 1.0) {
			d_prev = granule_copy(p, seen) / s;
		}
		p = abs(p);
		if (p.x < p.y) p.xy = p.yx;
		p = now_rotation * p;
		if (p.x + p.y < 0.0) p.xy = -p.yx;
		if (p.x + p.z < 0.0) p.xz = -p.zx;
		if (p.y + p.z < 0.0) p.yz = -p.zy;
		p = p * fold_scale - now_offset * (fold_scale - 1.0);
		s *= fold_scale;
		note_trap(trap, p, dot(p, p), i);
	}
	float d = granule_copy(p, seen) / s;
	trap.y = min(trap.y, seen.b);
	if (seen.g < trap.w) {
		trap.zw = vec2(float(n) + seen.a, seen.g);
	}
	return part < 1.0 ? mix(d_prev, d, part) : d;
}
