// Fur: hairs in a layer over a skin. Included by sdf_life.gdshaderinc with LIFE_FUR, which
// raymarch_life.gdshaderinc then draws in two parts: it marches to the outside of the layer, as to
// any surface, and gathers hairs from there on, front to back.
//
// What wears it is a round body with two eyes; with FUR_ARM a long one that lies along the first
// arm's spine and has its head at the tip; with FUR_FLAT a low cushion on the ground. Each has its
// fur_skin(), and its cells for the hairs' roots in fur_hair(); all else they share.
//
// There is one hair in each cell of the skin. Which one a place in the layer belongs to is found
// from its height: what combs, clumps and bends the hairs moves the place back to the hair's root.
// So all of that costs the same however many hairs there are.

// Half the body's size, and its middle's height. With FUR_ARM half the head's, up in y; with
// FUR_FLAT the cushion's radius and height.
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
#ifdef FUR_ARM
// Rings of longer hair in the other colour: how many along it, and how much shorter it is between them.
uniform float fur_bands = 0.0;
uniform float fur_tuft : hint_range(0.0, 1.0) = 0.0;
#endif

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

// The skin near a place.
struct Skin {
	// How far it is, and an eye; and how long the hairs are here.
	float away;
	float eyes;
	float len;
	// Which way it faces.
	vec3 n;
	// The place and that way for all that is on the skin, so that it stays there however the body bends.
	vec3 at;
	vec3 n_at;
#ifdef FUR_ARM
	// From those to the ray's: the side the spine bends out to, along it, and across both.
	mat3 axes;
	// How long a piece along the spine is here, against one in its middle.
	float press;
	// Where the end that this is on has its middle, and whether it is on one.
	vec3 middle;
	bool of_end;
#endif
};

#ifdef FUR_ARM
// How long the hairs are at a place along the body, from 0 to 1. Its two ends are each in one ring.
float fur_ring(float along) {
	return 0.5 + 0.5 * cos(TAU * fur_bands * clamp(along, 0.0, 1.0));
}

// From the life's metres to the arm's own frame, in metres too: x out from its root, y up along it,
// z across. In `size` its length, in `turn` the turn that this has.
vec3 fur_into(vec3 p, out float size, out mat3 turn) {
	vec4 h;
	vec3 q = into_arm(p, 0.0, 0.0, h, size) * size;
	turn = mat3(into_arm(p + vec3(1.0, 0.0, 0.0), 0.0, 0.0, h, size) * size - q,
			into_arm(p + vec3(0.0, 1.0, 0.0), 0.0, 0.0, h, size) * size - q,
			into_arm(p + vec3(0.0, 0.0, 1.0), 0.0, 0.0, h, size) * size - q);
	return q;
}

// The head looks along the spine's end: from its face, with z to the front and y up, to the arm's frame.
mat3 fur_face() {
	vec2 way = spine[ARCS].zw / STORED;
	return mat3(vec3(0.0, 0.0, 1.0), vec3(-way.y, way.x, 0.0), vec3(way, 0.0));
}

// The skin of a long body: a tube round the spine, a ball at its root, and the head. `q` is in
// the arm's frame, `half_size` the head's.
Skin fur_skin(vec3 q, vec3 half_size, float size) {
	Skin skin;
	// The head, seen from its middle.
	mat3 face = fur_face();
	vec3 f = (q - vec3(spine[ARCS].xy * size, 0.0)) * face;
	vec3 way = vec3(sin(eye_place.x), sin(eye_place.y), cos(eye_place.x));
	float from_eye = length(vec3(abs(f.x), f.yz) - half_size * normalize(way));
	skin.eyes = from_eye - eye_size;
	skin.away = ellipsoid(f, half_size);
	skin.of_end = true;
	skin.middle = vec3(0.0, size, 0.0);
	vec2 along_it = spine[ARCS].zw / STORED;
	skin.at = vec3(-f.y, f.z, f.x);
	skin.n_at = normalize(skin.at / (half_size * half_size).yzx);
	skin.at += skin.middle;
	skin.press = 1.0;
	// Short on its face, to see the eyes from the side too.
	float share = mix(1.0, 0.45, smoothstep(-0.3, 0.8, f.z / half_size.x));
	// The ball at the root.
	vec2 p = q.xy / size;
	vec4 from = spine[0];
	vec2 root_way = normalize(from.zw);
	vec2 to_p = q.xy - from.xy * size;
	float d = length(vec3(to_p, q.z)) - arm_radius.x * size;
	if (d < skin.away) {
		skin.away = d;
		share = 1.0;
		along_it = root_way;
		skin.middle = vec3(0.0);
		skin.at = vec3(dot(to_p, vec2(root_way.y, -root_way.x)), dot(to_p, root_way), q.z);
		skin.n_at = normalize(skin.at);
	}
	// The spine between them. A place that has it at a right angle to one of its arcs is beside that.
	float part = first_arc();
	float along = 0.0;
	for (int i = 0; i < ARCS; i++) {
		vec4 to = spine[i + 1];
		float stored = length(from.zw);
		float curved = stored - STORED;
		vec2 its = from.zw / stored;
		vec2 x = p - from.xy;
		x = vec2(dot(x, vec2(its.y, -its.x)), dot(x, its));
		if (x.y >= 0.0 && dot(p - to.xy, to.zw) <= 0.0) {
			vec2 turned = vec2(curved * x.y, 1.0 - curved * x.x);
			float reach = length(turned);
			float off = (2.0 * x.x - curved * dot(x, x)) / (1.0 + reach);
			float there = along + (abs(curved) < 1e-3 ? x.y : atan(turned.x, turned.y) / curved);
			float beside = length(vec2(off * size, q.z));
			d = beside - mix(arm_radius.x, arm_radius.y, there) * size;
			if (d < skin.away) {
				skin.away = d;
				share = 1.0;
				skin.of_end = false;
				turned /= reach;
				along_it = turned.y * its + turned.x * vec2(its.y, -its.x);
				skin.at = vec3(off, there, 0.0) * size + vec3(0.0, 0.0, q.z);
				skin.n_at = vec3(off * size, 0.0, q.z) / max(beside, 1e-6);
				skin.press = max(1.0 - curved * off, 0.1);
			}
		}
		from = to;
		along += part;
		part *= arm_shrink;
	}
	skin.axes = mat3(vec3(along_it.y, -along_it.x, 0.0), vec3(along_it, 0.0), vec3(0.0, 0.0, 1.0));
	skin.n = skin.axes * skin.n_at;
	skin.len = share * fur_length * mix(fur_flat, 1.0, now_life.x) * mix(1.0 - fur_tuft, 1.0, fur_ring(skin.at.y / size));
	skin.len *= mix(0.12, 1.0, smoothstep(0.9 * eye_size, 2.6 * eye_size, from_eye));
	return skin;
}
#elif defined(FUR_FLAT)
// The skin of a cushion: how high it is over each place of the ground, with lumps, which make its rim
// uneven too. Past the rim it goes on under the ground.
Skin fur_skin(vec3 q, vec3 half_size, float size) {
	Skin skin;
	vec2 x = q.xz / half_size.x;
	float own = 40.0 * drift_own_seed;
	vec3 lump = vec3(dot(x, vec2(3.1, 1.2)), dot(x, vec2(-1.9, 3.6)), dot(x, vec2(4.6, -4.1))) + own * vec3(1.0, 1.7, 2.3);
	float high = 1.0 - dot(x, x) + 0.35 * life_variety * dot(sin(lump), vec3(1.0, 0.8, 0.6));
	vec3 c = 0.35 * life_variety * cos(lump) * vec3(1.0, 0.8, 0.6);
	vec2 slope = -2.0 * x + c.x * vec2(3.1, 1.2) + c.y * vec2(-1.9, 3.6) + c.z * vec2(4.6, -4.1);
	slope *= half_size.y / half_size.x;
	float steep = 1.0 / sqrt(1.0 + dot(slope, slope));
	skin.away = (q.y - half_size.y * high) * steep;
	skin.eyes = FAR;
	skin.n = steep * vec3(-slope.x, 1.0, -slope.y);
	skin.at = q;
	skin.n_at = skin.n;
	// Shorter to the rim, where it is young.
	skin.len = fur_length * mix(fur_flat, 1.0, now_life.x) * mix(0.35, 1.0, smoothstep(-0.1, 0.5, high));
	return skin;
}
#else
// The skin of a round body, for `q` from its middle.
Skin fur_skin(vec3 q, vec3 half_size, float size) {
	Skin skin;
	vec3 way = vec3(sin(eye_place.x), sin(eye_place.y), cos(eye_place.x));
	// Both eyes at once.
	float from_eye = length(vec3(abs(q.x), q.yz) - half_size * normalize(way));
	skin.eyes = from_eye - eye_size;
	skin.len = fur_length * mix(fur_flat, 1.0, now_life.x);
	// Short round the eyes, or it would hang over them.
	skin.len *= mix(0.12, 1.0, smoothstep(0.9 * eye_size, 2.6 * eye_size, from_eye));
	skin.away = ellipsoid(q, half_size);
	skin.n = normalize(q / (half_size * half_size));
	skin.at = q;
	skin.n_at = skin.n;
	return skin;
}
#endif

// Waves in space that hairs gather at the crests of: how high they are, from -1 to 1, and which way is up.
vec4 fur_clumps(vec3 q) {
	vec3 x = q * TAU / (1.6 * fur_clump_size) + 40.0 * drift_own_seed;
	// Bent, or the waves would show as a lattice.
	x += 1.3 * sin(0.43 * x.yzx + vec3(0.0, 2.0, 4.0));
	vec3 s = sin(x);
	vec3 c = cos(x);
	return vec4(c * c.yzx - s * s.zxy, dot(s, c.yzx)) / 1.5;
}

// The hair at a place over the skin. `size` is an arm's length.
Hair fur_hair(Skin skin, float size, float fine) {
	Hair hair;
	vec3 q = skin.at;
	vec3 n = skin.n_at;
	float high = skin.away;
	float len = skin.len;
	float h = clamp(high / len, 0.0, 1.0);
	vec4 clump = fur_clumps(q - n * high);
	// Where the tip goes from the root, in units of the length, along the skin.
	vec3 wave = fur_wave * vec3(sin(1.7 * now_life.y - 9.0 * q.y - 4.0 * q.x), 0.0, sin(1.3 * now_life.y - 7.0 * q.x + 5.0 * q.z));
	vec3 lean = fur_comb + wave + clump.xyz * fur_clump * 0.3 * fur_clump_size / fur_length;
	lean -= n * dot(lean, n);
	vec3 root = q - n * high - lean * len * h * h;
	hair.along = normalize(n + 2.0 * h * lean);

	// Its cell. `off` is how far the place is from its hair, in cells, and the two ways are a cell long.
	vec2 g;
	vec2 cell;
	uint which;
	vec3 to_side;
	vec3 to_other;
	vec3 round_root = root;
#ifdef FUR_FLAT
	// A grid over the ground, each row shifted against the last, or the rows would show.
	hair.gap = 0.5 * PI / fur_count * body_half.x;
	g = root.xz / hair.gap + 2048.0;
	g.x += fract(0.618 * floor(g.y));
	cell = floor(g);
	which = 0u;
	to_side = hair.gap * vec3(1.0, -n.x / n.y, 0.0);
	to_other = hair.gap * vec3(0.0, -n.z / n.y, 1.0);
#else
#ifdef FUR_ARM
	round_root -= skin.middle;
	if (!skin.of_end) {
		// As far apart as on the ball at its root, a whole number of them round it.
		float count = 4.0 * floor(fur_count);
		float beside = max(length(root.xz), 1e-6);
		hair.gap = TAU * beside / count;
		float row = TAU * arm_radius.x * size / count;
		g = vec2((atan(root.z, root.x) / TAU + 0.5) * count, root.y / row);
		// Each row is shifted against the last, or the rows would show.
		g.x = mod(g.x + fract(0.618 * floor(g.y)), count);
		cell = vec2(min(floor(g.x), count - 1.0), floor(g.y));
		which = 7u;
		// A cell is wider the higher over the skin.
		to_side = vec3(-root.z, 0.0, root.x) * TAU / count * (length(q.xz) / beside);
		to_other = vec3(0.0, row * skin.press, 0.0);
	} else {
#endif
	// On one of the six faces of a cube round the body, evened out by angles.
	vec3 a = abs(round_root);
	vec3 face;
	vec3 side;
	if (a.x >= a.y && a.x >= a.z) {
		face = vec3(sign(round_root.x), 0.0, 0.0);
		side = vec3(0.0, 1.0, 0.0);
	} else if (a.y >= a.z) {
		face = vec3(0.0, sign(round_root.y), 0.0);
		side = vec3(0.0, 0.0, 1.0);
	} else {
		face = vec3(0.0, 0.0, sign(round_root.z));
		side = vec3(1.0, 0.0, 0.0);
	}
	vec3 other = cross(face, side);
	float out_there = dot(round_root, face);
	vec2 uv = vec2(dot(round_root, side), dot(round_root, other)) / out_there;
	g = (atan(uv) * 4.0 / PI * 0.5 + 0.5) * fur_count;
	cell = clamp(floor(g), vec2(0.0), vec2(fur_count - 1.0));
	which = uint(int(dot(face, vec3(1.0, 2.0, 3.0))) + 3);
	// From cells to metres. The two ways are not at right angles near a cube's corner.
	float far = length(round_root);
	vec3 way = round_root / far;
	vec2 wide = (1.0 + uv * uv) * (0.5 * PI / fur_count) * out_there;
	to_side = (side - way * dot(side, way)) * wide.x;
	to_other = (other - way * dot(other, way)) * wide.y;
	hair.gap = 0.5 * PI / fur_count * far;
#ifdef FUR_ARM
		// These are small balls, where hairs go apart a lot on their way up.
		float wider = length(q - skin.middle) / far;
		to_side *= wider;
		to_other *= wider;
	}
#endif
#endif
	vec4 rnd = hash4(own_seed() + (which * 4096u + uint(cell.x)) * 4096u + uint(cell.y));
	vec2 off = g - cell - 0.5 - 0.44 * (rnd.xy - 0.5);
	// Each winds its own way, and stays in its cell.
	off -= fur_curl * 0.14 * h * sin(vec2(0.0, 0.5 * PI) + rnd.z * TAU + h * 9.0);
	vec3 across = off.x * to_side + off.y * to_other;
	across -= hair.along * dot(across, hair.along);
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
#ifdef FUR_ARM
	if (fur_bands > 0.0) {
		hair.other = smoothstep(0.35, 0.75, fur_ring(root.y / size) + 0.1 * hair.lock);
	}
#endif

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
#ifdef FUR_ARM
	hair.along = skin.axes * hair.along;
	hair.across = skin.axes * hair.across;
#endif
	return hair;
}

// The distance raymarch_life.gdshaderinc marches by: to the eyes or the outside of the layer. The
// shadow, with a `near` of FAR, is that of a body half as thick as with the hair.
float furry(vec3 p, float near, out vec4 trap, out vec4 at) {
	float size = 1.0;
#ifdef FUR_ARM
	mat3 turn;
	Skin skin = fur_skin(fur_into(p, size, turn), fur_half(), size);
	// Hairs get longer along it faster than a ray comes nearer, so not by how long they are here.
	float d = skin.away - (near < FAR ? fur_length : 0.5 * skin.len);
#else
	Skin skin = fur_skin(p - fur_middle(), fur_half(), size);
	float d = skin.away - (near < FAR ? skin.len : 0.5 * skin.len);
#endif
	trap = vec4(skin.eyes < d ? EYE : BODY, 0.0, FAR, clamp(p.y / (2.0 * body_height), 0.0, 1.0));
	at = vec4(0.0);
#ifdef FUR_FLAT
	// It curves, so a step by its slope here is a little too long.
	d *= d > 0.0 ? 0.8 : 1.0;
#endif
	return min(d, skin.eyes);
}
