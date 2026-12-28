// The distance to a cone of buds that reads one picture of a bud in place
// of the loop over ever smaller ones in buds() (sdf_life.gdshaderinc). After sdf_life and life_pose, with LIFE_BUDS.
//
// Seen on the unrolled cone, by the angle round it and the logarithm of the way from its tip, all buds stand on a grid
// and look the same, as every one is the same cone of buds again, only smaller. So the picture is one cell of that grid
// (granule_buds_draw.gdshader): how far the surface stands off the cone against the distance from its tip, its slope, and
// how near a bud's tip it is. It repeats without a seam, also where the angle comes round.

uniform sampler2D granule : filter_linear_mipmap, repeat_enable;
// The occlusion within the picture, and the seams between its buds; what shades from farther off is asked of the distance, so many times of the three.
uniform sampler2D granule_shade : filter_linear_mipmap, repeat_enable;
uniform int granule_asks = 1;
uniform float granule_reach = 0.12;
// The part of the way down to the picture's height to step: it is measured along the cone's normal, not to the nearest place.
uniform float granule_step = 0.6;
// The highest place in the picture, in its own units.
uniform float granule_most = 0.2;
// Where one of its texels is wider than so many pixels, a bud's own buds are found by their formula, and the picture is read for those.
uniform float granule_blur = 1.5;

// How dark the seams between buds are.
uniform float granule_seam = 0.6;

vec3 bud_axis(vec4 bud, out vec3 across, out vec3 third) {
	vec2 outward = normalize(bud.xz + 1e-6);
	vec2 lean = normalize(vec2(cone_slope.y, cone_slope.x + 2.0 * bud_upward));
	vec3 up = vec3(outward.x * lean.x, lean.y, outward.y * lean.x);
	across = normalize(cross(up, vec3(-outward.y, 0.0, outward.x)));
	third = cross(across, up);
	return up;
}

// into_bud() at rest, with the axes it turns to.
vec3 into_still_bud(vec3 p, vec4 bud, float breath, inout float size, out mat3 axes) {
	float small = bud.w * bud_size * breath;
	vec3 across;
	vec3 third;
	vec3 up = bud_axis(bud, across, third);
	axes = mat3(across, up, third);
	float to_unit = small / cone_slope.x;
	size *= to_unit;
	return (p - bud.xyz - up * bud_out * small) * axes / to_unit + vec3(0.0, 0.35, 0.0);
}

// A place on the unrolled cone in cells of the grid of its buds.
vec2 bud_cell(vec2 on, out float texel) {
	vec2 a = bud_way(bud_neighbours.x);
	vec2 b = bud_way(bud_neighbours.y);
	float area = a.x * b.y - a.y * b.x;
	texel = sqrt(abs(area)) / float(textureSize(granule, 0).x);
	return vec2(on.x * b.y - on.y * b.x, a.x * on.y - a.y * on.x) / area;
}

// The buds lean up from the cone, and the picture is seen along them, or it would not see under them: how much nearer to the
// tip a place is than the one below it on the cone, against its height.
float bud_slant() {
	vec2 lean = vec2(cone_slope.y, cone_slope.x + 2.0 * bud_upward);
	return -dot(lean, vec2(cone_slope.x, -cone_slope.y)) / dot(lean, cone_slope.yx);
}

// Whether the bud that a place in the grid belongs to is one that find_buds() leaves out, as it would hang over the rim.
bool no_bud(vec2 cell) {
	vec2 a = bud_way(bud_neighbours.x);
	vec2 b = bud_way(bud_neighbours.y);
	vec2 low = floor(cell);
	float nearest = FAR;
	float number = 0.0;
	for (int k = 0; k < 4; k++) {
		vec2 corner = low + vec2(float(k & 1), float(k >> 1));
		vec2 off = (cell - corner).x * a + (cell - corner).y * b;
		if (dot(off, off) < nearest) {
			nearest = dot(off, off);
			number = dot(corner, bud_neighbours);
		}
	}
	return number < floor(0.1 / bud_step) - 0.5;
}

// The distance to a cone of buds of length 1, in its frame, from the picture. `seen` is the picture there and `fine` a pixel's width.
float granule_cone(vec3 q, float fine, out vec4 seen, out vec3 place) {
	vec2 r = vec2(length(q.xz), cone_slope.y - q.y);
	float along = dot(r, cone_slope);
	float off = r.x * cone_slope.y - r.y * cone_slope.x;
	// The buds next to its rim reach over that.
	float over = 1.0 + 0.5 * bud_size;
	float at = clamp(along + max(off, -0.4 * bud_size * along) * bud_slant(), 0.02, over);
	seen = vec4(0.0);
	place = vec3(0.0);
	float room = off - at * granule_most;
	float beyond = max(along - over, -along);
	if (room > 0.5 * at * granule_most) {
		return length(vec2(room, max(beyond, 0.0)));
	}
	float texel;
	vec2 cell = bud_cell(vec2(atan(q.z, q.x) * cone_slope.x, -log(at)), texel);
	place = vec3(cell, max(log2(max(fine / (texel * at), 1e-3)), 0.0));
	// Those left out are within a tenth of the rim, and what belongs to them half a cell further in.
	if (at > 0.9 - 0.6 * texel * float(textureSize(granule, 0).x) && no_bud(cell)) {
		// The core that buds() has under them, up to the rim. Not too far at once: there may be a bud beside.
		place.z = -1.0;
		float unused;
		return min(bud_cone(q, unused) + 0.35 * bud_size * max(along, 0.0), 0.35 * bud_size);
	}
	seen = textureLod(granule, cell, place.z);
	// Over the rim there are buds, but nothing between them.
	if (seen.x < -0.2 * bud_size) {
		beyond = max(along - 1.0, -along);
	}
	float d = off - at * seen.x;
	return max(max(room, d * granule_step), beyond);
}

// As buds(), and the normal there if it is asked for.
float granule_buds(vec3 p, float footprint, float near, bool ask, out vec4 trap, out vec4 at, out vec3 n, out float occ, out float dark) {
	p /= cone_length;
	n = vec3(0.0, 1.0, 0.0);
	occ = 0.5;
	dark = 0.0;
	trap = vec4(BODY, 0.0, FAR, 0.0);
	at = vec4(0.0, 0.0, 0.75, 0.0);
	float along;
	float plain = bud_cone(p, along);
	if (plain > 0.6 * bud_size) {
		return (plain - bud_size * 0.5) * cone_length;
	}
	float core = plain + 0.35 * bud_size * max(along, 0.0);
	vec4 pair[2];
	vec2 numbers;
	find_buds(p, along, pair[0], pair[1], numbers);
	float fine = (near < FAR * 0.5 ? near : footprint) / cone_length;
	float best = core;
	int its = -1;
	vec4 its_seen = vec4(0.0);
	vec3 its_place = vec3(0.0);
	mat3 its_axes = mat3(1.0);
	vec3 its_shade = vec3(0.0);
	// What lies between the buds has the colours of the nearest.
	trap.y = hash4(own_seed() + uint(numbers.x)).x;
	trap.w = 1.0 - pair[0].w;
	at.x = numbers.x;
	at.z = 0.0;
	for (int k = 0; k < 2; k++) {
		float number = k == 0 ? numbers.x : numbers.y;
		float size = 1.0;
		mat3 axes;
		float breath = (1.0 + life_sway * sin(now_life.y - number * bud_step * 4.0)) * mix(0.35, 1.0, now_life.x);
		vec3 q = into_still_bud(p, pair[k], breath, size, axes);
		float inner;
		float of_bud = bud_cone(q, inner) * size;
		if (of_bud - 0.5 * bud_size * size > best) {
			continue;
		}
		float cores = FAR;
		// Closer up, down to the bud whose picture is fine enough.
		for (int level = 0; level < 4; level++) {
			float a = bud_way(bud_neighbours.x).x * bud_way(bud_neighbours.y).y - bud_way(bud_neighbours.x).y * bud_way(bud_neighbours.y).x;
			if (sqrt(abs(a)) / float(textureSize(granule, 0).x) * max(inner, 0.05) * size < granule_blur * fine || of_bud > 0.5 * bud_size * size) {
				break;
			}
			cores = min(cores, of_bud + 0.35 * bud_size * max(inner, 0.0) * size);
			vec4 bud;
			vec4 other;
			vec2 which;
			find_buds(q, inner, bud, other, which);
			mat3 turned;
			q = into_still_bud(q, bud, 1.0, size, turned);
			axes = axes * turned;
			of_bud = bud_cone(q, inner) * size;
		}
		vec4 seen;
		vec3 place;
		float d = granule_cone(q, fine / size, seen, place) * size;
		if (min(d, cores) < best) {
			best = min(d, cores);
			its = d < cores ? k : 2;
			its_seen = seen;
			its_place = q;
			its_axes = axes;
			its_shade = place;
			trap.y = hash4(own_seed() + uint(number)).x;
			trap.w = 1.0 - pair[k].w;
			at.x = number;
			at.z = d < cores ? seen.w : 0.0;
		}
	}
	if (ask) {
		if ((its == 0 || its == 1) && its_shade.z >= 0.0) {
			vec2 shade = textureLod(granule_shade, its_shade.xy, its_shade.z).rg;
			occ = shade.r;
			dark = granule_seam * shade.g;
		}
		vec3 q = its < 0 ? p : its_place;
		vec2 outward = normalize(q.xz + 1e-6);
		vec3 up = vec3(outward.x * cone_slope.y, cone_slope.x, outward.y * cone_slope.y);
		vec3 down = vec3(outward.x * cone_slope.x, -cone_slope.y, outward.y * cone_slope.x);
		vec2 slope = its < 0 || its == 2 ? vec2(0.0) : its_seen.yz;
		n = up * sqrt(max(1.0 - dot(slope, slope), 0.0)) + vec3(-outward.y, 0.0, outward.x) * slope.x + down * slope.y;
		n = normalize(its < 0 ? n : its_axes * n);
	}
	return best * cone_length;
}

float granule_distance(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	vec3 n;
	float occ;
	float dark;
	return granule_buds(p, footprint, near, false, trap, at, n, occ, dark);
}

// In place of life_normal() and life_occlusion(), which ask the distance seven times.
// `dark` is how much of the light is lost in a seam.
vec3 granule_look(vec3 hit, float eps, float detail, float near, out float occ, out float dark) {
	vec4 trap;
	vec4 at;
	vec3 n;
	float s = life_scale * max(grown, 1e-3);
	hit.y += hull_half.y;
	granule_buds(hit / s, detail, near, true, trap, at, n, occ, dark);
	// The farthest of the three that life_occlusion() asks, with its weight there: the picture knows nothing of the buds beside its own.
	float left = 1.0;
	float w = 0.5625 / 2.3125;
	float more = 0.0;
	for (int i = 3; i > 3 - granule_asks; i--) {
		float h = granule_reach * s * float(i * i) / 9.0 + eps;
		vec3 unused;
		float no;
		float none;
		more += w * max(h - granule_buds((hit + n * h) / s, detail, FAR, false, trap, at, unused, no, none) * s, 0.0) / h;
		left -= w;
		w /= 0.75;
	}
	occ = clamp(occ * left + more, 0.0, 1.0);
	return n;
}
