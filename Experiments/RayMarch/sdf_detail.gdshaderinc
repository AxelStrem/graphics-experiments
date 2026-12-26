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
// most that they stand out is a safe one. Bark is cut inwards instead, so there the plain distance is.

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

// Bark: how its cracks run, for bark_cut().
struct Bark {
	// A plate's width in metres, where the wood is as thick as at its foot, and its length against that.
	float cell;
	float long;
	// How deep the cracks are against the wood's radius, and how wide to one side against a plate.
	float depth;
	float crack;
	// From 0, plates with cracks all round, to 1, thin lines across smooth bark.
	float lines;
	// How far the plates wind round the wood on their way up.
	float twist;
};

// The most that is cut away, for each unit of depth.
const float BARK_MOST = 1.6;
// What a distance to cut wood is multiplied by, as the sides of a crack are steep.
const float BARK_STEEP = 0.5;

// Where the crack number `k` runs that leads along the wood: they swing to both sides, each its own way,
// so that the ridges between them get wide and narrow, and seem to be woven.
float bark_edge(float k, float along, vec4 h) {
	along *= 0.6 + 0.5 * h.z;
	return k + 0.21 * sin(along + h.x * TAU) + 0.12 * sin(2.3 * along + h.y * TAU) + 0.05 * sin(5.9 * along + h.w * TAU);
}

// How much of the wood is cut away at `at`, the angle round it and the way along it: plates with
// cracks between them, which are cut again by finer cracks, and so on. `thick` is the wood's radius
// there and `foot` one that is the same for all of the branch: a whole number of plates goes round,
// so they close. `share` is less than 1 where another branch is near.
// `look`: how deep in a crack it is, a random number of the plate, and how much of the bark is there.
float bark_cut(Bark kind, vec2 at, float thick, float foot, float share, float fine, uint id, out vec3 look) {
	look = vec3(0.0, 0.5, 0.0);
	share *= smoothstep(0.01, 0.03, thick);
	float count = max(round(TAU * foot / kind.cell), 4.0);
	float size = TAU * foot / count;
	float least = min(kind.long, 1.0);
	float wide = thick / foot;
	float depth = min(kind.depth * thick, 0.25 * size * least * min(wide, 1.0));
	float a = (at.x / TAU + 0.5) * count + kind.twist * at.y / size;
	float y = at.y;
	float cut = 0.0;
	float inside = share;
	float weight = 1.0;
	// Each is about a third of the last, so two make one of detail_levels, as in leaf_cells().
	for (float level = 0.0; level < 4.0; level += 0.5) {
		float shown = level_shown(level, size * least, fine);
		if (shown <= 0.0 || inside <= 0.0) {
			break;
		}
		if (level == 0.0) {
			look.z = shown;
		}
		// The cracks to both sides. They swing by less than half a plate, so these are the nearest.
		float along = 3.8 * y / (size * max(kind.long, 3.0));
		float k = round(a);
		float k_id = level == 0.0 ? mod(k, count) : k;
		vec4 h = hash4(id * 31u + uint(int(k_id) + 4096));
		float left = bark_edge(k, along, h);
		float right;
		if (a >= left) {
			float next_id = level == 0.0 ? mod(k + 1.0, count) : k + 1.0;
			right = bark_edge(k + 1.0, along, hash4(id * 31u + uint(int(next_id) + 4096)));
		} else {
			right = left;
			k_id = level == 0.0 ? mod(k - 1.0, count) : k - 1.0;
			h = hash4(id * 31u + uint(int(k_id) + 4096));
			left = bark_edge(k - 1.0, along, h);
		}
		float side = min(a - left, right - a) * size * wide;
		// And those across it.
		float tall = size * kind.long;
		float b = y / tall + h.z * 7.0 + (h.w - 0.5) * 0.8 / max(kind.long, 1.0) * (a - left);
		float row = floor(b);
		float g = b - row;
		float to_end = min(g, 1.0 - g) * tall;
		id = id * 31u + uint(int(k_id) + 4096) * 61u;
		float strong = hash4(id + uint(int(round(b)) + 8192) * 7u).x;
		strong = mix(smoothstep(-0.1, 0.9, strong), smoothstep(0.3, 0.7, strong), kind.lines);
		id += uint(int(row) + 8192);
		vec4 own = hash4(id);
		// Where the wood gets thin the plates get narrow, and so do their cracks.
		float beside = kind.crack * size * min(wide, 1.0);
		float side_line = 1.0 - smoothstep(0.0, beside, side);
		float end_line = 1.0 - smoothstep(0.0, kind.crack * size * least, to_end);
		float line = max(side_line * (1.0 - kind.lines), end_line * strong * (1.0 - kind.lines * side_line));
		// What is on a plate ends at its sides, as the next one's is another. That is on the floor of
		// the cracks, so that finer ones run down their walls.
		float plate = smoothstep(0.0, 0.5 * beside, side) * smoothstep(0.0, 0.5 * kind.crack * size * least, to_end);
		cut += shown * inside * depth * (line + 0.25 * own.x * plate);
		look.x += shown * inside * weight * line;
		look.y = mix(look.y, own.y, 0.6 * shown * inside * plate * weight);
		inside *= plate;
		weight *= 0.75;
		float next = 0.36 * size;
		a = (a - left) * size / next;
		y = g * tall;
		size = next;
		depth *= 0.36;
	}
	look.x = min(look.x, 1.0);
	return cut;
}

// The distance to wood with that cut into it. The cracks only go inwards, so the plain wood is
// never further off than what is left of it. `place` is seen from the wood, which grows along y.
float barked(float wood, Bark kind, vec3 place, float thick, float foot, float share, float fine, uint id, out vec3 look) {
	look = vec3(0.0, 0.5, 0.0);
	if (wood > BARK_MOST * kind.depth * thick || fine > 0.2 * kind.cell || share <= 0.0 || thick <= 0.01 || kind.depth <= 0.0 || detail_levels <= 0.0) {
		return wood;
	}
	return max(wood, BARK_STEEP * (wood + bark_cut(kind, vec2(atan(place.z, place.x), place.y), thick, foot, share, fine, id, look)));
}

#ifdef LIFE_CREATURE
// Warts or suckers in the cells of a skin, with smaller ones on each, and so on: how far they
// stand out, at most SKIN_CELLS of `size`, a cell's width. `g` counts the cells along and round, from 0
// round it so that they close. `dish` makes a sucker with a ring round its hollow out of a round wart.
// `light` is more than 0 on what is raised and less between, and about 0 in the mean.
//
// The cells on one go round its middle and towards it, by the logarithm of the distance, which keeps
// them square: they get smaller without end, and close round it too.
const float SKIN_CELLS = 0.18;

float skin_cells(vec2 g, float size, float dish, float fine, uint id, out float light) {
	const float AROUND = 8.0;
	const float MEAN = 0.35;
	float high = 0.0;
	float inside = 1.0;
	light = 0.0;
	for (float level = 0.0; level < 4.0; level++) {
		float shown = level_shown(level, size, fine);
		if (shown <= 0.0) {
			break;
		}
		vec2 n = floor(g);
		id = id * 31u + uint(int(n.x) + 4096) * 61u + uint(int(n.y) + 64);
		vec4 h = hash4(id);
		float radius = 0.36 + 0.12 * h.x;
		vec2 off = g - n - 0.5 - (h.yz - 0.5) * 2.0 * (0.49 - radius);
		float away = length(off);
		float x = away / radius;
		// All of it is 0 at a wart's edge, with what is on it: the next cell's are others.
		float k = max(1.0 - x * x, 0.0);
		float raised = k * k * mix(1.0, 6.75 * x * x, dish);
		high += shown * inside * size * (level < 0.5 ? 0.13 : 0.1) * raised;
		light += shown * inside * (raised - MEAN);
		if (k <= 0.0) {
			break;
		}
		inside *= k;
		g = vec2(-log(max(x, 1e-5)) * AROUND / TAU + h.w, (atan(off.y, off.x) / TAU + 0.5) * AROUND);
		size *= away * TAU / AROUND;
	}
	return high;
}

// Small arms on an arm, and on those. `g` counts the cells as above, `size` is one's width, `high`
// how far `p` is above the skin and `thick` the arm's radius there. They stand out SMALL_ARMS of
// `size` at most, less by `share`, and curl by `phase`. There are `around` cells round the arm. `tip` is 1 at the tip of one.
const float SMALL_ARMS = 1.15;

float small_arms(vec2 g, float size, float high, float thick, float share, float around, float phase, float fine, uint id, out float tip) {
	tip = 0.0;
	float shown = level_shown(0.0, size, fine);
	if (shown <= 0.0) {
		return FAR;
	}
	// The nearest of the four round this place. Those further off are half a cell away at least.
	float d = FAR;
	vec3 p = vec3(0.0);
	vec4 h = vec4(0.0);
	float len = 0.0;
	uint own_id = id;
	vec2 corner = floor(g - 0.5);
	for (int k = 0; k < 4; k++) {
		vec2 n = corner + vec2(float(k & 1), float(k >> 1));
		vec2 f = g - n - 0.5;
		// Round it, the last cell is next to the first.
		float round_it = n.y < 0.0 ? n.y + around : (n.y >= around ? n.y - around : n.y);
		uint this_id = id * 31u + uint(int(n.x) + 4096) * 61u + uint(int(round_it) + 64);
		vec4 of_this = hash4(this_id);
		// The cells round it open like a fan.
		float turn = f.y * TAU / around;
		vec3 q = vec3((high + thick) * cos(turn) - 0.95 * thick, f.x * size, (high + thick) * sin(turn));
		float its = SMALL_ARMS * size * shown * share * (0.65 + 0.35 * of_this.x);
		float away = length(vec3(q.x - clamp(q.x, 0.0, its), q.yz));
		if (away < d) {
			d = away;
			p = q;
			h = of_this;
			len = its;
			own_id = this_id;
		}
	}
	id = own_id;
	if (len <= 1e-3 * size) {
		return FAR;
	}
	d = 0.4 * size;
	for (float level = 0.0; level < 4.0; level++) {
		float across = length(p.yz);
		// It curls over by its own, but not out of its cell.
		float up = clamp(p.x / len, 0.0, 1.0);
		float angle = h.y * TAU + 0.6 * sin(phase + h.z * TAU);
		p.yz -= (level < 0.5 ? 0.26 : 0.12) * len * up * up * vec2(cos(angle), sin(angle));
		float wide = len * (0.1 - 0.065 * up);
		float own = length(vec3(p.x - clamp(p.x, 0.0, len), p.yz)) - wide;
		if (own < d) {
			d = own;
			tip = up;
		}
		float next = 0.3 * len;
		shown = level_shown(level + 1.0, next, fine);
		if (shown <= 0.0 || own > 2.0 * next) {
			d = shown > 0.0 ? min(d, own - next) : d;
			break;
		}
		// As the needles on a needle are, in rings that turn from one to the next.
		float gap = 0.13 * len;
		float ring = clamp(round(p.x / gap), 2.0, 7.0);
		float round_it = atan(p.z, p.y) + ring * 2.4 + h.w * TAU;
		float which = round(round_it * 5.0 / TAU);
		round_it -= which * TAU / 5.0;
		across = length(p.yz);
		p = vec3(across * cos(round_it), p.x - ring * gap, across * sin(round_it));
		id = id * 31u + uint(int(ring) * 8 + int(which) + 4);
		h = hash4(id);
		len = next * shown * (1.0 - 0.6 * ring * gap / len);
	}
	return d;
}
#endif
