// What grows as a chain of rings, for sdf_life.gdshaderinc with LIFE_CHAIN: a seahorse, an ammonite, a
// crawler, a colony of spirals. In metres, as all of the living things.
//
// Two spines leave one place, the hip, in opposite directions: number 0 to the head, number 1 to the tail. Each
// is a curve in a plane of ARCS arcs, as the arms of the others are, but how far each arc bends is a number of
// its own, and so is how thick the body is at its ends. Either can have a length of 0: then it is not
// there, but still gives its shape to what follows.
//
// At the rings grow smaller chains, and on those smaller again. They are the end of one of the spines, moved,
// turned and made smaller. So the shape repeats itself as in the seahorses of the Mandelbrot set, nothing more
// need be passed from vertex to pixel, and all of them unroll together with the large one.

#define ARMS
const int ARCS = 6;
const int SPINES = 2;
#define SPINE_ENDS 13
// As sdf_life.gdshaderinc has it for the others: where each arc starts, and its direction made longer by STORED +
// its curvature; both first ones share an entry. The number is larger here, as an arc's curvature must
// stay below it, and the last arcs of a tight spiral are short and bend far.
varying flat vec4 spine[SPINE_ENDS];
const float STORED = 512.0;

// How far each arc bends when open and when shut, in radians, less than 3: six to the head, then six to the tail.
// More than 0 is to the side that the head's half has at its right hand, x, where it stands upright.
uniform float spine_open[12];
uniform float spine_shut[12];
// How thick it is at the arcs' ends, the hip first: seven to the head, then seven to the tail.
uniform float spine_radius[14];
// How far along each arc starts, from 0 to 1, for each spine, and 1 for its end: RayMarchLifePreset works it out.
uniform float spine_starts[14];
// Of the head's half and of the tail's: how long, and how much it sways.
uniform vec2 spine_length = vec2(0.5, 0.5);
uniform vec2 spine_sway = vec2(1.0, 1.0);
uniform float spine_waves = 0.7;
// Where the hip is, along x and how high, and how far it leans to x there.
uniform vec2 spine_from = vec2(0.0, 0.5);
uniform float spine_lean = 0.0;
// How far all of it goes up and down.
uniform float spine_bob = 0.0;
// Its width against its depth at the hip, less or more than 1; at the ends it is round.
uniform float spine_flat = 1.0;

// How many rings are on each half, and how far apart the last are against the first.
uniform vec2 ring_count = vec2(12.0, 26.0);
uniform vec2 ring_shrink = vec2(0.6, 0.2);
// How far rings, the ridges along the corners, and the knobs where both meet stand out, against the radius.
uniform float ring_high = 0.08;
uniform float corner_high = 0.1;
uniform float knob_high = 0.2;
// 0 for sharp edges with hollows between, 1 for round waves.
uniform float ring_round : hint_range(0.0, 1.0) = 0.0;
// How many corners go round: even, as every other one is gone at the tail's end by corner_fade.
uniform float corner_count = 8.0;
uniform float corner_fade : hint_range(0.0, 1.0) = 1.0;
// Thorns on the knobs, against the radius, on every so manyth ring.
uniform float thorn_high = 0.0;
uniform float thorn_every = 1.0;
// What the skin has close up: 0 warts, 1 fine lines between the rings, as a shell grows.
uniform int spine_skin = 0;

// What grows at the rings: 0 nothing, 1 curled chains, 2 leaves, 3 legs.
uniform int side_kind = 0;
// On every so manyth ring, and between which places along the head's half and along the tail's.
uniform float side_every = 1.0;
uniform vec4 side_where = vec4(0.0, 1.0, 0.0, 1.0);
// Their length at the first of these places and at the last, in metres.
uniform vec2 side_length = vec2(0.3, 0.1);
// One row, two that mirror each other, or four, two more of them on the other side; how far round from the front it is, in radians, and how
// far they lean to the end of the half that they are on.
uniform float side_rows = 1.0;
uniform float side_angle = 3.14159265;
uniform float side_lean = 0.0;
// Of a curled chain: its radius at the root and at the tip, against its length; which spine it is like, and from
// which arc on; 1 or -1 for the way it curls; how many smaller ones are on it, how large, and how often again.
uniform vec2 curl_radius = vec2(0.09, 0.02);
uniform int curl_spine = 1;
uniform int curl_first = 2;
uniform float curl_hand = 1.0;
uniform float curl_count = 9.0;
uniform float curl_small = 0.4;
uniform int curl_levels = 1;

// A fin along the back of the head's half: how high, and from where to where.
uniform vec3 fin = vec3(0.0, 0.1, 0.5);
// 0 none, 1 a seahorse's, 2 a crawler's, 3 an ammonite's, which is at the hip; how large, how far it is turned
// down from the neck's direction, and how long its snout is.
uniform int head_kind = 0;
uniform float head_size = 0.1;
uniform float head_turn = 1.4;
uniform float head_snout = 1.0;
// The arms round an ammonite's mouth: how many, and how long, in metres.
uniform float crown_count = 10.0;
uniform float crown_length = 0.3;

vec4 arc_start(int which, int i) {
	return i == 0 ? vec4(0.0, 0.0, 0.0, STORED + spine[0][which]) : spine[which * ARCS + i];
}

// `life` is now_life. A varying can only be set in vertex() itself.
vec4[SPINE_ENDS] make_spines(vec4 life) {
	vec4 made[SPINE_ENDS];
	made[0] = vec4(0.0);
	for (int which = 0; which < SPINES; which++) {
		vec2 at = vec2(0.0);
		float turn = 0.0;
		for (int i = 0; i < ARCS; i++) {
			float along = spine_starts[which * 7 + i];
			float part = spine_starts[which * 7 + i + 1] - along;
			// It opens from the hip on: the tips are the last to unroll.
			float open = clamp(life.x * 1.7 - 0.7 * along, 0.0, 1.0);
			open = open * open * (3.0 - 2.0 * open);
			float bend = mix(spine_shut[which * ARCS + i], spine_open[which * ARCS + i], open);
			float phase = life.y - along * spine_waves * TAU + float(which) * 2.4;
			bend += life_sway * spine_sway[which] * part * (1.0 + 3.0 * along) * (sin(phase) + 0.4 * sin(1.7 * phase + 1.0));
			bend = clamp(bend, -3.0, 3.0);
			float curved = bend / part;
			vec2 way = vec2(sin(turn), cos(turn));
			if (i == 0) {
				made[0][which] = curved;
			} else {
				made[which * ARCS + i] = vec4(at, way * (STORED + curved));
			}
			float chord = abs(bend) < 1e-3 ? part : 2.0 * sin(0.5 * bend) / curved;
			at += chord * vec2(sin(turn + 0.5 * bend), cos(turn + 0.5 * bend));
			turn += bend;
		}
		made[which * ARCS + ARCS] = vec4(at, STORED * vec2(sin(turn), cos(turn)));
	}
	return made;
}

// Where a point is on a spine, all in units of its length.
struct Place {
	// How far along it, from 0 to 1, and how far off it in its plane, more than 0 on its right hand.
	float along;
	float off;
	// How thick it is there, and how far the point is from a round tube of that.
	float thick;
	float away;
	// How long a piece of the spine is at the point: less than 1 on the inside of a bend.
	float press;
	// How far past the tip, and there to the side.
	vec2 beyond;
	// How far the nearest other turn of a spiral is, at least, and which way it bends.
	float other;
	float hand;
};

// The nearest place on a spine from arc `first` on, for a point `p` in its plane and `z` off it. It is as thick
// as spine_radius says, or if taper.x is not less than 0, evenly from taper.x to taper.y. `end_kind`:
// at its start it has a round end, 0; or none, as another begins there, 1; or a flat one, as a shell's mouth has, 2.
Place near_chain(vec2 p, float z, int which, int first, vec2 taper, int end_kind) {
	Place best;
	best.along = 0.0;
	best.off = 0.0;
	best.thick = 0.0;
	best.away = FAR;
	best.press = 1.0;
	best.beyond = vec2(0.0);
	best.other = FAR;
	best.hand = 1.0;
	float start = spine_starts[which * 7 + first];
	float along = start;
	float unit = 1.0 / max(spine_length[which], 1e-3);
	float each[6] = {FAR, FAR, FAR, FAR, FAR, FAR};
	int its_arc = first;
	vec4 its = vec4(0.0);
	vec4 from = arc_start(which, first);
	float stored = length(from.zw);
	for (int i = first; i < ARCS; i++) {
		vec4 to = spine[which * ARCS + i + 1];
		float next = spine_starts[which * 7 + i + 1];
		float curved = stored - STORED;
		vec2 way = from.zw / stored;
		vec2 q = p - from.xy;
		q = vec2(dot(q, vec2(way.y, -way.x)), dot(q, way));
		stored = length(to.zw);
		float left = dot(to.xy - p, to.zw) / stored;
		vec2 thick = taper.x >= 0.0 ? mix(taper.xx, taper.yy, (vec2(along, next) - start) / (1.0 - start))
				: vec2(spine_radius[which * 7 + i], spine_radius[which * 7 + i + 1]) * unit;
		if (q.y >= 0.0 && left >= 0.0) {
			// How far along the arc, near enough: right at both ends and in the middle.
			float on = q.y / max(q.y + left, 1e-6);
			on = taper.x >= 0.0 ? on : on * on * (3.0 - 2.0 * on);
			float here = mix(thick.x, thick.y, on);
			float reach = length(vec2(1.0 - curved * q.x, curved * q.y));
			float side = (2.0 * q.x - curved * dot(q, q)) / (1.0 + reach);
			float away = length(vec2(side, z)) - here;
			each[i] = away;
			if (away < best.away) {
				best.away = away;
				best.off = side;
				best.thick = here;
				best.hand = curved < 0.0 ? -1.0 : 1.0;
				its = vec4(q, curved, along);
				its_arc = i;
			}
		}
		{
			// Where one arc or half goes over into the next, only for places that are beside neither: a ball as thick as the
			// body would stand out of it where that gets thinner.
			float away = length(vec3(q, z)) - (i > first || end_kind == 1 ? 0.7 : 1.0) * thick.x;
			if (i == first && end_kind == 2) {
				away = length(vec2(max(length(vec2(q.x, z)) - thick.x, 0.0), q.y));
			}
			each[i] = min(each[i], away);
			if (away < best.away) {
				best.away = away;
				best.off = q.x < 0.0 ? -length(q) : length(q);
				best.thick = thick.x;
				best.hand = curved < 0.0 ? -1.0 : 1.0;
				its = vec4(0.0, 0.0, 0.0, along);
				its_arc = i;
			}
		}
		from = to;
		along = next;
	}
	vec2 q = p - from.xy;
	float end = taper.x >= 0.0 ? taper.y : spine_radius[which * 7 + ARCS] * unit;
	float away = length(vec3(q, z)) - end;
	if (away < best.away) {
		best.away = away;
		best.along = 1.0;
		best.thick = end;
		best.beyond = vec2(dot(q, from.zw), dot(q, vec2(from.w, -from.z))) / STORED;
		best.off = best.beyond.y < 0.0 ? -length(q) : length(q);
		its_arc = ARCS - 1;
	} else {
		float curved = abs(its.z) < 1e-4 ? 1e-4 : its.z;
		best.along = clamp(its.w + atan(curved * its.y, 1.0 - curved * its.x) / curved, 0.0, 1.0);
		best.press = clamp(1.0 - its.z * best.off, 0.0, 2.0);
	}
	for (int i = first; i < ARCS; i++) {
		if (abs(i - its_arc) > 1) {
			best.other = min(best.other, each[i]);
		}
	}
	return best;
}

// The place on a spine at `along`, and its direction there.
void spine_at(int which, float along, out vec2 at, out vec2 way) {
	int i = 0;
	while (i < ARCS - 1 && spine_starts[which * 7 + i + 1] <= along) {
		i++;
	}
	vec4 from = arc_start(which, i);
	float stored = length(from.zw);
	float curved = stored - STORED;
	way = from.zw / stored;
	vec2 right = vec2(way.y, -way.x);
	float far = along - spine_starts[which * 7 + i];
	float turn = curved * far;
	float chord = abs(turn) < 1e-3 ? far : 2.0 * sin(0.5 * turn) / curved;
	at = from.xy + chord * (way * cos(0.5 * turn) + right * sin(0.5 * turn));
	way = way * cos(turn) + right * sin(turn);
}

// Rings are not quite evenly apart, by life_variety.
float ring_wobble(float n) {
	float own = float(life_seed) * 1.7 + drift_own_seed * 40.0;
	return 0.3 * life_variety * (sin(1.9 * n + own) - sin(own));
}

// Which ring a place is at, whole at its middle, from 0 at the hip on; and in `apart` how far it is there to the next.
float ring_at(int which, float along, out float apart) {
	float shrink = clamp(ring_shrink[which], 0.02, 0.98);
	float left = max(1.0 - along * (1.0 - shrink), 1e-4);
	float to_log = -log(shrink);
	apart = left * to_log / (ring_count[which] * (1.0 - shrink));
	float n = -ring_count[which] * log(left) / to_log;
	return n + ring_wobble(n);
}

// Where along the spine that is.
float along_ring(int which, float n) {
	float even = n - ring_wobble(n - ring_wobble(n));
	float shrink = clamp(ring_shrink[which], 0.02, 0.98);
	return (1.0 - pow(shrink, even / ring_count[which])) / (1.0 - shrink);
}

// How much of the most that the ridges can be steep the distance is divided by.
#ifndef BONES_STEEP
#define BONES_STEEP 0.8
#endif

// How high a row of ridges is at `x`, 1 at whole numbers.
float ridge(float x) {
	float off = abs(fract(x + 0.5) - 0.5) * 2.0;
	return mix((1.0 - off) * (1.0 - off), 0.5 + 0.5 * cos(PI * off), ring_round);
}

float thorn(vec3 p, float long, float wide) {
	float on = clamp(p.y / long, 0.0, 1.0);
	return length(vec3(p.x, p.y - on * long, p.z)) - wide * (1.0 - on) * (1.0 - 0.5 * on) - 0.02 * wide;
}

float rod(vec3 p, vec3 from, vec3 to, vec2 radius) {
	vec3 way = to - from;
	float on = clamp(dot(p - from, way) / dot(way, way), 0.0, 1.0);
	return length(p - from - way * on) - mix(radius.x, radius.y, on);
}

// A curled chain of length 1 that grows from the origin along y, with smaller ones on it. `look`: the place along the one
// that is nearest, how high its ring is there, which level it is of, and a random number. `limit`: how far
// away one can be that was not asked.
float curls(vec3 v, float footprint, uint id, inout float limit, out vec4 look) {
	int which = curl_spine;
	float start = spine_starts[which * 7 + curl_first];
	float whole = 1.0 - start;
	vec4 from = arc_start(which, curl_first);
	vec2 way = normalize(from.zw);
	float best = FAR;
	float size = 1.0;
	look = vec4(0.0);
	for (int level = 0; level < 3; level++) {
		vec2 p = from.xy + whole * (v.x * vec2(way.y, -way.x) + v.y * way);
		float z = v.z * whole;
		Place place = near_chain(p, z, which, curl_first, curl_radius * whole, 0);
		float along = clamp((place.along - start) / whole, 0.0, 1.0);
		float rings = curl_count * 2.0;
		float high = ridge(sqrt(along) * rings + 0.5);
		// As wide as the rings are apart at least, or they are left out.
		float seen = 1.0 - smoothstep(0.15, 0.5, footprint * rings / size);
		float d = (place.away - 0.12 * place.thick * high * seen) / whole * size;
		if (place.away < 3.0 * place.thick) {
			d *= mix(1.0, 0.85, seen);
		}
		vec4 h = hash4(id);
		if (d < best) {
			best = d;
			look = vec4(along, mix(0.5, high, seen), float(level), h.x);
		}
		limit = min(limit, max(place.other, 0.0) / whole * size + 0.02 * size);
		if (level >= curl_levels) {
			break;
		}
		// The next smaller ones: of the two that this place is between, the one whose ball is nearer.
		float row = along * curl_count;
		float least = FAR;
		vec3 next = vec3(0.0);
		float its_size = 1.0;
		float its_row = 0.0;
		for (int k = 0; k < 2; k++) {
			float number = floor(row - 0.5) + float(k) + 0.5;
			if (number < 1.0 || number > curl_count - 0.4) {
				continue;
			}
			float on = number / curl_count;
			float small = curl_small * (1.0 - 0.75 * on) * (1.0 - smoothstep(0.1, 0.35, footprint / (size * curl_small * curl_radius.x * 2.0)));
			if (small < 0.03) {
				continue;
			}
			vec2 at;
			vec2 to;
			spine_at(which, start + whole * on, at, to);
			vec2 off = p - at;
			// On the outside of the bend.
			vec3 w = vec3(dot(off, to) * place.hand * curl_hand, -dot(off, vec2(to.y, -to.x)) * place.hand - 0.6 * mix(curl_radius.x, curl_radius.y, on) * whole, z);
			// By turns a little to one side and to the other.
			float slant = mod(floor(number), 2.0) < 0.5 ? 0.45 : -0.45;
			w.yz = vec2(w.y * cos(slant) - w.z * sin(slant), w.y * sin(slant) + w.z * cos(slant));
			w /= whole * small;
			float ball = (length(w - vec3(0.1, 0.35, 0.0)) - 0.45) * small * size;
			if (ball < least) {
				limit = min(limit, max(least, 0.03 * size * small));
				least = ball;
				next = w;
				its_size = small;
				its_row = number;
			} else {
				limit = min(limit, max(ball, 0.03 * size * small));
			}
		}
		if (least > best) {
			break;
		}
		v = next;
		size *= its_size;
		id = id * 31u + uint(its_row);
	}
	return best;
}

// A frond of flat leaves of length 1, along y, in the plane of x and y. `look` as the paint wants it: the place along the
// leaf, across it, and how much of a vein it is.
float kelp(vec3 v, float footprint, float phase, out vec4 look) {
	// Waves run through it to its tip.
	v.z -= 0.1 * v.y * sin(3.0 * v.y - phase);
	v.x -= 0.12 * v.y * v.y * sin(2.0 * v.y - 0.7 * phase + 1.0);
	const float GAP = 0.2;
	const vec2 LEAN = vec2(0.62, 0.785);
	float side = abs(v.x);
	float row = clamp(floor((v.y - 0.16 - side * LEAN.y / LEAN.x) / GAP + 0.5), 0.0, 3.0);
	vec2 e = vec2(side, v.y - 0.16 - row * GAP);
	e = vec2(dot(e, LEAN), dot(e, vec2(-LEAN.y, LEAN.x)));
	float long = 0.44 - 0.07 * row;
	float outline = leaf_outline(e, long, 0.21 * long);
	// And one at its end.
	vec2 last = vec2(v.y - 0.72, v.x);
	float end = leaf_outline(last, 0.32, 0.075);
	if (end < outline) {
		outline = end;
		e = last;
		long = 0.32;
	}
	float thick = max(0.008, 0.35 * footprint);
	float on = clamp(v.y, 0.0, 0.8);
	float stalk = length(vec3(v.x, v.y - on, v.z)) - max(0.018 * (1.2 - on), 0.35 * footprint);
	// Its edge curls.
	float d = plate(outline, v.z + 0.35 * abs(e.y) - 0.03, thick) * 0.85;
	look = vec4(e.x / long, clamp(e.y / (0.21 * long), -1.0, 1.0), 0.0, 1.0);
	if (stalk < d) {
		look = vec4(0.1, 0.0, 0.0, 1.0);
	}
	return min(d, stalk) * 0.85;
}

float egg(vec3 p, vec3 middle, vec3 radius) {
	return ellipsoid(p - middle, radius);
}

// A head in units of head_size: x to the front, y up, the neck at the origin. `kind` is the surface's, and
// `look` for the paint: for an eye how far from its middle, in radians.
float chain_head(vec3 p, float footprint, float near, out float kind, out vec4 look) {
	kind = BODY;
	look = vec4(0.0, 0.0, 0.6, 1.0);
	float side = abs(p.z);
	vec3 m = vec3(p.xy, side);
	float d;
	vec3 eye;
	float eye_radius;
	if (head_kind == 1) {
		// A seahorse's: a deep skull, a tube for a snout, cheeks, and a crown.
		d = egg(m, vec3(0.05, 0.0, 0.0), vec3(0.62, 0.5, 0.36));
		vec3 mouth = vec3(0.45 + head_snout, -0.2 - 0.06 * head_snout, 0.0);
		d = smooth_min(d, rod(m, vec3(0.3, -0.12, 0.0), mouth, vec2(0.2, 0.125)), 0.32);
		d = smooth_min(d, egg(m, mouth + vec3(0.02, 0.02, 0.0), vec3(0.11, 0.18, 0.14)), 0.08);
		d = max(d, -egg(m, mouth + vec3(0.13, 0.03, 0.0), vec3(0.08, 0.1, 0.07)));
		// The gill cover, with the ridge round it.
		float gill = egg(m, vec3(-0.2, -0.12, 0.2), vec3(0.34, 0.34, 0.2));
		d = smooth_min(d, gill, 0.06);
		// Thorns over the eyes and on the nose.
		d = smooth_min(d, thorn(vec3(m.x - 0.18 + 0.2 * m.y, m.y - 0.36, m.z - 0.22), 0.3, 0.09), 0.07);
		d = smooth_min(d, thorn(vec3(p.x - 0.52, p.y - 0.12, p.z), 0.22, 0.09), 0.08);
		// The crown leans back.
		vec3 c = p - vec3(-0.18, 0.38, 0.0);
		c.x += 0.25 * c.y;
		d = smooth_min(d, rod(c, vec3(0.0), vec3(0.0, 0.24, 0.0), vec2(0.17, 0.13)), 0.12);
		float turn = atan(c.z, c.x) / TAU * 5.0;
		turn = (turn - floor(turn + 0.5)) * TAU / 5.0;
		float out_of = length(c.xz);
		vec3 spike = vec3(out_of * cos(turn) - 0.08, c.y - 0.2, out_of * sin(turn));
		spike.xy = vec2(spike.x * 0.8 - spike.y * 0.6, spike.x * 0.6 + spike.y * 0.8);
		d = smooth_min(d, thorn(spike, 0.3, 0.075), 0.05);
		eye = vec3(0.24, 0.1, 0.27);
		eye_radius = 0.13;
		// A raised ring round it.
		vec3 q = m - eye;
		d = smooth_min(d, length(vec2(length(q.xy) - 0.14, q.z - 0.03)) - 0.035, 0.05);
	} else if (head_kind == 2) {
		// A crawler's: a flat shield with jaws and feelers.
		d = egg(m, vec3(0.35, 0.02, 0.0), vec3(0.75, 0.42, 0.7));
		vec3 bend = vec3(0.95, -0.12, 0.5);
		float jaw = min(rod(m, vec3(0.6, -0.15, 0.4), bend, vec2(0.16, 0.12)), rod(m, bend, vec3(1.35, -0.15, 0.08), vec2(0.12, 0.02)));
		d = smooth_min(d, jaw, 0.08);
		float wave = 0.25 * sin(now_life.y * 1.3 + (p.z > 0.0 ? 0.0 : 2.0));
		vec3 knee = vec3(1.5, 0.9 + 0.5 * wave, 0.7);
		vec3 tip = vec3(3.0, 1.1 + wave, 1.5 + wave);
		float feeler = min(rod(m, vec3(0.8, 0.25, 0.3), knee, vec2(0.075, 0.05)), rod(m, knee, tip, vec2(0.05, 0.015)));
		if (feeler < d) {
			kind = STEM;
		}
		d = min(d, feeler);
		eye = vec3(0.72, 0.24, 0.42);
		eye_radius = 0.15;
	} else {
		// An ammonite's: a soft hood with large eyes.
		d = egg(m, vec3(0.25, 0.0, 0.0), vec3(0.85, 0.72, 0.68));
		d = smooth_min(d, egg(m, vec3(0.0, 0.45, 0.0), vec3(0.7, 0.45, 0.55)), 0.2);
		eye = vec3(0.3, 0.12, 0.62);
		eye_radius = 0.24;
		d = smooth_min(d, length(m - eye + vec3(0.0, 0.0, 0.1)) - 0.28, 0.12);
	}
	if (near < FAR && detail_levels > 0.0 && kind == BODY && d < 0.1) {
		// Warts up close, in rows as seen from the side.
		float light;
		d -= skin_cells(vec2(m.x + 0.4 * m.z, m.y - 0.4 * m.z) * 9.0 + 20.0, 0.1, 0.0, near, own_seed(), light) * smoothstep(0.0, 0.1, length(m - eye) - 1.4 * eye_radius);
		look.z = clamp(look.z + 0.15 * light, 0.0, 1.0);
	}
	float ball = length(m - eye) - eye_radius;
	if (ball < d) {
		d = ball;
		kind = EYE;
		vec3 to = normalize(m - eye);
		look = vec4(acos(clamp(dot(to, normalize(vec3(0.25, 0.1, 1.0))), -1.0, 1.0)), 0.0, 0.0, 0.0);
	}
	return d;
}

vec2 turned(vec2 p, float by) {
	return vec2(p.x * cos(by) - p.y * sin(by), p.x * sin(by) + p.y * cos(by));
}

float chain(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	trap = vec4(BODY, 0.0, FAR, 0.0);
	at = vec4(0.0);
	float best = FAR;
	float limit = FAR;
	float lift = spine_bob * sin(now_life.z * 2.0);
	vec3 q = p - vec3(spine_from.x, spine_from.y + lift, 0.0);
	q.xy = turned(q.xy, spine_lean);
	bool both = spine_length.x > 0.0 && spine_length.y > 0.0;
	for (int which = 0; which < SPINES; which++) {
		float size = spine_length[which];
		if (size <= 0.0) {
			continue;
		}
		vec3 u = (which == 0 ? q : vec3(-q.xy, q.z)) / size;
		// Its front is at the same side for both halves.
		float front = which == 0 ? 1.0 : -1.0;
		// Made round first, where it is flat.
		float wide = mix(spine_flat, 1.0, smoothstep(0.0, 1.0, clamp(length(u.xy) * 1.2, 0.0, 1.0)));
		Place place = near_chain(u.xy, u.z / wide, which, 0, vec2(-1.0), both ? 1 : head_kind == 3 ? 2 : 0);
		if (place.away >= FAR) {
			continue;
		}
		float radius = place.thick * size;
		float d = place.away * size * min(wide, 1.0);
		limit = min(limit, max(place.other * size * min(wide, 1.0) - (ring_high + corner_high + knob_high) * radius, 0.12 * radius));
		float apart;
		float n = ring_at(which, place.along, apart);
		float number = floor(n + 0.5);
		uint id = own_seed() + uint(number) * 64u + uint(which) * 7u;
		vec4 h = hash4(id);
		float turn = atan(u.z / wide, place.off * front);

		// The bones, for what is near enough.
		float most = ring_high + corner_high + knob_high;
		float shown = 1.0 - smoothstep(0.2, 0.6, footprint / (apart * size));
		float high = 0.5;
		// Behind the hip the other half is, and this one's end is smooth, inside of it.
		bool behind = both && u.y < 0.0;
		if (behind) {
			high = 0.0;
		} else if (d > 2.0 * most * radius) {
			d -= most * radius * shown;
		} else if (shown > 0.0) {
			float ring = ridge(n);
			float corner = turn / TAU * corner_count;
			float edge = ridge(corner);
			if (which == 1 && mod(floor(corner + 0.5), 2.0) > 0.5) {
				edge *= 1.0 - corner_fade * smoothstep(0.05, 0.6, place.along);
			}
			// In the middle of a tight bend there is no room for them.
			float room = shown * smoothstep(0.0, 0.5, place.press);
			// Half way between two rings, where it changes from one's to the other's, both are 0.
			float its_own = 1.0 + life_variety * (h.x - 0.5);
			float up = (ring_high * ring + knob_high * ring * edge) * its_own + corner_high * edge;
			high = clamp(up / max(most, 1e-3), 0.0, 1.0);
			high = mix(0.5, high, shown);
			float plain = d;
			d -= radius * room * up;
			// The skin's own, up close.
			if (near < FAR && detail_levels > 0.0) {
				if (spine_skin == 0) {
					float around = corner_count * 6.0;
					// A whole number from ring to ring, square at the hip.
					float hip_apart;
					ring_at(which, 0.0, hip_apart);
					float along_cells = max(floor(hip_apart * size * around / (TAU * spine_radius[0]) + 0.5), 1.0);
					float cell = min(TAU * radius / around, apart * size / along_cells);
					if (d < cell) {
						float light;
						d -= skin_cells(vec2(n * along_cells, (turn / TAU + 0.5) * around), cell, 0.0, near, id, light) * smoothstep(0.2, 0.6, place.press);
						high = clamp(high + 0.15 * light, 0.0, 1.0);
					}
				} else {
					// Lines between the rings, and lines between those.
					float step_of = apart * size * place.press;
					float finer = 1.0;
					for (float level = 0.0; level < 4.0; level++) {
						finer *= 5.0;
						float seen = level_shown(level, step_of / finer, near);
						if (seen <= 0.0) {
							break;
						}
						float line = 0.5 + 0.5 * cos(n * finer * TAU + 0.6 * cos(turn * corner_count * 0.5));
						d -= seen * 0.12 * step_of / finer * line;
						high = clamp(high + seen * 0.12 * (line - 0.5), 0.0, 1.0);
					}
				}
			}
			// The ridges' sides are steep where they are close together: a ray along the body would step through
			// one. All of them are within `most` of the round body, which says more a little further off.
			vec2 steep = 4.0 * room * vec2((ring_high + knob_high) * radius / (apart * size * max(place.press, 0.3)), (corner_high + knob_high) * corner_count / TAU);
			d = max(d / max(1.33, BONES_STEEP * sqrt(1.0 + dot(steep, steep))), plain - most * radius * (1.0 + 0.5 * life_variety) - 0.02 * radius);
		}
		if (thorn_high > 0.0 && d < best && !behind) {
			// On the nearest knob: they are too far from each other for the next to matter.
			float its_ring = floor(n / thorn_every + 0.5) * thorn_every;
			float fade = which == 1 ? corner_fade : 0.0;
			// Where every other corner is gone, so are its thorns.
			float corners = corner_count;
			float corner = floor(turn / TAU * corners + 0.5);
			vec4 its = hash4(own_seed() + uint(its_ring) * 64u + uint(int(corner) + 32) * 5u);
			float long = thorn_high * radius * (1.0 - 0.6 * life_variety * its.x);
			if (mod(corner, 2.0) > 0.5) {
				long *= 1.0 - fade * smoothstep(0.05, 0.6, place.along);
			}
			float off = turn - corner * TAU / corners;
			float out_of = length(vec2(place.off, u.z)) * size;
			vec3 t = vec3((n - its_ring) * apart * size * clamp(place.press, 0.3, 1.5), out_of * cos(off) - radius, out_of * sin(off));
			t.x -= 0.35 * max(t.y, 0.0);
			float spike = thorn(t, long, min(0.35 * long, 0.4 * apart * size)) * 0.75;
			if (place.beyond.x <= 0.0 && long > 0.5 * footprint) {
				high = mix(high, 1.0, smoothstep(0.1 * radius, 0.0, spike - d));
				d = smooth_min(d, spike, 0.1 * radius);
			}
		}
		if (d < best) {
			best = d;
			trap = vec4(BODY, h.y, FAR, place.along);
			at = vec4(which == 0 ? n : -n, turn, high, 0.0);
		}

		if (which == 0 && fin.x > 0.0) {
			float on = clamp((place.along - fin.y) / (fin.z - fin.y), 0.0, 1.0);
			float shape = sqrt(on * (1.0 - on) * (4.0 - 1.5 * on)) * (1.0 - 0.3 * on);
			float out_of = -place.off * size - radius;
			float wave = 0.12 * fin.x * sin(place.along * 30.0 + now_life.y * 5.0) * clamp(out_of / fin.x, 0.0, 1.0);
			float rays = 0.5 + 0.5 * cos(place.along * 200.0);
			float outline = max(out_of - fin.x * shape * (0.93 + 0.07 * rays), -out_of - 0.4 * radius);
			outline = max(outline, max(fin.y - place.along, place.along - fin.z) * size);
			// Its edge rises steeply at both ends.
			float sheet = plate(0.4 * outline, u.z * size + wave, max(0.0025 + 0.002 * rays, 0.35 * footprint)) * 0.7;
			if (sheet < best) {
				best = sheet;
				trap = vec4(LEAF, h.z, FAR, place.along);
				at = vec4(clamp(out_of / fin.x, 0.0, 1.0), 0.0, rays, 0.0);
			}
		}

		if (side_kind > 0) {
			vec2 range = which == 0 ? side_where.xy : side_where.zw;
			float reach = 1.1 * max(side_length.x, side_length.y) + radius;
			if (range.y <= range.x) {
				continue;
			}
			float to_middle = place.away * size * min(wide, 1.0);
			if (to_middle > 1.25 * reach) {
				best = min(best, to_middle - reach);
				continue;
			}
			// What is on the other side of a mirror is not like what is here, and may lean over.
			if (side_rows > 1.5) {
				limit = min(limit, max(abs(u.z) * size, 0.1 * reach));
			}
			if (side_rows > 3.0) {
				limit = min(limit, max(abs(place.off) * size, 0.1 * reach));
			}
			float row = floor(n / side_every + 0.5);
			// The nearest, and those on both sides of it, the nearer of them first: two on each side where they are
			// long for how close they stand.
			int asked = reach > 2.5 * side_every * apart * size ? 5 : 3;
			float to_side = n > row * side_every ? 1.0 : -1.0;
			for (int k = 0; k < asked; k++) {
				float ring = (row + float((k + 1) / 2) * (k % 2 == 1 ? to_side : -to_side)) * side_every;
				if (ring < float(which) || ring > ring_count[which]) {
					continue;
				}
				float along = along_ring(which, ring);
				if (along < range.x || along > range.y) {
					continue;
				}
				vec2 its_place;
				vec2 way;
				spine_at(which, along, its_place, way);
				uint its_id = own_seed() + uint(ring) * 64u + uint(which) * 11u + uint(side_rows > 1.5 && p.z < 0.0) * 5u + uint(side_rows > 3.0 && place.off * front < 0.0) * 17u + 3u;
				vec4 r = hash4(its_id);
				float long = mix(side_length.x, side_length.y, (along - range.x) / (range.y - range.x)) * (1.0 - 0.5 * life_variety * r.x);
				vec2 off = u.xy - its_place;
				// Here: along the spine, off it to the front, and across.
				vec3 v = vec3(dot(off, way), dot(off, vec2(way.y, -way.x)) * front, u.z) * size;
				float d_side;
				vec4 look;
				if (side_kind == 3) {
					// A leg goes to the ground, wherever its ring is, and back again.
					vec2 hip = turned((which == 0 ? its_place : -its_place) * size, -spine_lean) + spine_from + vec2(0.0, lift);
					float phase = now_life.y * 2.0 - ring * 0.9 * front + (p.z > 0.0 ? 0.0 : PI);
					vec3 foot = vec3(hip.x + 0.25 * long * cos(phase), max(0.3 * long * sin(phase), 0.0), long);
					// It is in a slab across the body.
					if (abs(p.x - mix(hip.x, foot.x, 0.5)) - 0.2 * long > best) {
						continue;
					}
					vec3 knee = vec3(mix(hip.x, foot.x, 0.6), hip.y + 0.35 * long, 0.55 * long);
					vec3 m = vec3(p.xy, abs(p.z));
					float wide_leg = 0.05 * long;
					d_side = min(rod(m, vec3(hip, 0.4 * radius), knee, vec2(1.4, 1.0) * wide_leg), rod(m, knee, foot, vec2(1.0, 0.25) * wide_leg));
					float outwards = clamp(abs(p.z) / long, 0.0, 1.0);
					look = vec4(outwards, 0.5, 0.0, r.y);
				} else {
					float side = side_rows > 1.5 ? abs(v.z) : v.z;
					v.y = side_rows > 3.0 ? abs(v.y) : v.y;
					v = vec3(v.x, v.y * cos(side_angle) + side * sin(side_angle), side * cos(side_angle) - v.y * sin(side_angle));
					v.xy = turned(v.xy, side_lean + 0.6 * life_variety * (r.y - 0.5));
					v.yz = turned(v.yz, 0.5 * life_variety * (r.z - 0.5));
					v.y -= 0.6 * radius;
					v /= long;
					// Often a ball round it says already that it is not the nearest.
					float ball = (length(v - vec3(0.0, 0.45, 0.0)) - 0.72) * long;
					if (ball > best) {
						limit = min(limit, ball);
						continue;
					}
					if (side_kind == 1) {
						v.x *= curl_hand;
						float room = FAR;
						d_side = curls(v, footprint / long, its_id, room, look) * long;
						limit = min(limit, room * long);
					} else {
						// Its flat side to the side, more or less.
						v.xz = turned(v.xz, 1.1 * (r.w - 0.5));
						d_side = kelp(v, footprint / long, now_life.y + 6.0 * r.w, look) * long;
					}
				}
				if (d_side < best) {
					trap = vec4(side_kind == 1 ? FLESH : side_kind == 2 ? LEAF : STEM, r.x, FAR, look.x);
					at = look;
				}
				best = side_kind == 2 ? min(best, d_side) : smooth_min(best, d_side, 0.25 * min(long * curl_radius.x * 2.0, radius));
			}
		}
	}

	if (head_kind > 0) {
		vec2 place = vec2(0.0);
		vec2 way = vec2(0.0, -1.0);
		if (head_kind < 3) {
			spine_at(0, 1.0, place, way);
		}
		vec2 off = q.xy - place * spine_length.x;
		// Forward, and up: to the left of that.
		way = turned(way, -head_turn);
		vec3 v = vec3(dot(off, way), dot(off, vec2(-way.y, way.x)), q.z) / head_size;
		float bound = length(v - vec3(0.6, 0.2, 0.0)) - (head_kind == 2 ? 3.2 : 1.6 + head_snout);
		if (bound * head_size > best) {
			limit = min(limit, bound * head_size);
		} else {
			float kind;
			vec4 look;
			float d = chain_head(v, footprint / head_size, near / head_size, kind, look) * head_size * 0.9;
			if (kind == BODY) {
				// The body's bands and bones go over into its smooth skin.
				float share = smoothstep(0.4, -0.2, (d - best) / head_size);
				if (trap.x != BODY && d < best) {
					trap = vec4(BODY, 0.5, FAR, head_kind == 3 ? 0.0 : 1.0);
					at = look;
				}
				at.zw = mix(at.zw, look.zw, share);
				trap.y = mix(trap.y, 0.5, share);
				best = smooth_min(best, d, (head_kind == 3 ? 0.05 : 0.22) * head_size);
			} else if (d < best) {
				trap = vec4(kind, 0.5, FAR, head_kind == 3 ? 0.0 : 1.0);
				at = look;
				best = d;
			}
		}
		if (head_kind == 3 && crown_count > 0.0) {
			// Its arms, round the way that it looks.
			vec3 m = v * head_size - vec3(0.75 * head_size, -0.1 * head_size, 0.0);
			float ball = length(m - vec3(0.45 * crown_length, 0.0, 0.0)) - 1.05 * crown_length;
			limit = min(limit, max(ball, best));
			float turn = atan(m.z, m.y) / TAU * crown_count;
			float out_of = length(m.yz);
			float nearest = floor(turn + 0.5);
			for (int k = 0; k < 2 && ball < best; k++) {
				float number = nearest + (k == 0 ? 0.0 : turn < nearest ? -1.0 : 1.0);
				uint its_id = own_seed() + uint(int(number) + int(crown_count)) % uint(crown_count) * 13u;
				vec4 r = hash4(its_id);
				float angle = (turn - number) * TAU / crown_count;
				float long = crown_length * (1.0 - 0.5 * life_variety * r.x);
				vec3 w = vec3(out_of * cos(angle) - 0.32 * head_size, m.x, out_of * sin(angle));
				w.xy = turned(w.xy, 0.35 + 0.5 * life_variety * (r.y - 0.5) + 0.12 * sin(now_life.y + 6.0 * r.z));
				w /= long;
				vec4 look;
				float room = FAR;
				float d = curls(w, footprint / long, its_id, room, look) * long;
				limit = min(limit, room * long);
				if (d < best) {
					trap = vec4(FLESH, r.x, FAR, look.x);
					at = look;
				}
				best = smooth_min(best, d, 0.1 * head_size);
			}
		}
	}
	trap.z = max(limit, 0.5 * best);
	return best;
}
