// A small relief that repeats (reliefs/*.res, drawn by tools/bake_reliefs.gd), laid on a living thing's skin up close, and again on itself
// at ever smaller scales. It changes the normal, the colour and the occlusion, not the outline, and costs a few reads of a picture for
// each pixel. RayMarchLifePreset chooses it. After life_surface.gdshaderinc, for a LIFE_ROSETTE or a LIFE_CREATURE.

// The height, the slope to both sides, and how open a place is.
uniform sampler2D relief_map : filter_linear_mipmap, repeat_enable, hint_default_white;
// How often it is laid on itself, each time a quarter as wide; 0 for none.
uniform int relief_levels = 0;
// How wide the picture is on the thing the first time, in metres, how steep it is and how dark its hollows are.
uniform float relief_wide = 0.04;
uniform float relief_steep = 1.0;
uniform float relief_dark = 0.6;
// How deep it is against its width: what bake_reliefs.gd took its slopes from.
const float RELIEF_DEEP = 0.04;

// Where a place is on the form itself, in pictures' widths, so that the relief moves with it: along it and round it. Round it there
// is a whole number of them, so that they close.
vec2 relief_place(vec4 trap, vec4 at) {
#ifdef LIFE_ROSETTE
	if (trap.x == LEAF) {
		// Another part of it for each petal.
		return vec2(at.x, at.y * at.w) * petal_length / relief_wide + vec2(0.37, 0.71) * floor(trap.w * petal_rings * petal_count + 0.5);
	}
	float thick = trap.x == BODY ? middle_size : stalk_radius;
	return vec2(at.x * (trap.x == BODY ? middle_size : petal_length) / relief_wide, at.y / TAU * max(round(TAU * thick / relief_wide), 1.0));
#else
	bool of_body = trap.x == BODY;
	float thick = of_body ? body_half.x : 0.7 * arm_radius.x * arm_length;
	return vec2(at.x * (of_body ? 2.0 * body_half.y : arm_length) / relief_wide, at.y / TAU * max(round(TAU * thick / relief_wide), 1.0));
#endif
}

// life_normal(), and from the same four places how that place changes along the surface, for a step as wide as the picture.
vec3 relief_normal(vec3 hit, float e, float detail, float near, float s, vec2 place, out vec3 along, out vec3 round_it) {
	const vec3 corners[4] = {vec3(1.0, -1.0, -1.0), vec3(-1.0, -1.0, 1.0), vec3(-1.0, 1.0, -1.0), vec3(1.0, 1.0, 1.0)};
	vec3 n = vec3(1e-12);
	along = vec3(0.0);
	round_it = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		vec4 trap;
		vec4 at;
		n += corners[i] * carved(hit + corners[i] * e, detail, near, trap, at);
		vec2 off = relief_place(trap, at) - place;
		// Over the line where it closes.
		off.y -= round(off.y);
		along += corners[i] * off.x;
		round_it += corners[i] * off.y;
	}
	n = normalize(n);
	along *= relief_wide * s / (4.0 * e);
	round_it *= relief_wide * s / (4.0 * e);
	along -= n * dot(along, n);
	round_it -= n * dot(round_it, n);
	return n;
}

#ifdef LIFE_CREATURE
// Where all of an end is at one place along the form, as an arm's round root and a body's top: there it is laid on from the side that
// the surface faces most. Those hardly move.
void relief_end(vec3 p, vec3 n, inout vec2 place, inout vec3 along, inout vec3 round_it) {
	vec3 a = abs(n);
	vec3 u = a.x > a.y && a.x > a.z ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 v = a.z > a.x && a.z > a.y ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);
	place = vec2(dot(p, u), dot(p, v)) / relief_wide;
	along = u - n * dot(u, n);
	round_it = v - n * dot(v, n);
}
#endif

// Lays it on: changes the normal, and gives how dark the place is. `rd` is the ray's way, `near` a pixel's width there in metres,
// and `plain` how much of the thing's own small forms is there, which are to stay.
float relief_on(vec3 rd, vec2 uv, vec3 along, vec3 round_it, float near, float plain, inout vec3 n, inout float rough) {
	float least = min(dot(along, along), dot(round_it, round_it));
	float most = max(dot(along, along), dot(round_it, round_it));
	// The four places were on two parts of the form.
	if (!(most < 16.0)) {
		return 0.0;
	}
	// Less of it where it would be drawn out into streaks, as at a petal's rim, or cover something.
	float even = smoothstep(0.2, 0.55, sqrt(least / max(most, 1e-6))) * plain;
	float facing = max(-dot(rd, n), 0.1);
	vec3 aside = rd / facing + n;
	// How far the ray goes to the side on its way through the relief.
	vec2 way = vec2(dot(aside, along), dot(aside, round_it));
	way *= RELIEF_DEEP * min(1.0, 4.0 / max(length(way), 1e-3));
	vec2 slope = vec2(0.0);
	float open = 1.0;
	float wide = relief_wide;
	for (int i = 0; i < relief_levels; i++) {
		float lod = log2(near * float(textureSize(relief_map, 0).x) / (wide * facing)) + 0.7;
		// Gone before its parts are as small as a few pixels, which would flicker.
		float shown = even * (1.0 - smoothstep(1.8, 3.6, lod));
		if (shown <= 0.0) {
			break;
		}
		lod = max(lod, 0.0);
		vec2 to = vec2(0.0);
		if (lod < 3.0) {
			// To where the ray meets it: a step at a time, and between the last two as if it were straight there.
			float before = 1.0 - textureLod(relief_map, uv, lod).r;
			to = way;
			for (float k = 1.0; k <= 8.0; k++) {
				float gap = 1.0 - k / 8.0 - textureLod(relief_map, uv + way * k / 8.0, lod).r;
				if (gap <= 0.0) {
					to = way * (k - clamp(-gap / max(before - gap, 1e-5), 0.0, 1.0)) / 8.0;
					break;
				}
				before = gap;
			}
		}
		vec4 got = textureLod(relief_map, uv + to, lod);
		slope += shown * got.gb;
		open *= 1.0 - shown * (1.0 - got.a);
		uv *= 4.0;
		wide *= 0.25;
	}
	vec3 bent = relief_steep * (along * slope.x + round_it * slope.y);
	n = normalize(n - bent);
	// Slopes too small for a pixel would sparkle.
	rough = mix(rough, 1.0, 0.7 * clamp(length(bent), 0.0, 1.0));
	return relief_dark * (1.0 - open);
}
