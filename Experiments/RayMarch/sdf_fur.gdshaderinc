// Fur: hairs in a layer over a skin, for a round creature. Included by sdf_life.gdshaderinc with
// LIFE_FUR, which raymarch_life.gdshaderinc then draws in two parts: it marches to the outside of the
// layer, as to any surface, and gathers hairs from there on, front to back.
//
// There is one hair in each cell of the skin. Which one a place in the layer belongs to is found
// from its height: what combs, clumps and bends the hairs moves the place back to the hair's root.
// So all of that costs the same however many hairs there are.

// Half the body's size, and its middle's height.
uniform vec2 body_half = vec2(0.3, 0.3);
uniform float body_height = 0.3;
uniform float body_pulse = 0.03;
uniform float body_bob = 0.0;

// The longest hair in metres, and what is left of that on one that is shut.
uniform float fur_length = 0.08;
uniform float fur_flat : hint_range(0.0, 1.0) = 0.6;
// How many hairs there are along a quarter of the way round, and a hair's radius at its root against
// the way from one to the next.
uniform float fur_count = 160.0;
uniform float fur_thick : hint_range(0.02, 0.3) = 0.14;
// Where the hairs are combed to, and how far their tips go there, against their length.
uniform vec3 fur_comb = vec3(0.0, -0.7, 0.0);
uniform float fur_curl : hint_range(0.0, 1.0) = 0.3;
// How much the tips gather in clumps, and how far one clump is from the next, in metres.
uniform float fur_clump : hint_range(0.0, 1.0) = 0.6;
uniform float fur_clump_size = 0.07;
// How far waves of wind move the tips, against their length.
uniform float fur_wave = 0.15;
// How dense the short soft hair between the roots is.
uniform float fur_under : hint_range(0.0, 1.0) = 0.5;

// An eye's radius in metres, and how far to the side and up from the front they are, in radians.
uniform float eye_size = 0.06;
uniform vec2 eye_place = vec2(0.36, 0.25);

// How far the tips are moved is with the square of the height, so hairs stand up from the root.
struct Hair {
	// How far a place is from its hair, from any other at least, and the hair's radius there.
	float away;
	float others;
	// How far it is above the longest hairs here.
	float above;
	float radius;
	// The way from one hair to the next.
	float gap;
	// How much hair there is at this height, against all of them: 0 to 1.
	float dense;
	// Its direction, the way from its middle to the place, and a random number of its own.
	vec3 along;
	vec3 across;
	float tint;
	// Which lock of hair it is in: how light that is, -1 to 1.
	float lock;
	// How much of the other colour it has.
	float other;
	// Rings along it up close: how light it is, about 1.
	float ring;
};

// The middle and half the size of the body, as it breathes.
vec3 fur_half() {
	float swell = 1.0 + body_pulse * sin(now_life.y);
	return vec3(body_half.x * swell, body_half.y * (2.0 - swell), body_half.x * swell);
}

vec3 fur_middle() {
	return vec3(0.0, body_height + body_bob * max(sin(0.5 * now_life.y), 0.0), 0.0);
}

// The distance to the skin, for `q` from the body's middle; to its eyes, and how long hairs are here.
float fur_skin(vec3 q, vec3 half_size, out float eyes, out float len) {
	vec3 way = vec3(sin(eye_place.x), sin(eye_place.y), cos(eye_place.x));
	// Both eyes at once.
	float from_eye = length(vec3(abs(q.x), q.yz) - half_size * normalize(way));
	eyes = from_eye - eye_size;
	len = fur_length * mix(fur_flat, 1.0, now_life.x);
	// Short round the eyes, or it would hang over them.
	len *= mix(0.12, 1.0, smoothstep(0.9 * eye_size, 2.6 * eye_size, from_eye));
	return ellipsoid(q, half_size);
}

// Waves in space that hairs gather at the crests of: how high they are, from -1 to 1, and which way is up.
vec4 fur_clumps(vec3 q) {
	vec3 x = q * TAU / (1.6 * fur_clump_size) + 40.0 * drift_own_seed;
	// Bent, or the waves would show as a lattice.
	x += 1.3 * sin(0.43 * x.yzx + vec3(0.0, 2.0, 4.0));
	vec3 s = sin(x);
	vec3 c = cos(x);
	return vec4(c * c.yzx - s * s.zxy, dot(s, c.yzx)) / 1.5;
}

// The hair at `q`, which is `high` over the skin with the normal `n`, where hairs are `len` long.
Hair fur_hair(vec3 q, vec3 n, float high, float len, float fine) {
	Hair hair;
	float h = clamp(high / len, 0.0, 1.0);
	vec4 clump = fur_clumps(q - n * high);
	// Where the tip goes from the root, in units of the length, along the skin.
	vec3 wave = fur_wave * vec3(sin(1.7 * now_life.y - 9.0 * q.y - 4.0 * q.x), 0.0, sin(1.3 * now_life.y - 7.0 * q.x + 5.0 * q.z));
	vec3 lean = fur_comb + wave + clump.xyz * fur_clump * 0.3 * fur_clump_size / fur_length;
	lean -= n * dot(lean, n);
	vec3 root = q - n * high - lean * len * h * h;
	hair.along = normalize(n + 2.0 * h * lean);

	// Its cell on one of the six faces of a cube round the body, evened out by angles.
	vec3 a = abs(root);
	vec3 face;
	vec3 side;
	if (a.x >= a.y && a.x >= a.z) {
		face = vec3(sign(root.x), 0.0, 0.0);
		side = vec3(0.0, 1.0, 0.0);
	} else if (a.y >= a.z) {
		face = vec3(0.0, sign(root.y), 0.0);
		side = vec3(0.0, 0.0, 1.0);
	} else {
		face = vec3(0.0, 0.0, sign(root.z));
		side = vec3(1.0, 0.0, 0.0);
	}
	vec3 other = cross(face, side);
	float out_there = dot(root, face);
	vec2 uv = vec2(dot(root, side), dot(root, other)) / out_there;
	vec2 g = (atan(uv) * 4.0 / PI * 0.5 + 0.5) * fur_count;
	vec2 cell = clamp(floor(g), vec2(0.0), vec2(fur_count - 1.0));
	uint which = uint(int(dot(face, vec3(1.0, 2.0, 3.0))) + 3);
	vec4 rnd = hash4(own_seed() + (which * 4096u + uint(cell.x)) * 4096u + uint(cell.y));
	vec2 off = g - cell - 0.5 - 0.44 * (rnd.xy - 0.5);
	// Each winds its own way, and stays in its cell.
	off -= fur_curl * 0.14 * h * sin(vec2(0.0, 0.5 * PI) + rnd.z * TAU + h * 9.0);
	// From cells to metres. The two ways are not at right angles near a cube's corner.
	float far = length(root);
	vec3 way = root / far;
	vec2 wide = (1.0 + uv * uv) * (0.5 * PI / fur_count) * out_there;
	vec3 to_side = (side - way * dot(side, way)) * wide.x;
	vec3 to_other = (other - way * dot(other, way)) * wide.y;
	vec3 across = off.x * to_side + off.y * to_other;
	across -= hair.along * dot(across, hair.along);
	hair.gap = 0.5 * PI / fur_count * far;
	vec2 edge = 0.5 - abs(g - cell - 0.5);
	hair.others = (min(edge.x, edge.y) + 0.14) * hair.gap;

	// Finer locks, by the root alone, so that they run along the hairs; and finer ones in those, for as
	// long as a pixel is smaller.
	float small = 0.22 * fur_clump_size;
	vec3 x = root * TAU / small;
	vec3 y = x.zxy * 2.3 + sin(x);
	hair.lock = 0.6 * dot(sin(x + sin(0.37 * x.yzx)), cos(x.yzx)) * (1.0 - smoothstep(0.2, 0.5, fine / small))
			+ 0.5 * dot(sin(y), cos(y.yzx)) * (1.0 - smoothstep(0.2, 0.5, fine * 2.3 / small));
	hair.lock = clamp(hair.lock, -1.0, 1.0);

	// Patches of the other colour, some three across the body.
	vec3 z = 3.0 * root / body_half.x + 40.0 * drift_own_seed;
	z += 0.8 * sin(1.3 * z.yzx);
	hair.other = smoothstep(0.35, 0.8, dot(sin(z), cos(z.yzx)) + 0.15 * hair.lock);

	// Hairs between the clumps are shorter, and so are some anywhere.
	float longest = 1.0 - 0.45 * fur_clump * (0.5 - 0.5 * clamp(1.4 * clump.w, -1.0, 1.0)) + 0.18 * fur_clump * (hair.lock - 1.0);
	float own = longest * (1.0 - 0.4 * rnd.w);
	hair.radius = h < own ? fur_thick * hair.gap * sqrt(1.0 - h / own) : 0.0;
	// Up close it splits in three towards its tip, and has rings like a real one.
	hair.ring = 1.0;
	float split = level_shown(0.0, 2.0 * fur_thick * hair.gap, fine) * smoothstep(0.55, 1.0, h / own);
	if (split > 0.0) {
		vec3 one = normalize(cross(hair.along, vec3(0.31, 0.2, 0.93)));
		vec3 two = cross(hair.along, one);
		vec2 c = vec2(dot(across, one), dot(across, two));
		float turn = (floor(fract(atan(c.y, c.x) / TAU + rnd.z) * 3.0) + 0.5) / 3.0 - rnd.z;
		across -= split * 0.12 * hair.gap * (cos(turn * TAU) * one + sin(turn * TAU) * two);
		hair.radius *= 1.0 - 0.4 * split;
	}
	float rings = level_shown(1.0, 2.0 * fur_thick * hair.gap, fine);
	if (rings > 0.0) {
		hair.ring -= 0.45 * rings * (fract(high / (1.3 * fur_thick * hair.gap) + 0.15 * sin(7.0 * rnd.z + 40.0 * h)) - 0.5);
	}
	hair.away = length(across);
	hair.across = across / max(hair.away, 1e-7);
	// Over its tip there is nothing to slow down for.
	hair.away += h < own ? 0.0 : hair.gap;
	hair.above = (h - longest) * len;
	hair.dense = clamp((longest - h) / (0.4 * longest), 0.0, 1.0) * max(1.0 + 0.8 * fur_clump * h * clump.w, 0.0);
	hair.tint = rnd.z;
	return hair;
}

// The distance raymarch_life.gdshaderinc marches by: to the eyes or the outside of the layer. The
// shadow, with a `near` of FAR, is that of a body half as thick as with the hair.
float furry(vec3 p, float near, out vec4 trap, out vec4 at) {
	float eyes;
	float len;
	float d = fur_skin(p - fur_middle(), fur_half(), eyes, len) - (near < FAR ? len : 0.5 * len);
	trap = vec4(eyes < d ? EYE : BODY, 0.0, FAR, clamp(p.y / (2.0 * body_height), 0.0, 1.0));
	at = vec4(0.0);
	return min(d, eyes);
}
