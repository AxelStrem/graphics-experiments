// A head of like parts, for sdf_life.gdshaderinc, which includes it under LIFE_HEAD: a cauliflower, a broccoli, a sunflower, a flower
// ball, a pine cone.
//
// A part is a ball of radius 1 with smaller balls on it, about its y axis, and each of those is the same again. They stand at
// the golden angle from each other on equal areas, so the nearest is found by a formula. How a part's own parts are turned, sized
// and moved goes by their number alone: so all parts are truly alike, and one picture can stand for them
// (granule_head.gdshaderinc). What differs from one to the next is the first level's, below: size, turn, tint, and how open it is.
//
// The first level is a few large heads, whose places RayMarchLifePreset works out, each on a stalk if there are any; or a disc of
// many florets, found by the same formula as the parts, with petals round it; or a ball or an egg with parts all over it.

const float PHI = 1.61803399;

// How many parts would cover a whole ball, down to which height on it they stand, and their size: at 1, as much area as each has.
uniform float part_count = 60.0;
uniform float part_low = -0.35;
uniform float part_size = 1.2;
// What a part itself is, under its own parts: round, or a cup if it has a rim; a flower of part_lobes petals; or a cone's scale.
const int FLOWER = 1;
const int SCALE = 2;
uniform int part_form = 0;
// How far in the notches between a flower's petals go; or how long a scale is, against its width.
uniform float part_cut = 0.45;
// How far down a picture of a part goes (granule_head.gdshaderinc): below it is the plain ball.
float picture_low() {
	return part_form != 0 ? -0.4 : max(part_low - 0.45, -0.96);
}

// How far they are off their places, against the gap from one to the next, and how much smaller some are.
uniform float part_off = 0.15;
uniform float part_uneven = 0.3;
// The ball between them.
uniform float part_core = 0.8;
// A floret's cup, its parts on the bottom: how far that lies under the rim's foot, how high the rim is, and its lobes; 0 for none.
uniform float part_cup = 0.0;
uniform float part_rim = 0.0;
uniform float part_lobes = 5.0;
// How often a part is made of parts for all of the thing; closer by there are more (sdf_detail.gdshaderinc).
uniform float head_levels : hint_range(1.0, 5.0) = 3.0;

// What the first level stands on, in the order of RayMarchLifePreset.Body.
const int ON_DISC = 1;
const int ON_BALL = 2;
uniform int head_body = 0;
// The large heads, each a middle and a radius, in metres, and how many there are. 0 for a disc or a ball.
uniform vec4 head_places[16];
uniform int head_count = 0;
// The middle they stand round, and the ball that fills it.
uniform vec3 head_middle = vec3(0.0, 0.1, 0.0);
uniform float head_core = 0.2;
// Where stalks meet that carry them, and how thick those are there; 0 for none. stalk_spread is a stalk's radius against its head's.
uniform float stalk_height = 0.1;
uniform float stalk_radius = 0.0;
uniform float stalk_spread = 0.35;
// How far from where they meet the farthest of them ends.
uniform float stalk_reach = 0.0;

// The disc: its radius, how much higher it is in its middle, how far it leans to the front, in radians, and its florets.
uniform float disc_radius = 0.3;
uniform float disc_high = 0.05;
uniform float disc_lean = 0.4;
uniform float disc_florets = 400.0;
uniform float disc_floret_size = 1.05;
// From which part of its radius on florets are open.
uniform vec2 disc_open = vec2(0.35, 0.65);
// The ball: how far out its parts' middles are, how long it is along y against that, and how much narrower at its top; its parts, down
// to which height, their size, how much smaller they are at the top, how far they lean to it, in radians, and how much each is turned
// its own way. The ball under them is head_core.
uniform float ball_radius = 0.2;
uniform float ball_long = 1.0;
uniform float ball_taper = 0.0;
uniform float ball_parts = 120.0;
uniform float ball_low = -0.95;
uniform float ball_part_size = 1.2;
uniform float ball_shrink = 0.0;
uniform float ball_lean = 0.0;
uniform float ball_turned = 1.0;
uniform float petal_count = 26.0;
uniform float petal_rings = 2.0;
uniform float petal_length = 0.25;
uniform float petal_width = 0.18;
uniform float petal_thick = 0.003;

// The place in the spiral's grid that `ang` and the number `m` fall on, as the number of one corner of its cell and the steps to
// the next two. `s2` is the squared sine of the way from the pole, and `whole` how many there would be on a whole ball. Near the
// pole a ball is as flat as a disc.
vec3 spiral_cell(float ang, float m, float s2, float whole) {
	float k = max(2.0, floor(log(max(whole * PI * 2.23606798 * s2, 1e-6)) / (2.0 * log(PHI))));
	float step_a = round(pow(PHI, k) / 2.23606798);
	float step_b = round(pow(PHI, k + 1.0) / 2.23606798);
	float turn_a = step_a * (GOLDEN_ANGLE / TAU);
	float turn_b = step_b * (GOLDEN_ANGLE / TAU);
	turn_a = (turn_a - round(turn_a)) * TAU;
	turn_b = (turn_b - round(turn_b)) * TAU;
	float over = 1.0 / (step_a * turn_b - step_b * turn_a);
	vec2 cell = floor(vec2(m * turn_b - step_b * ang, step_a * ang - m * turn_a) * over);
	return vec3(cell.x * step_a + cell.y * step_b, step_a, step_b);
}

// The axes of a part that stands along `up`, turned by `turn` about it.
mat3 part_axes(vec3 up, float turn) {
	vec3 across = normalize(cross(abs(up.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), up));
	vec3 third = cross(across, up);
	float c = cos(turn);
	float s = sin(turn);
	return mat3(across * c + third * s, up, third * c - across * s);
}

// A flower's petals, seen from its middle: flat, broad, with round ends, and hollow towards the middle.
float flower_ball(vec3 u, out float rim) {
	// From the middle, 0, to the side, 1, on equal areas.
	float away = sqrt(max(1.0 - u.y, 0.0));
	float across = abs(2.0 * fract(part_lobes * atan(u.z, u.x) / TAU) - 1.0);
	float ends = 1.05 * (1.0 - part_cut * across * across * across);
	float on = 1.0 - smoothstep(ends - 0.24, ends, away);
	float up = smoothstep(0.35, 0.8, away);
	// A fold along each petal, and a seam where two meet.
	float fold = 0.03 * smoothstep(0.25, 0.0, across) + 0.07 * smoothstep(0.7, 1.0, across);
	rim = on * (0.25 + 0.75 * up) * (1.0 - 5.0 * fold);
	return part_core - part_cup + on * (part_cup * up + part_rim * up - fold * up);
}

// A cone's scale: a shield with four corners, wider than long, whose edge towards the top, +x, stands out furthest, with a ridge across.
float scale_ball(vec3 u, out float rim) {
	vec2 e = u.xz / sqrt(max(1.0 + u.y, 1e-3));
	vec2 q = abs(e) / vec2(part_cut, 1.0);
	// Round at the corners.
	float out_to = mix(q.x + q.y, length(q), 0.35);
	float on = 1.0 - smoothstep(0.8, 1.0, out_to);
	float ridge = 1.0 - smoothstep(0.0, 0.3 * part_cut, abs(e.x));
	// Faint furrows run out from the middle.
	float furrow = cos(26.0 * atan(e.y, e.x)) * smoothstep(0.2, 0.5, out_to);
	rim = on * clamp(0.4 + 0.5 * e.x / part_cut + 0.3 * ridge + 0.1 * furrow, 0.0, 1.0);
	return part_core - part_cup + on * (part_cup + part_rim * (0.4 + 0.35 * e.x / part_cut + 0.25 * ridge + 0.05 * furrow));
}

// How far the ball between a part's parts reaches along `u`, a direction. `rim` is how much of a floret's rim is there.
float part_ball(vec3 u, out float rim) {
	if (part_form == FLOWER) {
		return flower_ball(u, rim);
	}
	if (part_form == SCALE) {
		return scale_ball(u, rim);
	}
	rim = 0.0;
	if (part_rim <= 0.0) {
		return part_core;
	}
	float lobe = 0.5 + 0.5 * cos(part_lobes * atan(u.z, u.x));
	float edge = part_low - 0.25;
	float inside = smoothstep(edge, edge + 0.3, u.y);
	rim = smoothstep(edge - 0.5, edge + 0.05, u.y) * (1.0 - inside) * (0.3 + 0.7 * lobe);
	return part_core - part_cup * inside + part_rim * rim;
}

// How far the ball between a part's parts is from `q`, in the part's units. The rim's slope makes it look further than it is.
float part_ball_distance(vec3 q, out float rim) {
	float away = length(q);
	return (away - part_ball(q / max(away, 1e-6), rim)) * (part_form != 0 ? 0.4 : part_rim > 0.0 ? 0.45 : 1.0);
}

// The way out of that ball at `q`: a round one's is the direction itself.
vec3 part_ball_normal(vec3 q) {
	if (part_form == 0) {
		return normalize(q + vec3(0.0, 1e-6, 0.0));
	}
	vec3 n = vec3(1e-12);
	for (int i = 0; i < 4; i++) {
		vec3 way = vec3(ivec3(i & 1, i >> 1, (i ^ (i >> 1)) & 1)) * 2.0 - 1.0;
		float unused;
		n += way * part_ball_distance(q + way * 2e-3, unused);
	}
	return normalize(n);
}

// What stands for `top` on that ball: it is dark, but a floret's cup is of the colour of its florets.
float part_ball_top(float rim) {
	return part_rim > 0.0 ? mix(0.35, 0.9, rim) : 0.0;
}

// One of a part's own parts, in its frame: a middle and a radius, the direction it stands in, and how far it is turned.
struct Part {
	vec4 place;
	vec3 stands;
	float turn;
};

// Which of a part's own parts is nearest to `q`, and which the next; `far` is how far the two balls are. PARTS_WIDE asks 16 in
// place of 4, to see what that would change.
#ifndef PARTS_WIDE
#define PARTS_WIDE 0
#endif
void nearest_parts(vec3 q, out Part first, out Part other, out vec2 far) {
	float at = length(q);
	float up = clamp(q.y / max(at, 1e-6), part_low, 1.0);
	// The first stands nearly on the pole, or there would be a hole.
	vec3 cell = spiral_cell(atan(q.z, q.x), 0.5 * (1.0 - up) * part_count - 0.15, 1.0 - up * up, part_count);
	float last = floor(0.5 * (1.0 - part_low) * part_count);
	float gap = 3.5449 / sqrt(part_count);
	float outer = part_rim > 0.0 ? part_core - part_cup + 0.5 * part_size * gap : 1.0;
	if (part_form == SCALE) {
		// They lie on its face, not in a cup.
		outer = min(part_core + 0.45 * part_rim + 0.35 * part_size * gap, 1.0);
	}
	far = vec2(FAR);
	first = Part(vec4(0.0, 0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), 0.0);
	other = first;
	vec2 had = vec2(-1.0);
	for (int k = -PARTS_WIDE * 5; k < 4 + PARTS_WIDE * 7; k++) {
#if PARTS_WIDE
		vec2 corner = vec2(float((k + 5) & 3), float((k + 5) >> 2)) - 1.0;
#else
		vec2 corner = vec2(float(k & 1), float(k >> 1));
#endif
		float n = clamp(cell.x + corner.x * cell.y + corner.y * cell.z, 0.0, last);
		if (n == had.x || n == had.y) {
			continue;
		}
		vec4 h = hash4(uint(n) + 77u);
		float y = 1.0 - (2.0 * n + 0.3) / part_count;
		float angle = n * GOLDEN_ANGLE;
		vec3 way = vec3(vec2(cos(angle), sin(angle)) * sqrt(max(1.0 - y * y, 0.0)), y).xzy;
		way = normalize(way + (h.xyz - 0.5) * 2.0 * part_off * gap);
		// At 1 it has as much area as is there for each.
		float radius = part_size * 0.5 * gap * (1.0 - part_uneven * h.w);
		// All reach as far out, so that none leaves the ball.
		Part one = Part(vec4(way * (outer - radius), radius), way, h.x * TAU * 3.0 + n);
		float d = length(q - one.place.xyz) - radius;
		if (d < far.x) {
			far = vec2(d, far.x);
			other = first;
			first = one;
			had = vec2(n, had.x);
		} else if (d < far.y) {
			far.y = d;
			other = one;
			had.y = n;
		}
	}
}

// The axes of a part that stands along `up` and looks with its x axis as far along `to` as it can.
mat3 axes_towards(vec3 up, vec3 to) {
	vec3 across = normalize(to - up * dot(to, up) + vec3(1e-5, 0.0, 1e-5));
	return mat3(across, up, cross(across, up));
}

// Scales all look the way the one that carries them does.
mat3 axes_of(Part part) {
	return part_form == SCALE ? axes_towards(part.stands, vec3(1.0, 0.0, 0.0)) : part_axes(part.stands, part.turn);
}

vec3 into_part(vec3 q, Part part) {
	return (q - part.place.xyz) * axes_of(part) / part.place.w;
}

// How much of a level is shown whose parts are `size` large: up to head_levels by one pixel's size for all of the thing, and beyond
// by the pixel at the place itself. Each is about a third as large as the last, so two of them are one of detail_levels.
float parts_shown(float level, float size, float footprint, float near) {
	float here = clamp(head_levels - level, 0.0, 1.0) * (1.0 - smoothstep(0.25, 0.7, footprint / size));
	return max(here, level_shown(0.5 * (level - ceil(head_levels)), size, near) * step(ceil(head_levels), level));
}

// A part, in its own frame and units: how far it is, in units of which it has `size`. `top` is how far up it is on the parts that
// are seen, 0 between them. It never reaches out of its ball, and further off that is all that is asked.
//
// Going down from part to part it follows the nearest ball. Where two are about as near, what is on the other's may be nearer, and
// the ray would run into it: so the largest such other is followed too, if it can be nearer than what was found.
float part_shape(vec3 q, float size, float first, float footprint, float near, out float top) {
	float best = FAR;
	top = 0.5 + 0.5 * q.y / max(length(q), 1e-6);
	float mean = part_size * 1.77 / sqrt(part_count) * (1.0 - 0.5 * part_uneven);
	float its_top = top;
	float d = (length(q) - 1.0) * size;
	float cores = FAR;
	float cores_top = 0.0;
	// The other: how far its ball is, and all that the way down needs to go on from there.
	float other_far = FAR;
	Part other_part;
	vec3 other_q = q;
	vec4 other_state = vec4(0.0);
	vec2 other_cores = vec2(FAR, 0.0);
	for (int pass = 0; pass < 2; pass++) {
		for (float level = first; level < 14.0; level++) {
			float here = parts_shown(level, size * mean, footprint, near);
			if (part_form == 0 && here <= 0.0 || d > 0.5 * size) {
				break;
			}
			float rim;
			float core = part_ball_distance(q, rim) * size;
			if (core < cores) {
				cores = core;
				cores_top = part_ball_top(rim);
			}
			if (part_form != 0) {
				// Petals and scales are seen from much farther than the small parts on them.
				float whole = parts_shown(level - 1.0, size, footprint, near);
				d = mix(d, cores, whole);
				its_top = mix(its_top, cores_top, whole);
				if (here <= 0.0) {
					break;
				}
			}
			Part part;
			Part beside;
			vec2 far;
			nearest_parts(q, part, beside, far);
			if (pass == 0 && other_far == FAR && far.y < 0.1 * part.place.w) {
				other_far = far.y * size;
				other_part = beside;
				other_q = q;
				other_state = vec4(size, level, here, its_top);
				other_cores = vec2(cores, cores_top);
			}
			q = into_part(q, part);
			size *= part.place.w;
			float next = (length(q) - 1.0) * size;
			float own = 0.35 * its_top + 0.65 * (0.5 + 0.5 * q.y / max(length(q), 1e-6));
			d = mix(d, min(next, cores), here);
			its_top = mix(its_top, next < cores ? own : cores_top, here);
		}
		if (d < best) {
			best = d;
			top = its_top;
		}
		// One of a level that is only half there does not stand out far enough to matter.
		if (other_far >= best || other_state.z < 1.0) {
			break;
		}
		q = into_part(other_q, other_part);
		size = other_state.x * other_part.place.w;
		first = other_state.y + 1.0;
		cores = other_cores.x;
		cores_top = other_cores.y;
		d = min((length(q) - 1.0) * size, cores);
		its_top = d < cores ? 0.35 * other_state.w + 0.65 * (0.5 + 0.5 * q.y / max(length(q), 1e-6)) : cores_top;
	}
	return best;
}

// A floret that is still shut: a bud with a point, and five faint edges.
float shut_part(vec3 q, float size) {
	float away = length(q);
	vec3 u = q / max(away, 1e-6);
	float edges = 0.06 * cos(5.0 * atan(u.z, u.x)) * (1.0 - u.y * u.y);
	return (away - 0.86 + edges - 0.14 * pow(max(u.y, 0.0), 6.0)) * size * 0.8;
}

// The disc's frame, with its middle at the origin and its face up.
vec3 into_disc(vec3 p) {
	p -= head_middle;
	float c = cos(disc_lean);
	float s = sin(disc_lean);
	return vec3(p.x, p.y * c + p.z * s, p.z * c - p.y * s);
}

// One of the first level: its middle and radius, its axes, its number, and how open it is.
struct Head {
	vec4 place;
	mat3 axes;
	float number;
	float open;
};

// They swell and shrink a little, one after the other.
float head_breath(float number) {
	return (1.0 + 0.3 * life_sway * sin(now_life.y - number * 0.7)) * mix(0.5, 1.0, now_life.x);
}

// How wide the ball is in each direction at a height on it from -1 to 1, against ball_radius.
vec3 ball_shape(float y) {
	float wide = 1.0 - ball_taper * y;
	return vec3(wide, ball_long, wide);
}

// `p` as it would be on a round ball of radius 1, whose parts are found by the formula.
vec3 on_ball(vec3 p) {
	p = (p - head_middle) / ball_radius;
	return p / ball_shape(clamp(p.y / ball_long, -1.0, 1.0));
}

// How far the egg is whose radius is `radius` where ball_radius is for the parts' middles.
float ball_distance(vec3 p, float radius) {
	p -= head_middle;
	vec3 wide = radius * ball_shape(clamp(p.y / (ball_long * radius), -1.0, 1.0));
	float a = length(p / wide);
	return a * (a - 1.0) / max(length(p / (wide * wide)), 1e-6) * 0.8;
}

// The two of the first level that are nearest to `p`, which is in the disc's frame if it is one, the nearer first: their middles,
// radii and numbers.
void nearest_heads(vec3 p, out vec4 a, out vec4 b, out vec2 numbers) {
	vec2 nearest = vec2(FAR);
	a = vec4(0.0, -100.0, 0.0, 1e-3);
	b = a;
	numbers = vec2(0.0);
	if (head_body == ON_BALL) {
		vec3 u = normalize(on_ball(p) + vec3(0.0, 1e-6, 0.0));
		float up = clamp(u.y, ball_low, 1.0);
		vec3 cell = spiral_cell(atan(u.z, u.x), 0.5 * (1.0 - up) * ball_parts - 0.15, 1.0 - up * up, ball_parts);
		float last = floor(0.5 * (1.0 - ball_low) * ball_parts);
		float gap = 3.5449 / sqrt(ball_parts);
		for (int k = -PARTS_WIDE * 5; k < 4 + PARTS_WIDE * 7; k++) {
#if PARTS_WIDE
			vec2 corner = vec2(float((k + 5) & 3), float((k + 5) >> 2)) - 1.0;
#else
			vec2 corner = vec2(float(k & 1), float(k >> 1));
#endif
			float n = clamp(cell.x + corner.x * cell.y + corner.y * cell.z, 0.0, last);
			vec4 h = hash4(uint(n) + 31u);
			float y = 1.0 - (2.0 * n + 0.3) / ball_parts;
			float angle = n * GOLDEN_ANGLE;
			vec3 way = vec3(vec2(cos(angle), sin(angle)) * sqrt(max(1.0 - y * y, 0.0)), y).xzy;
			way = normalize(way + (h.xyz - 0.5) * 0.3 * life_variety * gap * ball_turned);
			vec4 place = vec4(way * ball_radius * ball_shape(way.y) + head_middle, ball_part_size * 0.5 * gap * ball_radius
					* (1.0 - ball_shrink * smoothstep(-0.3, 1.0, y)) * (1.0 - 0.25 * life_variety * h.w) * head_breath(n));
			float d = length(p - place.xyz) - place.w;
			if (n == numbers.x && nearest.x < FAR || n == numbers.y && nearest.y < FAR) {
				continue;
			}
			if (d < nearest.x) {
				nearest = vec2(d, nearest.x);
				b = a;
				a = place;
				numbers = vec2(n, numbers.x);
			} else if (d < nearest.y) {
				nearest.y = d;
				b = place;
				numbers.y = n;
			}
		}
	} else if (head_count > 0) {
		for (int i = 0; i < head_count; i++) {
			vec4 place = head_places[i];
			place.w *= head_breath(float(i));
			float d = length(p - place.xyz) - place.w;
			if (d < nearest.x) {
				nearest = vec2(d, nearest.x);
				b = a;
				a = place;
				numbers = vec2(float(i), numbers.x);
			} else if (d < nearest.y) {
				nearest.y = d;
				b = place;
				numbers.y = float(i);
			}
		}
	} else {
		float gap = disc_radius * sqrt(PI / disc_florets);
		float part = min(dot(p.xz, p.xz) / (disc_radius * disc_radius), 1.0);
		vec3 cell = spiral_cell(atan(p.z, p.x), part * disc_florets - 0.5, 4.0 * part, disc_florets);
		for (int k = 0; k < 4; k++) {
			float n = clamp(cell.x + float(k & 1) * cell.y + float(k >> 1) * cell.z, 0.0, disc_florets - 1.0);
			vec4 h = hash4(uint(n) + 31u);
			float off = sqrt((n + 0.5) / disc_florets);
			float angle = n * GOLDEN_ANGLE;
			vec2 at = off * disc_radius * vec2(cos(angle), sin(angle)) + (h.xy - 0.5) * 2.0 * 0.06 * gap;
			vec4 place = vec4(at.x, disc_high * (1.0 - off * off), at.y, disc_floret_size * 0.5 * gap * (1.0 - 0.15 * life_variety * h.z) * head_breath(n));
			float d = length(p - place.xyz) - place.w;
			if (d < nearest.x) {
				nearest = vec2(d, nearest.x);
				b = a;
				a = place;
				numbers = vec2(n, numbers.x);
			} else if (d < nearest.y) {
				nearest.y = d;
				b = place;
				numbers.y = n;
			}
		}
	}
}

// All of the first level's one that stands there.
Head head_at(vec4 place, float number) {
	Head of;
	of.place = place;
	of.number = number;
	of.open = 1.0;
	vec4 h = hash4(own_seed() + uint(number) * 3u);
	vec3 up;
	if (head_body == ON_BALL) {
		vec3 wide = ball_shape(0.0);
		up = normalize((place.xyz - head_middle) / (wide * wide));
		vec3 to_top = axes_towards(up, vec3(0.0, 1.0, 0.0))[0];
		up = up * cos(ball_lean) + to_top * sin(ball_lean);
		of.axes = axes_towards(up, vec3(0.0, 1.0, 0.0));
		if (ball_turned > 0.0) {
			of.axes = of.axes * part_axes(vec3(0.0, 1.0, 0.0), h.x * TAU * ball_turned);
		}
		return of;
	}
	if (head_count > 0) {
		// On stalks they look up more than outwards.
		vec3 out_of = place.xyz - head_middle;
		up = normalize(out_of + vec3(0.0, stalk_radius > 0.0 ? 0.7 * length(out_of) + 1e-4 : 1e-4, 0.0));
	} else {
		float slope = 2.0 * disc_high / (disc_radius * disc_radius);
		up = normalize(vec3(place.x * slope, 1.0, place.z * slope));
		of.open = smoothstep(disc_open.x, disc_open.y, length(place.xz) / disc_radius + 0.2 * (h.y - 0.5)) * now_life.x;
	}
	of.axes = part_axes(up, h.x * TAU);
	return of;
}

// All that is no part: the ball or the disc under them, stalks and petals.
float head_rest(vec3 p, out vec4 trap, out vec4 at) {
	if (head_body == ON_BALL) {
		float egg = ball_distance(p, head_core);
		trap = vec4(BODY, 0.5, FAR, 0.0);
		at = vec4(0.0);
		if (stalk_radius > 0.0) {
			float stalk = length(p - vec3(0.0, clamp(p.y, 0.0, head_middle.y), 0.0)) - stalk_radius;
			if (stalk < egg) {
				egg = stalk;
				trap = vec4(STEM, 0.5, FAR, clamp(p.y / max(head_middle.y, 1e-3), 0.0, 1.0));
			}
		}
		return egg;
	}
	if (head_count > 0) {
		float d = length(p - head_middle) - head_core;
		trap = vec4(BODY, 0.5, FAR, 0.0);
		at = vec4(0.0);
		if (stalk_radius > 0.0) {
			vec3 foot = vec3(0.0, stalk_height, 0.0);
			float stalks = length(p - vec3(0.0, min(p.y, stalk_height), 0.0)) - stalk_radius * (1.0 + 0.25 * smoothstep(0.5 * stalk_height, 0.0, p.y));
			for (int i = 0; i < head_count; i++) {
				vec3 along = head_places[i].xyz - foot;
				float t = clamp(dot(p - foot, along) / dot(along, along), 0.0, 1.0);
				float one = length(p - foot - along * t) - mix(0.6 * stalk_radius, stalk_spread * head_places[i].w, t);
				stalks = smooth_min(stalks, one, 0.5 * stalk_radius);
			}
			if (stalks < d) {
				d = stalks;
				trap = vec4(STEM, 0.5, FAR, clamp(p.y / max(head_middle.y, 1e-3), 0.0, 1.0));
			}
		}
		return d;
	}
	float away = length(p.xz);
	float part = away / disc_radius;
	// The disc itself, a flat bowl under the florets.
	float over = disc_high * (1.0 - min(part * part, 1.0));
	float d = max(max(p.y - over, away - disc_radius), length(p - vec3(0.0, 1.2 * disc_radius, 0.0)) - 1.45 * disc_radius) * 0.8;
	trap = vec4(BODY, 0.5, FAR, 0.0);
	at = vec4(0.0);
	// Petals have their roots under the florets.
	float to_petals = 0.75 * disc_radius - away;
	if (petal_rings <= 0.0 || to_petals > d) {
		trap.z = petal_rings <= 0.0 ? FAR : to_petals;
		return d;
	}
	float round_it = atan(p.z, p.x);
	float wedge = TAU / petal_count;
	for (float ring = 0.0; ring < petal_rings; ring++) {
		float place = round_it / wedge - 0.5 * ring;
		float before = floor(place);
		for (float next = 0.0; next < 2.0; next++) {
			float n = mod(before + next, petal_count);
			vec4 h = hash4(own_seed() + uint(n) * 5u + uint(ring) * 401u);
			float angle = round_it - (before + next + 0.5 * ring + 0.3 * life_variety * (h.x - 0.5)) * wedge;
			float long = petal_length * (1.0 - 0.3 * life_variety * h.y);
			vec3 q = vec3(away * cos(angle) - 0.75 * disc_radius, p.y, away * sin(angle));
			float t = clamp(q.x / long, 0.0, 1.0);
			// Up and out, then over, each a little its own way, and hollow along its middle.
			float rise = 0.35 - 0.2 * ring + 0.5 * life_variety * (h.z - 0.5) + life_sway * sin(now_life.y + n * 1.3);
			float bend = 0.7 + 0.5 * life_variety * (h.w - 0.5);
			float slope = rise - 2.0 * bend * t;
			// From under the outer florets.
			float high = long * t * (rise - bend * t) + slope * (q.x - long * t) - 0.08 * disc_radius;
			float wide = petal_width * long;
			float off = (q.y - high) / sqrt(1.0 + slope * slope) - 0.6 * q.z * q.z / wide;
			float outline = leaf_outline(q.xz, long, wide);
			float one = plate(outline, off, petal_thick * (1.0 + 0.5 * cos(q.z / wide * 14.0) * smoothstep(0.0, 0.2, t))) * 0.8;
			if (one < d) {
				d = one;
				trap = vec4(LEAF, h.x, FAR, t);
				at = vec4(0.0, t, q.z / wide, 1.0);
			}
		}
	}
	// The petals beside these two: they overlap, so not much nearer.
	trap.z = max(max(0.5 * d, away * sin(min(wedge, 1.5)) - 0.5 * petal_width * petal_length), to_petals);
	return d;
}

// Beyond this nothing needs its parts, and `p` can be anywhere.
float head_bound(vec3 p) {
	if (head_body == ON_BALL) {
		// The parts' balls, the largest of them.
		float out_to = ball_distance(p, ball_radius) - 0.5 * ball_part_size * 3.5449 / sqrt(ball_parts) * ball_radius * 1.2;
		return stalk_radius > 0.0 ? min(out_to, length(p - vec3(0.0, clamp(p.y, 0.0, head_middle.y), 0.0)) - stalk_radius) : out_to;
	}
	if (head_count > 0) {
		return FAR;
	}
	float whole = disc_radius + (petal_rings > 0.0 ? petal_length : 0.0);
	return length(p) - 1.05 * whole;
}

// How near that is still worth it.
float head_bound_near() {
	return 0.1 * (head_body == ON_BALL ? ball_radius : disc_radius);
}

// The colours of the part that is `of`: its random number, how far out it is, and its number. On a disc the shut ones have more of
// the other colour.
void head_marks(Head of, float top, inout vec4 trap, inout vec4 at) {
	float own = hash4(own_seed() + uint(of.number)).x;
	trap.x = BODY;
	trap.y = head_body != ON_DISC ? own : clamp(1.0 - of.open + 0.3 * (own - 0.5), 0.0, 1.0);
	trap.w = head_body != ON_DISC ? 0.5 : length(of.place.xz) / disc_radius;
	at = vec4(of.number, 0.0, top, 0.0);
}

// What is found on the parts, and the rest, if it can be nearer. Whether it is.
bool head_with_rest(vec3 p, inout float best, inout vec4 trap, inout vec4 at) {
	if (head_count > 0 && min(length(p - vec3(0.0, stalk_height, 0.0)) - stalk_reach, length(p - head_middle) - head_core) > best) {
		return false;
	}
	vec4 its_trap;
	vec4 its_at;
	float d = head_rest(p, its_trap, its_at);
	bool nearer = d < best;
	if (nearer) {
		best = d;
		trap = its_trap;
		at = its_at;
	}
	trap.z = its_trap.z;
	return nearer;
}

float head(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	if (head_body == ON_DISC) {
		p = into_disc(p);
	}
	trap = vec4(BODY, 0.0, FAR, 0.0);
	at = vec4(0.0);
	float bound = head_bound(p);
	if (bound < FAR && bound > head_bound_near()) {
		return bound;
	}
	float best = FAR;
	vec4 places[2];
	vec2 numbers;
	nearest_heads(p, places[0], places[1], numbers);
	for (int k = 0; k < 2; k++) {
		if (length(p - places[k].xyz) - places[k].w > best) {
			continue;
		}
		Head of = head_at(places[k], k == 0 ? numbers.x : numbers.y);
		float size = of.place.w;
		vec3 q = (p - of.place.xyz) * of.axes / size;
		float d = 0.0;
		float top = 0.0;
		if (of.open > 0.0) {
			d = part_shape(q, size, 1.0, footprint, near, top);
		}
		if (of.open < 1.0) {
			d = mix(shut_part(q, size), d, of.open);
			top = mix(0.5 + 0.5 * q.y, top, of.open);
		}
		if (d < best) {
			best = d;
			head_marks(of, top, trap, at);
		}
	}
	head_with_rest(p, best, trap, at);
	return best;
}
