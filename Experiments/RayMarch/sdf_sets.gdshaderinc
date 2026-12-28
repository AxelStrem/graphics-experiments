// Fractal sets that are not folds of a cube: the Mandelbulb, a quaternion Julia set, a
// pseudo-Kleinian set, and a path, such as an attractor's, from a baked field; and four that
// have no symmetry: stacked Julia sets, folds of mixed kinds, spirals of spirals, and a chain
// of circles. Included by sdf_folds.gdshaderinc for a wrapper that defines FOLD_BULB,
// FOLD_JULIA, FOLD_KLEINIAN, FOLD_PATH, FOLD_SEAHORSE, FOLD_UNEVEN, FOLD_SPIRAL or FOLD_CHAIN. Each takes a point of [-1, 1] and gives `trap` as the folds do, so it can be
// carved into the cells of a wall, or stand free in a hull (FREE). FOLD_PATH stands free only.
// With WITH_PATH a set has a path beside it, which sdf_free.gdshaderinc joins to it.
//
// All these distances are estimates, good to a factor: a preset takes shorter steps with them.

// How much of the set the cell shows: half the cell's width in the set's own units.
uniform float set_zoom = 1.25;

#if defined(FOLD_PATH) || defined(WITH_PATH)
// xyz: the way to the nearest point of the path's middle line, w: how far that is. In units of
// the cell, whose centre is the path's. Between texels a distance is off by most just where the
// tube is, which would make beads of it; the way there is right, but means nothing between two
// strands, and is given near the path only. path_tube() puts the two together.
uniform sampler3D path_distance : filter_linear, repeat_disable;
// The place along the path: the cosine and the sine of an angle that goes round many times, as
// those can be blended between texels where the angle itself could not. Then the number of the
// line, from 0 to 1, for a path of several, and how thick the tube is, as a part of path_radius.
uniform sampler3D path_place : filter_linear, repeat_disable;
uniform vec3 path_from = vec3(-1.0);
uniform vec3 path_size = vec3(2.0);
uniform float path_texel = 0.02;
// The tube's radius, in the same units.
uniform float path_radius = 0.02;
// The thickest the tube may be. Any more, and the strands would reach where the field says
// nothing of the way.
uniform float path_most = 0.0216;
// How near the tube its thickness matters: a texel, and what it melts over.
uniform float path_near = 0.02;

// `least` is the thinnest the tube may be here: thinner than a pixel, it would flicker. `more`
// is added to the radius all along, for a channel round the tube.
float path_tube(vec3 p, float least, float more) {
	vec3 q = clamp(p, path_from, path_from + path_size);
	vec4 way = textureLod(path_distance, (q - path_from) / path_size, 0.0);
	// Blending makes the distance too large by 0.72 texels at most. Where it says more than
	// that over the way's length, two ways that point apart have cancelled out.
	float near = length(way.xyz);
	float d = mix(near, way.w, smoothstep(0.72, 0.9, (way.w - near) / path_texel)) + length(p - q);
	// How thick it is matters near it only. Farther off it counts as thick as it gets anywhere.
	// Blended like the distance, the thickness is right for the nearest surface between two
	// strands too, as the field has the distance to the strand whose surface that is.
	float radius = min(max(path_radius, least) + more, path_most);
	if (d - radius < path_near) {
		radius = min(max(path_radius * textureLod(path_place, (q - path_from) / path_size, 0.0).a, least) + more, path_most);
	}
	return d - radius;
}

// The place along the path nearest to `p`, from 0 to 1, once for each round of the angle, and
// the number of its line.
vec2 place_on_path(vec3 p) {
	// On the middle line, where no other strand has a say.
	p += textureLod(path_distance, (p - path_from) / path_size, 0.0).xyz;
	vec3 at = textureLod(path_place, (p - path_from) / path_size, 0.0).rgb;
	return vec2(fract(atan(at.y * 2.0 - 1.0, at.x * 2.0 - 1.0) / TAU), at.z);
}
#endif
#ifndef FOLD_PATH
// The estimate for a point that is `r` from the centre after its iterations, which stretched
// space `dr` times. The surface is where r is `edge`: far smoother than whether the point
// ever escapes, and with fewer iterations a rounder set that still holds the whole one.
float escape_distance(float r, float dr, float edge) {
	return 0.5 * log(max(r, 1e-6) / edge) * r / dr;
}

// The same for a point that is out for good with `more` iterations to go, each raising r to
// `power`: `edge` counts for less by then, and with all of it the distance would jump where
// one more iteration is needed, which shows as thin lines where the set melts into something.
float escaped_distance(float r, float dr, float edge, float power, int more) {
	return 0.5 * (log(r) - log(edge) * pow(power, -float(more))) * r / dr;
}
const float OUT_FOR_GOOD = 8.0;

// The Mandelbulb: turn the point's two angles round `offset.x` times, raise its distance to
// that power, and add the starting point back. offset.y and .z are added to the angles, which
// makes it writhe. Only a whole power joins up behind, at x < 0.
float fold_bulb(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	const float edge = 1.25;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	vec3 c = p;
	float r = length(p);
	float dr = 1.0;
	float d = escape_distance(r, dr, edge);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		float theta = acos(clamp(p.y / max(r, 1e-6), -1.0, 1.0)) * offset.x + offset.y;
		float phi = atan(p.z, p.x) * offset.x + offset.z;
		float grown_to = pow(max(r, 1e-6), offset.x - 1.0);
		dr = dr * grown_to * offset.x + 1.0;
		p = rotation * (grown_to * r * vec3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))) + c;
		r = length(p);
		note_trap(trap, p, r * r, i);
		d_prev = d;
		d = escape_distance(r, dr, edge);
		if (r > OUT_FOR_GOOD && i < n - 1) {
			d = escaped_distance(r, dr, edge, offset.x, n - 1 - i);
			d_prev = d;
			break;
		}
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}

// A slice of a quaternion Julia set: square the point and add a constant. The set looks the
// same from all sides of its real axis, here y, but for the direction the constant has, so
// three numbers say all: offset.x along the real axis, .y in the slice, .z out of it. With
// .z at 0 the set is a solid of revolution.
float fold_julia(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	const float edge = 1.6;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	float w = 0.0;
	float r = length(p);
	float dr = 1.0;
	float d = escape_distance(r, dr, edge);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = rotation * p;
		dr *= 2.0 * r;
		vec3 q = vec3(2.0 * p.y * p.x + offset.y, 2.0 * p.y * p.y - r * r + offset.x, 2.0 * p.y * p.z);
		w = 2.0 * p.y * w + offset.z;
		p = q;
		r = sqrt(dot(p, p) + w * w);
		note_trap(trap, p, r * r, i);
		d_prev = d;
		d = escape_distance(r, max(dr, 1e-6), edge);
		if (r > OUT_FOR_GOOD && i < n - 1) {
			d = escaped_distance(r, dr, edge, 2.0, n - 1 - i);
			d_prev = d;
			break;
		}
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}

// The pseudo-Kleinian set: a box fold of `offset` and an inversion in a sphere, with nothing
// added back. What is left are thin sheets, grown like coral, that fill all of space.
float fold_kleinian(vec3 p, float levels, vec3 offset, mat3 rotation, float min_radius2, float zoom, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	float dr = 1.0;
	float d = 0.5 * abs(p.y);
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = rotation * p;
		p = 2.0 * clamp(p, -offset, offset) - p;
		float r2 = dot(p, p);
		float k = max(min_radius2 / r2, 1.0);
		p *= k;
		dr *= k;
		note_trap(trap, p, r2, i);
		d_prev = d;
		d = 0.5 * abs(p.y) / dr;
	}
	return (mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) - 0.002) / zoom;
}

// Sets with nothing of a kaleidoscope in them. The ones above look the same through some
// mirror, or turned by some angle. These have no mirror that goes through all of them: their
// levels differ, or what they repeat goes along a line.

#ifdef FOLD_SEAHORSE
// Flat Julia sets stacked up: at each height y the ordinary set of z -> z^2 + c in the plane
// of x and z, whose constant moves with the height: offset.xy + stack_path.xy y +
// stack_path.zw y^2. Near the edge of the Mandelbrot set, as in its "seahorse valley", a
// small step of it makes spirals grow, split and melt into each other. offset.z turns the
// slices against each other, in radians for each unit of height.
uniform vec4 stack_path = vec4(0.0);
// Half the stack's height, in the set's units. It is cut off flat there, which shows a slice.
uniform float stack_height = 1.4;
// How long they stay wide on the way up: 2 for an egg, more for a barrel.
uniform float stack_round = 4.0;
// How wide they still are at the ends.
uniform float stack_tip = 0.5;
// The levels at the foot, where that is less than there are at the top: a few make a stout
// trunk, which splits on the way up until the spirals stand by themselves.
uniform float stack_foot = 12.0;
// A spiral takes some 50 iterations to show, each of which adds little: this many are a level.
const int SQUARINGS = 6;

vec2 times(vec2 a, vec2 b) {
	return vec2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
}

float fold_seahorse(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	const float edge = 2.0;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p = rotation * p * zoom;
	float y = clamp(p.y, -stack_height, stack_height);
	float up = abs(y) / stack_height;
	float wide = 1.0 - (1.0 - stack_tip) * pow(up, stack_round);
	float widens = -sign(y) * (1.0 - stack_tip) * stack_round * pow(up, stack_round - 1.0) / stack_height;
	vec2 c = offset.xy + (stack_path.xy + stack_path.zw * y) * y;
	vec2 c_up = stack_path.xy + 2.0 * stack_path.zw * y;
	vec2 z = times(p.xz, vec2(cos(offset.z * y), sin(offset.z * y))) / wide;
	// How fast z changes along the slice, and how it does on the way up.
	float dz = 1.0 / wide;
	vec2 dw = offset.z * vec2(-z.y, z.x) - z * widens / wide;
	float r = length(z);
	// How many iterations there are at this height, and how fast that grows.
	float grows = max(levels - stack_foot, 0.0) * float(SQUARINGS) / (2.0 * stack_height);
	float total = min(levels, stack_foot) * float(SQUARINGS) + grows * (y + stack_height);
	int n = int(ceil(total));
	float to_go = total;
	for (int i = 0; i < n; i++) {
		if (r > 16.0) {
			break;
		}
		dw = 2.0 * times(z, dw) + c_up;
		dz *= 2.0 * r;
		z = times(z, z);
		// Without its constant the last one is the level before it: so a part of a level is
		// between the two.
		z += c * min(to_go, 1.0);
		to_go -= 1.0;
		r = length(z);
		note_trap(trap, vec3(z, 1.0), r * r, i / SQUARINGS);
	}
	// `edge` counts for less the more iterations there would still be, as in escaped_distance().
	float counts = log(edge) * exp2(-to_go);
	float d = 0.5 * (log(max(r, 1e-6)) - counts) * r / max(length(vec2(dz, length(dw) + 0.693 * grows * counts * r)), 1e-6);
	return max(max(d, -0.5), abs(p.y) - stack_height) / zoom;
}
#endif

#ifdef FOLD_UNEVEN
// A fold of another kind at each level, with a turn and a shift of its own. Those are rigid,
// and leave the estimate as it is.
uniform int level_kind[12];
uniform mat3 level_turn[12];
uniform vec3 level_shift[12];
uniform float level_power = 3.0;
const int LEVEL_BOX = 0;
const int LEVEL_SURF = 1;
const int LEVEL_POWER = 2;
const int LEVEL_MIRROR = 3;

float fold_uneven(vec3 p, float levels, float scale, vec3 offset, mat3 rotation, float min_radius2, float zoom, out vec4 trap) {
	// How far a point must get to be out: what is left at the last level is a ball of this size.
	const float edge = 4.0;
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p *= zoom;
	vec3 c = p;
	float dr = 1.0;
	float r = length(p);
	float d = r - edge;
	bool raised = false;
	float d_prev = d;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		p = level_turn[i] * (rotation * p) + level_shift[i];
		int kind = level_kind[i];
		if (kind == LEVEL_POWER) {
			r = max(length(p), 1e-6);
			float theta = acos(clamp(p.y / r, -1.0, 1.0)) * level_power;
			float phi = atan(p.z, p.x) * level_power;
			float grown_to = pow(r, level_power - 1.0);
			p = grown_to * r * vec3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi));
			dr *= grown_to * level_power;
			raised = true;
		} else if (kind == LEVEL_MIRROR) {
			// In one plane only, and that turned another way each time.
			p.x = abs(p.x);
			p = p * scale - offset * (scale - 1.0);
			dr *= abs(scale);
		} else {
			// The Mandelbox's folds; LEVEL_SURF leaves the third side open.
			vec3 folded = clamp(p, -offset, offset) * 2.0 - p;
			p = kind == LEVEL_SURF ? vec3(folded.xy, p.z) : folded;
			float k = scale / clamp(dot(p, p), min_radius2, 1.0);
			p *= k;
			dr *= abs(k);
		}
		p += c;
		dr += 1.0;
		r = length(p);
		note_trap(trap, p * 0.5, r * r * 0.25, i);
		d_prev = d;
		// What holds for a scaling, and once there was a power what holds for that.
		d = (raised ? 0.5 * log(max(r, 1e-6) / edge) * r : r - edge) / dr;
		if (r > 200.0) {
			d_prev = d;
			break;
		}
	}
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}
#endif

#ifdef FOLD_SPIRAL
// A string of beads along a spiral, each smaller than the last, and each bead another such
// string, turned its own way. From one bead to the next is a turn by offset.x, in radians, a
// shrinking by offset.y, and offset.z says how far the spiral is drawn out into a cone. All of
// these keep a shape's angles, so the distances only scale. Two beads touch and never
// overlap: whatever is in the others is at least as far as their balls are, and only the
// nearest needs a look inside.
//
// How thick the stem is that the beads sit on, as a part of a bead's distance to the middle.
uniform float spiral_stem = 0.06;
// How differently the beads are turned, and the part of them that stay whole.
uniform float spiral_variety : hint_range(0.0, 1.0) = 1.0;
uniform float spiral_whole : hint_range(0.0, 1.0) = 0.0;
uniform float spiral_seed = 0.0;

vec3 bead_hash(float k, float of) {
	vec3 h = fract(vec3(k, k + 17.0, of + 3.0) * vec3(0.1031, 0.1130, 0.0973) + spiral_seed);
	h += dot(h, h.yzx + 33.33);
	return fract((h.xxy + h.yzz) * h.zyx);
}

float fold_spiral(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1.0);
	p = rotation * p * zoom;
	float a = offset.x;
	float shrink = -log(offset.y);
	// With the first bead's middle at 1 from the axis: how large it is to touch the next.
	float bead = sqrt(1.0 + offset.y * offset.y - 2.0 * offset.y * cos(a) + offset.z * offset.z * (1.0 - offset.y) * (1.0 - offset.y)) / (1.0 + offset.y);
	// Nor may it reach into the next round of the spiral.
	float round_on = exp(-shrink * TAU / a);
	bead = min(bead, 0.98 * sqrt(1.0 + offset.z * offset.z) * (1.0 - round_on) / (1.0 + round_on));
	// The ball round the whole string: it reaches 1 + bead to one side, and what is left of
	// that after half a turn to the other.
	float back = exp(-shrink * PI / a);
	float ball = (0.515 + 0.5 * back) * (1.0 + bead) + 0.5 * abs(offset.z);
	vec3 middle = vec3(0.5 * (1.0 - back) * (1.0 + bead), 0.5 * offset.z, 0.0);
	float slope = a / sqrt(a * a + shrink * shrink);

	float size = 1.0;
	float others = 1e6;
	float d = length(p) - 1.0;
	float d_prev = d;
	float color = 0.0;
	float stem_color = 0.0;
	float share = 0.6;
	float of = 0.0;
	int n = int(ceil(min(levels, float(MAX_LEVELS))));
	for (int i = 0; i < n; i++) {
		if (length(p) > 1.6) {
			// Well outside this ball: how far that is does, and what is in it need not be asked.
			d_prev = d;
			break;
		}
		p = p * ball + middle;
		size /= ball;
		float at = atan(p.z, p.x);
		// How large the spiral is where the cone it lies on comes nearest, and the two rounds of
		// it that this is between: past its rim the outermost, and the first bead.
		float wide = (length(p.xz) + offset.z * p.y) / (1.0 + offset.z * offset.z);
		float round_in = max(floor((-log(max(wide, 1e-6)) / shrink * a - at) / TAU), floor(-at / TAU));
		float first = 1e6;
		float second = 1e6;
		float stem = 1e6;
		float stem_at = 0.0;
		vec4 nearest = vec4(0.0);
		float nearest_k = 0.0;
		for (int j = 0; j < 2; j++) {
			float along = clamp((at + TAU * (round_in + float(j))) / a, 0.0, 9.0 / shrink);
			float s = exp(-shrink * along);
			float to_stem = slope * length(p - s * vec3(cos(a * along), offset.z, sin(a * along))) - spiral_stem * s;
			if (to_stem < stem) {
				stem = to_stem;
				stem_at = along;
			}
			for (int l = 0; l < 2; l++) {
				float k = floor(along) + float(l);
				s = exp(-shrink * k);
				vec3 c = s * vec3(cos(a * k), offset.z, sin(a * k));
				float to_bead = length(p - c) - bead * s;
				if (to_bead < first) {
					second = first;
					first = to_bead;
					nearest = vec4(c, bead * s);
					nearest_k = k;
				} else if (k != nearest_k) {
					second = min(second, to_bead);
				}
			}
		}
		// Never nothing, or a ray would stand still where it enters another bead's ball.
		if (stem * size < others) {
			stem_color = color + share * (0.5 + 0.5 * cos(0.7 * stem_at));
		}
		others = min(others, min(stem, max(second, 0.02 * nearest.w)) * size);
		p = (p - nearest.xyz) / nearest.w;
		size *= nearest.w;
		vec3 h = bead_hash(nearest_k, of);
		color += share * fract(nearest_k * 0.11 + h.x * 0.5);
		share *= 0.6;
		d_prev = d;
		d = min(others, (length(p) - 1.0) * size);
		if (h.y < spiral_whole) {
			d_prev = d;
			break;
		}
		p = turn(h - 0.5 + vec3(0.0, 1e-3, 0.0), spiral_variety * TAU * h.z) * p;
		of = of * 7.0 + nearest_k + 1.0;
	}
	color = d < others ? color : stem_color;
	trap.xy = min(abs(p.xy), vec2(1.0));
	trap.z = 6.0 * color;
	trap.w = (0.55 + color) * (0.55 + color);
	return mix(d_prev, d, clamp(levels - float(n - 1), 0.0, 1.0)) / zoom;
}
#endif

#ifdef FOLD_CHAIN
// What two Moebius maps leave of space: a chain of circles that touch, with spirals between,
// as in the book "Indra's Pearls". One map is a step sideways; the other, with the number
// offset.x + i offset.y, turns the strip between two lines inside out. After Jos Leys' and
// Knighty's way of telling on which side of the wavy line between the two halves a point is.
// The strip goes on for ever, so it is seen in a ball that mirrors it, chain_ball: xyz its
// middle in the strip, w its radius. offset.z is the third side of the box it repeats in.
uniform vec4 chain_ball = vec4(0.0, 1.0, 0.0, 1.0);
const int TURNS = 4;

float fold_chain(vec3 p, float levels, vec3 offset, mat3 rotation, float zoom, out vec4 trap) {
	trap = vec4(1.0, 1.0, 0.0, 1e6);
	p = rotation * p * zoom;
	float from_middle = max(length(p), 1e-4);
	float w2 = chain_ball.w * chain_ball.w;
	p = p * w2 / (from_middle * from_middle) + chain_ball.xyz;
	float a = offset.x;
	float b = offset.y;
	float side = b < 0.0 ? -1.0 : 1.0;
	vec3 box = vec3(2.0, a, 2.0 * offset.z);
	vec3 corner = vec3(-1.0, 0.0, -offset.z);
	float dr = 1.0;
	vec3 last = p + 1.0;
	vec3 before = p - 1.0;
	float total = levels * float(TURNS);
	int n = int(ceil(total));
	float d = 1.0;
	float d_prev = d;
	for (int i = 0; i < n; i++) {
		p.x += b / a * p.y;
		p -= corner;
		p = p - box * floor(p / box) + corner;
		p.x -= b / a * p.y;
		float x = p.x + 0.5 * b;
		if (p.y >= a * (0.5 + side * 0.25 * sign(x) * (1.0 - exp(-3.2 * abs(x))))) {
			p = vec3(-b, a, 0.0) - p;
		}
		float turned = 1.0 / max(dot(p, p), 1e-9);
		p *= -turned;
		p.x = -b - p.x;
		p.y += a;
		dr *= max(1.0, turned);
		note_trap(trap, p * 0.5, dot(p, p) * 0.25, i / TURNS);
		d_prev = d;
		d = min(min(p.y, a - p.y), 0.3) / max(dr, 2.0);
		// Going back and forth between two places: it stays.
		if (dot(p - before, p - before) < 1e-5) {
			d_prev = d;
			break;
		}
		before = last;
		last = p;
	}
	d = mix(d_prev, d, clamp(total - float(n - 1), 0.0, 1.0));
	// The mirror shrinks what is far from its middle.
	return from_middle * from_middle * d / (w2 + from_middle * abs(d)) / zoom;
}
#endif
#endif
