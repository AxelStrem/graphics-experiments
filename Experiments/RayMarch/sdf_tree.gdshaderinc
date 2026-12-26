// Trees: a broad-leaved one (TREE_BROAD) by folds, and a conifer (TREE_FIR) by repeating space.
// Included by raymarch_tree.gdshaderinc. In metres, the root at the origin, y up.
//
// The folds of a wall mirror space, and all their copies are the same: a tree made so looks
// like a kaleidoscope. Here space is cut into wedges round each branch, one for each branch
// that grows from it, and turned, not mirrored, into the wedge a point is in. The wedges
// passed on the way make a number that names the branch, from which its angle, length and bend
// are drawn. So a few steps lead to one of thousands of twigs, all different.
//
// The price is that the distance is only right inside the wedge: beyond its sides the next
// one's branch may be nearer. So `trap.z` gives how far the ray can go before it leaves the
// wedges and the leaves' cells it is in, and the march never takes a longer step.

struct Tree {
	// The ray's direction, for trap.z.
	vec3 rd;
	// The levels of branches, a fraction: the last level's twigs come in one by one.
	float levels;
	// The leaves' size and thickness against the preset's: with fewer twigs they are larger.
	float leaf;
	// From 0, needles one by one, to 1, a plain coat round the twig (TREE_FIR).
	float coat;
	// A pixel's width at the place itself, for the levels of sdf_detail.gdshaderinc; FAR for none.
	float fine;
};

uniform float trunk_length = 2.6;
uniform float trunk_radius = 0.2;
// How much wider the trunk is at the ground.
uniform float root_flare = 0.7;
// Out of the twigs' own randomness, from 0, all the same, on.
uniform float variety : hint_range(0.0, 1.0) = 0.7;

// The leaves' length and width, how far apart their whorls of three sit, and how they
// stand off the twig, in radians.
uniform float leaf_size = 0.11;
uniform float leaf_width = 0.3;
uniform float leaf_gap = 0.06;
uniform float leaf_tilt = 0.6;
uniform float leaf_droop = 0.35;

// Wind, worked out once a frame in vertex(): how far the top leans, by x and z, and the
// swinging branches' and the fluttering leaves' phase.
varying flat vec4 now_wind;
varying flat uint now_seed;
// How far a thin branch swings, and a leaf turns, in radians.
uniform float wind_swing = 0.03;
uniform float wind_flutter = 0.25;
uniform float tree_height = 9.0;

// The tangent and cosine of leaf_tilt, from vertex().
varying flat vec2 leaf_slant;

const float FAR = 1e9;

// Four random numbers for a branch, a leaf or a corner of a grid, of 256 values each.
vec4 hash4(uint n) {
	n = n * 1597334673u + 1013904223u;
	n ^= n >> 15u;
	n *= 2246822519u;
	n ^= n >> 13u;
	n *= 3266489917u;
	n ^= n >> 16u;
	return unpackUnorm4x8(n);
}

#include "res://Experiments/RayMarch/sdf_detail.gdshaderinc"

// The cracks in the bark of the trunk and the thicker branches: see Bark in sdf_detail.gdshaderinc.
uniform float bark_cell = 0.075;
uniform float bark_long = 4.0;
uniform float bark_relief : hint_range(0.0, 0.2) = 0.1;
uniform float bark_crack : hint_range(0.02, 0.5) = 0.25;
uniform float bark_lines : hint_range(0.0, 1.0) = 0.0;
uniform float bark_twist = 0.0;

Bark bark_kind() {
	return Bark(bark_cell, bark_long, bark_relief, bark_crack, bark_lines, bark_twist);
}

// The number that all of a tree is drawn from: `which` is one of several of a preset.
uint seed_of(int preset_seed, uint which) {
	return (uint(preset_seed) + which) * 7907u + 1u;
}

float smooth_min(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

// `p` turned so that the direction `to` becomes +x: all the turning here is done without
// asking for sines, which would take most of the time.
vec2 turned(vec2 p, vec2 to) {
	return vec2(dot(p, to), p.y * to.x - p.x * to.y);
}

// A direction out of two random numbers.
vec2 any_way(vec2 h) {
	h = h * 2.0 - 1.0;
	return h * inversesqrt(max(dot(h, h), 1e-6)) + vec2(0.0, 1e-6);
}

// The cosine and sine of `angle`, from -2 to 2 radians or so and there within 2%.
vec2 lean(float angle) {
	float t = angle * (0.5 + angle * angle * 0.0475);
	return vec2(1.0 - t * t, 2.0 * t) / (1.0 + t * t);
}

// The cosine and sine of a wedge's width, and of half of it, for `count` of them all round.
vec4 wedge(float count) {
	return vec4(cos(TAU / count), sin(TAU / count), cos(PI / count), sin(PI / count));
}

// How far a ray may go from `off`, the way to a plane, if it comes closer by `speed`.
float to_plane(float off, float speed) {
	return speed < 0.0 ? max(off, 0.0) / max(-speed, 1e-6) : FAR;
}

// Which of the `count` wedges round y `p` is in: its number, and in `to` the direction of its
// middle. The first one's middle is `first`.
float find_wedge(vec2 p, float count, vec4 wide, vec2 first, out vec2 to) {
	to = first;
	vec2 way = first;
	float most = dot(p, first);
	float which = 0.0;
	for (float j = 1.0; j < count; j++) {
		way = vec2(way.x * wide.x - way.y * wide.y, way.x * wide.y + way.y * wide.x);
		float along = dot(p, way);
		if (along > most) {
			most = along;
			which = j;
			to = way;
		}
	}
	return which;
}

// The same for three wedges.
float find_third(vec2 p, vec2 first, out vec2 to) {
	vec2 q = turned(p, first);
	if (abs(q.y) <= 1.7320508 * q.x) {
		to = first;
		return 0.0;
	}
	float side = q.y < 0.0 ? -0.8660254 : 0.8660254;
	to = vec2(-0.5 * first.x - side * first.y, side * first.x - 0.5 * first.y);
	return q.y < 0.0 ? 2.0 : 1.0;
}

const vec4 THIRD = vec4(-0.5, 0.8660254, 0.5, 0.8660254);

// How far the ray may go in a wedge whose middle is +x: to one of its sides, which are planes
// through the axis.
float leaves_wedge(vec2 p, vec2 rd, vec4 wide) {
	return min(to_plane(p.x * wide.w + p.y * wide.z, rd.x * wide.w + rd.y * wide.z),
			to_plane(p.x * wide.w - p.y * wide.z, rd.x * wide.w - rd.y * wide.z));
}

// One leaf of a cluster round a twig along y from 0 to `len`: cells along the twig, slanted as
// the leaves stand, and wedges round it. A cell holds one leaf, so its neighbours are never
// looked at: `way_out` ends the step at its sides.
float leaves(vec3 p, vec3 rd, float len, float size, float fine, uint id, inout float way_out, out vec2 look) {
	look = vec2(0.0);
	float gap = leaf_gap * size / leaf_size;
	float most = max(floor(len / gap), 0.0);
	float round_twig = length(p.xz);
	float up = p.y - round_twig * leaf_slant.x;
	float n = clamp(round(up / gap), 0.0, most);
	// The cone between two whorls, straight across it.
	float inside = (0.5 * gap - abs(up - n * gap)) * leaf_slant.y;
	if (inside > 0.0 && !(n == most && up > most * gap) && !(n == 0.0 && up < 0.0)) {
		way_out = min(way_out, max(inside, 0.2 * gap));
	}
	p.y -= n * gap;
	uint whorl = id * 31u + uint(n) * 7919u + 17u;
	vec4 h = hash4(whorl);
	vec2 to;
	float which = find_third(p.xz, any_way(h.xy), to);
	p.xz = turned(p.xz, to);
	way_out = min(way_out, leaves_wedge(p.xz, turned(rd.xz, to), THIRD));
	h = hash4(whorl + uint(which) * 104729u + 1u);
	look = vec2(h.w, 0.0);
	// Out along the leaf, its own tilt, and rolled round its middle.
	p.xy = turned(p.xy, lean(leaf_tilt + (h.x - 0.5) * 0.5));
	float roll = (h.y - 0.5) * 2.4 + wind_flutter * sin(now_wind.z * (5.0 + 4.0 * h.w) + h.z * TAU);
	p.yz = turned(p.yz, lean(roll));
	size *= 0.7 + 0.3 * h.z;
	float u = clamp(p.x / size, 0.0, 1.0);
	// It hangs towards its tip, and folds up a little along the middle.
	p.y += leaf_droop * size * u * u - 0.25 * abs(p.z);
	float half_width = leaf_width * size * 3.1 * u * (1.0 - u) * (1.35 - 0.7 * u);
	look.y = abs(p.z) / (leaf_width * size);
	vec3 off = vec3(p.x - u * size, p.y, max(abs(p.z) - half_width, 0.0) * 0.7);
	float leaf = (length(off) - 0.004 * size) * 0.85;
	float stands = LEAF_CELLS * LEAF_VEINS * size;
	if (level_shown(0.0, LEAF_VEINS * size, fine) <= 0.0) {
		return leaf;
	}
	if (leaf > 2.0 * stands) {
		return leaf - stands;
	}
	float vein;
	float tint;
	vec2 detail = leaf_detail(p.xz, size, fine, whorl + uint(which), vein, tint);
	// Sharp teeth bring the edge nearer than it looks along the leaf.
	off.z = max(abs(p.z) - half_width + detail.x, 0.0) * 0.6;
	look.x = clamp(look.x + 0.35 * (tint - 0.5), 0.0, 1.0);
	look.y = mix(look.y, 0.05, 0.7 * vein);
	return (length(off) - 0.004 * size - detail.y) * 0.75;
}

#ifdef TREE_BROAD
// Three branches grow out of the end of one: how much shorter and thinner they are, and how far
// they lean away from it, in radians.
uniform float fork_length = 0.74;
uniform float fork_radius = 0.62;
uniform float fork_tilt = 0.6;
// The lowest of them grows this far up the branch, and the others above it.
uniform float fork_from = 0.6;
// How far a branch bends sideways, against its length.
uniform float crooked = 0.06;
uniform float levels_most = 7.0;
// How much branches that would lead down are held up.
uniform float upward : hint_range(0.0, 1.0) = 0.8;
// How much of its tilt a branch keeps that leads back over its parent's foot. Leaning out in full,
// many would leave the wedge their parent grows in, and be cut off or come back as loose pieces.
uniform float inward : hint_range(0.0, 1.0) = 0.4;
// The ball round a branch and all that grows from it, for each number of levels still to come:
// how far up its middle is and its radius, in lengths of the branch. RayMarchTreePreset finds
// them by growing some.
uniform vec2 crown_balls[12];

// A place seen from a branch, which grows along +y from the origin, and what is known of it.
struct Place {
	vec3 p;
	// The ray's direction and the tree's, turned with it.
	vec3 rd;
	vec3 up;
	float len;
	// The branch's radius at its foot and at its end.
	float r;
	float r_end;
	uint id;
	vec4 h;
	// How often the tree has forked before it.
	int level;
	// The distance to the wood met on the way here, with that one's own number and radius.
	float wood;
	vec2 look;
	// And the place on it, for the bark; w falls to 0 where it joins another, whose bark differs.
	vec4 bark;
	// The wood's radius at that place, and one that is the same all along its branch.
	vec2 girth;
	// How far the ray may go before the way here is another.
	float way_out;
	// How far everything beyond is at least, if it is too far to go on; else FAR.
	float beyond;
};

// The wood of the branch itself, `twig` of it grown. It joins the rest smoothly.
void add_wood(inout Place at, float twig) {
	float y = clamp(at.p.y, 0.0, at.len * twig);
	// Bent between its foot and where the next ones grow, so that those need not know.
	float s = min(y / (at.len * fork_from), 1.0);
	vec2 bend = (at.h.yz * 2.0 - 1.0) * crooked * at.len * 16.0 * s * s * (1.0 - s) * (1.0 - s);
	// Thinner still where the next ones have left it, or it would end in a stump.
	float thick = mix(at.r, at.r_end, y / at.len) * (1.0 - 0.55 * smoothstep(fork_from, 1.0, y / at.len)) * twig;
	float wood = length(vec3(at.p.xz - bend, at.p.y - y)) - thick;
	float apart = smoothstep(0.0, 0.5 * at.r, abs(wood - at.wood));
	at.bark.w = min(at.bark.w, apart);
	if (wood < at.wood) {
		at.look = vec2(at.h.w, at.r);
		at.bark = vec4(at.p.xz - bend, at.p.y + 40.0 * at.h.w, apart).xzyw;
		at.girth = vec2(thick, at.r_end);
	}
	at.wood = at.level == 0 ? min(at.wood, wood) : smooth_min(at.wood, wood, 0.7 * at.r);
}

// On to the branch that grows from this one into the wedge the place is in. With `second` it
// is the one of the next wedge instead, and `way_out` stays as it is.
void take_fork(inout Place at, int n, float leaf, bool second) {
	vec2 to;
	// But for the trunk, the first is the one that leads on outwards, more or less. If one led
	// straight back, it would grow into its parent's other wedges and be cut off there.
	vec2 first = at.level == 0 ? any_way(at.h.xy) : normalize(vec2(1.0, 1.1 * (at.h.x - 0.5)));
	float which = find_third(at.p.xz, first, to);
	if (second) {
		float side = turned(at.p.xz, to).y < 0.0 ? -1.0 : 1.0;
		which = mod(which + side + 3.0, 3.0);
		vec2 by = vec2(THIRD.x, THIRD.y * side);
		to = vec2(to.x * by.x - to.y * by.y, to.x * by.y + to.y * by.x);
	}
	at.p.xz = turned(at.p.xz, to);
	at.rd.xz = turned(at.rd.xz, to);
	at.up.xz = turned(at.up.xz, to);
	if (!second) {
		at.way_out = min(at.way_out, leaves_wedge(at.p.xz, at.rd.xz, THIRD));
		if (at.level == 0) {
			// Beyond this plane the second one is another.
			at.way_out = min(at.way_out, to_plane(abs(at.p.z), at.p.z < 0.0 ? -at.rd.z : at.rd.z));
		}
	}
	at.id = at.id * 3u + uint(which) + 1u;
	vec4 h = mix(vec4(0.5), hash4(at.id), vec4(variety, variety, variety, 1.0));
	at.h = h;
	float order = (which + 0.5) / 3.0;
	at.p.y -= at.len * mix(fork_from, 0.97, order + (h.x - 0.5) / 3.0);
	// The higher ones go on more nearly as their parent did.
	float tilt = fork_tilt * (1.4 - 0.8 * order + 0.7 * (h.y - 0.5));
	if (at.level > 0) {
		tilt *= mix(inward, 1.0, smoothstep(-0.5, 1.0, to.x));
	}
	// One that would lead down stays closer to its parent.
	tilt *= mix(1.0 - upward, 1.0, smoothstep(-0.3, 0.4, dot(at.up.xy, lean(tilt).yx)));
	// Only the last ones swing by themselves: what moves far, the field below does not know.
	if (at.level >= int(levels_most) - 3) {
		tilt += wind_swing * sin(now_wind.z * (0.8 + 0.7 * h.y) + h.w * TAU);
	}
	// The axis leans from +y towards +x.
	vec2 leaning = lean(-tilt);
	at.p.xy = turned(at.p.xy, leaning);
	at.rd.xy = turned(at.rd.xy, leaning);
	at.up.xy = turned(at.up.xy, leaning);
	at.len *= fork_length * (0.75 + 0.5 * h.z);
	at.r = at.r_end * fork_radius * 1.15;
	at.r_end *= fork_radius * 0.92;
	at.level++;
	vec2 about = crown_balls[n - at.level] * at.len;
	float ball = length(at.p - vec3(0.0, about.x, 0.0)) - about.y - 1.2 * leaf_size * leaf;
	at.beyond = ball > 0.25 * about.y ? ball : FAR;
}

// The distance to the tree. trap: 0 for wood, 1 for a leaf; a number of its own; how far the
// ray can go; for wood its radius, and for a leaf how far from its middle line. `bark` is the
// place on the wood, seen from its branch, and `crack` what bark_cut() says of it.
float tree_distance(vec3 p, Tree tree, out vec4 trap, out vec4 bark, out vec3 crack) {
	int n = int(ceil(tree.levels));
	float part = tree.levels - float(n - 1);
	uint id = now_seed;
	Place root = Place(p, tree.rd, vec3(0.0, 1.0, 0.0), trunk_length,
			trunk_radius * (1.0 + root_flare * exp(-max(p.y, 0.0) * 0.4 / trunk_radius)), trunk_radius * 0.8,
			id, hash4(id), 0, FAR, vec2(0.0), vec4(1.0), vec2(0.0), FAR, FAR);
	add_wood(root, 1.0);
	Place at = root;
	take_fork(at, n, tree.leaf, false);
	float from_middle = abs(at.p.z);
	// The thick branches of the first fork lean into each other's wedges, where they would end as
	// if sawn off. So the one in the next wedge is there too, without what grows from it: thinner
	// ones hardly show the cut, and following it to the last leaf would cost three times as much.
	Place other = root;
	take_fork(other, n, tree.leaf, true);
	add_wood(other, 1.0);
	float in_leaves = at.beyond;
	vec2 of_leaf = vec2(0.0);
	for (int i = at.level; i <= n && at.beyond >= FAR; i++) {
		// The last level's twigs grow one after the other as the camera comes closer. Those
		// two levels back lose their leaves for them.
		float grown_here = 1.0;
		if (i >= n - 2) {
			grown_here = smoothstep(0.7 * at.h.w, 0.7 * at.h.w + 0.3, part);
		}
		float twig = i == n ? grown_here : 1.0;
		if (twig <= 0.0) {
			break;
		}
		add_wood(at, twig);
		float size = leaf_size * tree.leaf * (i == n ? twig : i == n - 1 ? 1.0 : 1.0 - grown_here);
		if (i >= n - 2 && size > 0.02 * leaf_size && leaf_size > 0.0) {
			float y = clamp(at.p.y, 0.0, at.len * twig);
			float near = length(vec3(at.p.xz, at.p.y - y)) - 1.2 * size;
			if (near > 0.5 * size) {
				in_leaves = min(in_leaves, near);
			} else {
				vec2 look;
				float leaf = leaves(at.p, at.rd, at.len * twig, size, tree.fine, at.id, at.way_out, look);
				if (leaf < in_leaves) {
					in_leaves = leaf;
					of_leaf = look;
				}
			}
		}
		if (i == n) {
			break;
		}
		take_fork(at, n, tree.leaf, false);
		in_leaves = min(in_leaves, at.beyond);
	}
	// Not joined smoothly: in the next wedge the two are the other way round, and have to give
	// the same.
	// The cracks fade out along every seam: of either with the trunk, which both know of, and
	// of the two with each other.
	float beside = smoothstep(0.0, 0.5 * other.r, abs(other.wood - at.wood));
	// In the middle of the wedge the second one turns into another. There the trunk keeps its own
	// cracks, whatever the second one's are, and between the two there are none.
	float middle = 1.0 - 2.0 * smoothstep(0.0, 0.4 * root.r, from_middle);
	float of_other = other.bark.w;
	bool on_trunk = at.girth.y == root.girth.y;
	if (on_trunk) {
		of_other = other.girth.y == root.girth.y ? max(of_other, middle) : middle > 0.0 ? middle : min(of_other, -middle);
	}
	float share = other.wood < at.wood ? min(of_other, max(at.bark.w, beside)) : min(at.bark.w, max(of_other, beside));
	if (at.girth.y != root.girth.y && other.girth.y != root.girth.y) {
		share *= beside;
	}
	// The place the cracks go by.
	vec4 cracked = at.bark;
	float number = at.look.x;
	if (other.wood < at.wood) {
		at.wood = other.wood;
		at.look = other.look;
		at.bark = other.bark;
		if (!(on_trunk && middle > 0.0)) {
			cracked = other.bark;
			number = other.look.x;
			at.girth = other.girth;
		}
	}
	bark = at.bark;
	at.wood = barked(at.wood, bark_kind(), cracked.xyz, at.girth.x, at.girth.y, share, tree.fine,
			now_seed + uint(number * 255.0), crack);
	bool leaf = in_leaves < at.wood;
	vec2 look = leaf ? of_leaf : at.look;
	trap = vec4(leaf ? 1.0 : 0.0, look.x, at.way_out, look.y);
	return min(at.wood, in_leaves);
}

#endif

#ifdef TREE_FIR
// Whorls of branches up the trunk, `whorl_gap` apart, which slope by `branch_slope` up from it
// and lift their tips; the lowest reaches `skirt` out. Twigs grow to both sides of a branch,
// all flat in its plane, and needles all round both.
uniform float whorl_gap = 0.4;
uniform float whorl_count = 6.0;
uniform float whorl_uneven = 0.2;
// The wedges of a layer, from vertex().
varying flat vec4 whorl_wedge;
uniform float skirt = 2.4;
uniform float first_whorl = 0.9;
uniform float branch_slope = -0.35;
uniform float branch_lift = 0.1;
uniform float twig_gap = 0.11;
// How steeply the twigs hang to the sides of a branch.
uniform float twig_droop = 0.25;
uniform float needle_size = 0.035;

// Where the layers' unevenness begins: another place for each tree.
float tree_turn() {
	return float(now_seed % 628u) * 0.01;
}

// Needles round a twig along x from 0 to `len`; y and z across it. `tip` is 1 at the tip of a needle
// that grows on a needle.
float needles(vec3 p, float len, float size, float coat, float fine, float seed, out float tip) {
	tip = 0.0;
	float x = clamp(p.x, 0.0, len);
	float across = length(p.yz);
	// The coat that they are from afar.
	float plain = length(vec2(p.x - x, across)) - 0.55 * size;
	if (coat >= 1.0 || plain > size) {
		return plain;
	}
	const float COUNT = 7.0;
	float gap = 0.3 * size;
	// They point forward: cells slanted as they are.
	float up = p.x - across * 0.9;
	float n = clamp(round(up / gap), 0.0, floor(len / gap));
	float wide = TAU / COUNT;
	float angle = atan(p.z, p.y) + n * 2.4 + seed;
	angle -= round(angle / wide) * wide;
	vec3 q = vec3(p.x - n * gap, across * cos(angle), across * sin(angle));
	const vec2 out_along = vec2(0.669, 0.743);
	float at = clamp(dot(q.xy, out_along), 0.0, size);
	float needle = length(vec3(q.xy - out_along * at, q.z)) - 0.035 * size * (1.2 - at / size);
	if (coat <= 0.0) {
		float of_twigs;
		float twigs = needle_twigs(vec3(dot(q.xy, out_along), q.y * out_along.x - q.x * out_along.y, q.z), size, fine, seed + n, of_twigs);
		if (twigs < needle) {
			needle = twigs;
			tip = of_twigs;
		}
	}
	return mix(needle * 0.8, plain, coat);
}

float tree_distance(vec3 p, Tree tree, out vec4 trap, out vec4 bark, out vec3 crack) {
	bark = vec4(p, 1.0);
	trap = vec4(0.0, 0.0, FAR, trunk_radius);
	float up = clamp(p.y / tree_height, 0.0, 1.0);
	float r = trunk_radius * ((1.0 - up) + root_flare * exp(-max(p.y, 0.0) * 2.5));
	float around = length(p.xz);
	float d = length(vec2(around, p.y - clamp(p.y, 0.0, tree_height))) - r;
	d *= 0.95;
	// A cone round the whole crown.
	float lean = skirt / (tree_height - first_whorl);
	float cone = (around - (tree_height - p.y) * lean - 0.35) / sqrt(1.0 + lean * lean);
	cone = max(cone, first_whorl - 0.35 + min(branch_slope, 0.0) * skirt - p.y);
	if (cone > 0.4) {
		return min(barked(d, bark_kind(), p, r, trunk_radius, 1.0, tree.fine, now_seed, crack), cone);
	}
	// Layers that slope as the branches do.
	float reach_here = max((tree_height - p.y) * lean, 0.05);
	float out_part = around / reach_here;
	float slope = branch_slope * (1.0 - 1.4 * up);
	float level = p.y - slope * around - branch_lift * reach_here * out_part * out_part;
	// No layer lies quite level, or the tree looks turned on a lathe.
	level -= whorl_uneven * min(out_part, 1.2) * dot(p.xz / max(around, 1e-3), vec2(sin(p.y * 1.9 + tree_turn()), cos(p.y * 1.3 + tree_turn())));
	const float FLAT = 0.8;
	float most = floor((tree_height - 0.12 - first_whorl) / whorl_gap);
	float n = clamp(round((level - first_whorl) / whorl_gap), 0.0, most);
	float y = level - first_whorl - n * whorl_gap;
	float way_out = FAR;
	float to_side = 0.5 * whorl_gap - abs(y);
	if (to_side > 0.0) {
		// Near the sides of a layer there is little to step over.
		way_out = max(to_side * FLAT, 0.08 * whorl_gap);
	}
	uint id = now_seed + uint(n) * 7919u;
	vec4 h = hash4(id);
	vec3 q = vec3(p.x, y, p.z);
	vec2 to;
	float which = find_wedge(q.xz, whorl_count, whorl_wedge, any_way(h.xy), to);
	q.xz = turned(q.xz, to);
	way_out = min(way_out, leaves_wedge(q.xz, turned(tree.rd.xz, to), whorl_wedge));
	float to_wedge = q.x * whorl_wedge.w - abs(q.z) * whorl_wedge.z;
	h = hash4(id + uint(which) * 104729u + 1u);
	// Each branch a little off the middle of its layer and wedge, and swinging in the wind.
	float high = first_whorl + n * whorl_gap;
	float reach = (tree_height - high) * lean * (1.0 - 0.45 * variety * h.x) + 0.08;
	float swing = wind_swing * 0.6 * sin(now_wind.z * (0.8 + 0.6 * h.y) + h.z * TAU);
	q.y -= (0.12 + (h.y - 0.5) * 0.35 * variety) * whorl_gap + (swing + 0.1 * variety * (h.w - 0.5)) * q.x;
	q.z -= (h.z - 0.5) * 0.25 * variety * q.x;
	float along = clamp(q.x, 0.0, reach);
	float branch_r = 0.022 * trunk_radius / 0.16 * (1.0 - 0.8 * along / reach) * sqrt(reach);
	float wood = length(vec3(q.x - along, q.y, q.z)) - branch_r;
	float size = needle_size * tree.leaf;
	// Twigs, slanted forward: in cells along the branch, which are the same on both sides.
	const vec2 SLANT = vec2(0.643, 0.766);
	float side = abs(q.z);
	float foot = q.x - side * SLANT.x / SLANT.y;
	float gap = twig_gap;
	float m = clamp(round(foot / gap), 1.0, max(floor((reach - 0.04) / gap), 1.0));
	vec4 g = hash4(id + uint(which) * 613u + uint(m) * 31u + (q.z > 0.0 ? 7u : 3u));
	float twig_len = min(0.55 * (reach - m * gap) + 0.05, 0.5 * m * gap + 0.12) * (0.75 + 0.25 * g.x);
	vec2 of_twig = vec2(q.x - m * gap, side);
	vec3 t = vec3(dot(of_twig, SLANT), q.y + twig_droop * (0.6 + 0.8 * g.y) * side, SLANT.y * of_twig.x - SLANT.x * of_twig.y);
	// The twigs next to it may be longer. None is nearer than their common plane.
	float to_next = 0.5 * gap - abs(foot - m * gap);
	if (to_next > 0.0) {
		way_out = min(way_out, max(max(to_next * SLANT.y, 0.1 * gap), (abs(q.y) - 1.4 * twig_droop * side - 0.6 * size) * FLAT));
	}
	float twig_tip;
	float on_twig = needles(t, twig_len, size, tree.coat, tree.fine, g.z * TAU, twig_tip);
	// Along the outer half of the branch too.
	float bare = 0.25 * reach;
	float branch_tip;
	float on_branch = needles(vec3(q.x - bare, q.y, q.z), reach - bare + 0.03, size, tree.coat, tree.fine, h.w * TAU, branch_tip);
	float green = min(on_twig, on_branch) * FLAT;
	float twig_wood = (length(vec3(t.x - clamp(t.x, 0.0, twig_len), t.yz)) - 0.0035) * FLAT;
	wood = min(wood * FLAT, twig_wood);
	if (wood < d) {
		trap.yw = vec2(h.w, branch_r);
	}
	// Only the trunk has cracks, and none where a branch melts into it. At the wedge's sides, where the
	// next one's branch is another, they are all there.
	float joined = (1.0 - smoothstep(0.025, 0.06, wood - d)) * smoothstep(0.0, 0.03, to_wedge);
	d = barked(d, bark_kind(), p, r, trunk_radius, 1.0 - joined, tree.fine, now_seed, crack);
	d = smooth_min(d, wood, 0.03);
	if (green < d) {
		trap.x = 1.0;
		// Darker inside, lighter at the tips of the twigs and of the branch.
		trap.yw = vec2(g.w, clamp(max(q.x / reach, t.x / max(twig_len, 0.01)), 0.0, 1.0));
		trap.w += 0.5 * (on_twig < on_branch ? twig_tip : branch_tip);
		d = green;
	}
	trap.z = way_out;
	return d;
}
#endif
