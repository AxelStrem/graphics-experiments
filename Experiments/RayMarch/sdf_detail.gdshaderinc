// Ever finer detail on what sdf_tree.gdshaderinc and sdf_life.gdshaderinc draw, for a camera a
// step away or less. Included by both, after their hash4() and FAR.
//
// What a tree or a creature shows otherwise is one number for all of it, so that its shadow has
// the same. These levels go by `fine` instead: a pixel's width at the place itself, which differs
// for each step of each ray. They repeat the shape they grow on, smaller and smaller, and
// each grows out of nothing as the pixels get small enough for it, so none pops up. The shadow
// and the occlusion leave them out, by a `fine` of FAR: they are all smaller than the distance
// that the shadow starts behind the surface.
//
// They are only asked for close to what they grow on. Further off, the distance to that less the
// most that they stand out is a safe one.

// How many levels there are; 0 for none.
uniform float detail_levels : hint_range(0.0, 4.0) = 3.0;

// How much of a level is there whose parts are `size` long, where a pixel is `fine` wide.
float level_shown(float level, float size, float fine) {
	if (detail_levels <= 0.0) {
		return 0.0;
	}
	return clamp(detail_levels - level, 0.0, 1.0) * (1.0 - smoothstep(0.07, 0.2, fine / size));
}

// The needles on a needle, and those on them, each level at another angle. `p` is in the needle's
// frame: x along it from 0 to `len`. `tip` is 1 at the tip of one of them.
float needle_twigs(vec3 p, float len, float fine, float seed, out float tip) {
	const float COUNT = 5.0;
	const float WIDE = TAU / COUNT;
	float d = FAR;
	tip = 0.0;
	for (float level = 0.0; level < 4.0; level++) {
		float most = 0.16 * len;
		float shown = level_shown(level, most, fine);
		if (shown <= 0.0) {
			break;
		}
		float across = length(p.yz);
		float away = length(vec2(p.x - clamp(p.x, 0.0, len), across));
		if (away > 2.0 * most * shown) {
			d = min(d, away - most * shown);
			break;
		}
		vec2 out_along = mod(level, 2.0) < 0.5 ? vec2(0.6, 0.8) : vec2(0.82, 0.5724);
		// Cells along it, slanted as they stand, whose places do not move as they grow.
		float gap = 0.3 * most;
		float n = clamp(round((p.x - across * out_along.x / out_along.y) / gap), 1.0, floor(len / gap));
		float place = n * gap / len;
		// Short at the foot, where the next needle is near.
		float size = most * shown * min(1.0, 2.5 * place) * (1.0 - 0.45 * place);
		float angle = atan(p.z, p.y) + n * 2.4 + seed;
		angle -= round(angle / WIDE) * WIDE;
		vec3 q = vec3(p.x - n * gap, across * cos(angle), across * sin(angle));
		p = vec3(dot(q.xy, out_along), q.y * out_along.x - q.x * out_along.y, q.z);
		float along = clamp(p.x, 0.0, size);
		float needle = length(vec3(p.x - along, p.yz)) - 0.05 * size * (1.2 - along / size);
		if (needle < d) {
			d = needle;
			tip = along / size;
		}
		len = size;
		seed += n * 1.7 + 1.0;
	}
	return d;
}

// The veins of a leaf and the bulging cells between them, cut again by finer veins across, and so
// on: how far they stand out, at most LEAF_CELLS of `spacing`. `a` counts the first veins, which
// are `spacing` apart, and `b` is the place along them. `vein` is 1 on one, and `tint` a random
// number of the cell.
const float LEAF_CELLS = 0.12;

float leaf_cells(float a, float spacing, float b, float fine, uint id, out float vein, out float tint) {
	float high = 0.0;
	float inside = 1.0;
	vein = 0.0;
	tint = 0.5;
	// Each is only half as large as the last, so two make one of detail_levels; and they are smaller
	// from the start than what else grows, so there are two more.
	for (float level = -1.0; level < 4.0; level += 0.5) {
		float shown = level_shown(max(level, 0.0), 0.6 * spacing, fine);
		if (shown <= 0.0) {
			break;
		}
		float n = floor(a);
		float f = a - n;
		float line = 1.0 - smoothstep(0.0, 0.17, min(f, 1.0 - f));
		high += shown * inside * spacing * (0.06 * line + 0.2 * f * (1.0 - f));
		vein = max(vein, shown * inside * line);
		// What is in the cell ends at its sides, as the next cell's is another.
		inside *= 1.0 - line;
		id = id * 31u + uint(int(n) + 4096);
		vec4 h = hash4(id);
		tint = mix(tint, h.x, 0.5 * shown);
		float next = spacing * (0.42 + 0.2 * h.y);
		// The veins across it are bent a little, each cell's its own way.
		a = b / next + h.z + 2.4 * (h.w - 0.5) * f * (1.0 - f);
		b = f * spacing;
		spacing = next;
	}
	return high;
}

// How far the edge of a leaf is cut in at `x` along it: teeth `spacing` long that point to its
// tip, with teeth on them.
float leaf_teeth(float x, float spacing, float fine) {
	float cut = 0.0;
	for (float level = 0.0; level < 4.0; level++) {
		float shown = level_shown(level, spacing, fine);
		if (shown <= 0.0) {
			break;
		}
		float f = fract(x / spacing);
		cut += shown * 0.3 * spacing * (1.0 - min(f / 0.7, (1.0 - f) / 0.3));
		spacing *= 0.23;
	}
	return cut;
}

// Both for a leaf in its plane, from the origin to (long, 0): how far its edge is cut in, and how
// far its face stands out, at most LEAF_CELLS * LEAF_VEINS * long.
const float LEAF_VEINS = 0.09;

vec2 leaf_detail(vec2 p, float long, float fine, uint id, out float vein, out float tint) {
	float u = clamp(p.x / long, 0.0, 1.0);
	float cut = leaf_teeth(p.x, 0.065 * long, fine) * smoothstep(0.0, 0.6, 4.0 * u * (1.0 - u));
	float spacing = LEAF_VEINS * long;
	float side = abs(p.y);
	float high = leaf_cells((p.x - 0.7 * side) / spacing, spacing, side, fine, id * 2u + uint(p.y > 0.0), vein, tint);
	return vec2(cut, high);
}
