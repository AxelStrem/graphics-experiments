// Things that look alive: one LIFE_* for each way of growing. Included by
// raymarch_life.gdshaderinc. In metres, the root at the origin, y up.
//   LIFE_FERN      fronds round a root, each with leaflets on both sides, and those with theirs
//   LIFE_TENDRIL   arms that thin out and curl up at their tips, with a few leaves
//   LIFE_CREATURE  a column or a bell with arms; with SKIN_* a wall's folds are carved into it
//   LIFE_FUR       a round body with hairs all over and two eyes (sdf_fur.gdshaderinc); with FUR_ARM
//                  a long one along an arm, with FUR_FLAT a cushion on the ground
//   LIFE_VINE      strands that wind round a column, with leaves
//   LIFE_BUDS      a cone of buds on a golden-angle spiral, each of them such a cone again
//   LIFE_ROSETTE   petals or thick leaves round a middle, ring over ring
//   LIFE_CHAIN     a chain of rings with smaller chains on it (sdf_chain.gdshaderinc)
//   LIFE_HEAD      a dome or a disc of like parts, each of them the same again (sdf_head.gdshaderinc)
//
// What moves is worked out once a frame in vertex(): how far the thing is open, and the
// waves that run from its root to its tips. So the picture and the shadow agree, and a step of
// the march costs no more for the motion.
//
// Where space is cut into parts, for each arm, leaflet or petal one, the distance is that of the
// nearest parts only. `trap.z` says how far a place is at least from any other, and the march
// takes no longer step than that.

const float FAR = 1e9;
const float GOLDEN_ANGLE = 2.39996323;

// How far open the thing is, from 0 to 1; where its waves are, in radians; how far its slow ones
// are; and how far the camera is from its box, in local units. In one, as the spines below take
// all the varyings that a shader may have on Metal: 31, of which the engine takes 15. Others allow
// 32, and one too many leaves a white box: `life_test.gd check` counts them.
varying flat vec4 now_life;
uniform int life_seed = 1;
// Tells things of one preset apart, from 0 to 1.
uniform float drift_own_seed = 0.0;

uniform float life_variety : hint_range(0.0, 1.0) = 0.5;
uniform float life_sway = 0.1;

uniform float leaf_size = 0.1;
// Half its width, as a part of its length.
uniform float leaf_width = 0.25;
uniform float leaf_gap = 0.1;
uniform float leaf_thick = 0.004;

// The kinds of surface, for trap.x.
const float STEM = 0.0;
const float LEAF = 1.0;
const float FLESH = 2.0;
const float BODY = 3.0;
const float EYE = 4.0;

// The number that all of its random ones are drawn from.
uint own_seed() {
	return (uint(life_seed) + uint(drift_own_seed * 64.0)) * 7907u + 1u;
}

// Four random numbers, of 256 values each.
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

float smooth_min(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / max(k, 1e-6);
	return min(a, b) - h * h * k * 0.25;
}

float ellipsoid(vec3 p, vec3 r) {
	float k0 = length(p / r);
	float k1 = length(p / (r * r));
	return k0 * (k0 - 1.0) / max(k1, 1e-6);
}

// A leaf in its plane, pointed at both ends, from the origin to (long, 0); `wide` is half its
// width, less than half of `long`.
float leaf_outline(vec2 p, float long, float wide) {
	float half_long = 0.5 * long;
	float round_off = (half_long * half_long - wide * wide) / (2.0 * wide);
	p = vec2(abs(p.y), abs(p.x - half_long));
	return (p.y - half_long) * round_off > p.x * half_long
			? length(p - vec2(0.0, half_long))
			: length(p + vec2(round_off, 0.0)) - round_off - wide;
}

// The same with two round ends, `from` wide at the origin and `to` wide `long` further on.
float egg_outline(vec2 p, float from, float to, float long) {
	float b = (from - to) / long;
	float a = sqrt(1.0 - b * b);
	p = vec2(abs(p.y), p.x);
	float k = dot(p, vec2(-b, a));
	return k < 0.0 ? length(p) - from : k > a * long ? length(p - vec2(0.0, long)) - to : dot(p, vec2(a, b)) - from;
}

// An outline made as thick as `thick` to both sides of its plane.
float plate(float outline, float off, float thick) {
	return length(vec2(max(outline, 0.0), off)) - thick;
}

// The same for a leaf from the origin to (long, 0), with teeth, veins and cells close by. `vein` is
// 1 on a vein, and `tint` a random number of the cell.
float leaf_plate(vec2 p, float long, float outline, float off, float thick, float fine, uint id, out float vein, out float tint) {
	vein = 0.0;
	tint = 0.5;
	float leaf = plate(outline, off, thick);
	float most = LEAF_CELLS * LEAF_VEINS * long;
	if (level_shown(0.0, LEAF_VEINS * long, fine) <= 0.0) {
		return leaf;
	}
	if (leaf > 2.0 * most) {
		return leaf - most;
	}
	vec2 detail = leaf_detail(p, long, fine, id, vein, tint);
	return plate(outline + detail.x, off, thick + detail.y) * 0.8;
}

#if defined(LIFE_FERN) || defined(LIFE_TENDRIL) || defined(LIFE_CREATURE) || defined(FUR_ARM)
#define ARMS
// A spine: a curve in a plane, made of ARCS arcs of a circle, each a part shorter than the one
// before, so that with the same bend in each it curls up into a spiral. Life is in how much each
// of them bends, and the distance to an arc is exact however it does.
const int ARCS = 6;
// Two of them, as arms side by side should not do the same.
#ifdef FUR_ARM
// It has one arm only, and hairs need varyings of their own.
const int SPINES = 1;
#define SPINE_ENDS 7
#else
const int SPINES = 2;
#define SPINE_ENDS 13
#endif
// For each arc its start, and there its direction, made longer by STORED + its curvature: a
// varying has no room for both. The last of each spine is its tip.
// Two spines share the first entry, which has the curvature of the first arc of each and no more, as
// both start at the origin and straight up. Entry i of a spine, from 1 on, is at which * ARCS + i.
varying flat vec4 spine[SPINE_ENDS];
const float STORED = 64.0;

// Where the arc `i` of a spine starts, and its direction there, whichever way it is kept.
vec4 arc_start(int which, int i) {
#ifndef FUR_ARM
	if (i == 0) {
		return vec4(0.0, 0.0, 0.0, STORED + spine[0][which]);
	}
#endif
	return spine[which * ARCS + i];
}

// The arms: how many in a ring, how many rings, the first two unlike each other.
uniform float arm_count = 9.0;
uniform float arm_rings = 1.0;
// How many of each ring a place asks how far they are, 2 or 3: those nearest by the angle round the axis.
uniform int arms_asked = 2;
uniform float arm_length = 1.0;
// Each ring's length, against the one's outside it.
uniform float arm_inner = 0.7;
// The radius at the root and at the tip.
uniform vec2 arm_radius = vec2(0.012, 0.003);
// Where they grow from: how far from the axis, and how high.
uniform vec2 arm_from = vec2(0.02, 0.0);
// How far they lean out at the root, in radians, and how much less in each ring further in.
uniform float arm_lean = 0.5;
uniform float arm_upright = 0.25;
// How far an open one bends outwards in all, and a closed one inwards in each arc, from which
// part of its length on.
uniform float arm_bend = 1.2;
uniform float arm_curl = 2.3;
uniform float arm_curl_from = 0.35;
// What is left of the curl at the tip of an open one.
uniform float arm_curl_open = 0.0;
// Each arc's length against the one before.
uniform float arm_shrink = 0.8;
// How many waves are on an arm at once.
uniform float arm_waves = 0.7;
#ifdef LIFE_CREATURE
// What grows on the arms up close: 0 suckers on their outer side, 1 warts, 2 small arms, 3 scales.
uniform int arm_detail = 0;
#endif

float first_arc() {
	return (1.0 - arm_shrink) / (1.0 - pow(arm_shrink, float(ARCS)));
}

#ifdef FUR_ARM
// How far an arm that lies on the ground, with arm_lean at a right angle, is turned down at a place
// along it: waves run through it to its head, as in one that crawls. An open one lifts its head, and
// still looks nearly level.
float crawl(vec4 life, float along) {
	float lift = smoothstep(arm_curl_from, mix(arm_curl_from, 1.0, 0.6), along) * (1.0 - 0.8 * smoothstep(0.75, 1.0, along));
	return -life_sway * cos(along * arm_waves * TAU - life.y) - arm_curl * life.x * lift;
}
#endif

// `life` is now_life. A varying can only be set in vertex() itself.
vec4[SPINE_ENDS] make_spines(vec4 life) {
	vec4 made[SPINE_ENDS];
	made[0] = vec4(0.0);
	for (int which = 0; which < SPINES; which++) {
		vec2 at = vec2(0.0);
		float turn = 0.0;
#ifdef FUR_ARM
		// As high as the wave is there, so that its lowest places are on the ground.
		turn = crawl(life, 0.0);
		at.x = -life_sway / (arm_waves * TAU) * (1.0 - sin(life.y));
#endif
		float part = first_arc();
		float along = 0.0;
		for (int i = 0; i < ARCS; i++) {
			// It opens from the root on: the tip is the last to uncurl.
			float open = clamp(life.x * 1.7 - 0.7 * along, 0.0, 1.0);
			open = open * open * (3.0 - 2.0 * open);
			float of_tip = smoothstep(arm_curl_from - 0.15, arm_curl_from + 0.15, along + 0.5 * part);
			float curl = -arm_curl * of_tip;
			float bend = mix(curl, arm_bend * part * (0.7 + 0.6 * along) + curl * arm_curl_open * smoothstep(0.5, 0.9, along), open);
			float phase = life.y - along * arm_waves * TAU + float(which) * 2.4;
			bend += life_sway * part * (1.0 + 3.0 * along) * (sin(phase) + 0.4 * sin(1.7 * phase + 1.0)) * mix(0.4, 1.0, open);
#ifdef FUR_ARM
			bend = crawl(life, along + part) - crawl(life, along);
#endif
			bend = clamp(bend, -3.0, 3.0);
			float curved = bend / part;
			vec2 way = vec2(sin(turn), cos(turn));
#ifndef FUR_ARM
			if (i == 0) {
				made[0][which] = curved;
			} else
#endif
			{
				made[which * ARCS + i] = vec4(at, way * (STORED + curved));
			}
			// To its end: the chord, and half of the bend to its side.
			float chord = abs(bend) < 1e-3 ? part : 2.0 * sin(0.5 * bend) / curved;
			at += chord * vec2(sin(turn + 0.5 * bend), cos(turn + 0.5 * bend));
			turn += bend;
			along += part;
			part *= arm_shrink;
		}
		made[which * ARCS + ARCS] = vec4(at, STORED * vec2(sin(turn), cos(turn)));
	}
	return made;
}

// The nearest place on a spine of length 1: how far along it is, and in `off` how far `p` is
// from it, more than 0 on the side it bends out to. `radius` is the arm's at the root and the tip.
// `beyond` is how far past the end of it `p` is, and then how far to the side. `press` is how long a
// piece of the spine is at `p`: less than 1 on the inside of a bend.
float near_spine(vec2 p, int which, vec2 radius, out float off, out vec2 beyond, out float press) {
	beyond = vec2(0.0);
	press = 1.0;
	float part = first_arc();
	float along = 0.0;
	float least = FAR;
	// Of the best arc: where on it, its curvature, and where it starts.
	vec4 best = vec4(0.0, 0.0, 0.0, 0.0);
	int its_arc = 0;
	off = 0.0;
	vec4 from = arc_start(which, 0);
	for (int i = 0; i < ARCS; i++) {
		vec4 to = spine[which * ARCS + i + 1];
		float stored = length(from.zw);
		float curved = stored - STORED;
		vec2 way = from.zw / stored;
		vec2 q = p - from.xy;
		q = vec2(dot(q, vec2(way.y, -way.x)), dot(q, way));
		float thick = mix(radius.x, radius.y, along);
		if (q.y >= 0.0 && dot(p - to.xy, to.zw) <= 0.0) {
			float reach = length(vec2(1.0 - curved * q.x, curved * q.y));
			float side = (2.0 * q.x - curved * dot(q, q)) / (1.0 + reach);
			if (abs(side) - thick < least) {
				least = abs(side) - thick;
				off = side;
				best = vec4(q, curved, along);
				its_arc = i;
			}
		}
		float end = length(q);
		if (end - thick < least) {
			least = end - thick;
			off = q.x < 0.0 ? -end : end;
			best = vec4(0.0, 0.0, 0.0, along);
			its_arc = i;
		}
		from = to;
		along += part;
		part *= arm_shrink;
	}
	vec2 q = p - from.xy;
	float end = length(q);
	if (end - radius.y < least) {
		beyond = vec2(dot(q, from.zw), dot(q, vec2(from.w, -from.z))) / STORED;
		off = beyond.y < 0.0 ? -end : end;
		return 1.0;
	}
	float curved = abs(best.z) < 1e-4 ? 1e-4 : best.z;
	along = clamp(best.w + atan(curved * best.y, 1.0 - curved * best.x) / curved, 0.0, 1.0);
#ifdef LIFE_CREATURE
	// From the middle of one arc to the middle of the next, or what goes by it would jump where they meet.
	if (arm_detail == 3) {
		float place = (along - best.w) / (first_arc() * pow(arm_shrink, float(its_arc))) - 0.5;
		int next = clamp(its_arc + (place < 0.0 ? -1 : 1), 0, ARCS - 1);
		press = 1.0 - mix(best.z, length(arc_start(which, next).zw) - STORED, min(abs(place), 0.5)) * off;
	}
#endif
	return along;
}

// One arm's own frame, in units of its length: x outwards, y up along its root, z across. `h`
// are its random numbers.
vec3 into_arm(vec3 p, float number, float ring, out vec4 h, out float size) {
	h = hash4(own_seed() + uint(ring) * 64u + uint(int(number) + int(arm_count)) % uint(arm_count));
	float angle = (number + 0.5 * ring + 0.45 * life_variety * (h.x - 0.5)) * TAU / arm_count;
	vec2 way = vec2(cos(angle), sin(angle));
	p = vec3(dot(p.xz, way), p.y - arm_from.y, p.z * way.x - p.x * way.y);
	p.x -= arm_from.x * (1.0 - 0.3 * ring);
	float lean = arm_lean - arm_upright * ring + 0.5 * life_variety * (h.y - 0.5);
	p.xy = vec2(p.x * cos(lean) - p.y * sin(lean), p.x * sin(lean) + p.y * cos(lean));
	// And a little to its side.
	float slant = life_variety * (h.z - 0.5) * 0.5;
	p.yz = vec2(p.y * cos(slant) - p.z * sin(slant), p.y * sin(slant) + p.z * cos(slant));
	size = arm_length * pow(arm_inner, ring) * (1.0 - 0.35 * life_variety * h.w);
	return p / size;
}
#endif

#ifdef LIFE_FERN
// Half a frond's width, as a part of its length, and how much of its foot is bare.
uniform float frond_width = 0.17;
uniform float frond_bare = 0.14;
// Pairs of leaflets on a frond, how far they lean to its tip, and how far their tips hang.
uniform float leaflets = 22.0;
uniform float leaflet_lean = 0.35;
uniform float leaflet_droop = 0.6;

// A frond in its spine's frame: x off its plane, y along, z across; all in its lengths, as
// `footprint`, a pixel's width, and `near`, its width at the place itself, are.
float frond(vec3 q, float footprint, float near, float own, inout vec4 trap, out vec4 at) {
	at = q.yxzx;
	float thin = max(leaf_thick, 0.35 * footprint);
	float d = length(q.xz) - max(mix(arm_radius.x, arm_radius.y, q.y), 0.3 * footprint);
	trap = vec4(STEM, own, FAR, q.y);
	float side = abs(q.z);
	// Curled up, it has not unfolded its leaflets yet.
	float open = clamp(now_life.x * 1.9 - 0.9 * q.y, 0.0, 1.0);
	float widest = frond_width * mix(0.16, 1.0, open);
	// Far off, all the leaflets are one plate.
	float coarse = length(vec2(max(side - widest, 0.0), max(abs(q.x - 0.5 * leaflet_droop * widest) - (0.5 * leaflet_droop + 0.3) * widest - thin, 0.0)));
	if (coarse > 0.05) {
		trap.x = LEAF;
		return min(d, coarse);
	}
	float gap = (1.0 - frond_bare) / leaflets;
	float lean = tan(leaflet_lean);
	vec2 way = vec2(cos(leaflet_lean), sin(leaflet_lean));
	float row = (q.y - frond_bare - side * lean) / gap;
	float number = clamp(floor(row), 0.0, leaflets - 1.0);
	vec4 h = hash4(uint(number) * 2u + uint(q.z > 0.0) + uint(own * 255.0) * 128u);
	float u = (number + 0.5) / leaflets;
	float long = widest * 2.6 * sqrt(u) * (1.0 - u) * (0.92 + 0.16 * h.x) + 0.15 * gap;
	// Along the leaflet, and across it.
	vec2 p = vec2(side, q.y - frond_bare - (number + 0.5) * gap);
	p = vec2(dot(p, way), dot(p, vec2(-way.y, way.x)));
	float wide = 0.5 * gap * way.x;
	float off = q.x - leaflet_droop * p.x * p.x / max(widest, 1e-3) + (h.y - 0.5) * 0.12 * p.x - 0.25 * abs(p.y);
	float beside = max(wide - abs(p.y), 0.0) + 0.05 * gap;
	trap.z = length(vec2(beside, max(abs(off) - 2.0 * thin, 0.0)));

	float on = clamp(p.x / long, 0.0, 1.0);
	float shape = wide * 0.94 * (1.0 - on * on * 0.85);
	float whole = length(vec2(p.x - on * long, p.y)) - shape * (0.5 + 0.5 * smoothstep(0.0, 0.1, on));
	// The leaflet's own ones: how many, whichever its length, as large as it is wide.
	float small = 0.62 * wide;
	float fine = 1.0 - smoothstep(0.25, 0.6, footprint / small);
	float outline = whole;
	float ribs = 0.0;
	if (fine > 0.0 && whole < small) {
		float across = abs(p.y);
		float place = clamp(floor((p.x - across * 0.45) / small), 0.0, floor(long / small));
		vec2 e = vec2(across, p.x - (place + 0.5) * small);
		const vec2 slope = vec2(0.912, 0.410);
		e = vec2(dot(e, slope), dot(e, vec2(-slope.y, slope.x)));
		float reach = max(wide * 1.02 * (1.0 - 0.85 * pow(min((place + 0.5) * small / long, 1.0), 2.0)) / slope.x, 0.4 * small);
		float half_wide = min(0.47 * small, 0.45 * reach);
		float leaf = leaf_outline(e, reach, half_wide);
		// The midrib that joins them.
		leaf = min(leaf, length(vec2(p.x - on * long, p.y)) - 0.1 * wide);
		trap.z = min(trap.z, length(vec2(max(0.5 * small * slope.x - abs(e.y), 0.0) + 0.05 * small, max(abs(off) - 2.0 * thin, 0.0))));
		// And again on each of those, for a camera close by: the same row in the leaflet's own frame.
		float deep = 0.0;
		for (float level = 0.0; level < 4.0 && leaf < 0.5 * half_wide && abs(off) < 2.0 * thin + half_wide; level++) {
			float next = 0.62 * half_wide;
			float shown = level_shown(level, next, near);
			if (shown <= 0.0) {
				break;
			}
			float beyond = abs(e.y);
			float most = max(floor(reach / next) - 1.0, 0.0);
			float spot = (clamp(floor((e.x - beyond * 0.45) / next), 0.0, most) + 0.5) * next;
			float v = min(spot / reach, 1.0);
			float rib = length(vec2(e.x - clamp(e.x, 0.0, reach), e.y)) - 0.09 * half_wide;
			deep = max(deep, shown * (1.0 - smoothstep(0.0, 0.16 * half_wide, beyond)));
			vec2 g = vec2(beyond, e.x - spot);
			e = vec2(dot(g, slope), dot(g, vec2(-slope.y, slope.x)));
			// As far as the leaflet it grows on is wide there, and pointed.
			reach = max(half_wide * 4.0 * v * (1.0 - v) / slope.x, 0.5 * next);
			half_wide = min(0.45 * next, 0.45 * reach);
			// The smaller, the thinner, and no wider for that, or they would grow into one lump.
			float finer = min(thin, 0.1 * next);
			leaf = mix(leaf, min(leaf_outline(e, reach, half_wide) + finer, rib), shown);
			thin = mix(thin, finer, shown);
		}
		ribs = deep;
		outline = mix(whole, leaf, fine);
	}
	// The hanging tips are sheared: where they hang most, this much nearer.
	float blade = plate(outline, off, thin) / sqrt(1.0 + 4.0 * leaflet_droop * leaflet_droop);
	if (blade < d) {
		d = blade;
		trap.x = LEAF;
		trap.y = fract(own + 0.37 * h.z);
		at = vec4(q.y, p.x / long, p.y / wide * (1.0 - ribs), fine);
	}
	return d;
}
#endif

#ifdef LIFE_TENDRIL
// An arm of length 1 with leaves by turns to its left and right.
float tendril(vec3 q, float footprint, float near, float own, inout vec4 trap, out vec4 at) {
	float thick = mix(arm_radius.x, arm_radius.y, sqrt(q.y));
	// Its tip ends in a bead.
	thick += 1.6 * arm_radius.y * smoothstep(0.96, 0.995, q.y);
	float d = length(q.xz) - max(thick, 0.35 * footprint);
	trap = vec4(FLESH, own, FAR, q.y);
	at = vec4(q.y, atan(q.z, q.x), 0.0, thick);
	if (leaf_size > 0.0) {
		float side = q.z < 0.0 ? 0.0 : 1.0;
		// The rows lean as the leaves do, or a leaf's tip would lie among the next one's places, and be cut.
		float row = q.y - 0.75 * abs(q.z);
		float number = 2.0 * floor((row / leaf_gap - side) * 0.5 + 0.5) + side;
		number = clamp(number, 2.0 + side, 2.0 * floor(0.4 / leaf_gap) + side);
		vec4 h = hash4(uint(number) + uint(own * 255.0) * 64u);
		float place = number * leaf_gap;
		float open = clamp(now_life.x * 1.9 - 0.9 * place, 0.05, 1.0);
		float long = leaf_size * open * (1.0 - 0.75 * place) * (0.7 + 0.6 * h.x);
		const vec2 slope = vec2(0.8, 0.6);
		vec2 p = vec2(abs(q.z), q.y - place);
		p = vec2(dot(p, slope), dot(p, vec2(-slope.y, slope.x)));
		float off = q.x - 1.2 * p.x * p.x / max(long, 1e-3) * 0.5 + 0.3 * abs(p.y);
		float vein;
		float tint;
		float leaf = leaf_plate(p, long, leaf_outline(p, long, long * leaf_width), off, max(leaf_thick, 0.35 * footprint), near,
				uint(number) + uint(q.z > 0.0), vein, tint) * 0.85;
		// The next leaf on this side, at its widest, and those on the other side, which start at the stem.
		float beside = slope.x * (2.0 * leaf_gap - abs(row - place)) - 1.3 * leaf_size * leaf_width;
		trap.z = min(max(beside, 0.0), max(abs(q.z), 0.5 * d)) + 0.2 * leaf_gap;
		if (leaf < d) {
			d = leaf;
			trap.x = LEAF;
			trap.y = clamp(h.y + 0.5 * (tint - 0.5), 0.0, 1.0);
			at = vec4(q.y, p.x / max(long, 1e-3), p.y / max(long * leaf_width, 1e-3) * (1.0 - 0.8 * vein), 1.0);
		}
	}
	return d;
}
#endif

#ifdef LIFE_CREATURE
// Its middle's height and half its size. Without a bell it is a column, wider at both ends.
uniform vec2 body_half = vec2(0.3, 0.4);
uniform float body_height = 0.4;
uniform bool body_bell = false;
// How thick the bell is, and how many ribs or folds it has.
uniform float body_thick = 0.03;
uniform float body_ribs = 16.0;
uniform float body_rib = 0.012;
// How far it swells and shrinks, and how far it goes up and down with that.
uniform float body_pulse = 0.06;
uniform float body_bob = 0.0;
// How wide the arms melt into it.
uniform float body_blend = 0.08;
// What grows on the body: 0 a net of canals, which light shows, 1 warts, 2 suckers, 3 scales. A body with a
// skin of folds gets more of those instead.
uniform int body_detail = 0;

float creature_arm(vec3 q, float footprint, float own, out vec4 at) {
	float thick = mix(arm_radius.x, arm_radius.y, pow(q.y, 0.7));
	if (arm_detail != 3) {
		// Rings along it, and a round tip.
		thick *= 1.0 + 0.1 * sin(q.y * 90.0) * smoothstep(0.1, 0.3, q.y);
		thick += 0.9 * arm_radius.y * smoothstep(0.9, 0.97, q.y);
	}
	at = vec4(q.y, atan(q.z, q.x), 0.0, thick);
	return length(q.xz) - max(thick, 0.35 * footprint);
}

#if defined(SKIN_MENGER) || defined(SKIN_KALEIDO) || defined(SKIN_BOXSPHERE)
#define SKIN
#define PREFAB
#include "res://Experiments/RayMarch/sdf_folds.gdshaderinc"
#undef PREFAB
uniform float skin_cell = 0.2;
uniform float skin_depth = 0.05;
uniform float skin_iterations : hint_range(0.0, 12.0) = 4.0;
uniform float skin_scale = 3.0;
uniform vec3 skin_offset = vec3(1.0);
uniform mat3 skin_rotation = mat3(1.0);
uniform float skin_min_radius2 = 0.25;
#endif

float creature_body(vec3 p, float footprint, float near, out vec4 at) {
	float round_it = atan(p.z, p.x);
	p.y -= body_height;
	// The pulse goes through it from below to above.
	float swell = 1.0 + body_pulse * sin(now_life.y - 1.5 * p.y / body_half.y);
	float away = length(p.xz);
	float t = clamp(p.y / body_half.y * 0.5 + 0.5, 0.0, 1.0);
	at = vec4(t, round_it, 0.0, 0.0);
	float ridge = body_rib * cos(round_it * body_ribs) * smoothstep(0.1, 0.6, away / body_half.x);
	float d;
	if (body_bell) {
		vec3 half_size = vec3(body_half.x * swell, body_half.y * (2.0 - swell), body_half.x * swell);
		float shell = ellipsoid(p, half_size) - ridge;
		// Thin at the rim, thick on top.
		float thick = body_thick * (0.35 + 0.65 * smoothstep(-0.2, 1.0, p.y / body_half.y));
		d = abs(shell + thick) - thick;
		// The rim hangs in folds.
		float rim = -0.28 * body_half.y - 0.09 * body_half.y * cos(round_it * body_ribs) * smoothstep(0.4, 0.9, away / body_half.x);
		d = -smooth_min(-d, p.y - rim, 0.5 * body_thick);
		// What hangs in its middle.
		float inner = ellipsoid(p - vec3(0.0, 0.18 * body_half.y, 0.0), vec3(0.3, 0.62, 0.3) * body_half.xyx);
		at.z = inner < d ? 1.0 : 0.0;
		d = min(d, inner) * 0.85;
	} else {
		float e = 2.0 * t - 1.0;
		float wide = body_half.x * swell * (0.72 + 0.28 * e * e + 0.14 * max(-e, 0.0)) + ridge * (0.4 + 0.6 * t);
		float edge = 0.25 * body_half.x;
		vec2 q = vec2(away - wide, abs(p.y) - body_half.y) + edge;
		d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - edge;
		// Its mouth.
		float mouth = ellipsoid(p - vec3(0.0, body_half.y, 0.0), vec3(0.5, 0.35, 0.5) * body_half.xyx);
		d = -smooth_min(-d, mouth, 0.2 * body_half.x) * 0.85;
	}
#ifdef SKIN
	if (d < 0.05 * skin_cell) {
		// Without the swell, so that the folds go in and out with it.
		p.xz /= swell;
		vec3 q = abs(mod(p / skin_cell + 1.0, 4.0) - 2.0) - 1.0;
		float levels = levels_shown(footprint, 2.0 * skin_cell, skin_scale, skin_iterations);
		if (detail_levels > 0.0) {
			// More of them up close.
			levels = max(levels, levels_shown(4.0 * near, 2.0 * skin_cell, skin_scale, skin_iterations + detail_levels));
		}
		vec4 of_fold;
#ifdef SKIN_MENGER
		float df = fold_menger(q, levels, skin_scale, skin_offset, skin_rotation, of_fold);
#elif defined(SKIN_KALEIDO)
		float df = fold_kaleido(q, levels, skin_scale, skin_offset, skin_rotation, of_fold);
#else
		float df = fold_boxsphere(q, levels, skin_scale, skin_offset, skin_rotation, skin_min_radius2, of_fold);
#endif
		float deep = clamp(-d / skin_depth, 0.0, 1.0);
		d = max(d, min(df * skin_cell, d + skin_depth));
		at.z = max(at.z, deep);
	}
#endif
	return d;
}

// What grows on a creature up close (sdf_detail.gdshaderinc), on the arm or body that is nearest to
// `p`, which `d` is the distance to. `arm`: the place off its middle, along it and across, in units
// of its length, which is `own.y`; `beyond` as near_spine() gives it; `own.x` its radius there, and
// two random numbers; `press` is near_spine()'s. `share` is 1 but where arm and body melt into each other.
float creature_detail(vec3 p, float d, float near, float share, bool of_body, vec3 arm, vec2 beyond, float press, vec4 own, inout vec4 at) {
#ifdef SKIN
	if (of_body) {
		return d;
	}
#endif
	// 0 suckers, 1 warts, 2 small arms, 3 canals, 4 scales.
	int what = of_body ? (body_detail == 0 ? 3 : 2 - body_detail) : arm_detail;
	float around = of_body ? body_ribs * (what == 3 ? 3.0 : 2.0) : (what == 2 ? 7.0 : 6.0);
	if ((of_body ? body_detail : arm_detail) == 3) {
		what = 4;
		around = of_body ? scale_count.y : scale_count.x;
	}
	float radius = of_body ? max(length(p.xz), 1e-5) : own.x * own.y;
	float size = TAU * radius / around;
	float most = what == 2 ? SMALL_ARMS * size : (what == 3 ? 0.5 * LEAF_CELLS : SKIN_CELLS) * size;
	if (what == 4) {
		if (of_body) {
			// A column's cells are as long as at its widest, but for those on its top.
			press = body_bell ? 1.0 : mix(clamp(body_half.x / radius, 1.0, 1.4), 1.0, smoothstep(0.75, 0.95, (p.y - body_height) / body_half.y));
		} else {
			// The cells go by an arm that gets thinner evenly.
			press *= mix(arm_radius.x, arm_radius.y, arm.y) / own.x;
			// None on its round root, where all of it is at one place along the spine; and in the middle of
			// a tight bend there is no room for any.
			share *= smoothstep(0.0, own.x, arm.y) * smoothstep(0.1, 0.3, press);
			press = max(press, 0.1);
		}
		most = scale_most(press, of_body ? 0.0 : scale_crest) * size;
	}
	// All that is dear comes after this, for the few steps that are near enough.
	if (near >= 0.2 * size || share <= 0.0) {
		return d;
	}
	if (d > (what == 4 ? 1.4 : 2.0) * most) {
		return d - most;
	}
	// The cells keep angles, so that they are square wherever they are.
	float up;
	float round_it;
	uint id;
	if (of_body) {
		// The bell's are a globe's, and the column's go on over its edge to the middle. Both swell with it.
		p.y -= body_height;
		float swell = 1.0 + body_pulse * sin(now_life.y - 1.5 * p.y / body_half.y);
		if (body_bell) {
			vec3 q = p / vec3(swell, 2.0 - swell, swell) / body_half.xyx;
			float s = clamp(q.y / length(q), -0.9999, 0.9999);
			up = 0.5 * log((1.0 + s) / (1.0 - s));
		} else {
			up = p.y / body_half.x - log(radius / (swell * body_half.x));
		}
		round_it = at.y;
		id = own_seed();
	} else {
		// As wide as they are long: the arm's length over its radius, all along.
		float slope = max(arm_radius.x - arm_radius.y, 1e-4);
		up = -log(1.0 - arm.y * slope / arm_radius.x) / slope;
		if (beyond.x > 0.0) {
			// And on over the round tip, as over a globe.
			arm.x = beyond.y;
			float s = min(beyond.x / length(vec3(beyond, arm.z)), 0.9999);
			up += 0.5 * log((1.0 + s) / (1.0 - s));
			radius *= sqrt(1.0 - s * s);
			size = TAU * radius / around;
		}
		round_it = atan(arm.z, arm.x);
		id = uint(own.z * 255.0) * 256u + uint(own.w * 255.0);
	}
	vec2 g = vec2(up, round_it + PI) * around / TAU;
	if (what == 3) {
		// Canals wind. There are three to a rib, so that these waves close round it.
		g += vec2(0.35 * sin(g.y * TAU / 3.0 + 1.3 * g.x), 0.3 * sin(2.1 * g.x + sin(0.9 * g.x)));
		g.y = mod(g.y, around);
	}
	float light = 0.0;
	if (what == 3) {
		float tint;
		d -= 0.5 * share * leaf_cells(g.y, size, g.x * size, near, id, light, tint);
		at.w = light;
	} else if (what == 4) {
		// On the body their ends point down, as a roof's do.
		vec2 look;
		float plates = scale_plates(of_body ? vec2(-g.x, g.y) : g, size, d, press, around, of_body ? 0.0 : scale_crest, share, near, id, look);
		// All of them are within `most` of the skin, which says more than they do from further off.
		d = min(d, max(plates, d - most));
		if (of_body) {
			at.w = pack_scale(look);
		} else {
			at.z = pack_scale(look);
		}
	} else if (what == 2) {
		float small = small_arms(g, size, d, radius, share, around, now_life.y, near, id, light);
		if (small < d) {
			d = small;
			at.z = light;
		}
	} else {
		// Suckers sit on the side that the spots are on.
		float side = what == 0 && !of_body ? smoothstep(-0.4, 0.5, cos(round_it)) : 1.0;
		d -= share * side * skin_cells(g, size, what == 0 ? 1.0 : 0.0, near, id, light);
		if (of_body) {
			at.w = max(light, 0.0) * share;
		} else {
			at.z = light * side * share;
		}
	}
	// The cells' sides are steeper than what they stand on.
	return d * 0.7;
}
#endif

#ifdef LIFE_VINE
// Half the column's size along x and z, less its edges' rounding, which is z: for a round column
// 0, 0 and its radius.
uniform vec3 column = vec3(0.0, 0.0, 0.5);
// How high it climbs, how high once round takes it, and how many strands there are, by turns
// to the left and to the right.
uniform float vine_height = 4.0;
uniform float vine_rise = 2.0;
uniform float vine_strands = 4.0;
uniform vec2 vine_radius = vec2(0.045, 0.012);
// How far it wanders off its way, and stands off the column.
uniform float vine_wander = 0.08;
uniform float vine_off = 0.02;

// The bark of its strands: see sdf_detail.gdshaderinc.
const Bark VINE_BARK = Bark(0.035, 3.0, 0.14, 0.25, 0.0, 0.4);

float vine(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	vec2 inner = clamp(p.xz, -column.xy, column.xy);
	vec2 out_of = p.xz - inner;
	float away = length(out_of);
	trap = vec4(STEM, 0.0, FAR, 0.0);
	at = vec4(0.0);
	float over = max(max(-p.y, p.y - vine_height - leaf_size), 0.0);
	float shell = away - column.z - 1.1 * leaf_size - vine_off;
	if (shell > 0.1 || over > 0.1) {
		// Not near it at all.
		return length(vec2(max(shell, 0.0), over));
	}
	// The way round the column, from the middle of its +x side.
	float angle = away > 1e-5 ? atan(out_of.y, out_of.x) : 0.0;
	float round_it;
	if (abs(angle) <= 0.25 * PI) {
		round_it = inner.y;
	} else if (abs(angle) >= 0.75 * PI) {
		round_it = sign(angle) * (2.0 * column.x + 2.0 * column.y) - inner.y;
	} else {
		round_it = sign(angle) * (column.y + column.x) - sign(angle) * inner.x;
	}
	round_it += column.z * angle;
	float whole = 4.0 * (column.x + column.y) + TAU * column.z;
	float best = FAR;
	float limit = FAR;
	float strands = vine_strands * 0.5;
	float gap = vine_rise / strands;
	float slope = whole / length(vec2(whole, vine_rise));
	float climb = vine_rise / length(vec2(whole, vine_rise));
	for (int turning = 0; turning < 2; turning++) {
		float hand = turning == 0 ? 1.0 : -1.0;
		float place = round_it * hand / whole;
		// Waves that meet behind.
		float wander = vine_wander * (sin(place * TAU * 2.0 + p.y * 1.3 + float(turning) * 2.0) + 0.6 * sin(place * TAU * 5.0 - p.y * 2.1));
		float v = (p.y - place * vine_rise - wander) / gap + 0.25 * float(turning);
		float number = floor(v + 0.5);
		vec4 h = hash4(own_seed() + uint(mod(number, strands)) + uint(turning) * 32u);
		float dy = (v - number) * gap * slope;
		float along = p.y - dy * slope;
		float top = vine_height * now_life.x * (0.7 + 0.3 * h.x);
		float t = clamp(along / vine_height, 0.0, 1.0);
		float near_top = clamp((top - along) / (0.25 * vine_height), 0.0, 1.0);
		float thick = mix(vine_radius.x, vine_radius.y, t) * (0.25 + 0.75 * sqrt(near_top));
		float lift = away - column.z - vine_off - thick * 0.4 - 0.3 * float(turning) * vine_radius.x;
		float stem = length(vec3(dy, lift, max(along - top, 0.0) / climb)) - max(thick, 0.35 * footprint);
		limit = min(limit, (0.5 - abs(v - number)) * gap * slope + 0.05 * gap);
		vec3 crack;
		stem = barked(stem, VINE_BARK, vec3(lift, along / climb, dy), thick, vine_radius.x, 1.0, near,
				own_seed() + uint(h.w * 255.0) * 64u + uint(turning), crack);
		if (stem < best) {
			best = stem;
			trap = vec4(STEM, h.y, 0.0, t);
			at = vec4(along / climb, atan(dy, lift), crack.x, crack.z);
		}
		// Leaves by turns to its two sides.
		float side = dy < 0.0 ? 0.0 : 1.0;
		float on = along / climb / leaf_gap;
		float leaf = 2.0 * floor((on - side) * 0.5 + 0.5) + side;
		vec4 g = hash4(uint(int(leaf) + 4096) + uint(h.z * 255.0) * 8192u);
		float middle = (leaf + 0.5 * (g.x - 0.5)) * leaf_gap;
		// They come a little behind the strand's tip, and grow.
		float unfolded = smoothstep(0.0, 0.18, (top - middle * climb) / vine_height) * step(0.0, middle);
		if (unfolded > 0.02) {
			float long = leaf_size * unfolded * (0.65 + 0.7 * g.y);
			float lean = 0.35 + 0.7 * (g.z - 0.5);
			vec2 way = vec2(cos(lean), sin(lean));
			vec2 q = vec2(abs(dy) - 0.12 * long, along / climb - middle);
			q = vec2(dot(q, way), q.y * way.x - q.x * way.y);
			// They stand up from the wall, and nod one after the other.
			float nod = 0.35 + 0.4 * g.w + life_sway * sin(now_life.y - middle * 2.5 + g.x * 2.0);
			float off = (lift - nod * q.x - 0.25 * abs(q.y)) / sqrt(1.0 + nod * nod);
			// Broad at the stalk: two leaves side by side make a heart.
			float outline = leaf_outline(vec2(q.x, abs(q.y) - 0.35 * long * leaf_width), long, long * leaf_width);
			float vein;
			float tint;
			float d = leaf_plate(q, long, outline, off, max(leaf_thick, 0.35 * footprint), near, uint(int(leaf) + 4096), vein, tint) * 0.85;
			if (d < best) {
				best = d;
				trap = vec4(LEAF, clamp(g.w + 0.5 * (tint - 0.5), 0.0, 1.0), 0.0, t);
				at = vec4(along / climb, q.x / long, q.y / (1.35 * long * leaf_width) * (1.0 - 0.8 * vein), 1.0);
			}
		}
		limit = min(limit, (1.0 - abs(on - leaf)) * leaf_gap + 0.1 * leaf_gap);
	}
	trap.z = max(limit, 0.3 * best);
	return best;
}
#endif

#ifdef LIFE_BUDS
// Half the cone's angle at its tip as a sine and cosine, and its length from the tip to the rim.
uniform vec2 cone_slope = vec2(0.6, 0.8);
uniform float cone_length = 1.0;
// How much nearer to the tip each bud is than the last, as a logarithm, and which steps of the
// spiral lead from a bud to its two nearest neighbours: RayMarchLifePreset finds them.
uniform float bud_step = 0.05;
uniform vec2 bud_neighbours = vec2(8.0, 13.0);
// Its size against its distance from the tip, how far it leans up from the cone, and how far it
// stands out of it.
uniform float bud_size = 0.27;
uniform float bud_upward = 0.35;
uniform float bud_out = 0.2;
uniform float bud_levels : hint_range(1.0, 4.0) = 3.0;

// A cone with its rim at y = 0, 1 long: the distance, and in `along` the place from its tip.
float bud_cone(vec3 p, out float along) {
	vec2 q = vec2(length(p.xz), cone_slope.y - p.y);
	along = dot(q, cone_slope);
	float off = q.x * cone_slope.y - q.y * cone_slope.x;
	return length(vec2(max(off, 0.0), along - clamp(along, 0.0, 1.0))) + min(max(off, along - 1.0), 0.0);
}

vec2 bud_way(float steps) {
	float turn = steps * GOLDEN_ANGLE / TAU;
	return vec2((turn - floor(turn + 0.5)) * TAU * cone_slope.x, steps * bud_step);
}

// The buds of a cone round `p`, a place on it in units of its length: the nearest one's foot and
// its distance from the tip against the cone's length, and its number; and the next nearest's.
void find_buds(vec3 p, float along, out vec4 first, out vec4 second, out vec2 numbers) {
	// On the unrolled cone they are a grid.
	vec2 a = bud_way(bud_neighbours.x);
	vec2 b = bud_way(bud_neighbours.y);
	float over = 1.0 / (a.x * b.y - a.y * b.x);
	vec2 on = vec2(atan(p.z, p.x) * cone_slope.x, -log(clamp(along, 0.02, 1.0)));
	vec2 cell = floor(vec2(on.x * b.y - on.y * b.x, a.x * on.y - a.y * on.x) * over);
	vec2 nearest = vec2(FAR);
	first = vec4(0.0, 0.0, 0.0, 1.0);
	second = first;
	numbers = vec2(0.0);
	for (int k = 0; k < 4; k++) {
		vec2 corner = cell + vec2(float(k & 1), float(k >> 1));
		// None at the rim itself, where half of it would stand in the air.
		float n = clamp(dot(corner, bud_neighbours), floor(0.1 / bud_step), 3.9 / bud_step);
		float far = exp(-n * bud_step);
		float angle = n * GOLDEN_ANGLE;
		vec4 bud = vec4(cos(angle) * cone_slope.x * far, cone_slope.y * (1.0 - far), sin(angle) * cone_slope.x * far, far);
		float gap = length(p - bud.xyz) / far;
		if (gap < nearest.x) {
			nearest = vec2(gap, nearest.x);
			second = first;
			first = bud;
			numbers = vec2(n, numbers.x);
		} else if (gap < nearest.y) {
			nearest.y = gap;
			second = bud;
			numbers.y = n;
		}
	}
}

// `p` in the units of the cone that the bud is, and `size` with it.
vec3 into_bud(vec3 p, vec4 bud, float number, float level, inout float size) {
	// They swell one after the other, from the tip down.
	float breath = 1.0 + life_sway * sin(now_life.y - number * bud_step * 4.0 - level);
	float small = bud.w * bud_size * breath * mix(0.35, 1.0, now_life.x);
	vec2 outward = normalize(bud.xz + 1e-6);
	vec2 lean = normalize(vec2(cone_slope.y, cone_slope.x + 2.0 * bud_upward));
	vec3 up = vec3(outward.x * lean.x, lean.y, outward.y * lean.x);
	vec3 across = normalize(cross(up, vec3(-outward.y, 0.0, outward.x)));
	vec3 q = p - bud.xyz - up * bud_out * small;
	q = vec3(dot(q, across), dot(q, up), dot(q, cross(across, up)));
	// The cone's rim is wider than long: a bud of half that width.
	float to_unit = small / cone_slope.x;
	size *= to_unit;
	return q / to_unit + vec3(0.0, 0.35, 0.0);
}

// How much of the buds on a cone `size` long is shown where a pixel is `footprint` wide.
float buds_shown(float level, float size, float along, float footprint) {
	return clamp(bud_levels - level, 0.0, 1.0) * (1.0 - smoothstep(0.25, 0.7, footprint / (size * bud_size * 0.7 * max(along, 0.05))));
}

float buds(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	p /= cone_length;
	trap = vec4(BODY, 0.0, FAR, 0.0);
	// at.z is how near a bud's tip the place is, and 0 between the buds, where it is dark.
	at = vec4(0.0, 0.0, 0.75, 0.0);
	float along;
	float plain = bud_cone(p, along);
	if (plain > 0.6 * bud_size) {
		return (plain - bud_size * 0.5) * cone_length;
	}
	float shown = buds_shown(0.0, cone_length, along, footprint);
	float core = (plain + 0.35 * bud_size * max(along, 0.0)) * cone_length;
	plain *= cone_length;
	if (shown <= 0.0) {
		return plain;
	}
	vec4 pair[2];
	vec2 numbers;
	find_buds(p, along, pair[0], pair[1], numbers);
	float best = FAR;
	// Buds that touch reach into each other's room: follow both.
	for (int k = 0; k < 2; k++) {
		float number = k == 0 ? numbers.x : numbers.y;
		float size = cone_length;
		vec3 q = into_bud(p, pair[k], number, 0.0, size);
		float of_bud = bud_cone(q, along) * size;
		if (of_bud - 0.5 * bud_size * size > best) {
			continue;
		}
		// Rounded, so that light catches its edge.
		float d = of_bud - 0.05 * size;
		float cores = core;
		float top = 1.0 - along;
		for (float level = 1.0; level < 12.0; level++) {
			float here = buds_shown(level, size, along, footprint);
			// Those beyond `bud_levels` come in by the pixel at the place itself; each is only half as
			// large as the last, so there are two of them for one of detail_levels.
			here = max(here, level_shown(0.5 * (level - ceil(bud_levels)), size * bud_size * max(along, 0.05), near) * step(ceil(bud_levels), level));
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
		if (d < best) {
			best = d;
			trap.y = hash4(own_seed() + uint(number)).x;
			trap.w = 1.0 - pair[k].w;
			at.x = number;
			at.z = mix(0.75, d < core ? top : 0.0, shown);
		}
	}
	return mix(plain, min(best, core), shown);
}
#endif

#ifdef LIFE_ROSETTE
uniform float petal_rings = 7.0;
uniform float petal_count = 5.0;
uniform float petal_length = 0.5;
// The innermost's length against the outermost's.
uniform float petal_inner = 0.35;
uniform float petal_width = 0.26;
uniform float petal_thick = 0.05;
// How far they lean out at the root, the innermost and the outermost, closed and open.
uniform vec2 petal_closed = vec2(0.02, 0.25);
uniform vec2 petal_open = vec2(0.15, 1.25);
// How far a petal bends, inwards if less than 0: closed and open.
uniform vec2 petal_bend = vec2(-0.6, -0.5);
uniform float petal_cup = 0.8;
// Where it is widest, as a part of its length.
uniform float petal_full = 0.6;
// The stalk under it, and the middle's size.
uniform float stalk_height = 0.05;
uniform float stalk_radius = 0.03;
uniform float middle_size = 0.05;

float rosette(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	float lean = life_sway * 0.4 * sin(now_life.z);
	p.x -= lean * p.y * p.y;
	vec3 q = p - vec3(0.0, stalk_height, 0.0);
	float away = length(q.xz);
	float round_it = atan(q.z, q.x);
	float d = length(vec2(away, q.y - clamp(q.y, -stalk_height, 0.0))) - stalk_radius * (1.0 + 0.4 * smoothstep(-0.3 * petal_length, 0.0, q.y));
	trap = vec4(STEM, 0.5, FAR, 0.0);
	at = vec4(q.y / petal_length, round_it, 0.0, 0.0);
	float outside = length(q - vec3(0.0, 0.4 * petal_length, 0.0)) - 1.15 * petal_length;
	if (outside > 0.1) {
		return min(d, outside);
	}
	float middle = ellipsoid(q - vec3(0.0, 0.3 * middle_size, 0.0), vec3(1.0, 1.2, 1.0) * middle_size);
	if (middle < d) {
		d = middle;
		trap = vec4(BODY, 0.5, FAR, 1.0);
		at = vec4(q.y / middle_size, round_it, 1.0, 0.0);
	}
	float limit = FAR;
	float wedge = TAU / petal_count;
	for (float ring = 0.0; ring < petal_rings; ring++) {
		// Five steps of the golden angle are a whole turn less this.
		float first = -ring * 0.5672 + 0.2 * float(own_seed() % 32u);
		float place = (round_it - first) / wedge;
		float before = floor(place);
		// Petals overlap: ask the two this place is between.
		for (float next = 0.0; next < 2.0; next++) {
			float number = before + next;
			float angle = round_it - first - number * wedge;
			float order = (ring + mod(number, petal_count) / petal_count) / petal_rings;
			vec4 h = hash4(own_seed() + uint(ring) * 16u + uint(mod(number, petal_count)));
			vec3 e = vec3(away * cos(angle), q.y, away * sin(angle));
			float widest = petal_width * petal_length;
			// Too far to its side to be the nearest.
			if ((abs(e.z) - widest) * 0.85 > d) {
				continue;
			}
			float long = petal_length * mix(petal_inner, 1.0, order) * (1.0 - 0.2 * life_variety * h.x);
			// The outer ones open first.
			float open = clamp(now_life.x * 1.6 - 0.6 * (1.0 - order), 0.0, 1.0);
			open = open * open * (3.0 - 2.0 * open);
			float wave = life_sway * sin(now_life.y - 3.0 * order) * (0.4 + 0.6 * open);
			float tilt = mix(mix(petal_closed.x, petal_closed.y, order), mix(petal_open.x, petal_open.y, order), open) + wave + 0.3 * life_variety * (h.y - 0.5);
			e.x -= 0.3 * middle_size + 0.02 * petal_length * order;
			// Along one arc, from the root on.
			vec2 way = vec2(sin(tilt), cos(tilt));
			vec2 s = vec2(dot(e.xy, vec2(way.y, -way.x)), dot(e.xy, way));
			float curved = mix(petal_bend.x, petal_bend.y, open) / long;
			curved = abs(curved) < 1e-3 ? 1e-3 : curved;
			float reach = length(vec2(1.0 - curved * s.x, curved * s.y));
			float off = (2.0 * s.x - curved * dot(s, s)) / (1.0 + reach);
			float along = atan(curved * s.y, 1.0 - curved * s.x) / curved;
			float t = clamp(along / long, 0.0, 1.0);
			// Narrow at the root, round where it is widest, and pointed.
			float wide = petal_width * long;
			vec2 flat_on = vec2(along, e.z);
			float outline = smooth_min(leaf_outline(flat_on, long, 0.8 * wide),
					egg_outline(flat_on, 0.3 * wide, wide, petal_full * long), 0.5 * wide);
			// Thick in its middle, and round at its edge.
			float thick = max(petal_thick * long * (0.45 + 0.55 * smoothstep(0.0, -0.8 * wide, outline)), 0.35 * footprint);
			off += petal_cup * e.z * e.z / long;
			float petal = (length(vec2(max(outline + thick, 0.0), off)) - thick) * 0.85;
			// Veins from its foot to its tip, and cells between them.
			float vein = 0.0;
			float veins = 0.3 * wide;
			if (petal - LEAF_CELLS * veins < d && level_shown(0.0, veins, near) > 0.0) {
				if (petal > 2.0 * LEAF_CELLS * veins) {
					petal -= LEAF_CELLS * veins;
				} else {
					float tint;
					float high = leaf_cells(e.z / veins, veins, along, near, uint(ring) * 16u + uint(mod(number, petal_count)), vein, tint);
					// Not where the edge turns round to its other side.
					petal -= 0.8 * high;
					petal *= 0.8;
					vein = 0.5 * vein + 0.7 * (tint - 0.5);
				}
			}
			if (petal < d) {
				d = petal;
				// Its colours use no random number, but this.
				trap = vec4(LEAF, vein, FAR, order);
				at = vec4(t, e.z / wide, off / thick, wide / long);
			}
		}
		limit = min(limit, away * sin(min((0.6 + min(place - before, before + 1.0 - place)) * wedge, 1.5)));
	}
	trap.z = max(max(limit, 0.0) + 0.03 * petal_length, 0.35 * d);
	return d;
}
#endif

#ifdef LIFE_FUR
#include "res://Experiments/RayMarch/sdf_fur.gdshaderinc"
#endif

#ifdef LIFE_CHAIN
#include "res://Experiments/RayMarch/sdf_chain.gdshaderinc"
#endif

#ifdef LIFE_HEAD
#include "res://Experiments/RayMarch/sdf_head.gdshaderinc"
#endif

// What life_distance() gives: the distance at `p`. In `trap`: which kind of surface is nearest, a
// random number of its own, how far any other part is at least, and the place from the root, 0,
// to the tip, 1. In `at` the place on the part, for its colours. `footprint` is a pixel's width for
// all of the thing, and `near` its width at the place itself, for sdf_detail.gdshaderinc; FAR for none.
float life_distance(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	trap = vec4(0.0, 0.0, FAR, 0.0);
	at = vec4(0.0);
#ifdef LIFE_VINE
	return vine(p, footprint, near, trap, at);
#elif defined(LIFE_BUDS)
	return buds(p, footprint, near, trap, at);
#elif defined(LIFE_ROSETTE)
	return rosette(p, footprint, near, trap, at);
#elif defined(LIFE_FUR)
	return furry(p, near, trap, at);
#elif defined(LIFE_CHAIN)
	return chain(p, footprint, near, trap, at);
#elif defined(LIFE_HEAD)
	return head(p, footprint, near, trap, at);
#else
	float best = FAR;
	float turning = atan(p.z, p.x) / TAU * arm_count;
	float away = length(p.xz);
	float limit = FAR;
#ifdef LIFE_FERN
#define ARM_WIDTH (frond_width + 0.02)
#elif defined(LIFE_TENDRIL)
#define ARM_WIDTH (1.3 * leaf_size + arm_radius.x)
#else
#define ARM_WIDTH (1.2 * arm_radius.x)
	p.y += body_bob * sin(now_life.y + 0.6);
	// The nearest arm, as creature_detail() has it.
	vec3 its_place = vec3(0.0);
	vec2 its_beyond = vec2(0.0);
	float its_press = 1.0;
	vec4 its_own = vec4(0.0);
	// How far the others are, at least, and the nearest itself by the same measure.
	float others = FAR;
	float its_apart = FAR;
#endif
	// From afar, about 8 m in a picture 1080 pixels high, what a third arm would mend is too small to see.
	int asked = footprint > 0.008 ? 2 : arms_asked;
	// The most that an arm slants to its side, and how far from its root this place can be.
	vec2 slanted = vec2(sin(0.25 * life_variety), cos(0.25 * life_variety));
	float reach = length(vec2(away + arm_from.x, p.y - arm_from.y));
	for (float ring = 0.0; ring < arm_rings; ring++) {
		float place = turning - 0.5 * ring;
		// The two arms this place is between, if there are two, the nearer first, and the next one beside that.
		float nearest = floor(place + 0.5);
		float beside = abs(place - nearest);
		float to_side = place < nearest ? -1.0 : 1.0;
		for (int k = 0; k < min(int(arm_count), asked); k++) {
			if (k == 2) {
				// How far it is at least: it lies in its plane, but that turns and slants away from where its
				// angle says. So high up and near the axis it may be the nearest of all.
				float turned = (1.0 + beside - 0.225 * life_variety) * TAU / arm_count;
				float rest = away * sin(min(turned, 0.5 * PI)) * slanted.y - reach * slanted.x - ARM_WIDTH * arm_length * pow(arm_inner, ring);
				if (rest > 0.5 * best) {
					limit = min(limit, rest);
					break;
				}
			}
			vec4 h;
			float size;
			vec3 q = into_arm(p, nearest + (k == 0 ? 0.0 : k == 1 ? to_side : -to_side), ring, h, size);
			// It lies in its plane, but for its width, and is no longer than its length: often that
			// says already that it is not the nearest.
			float apart = max(abs(q.z), length(q) - 1.0) - ARM_WIDTH;
			if (apart * size > best) {
#ifdef LIFE_CREATURE
				// Only of the two: the small arms are as long as these leave room for.
				others = k < 2 ? min(others, apart * size) : others;
#endif
				continue;
			}
			float off;
			vec2 beyond;
			float press;
			float along = near_spine(q.xy, h.z > 0.5 ? 1 : 0, arm_radius, off, beyond, press);
			q = vec3(off, along, q.z);
			vec4 of_trap = vec4(FLESH, h.x, FAR, along);
			vec4 of_at;
#ifdef LIFE_FERN
			float d = frond(q, footprint / size, near / size, h.x, of_trap, of_at) * size;
#elif defined(LIFE_TENDRIL)
			float d = tendril(q, footprint / size, near / size, h.x, of_trap, of_at) * size;
#else
			float d = creature_arm(q, footprint / size, h.x, of_at) * size;
#endif
			limit = min(limit, of_trap.z * size);
#ifdef LIFE_CREATURE
			others = min(others, d < best ? its_apart : apart * size);
			its_apart = d < best ? apart * size : its_apart;
#endif
			if (d < best) {
				best = d;
				trap = of_trap;
				at = of_at;
#ifdef LIFE_CREATURE
				its_place = q;
				its_beyond = beyond;
				its_press = press;
				its_own = vec4(of_at.w, size, h.xy);
#endif
			}
		}
		if (arm_count >= 2.0 && asked < 3) {
			limit = min(limit, away * sin(min((0.4 + beside) * TAU / arm_count, 1.5)) + 0.03 * arm_length);
		}
	}
	// The other arms are much like these two.
	trap.z = max(limit, 0.5 * best);
#ifdef LIFE_CREATURE
	vec4 of_body;
	float body = creature_body(p, footprint, near, of_body);
	float apart = abs(body - best);
	bool on_body = body < best;
	if (on_body) {
		trap.xw = vec2(BODY, of_body.x);
		at = of_body;
	}
	float arm_best = best;
	best = smooth_min(best, body, body_blend);
	if (near < FAR && detail_levels > 0.0) {
		float share = clamp(4.0 * apart / body_blend, 0.0, 1.0);
		if (!on_body && arm_detail == 2) {
			// Shorter where another arm may be as near, whose own would meet them.
			share *= clamp((others - arm_best) / (0.5 * its_own.x * its_own.y), 0.0, 1.0);
		}
		best = creature_detail(p, best, near, share, on_body, its_place, its_beyond, its_press, its_own, at);
	}
#endif
	return best;
#endif
}
