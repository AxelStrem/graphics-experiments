// How fur is drawn, for raymarch_life.gdshaderinc with LIFE_FUR: what a ray gathers on its way
// through the hairs, and how light falls on them.
//
// Marched things are opaque and have a depth, so what is gathered has to end as one opaque surface:
//   - a ray that comes to the skin, or through enough hair, has all of its cover;
//   - one that leaves past the outline with only some is there or not, by chance.
// Hairs that are wider than a pixel are met one by one, by their distance. Thinner ones are asked
// only for how dense they are there, or they would flicker.

// The most steps through the layer. With fewer than this, rays along a hump up close end among its tips.
#if defined(FUR_ARM) || defined(FUR_FLAT)
uniform int fur_steps = 128;
#else
uniform int fur_steps = 96;
#endif
// The light along a hair: how strong, and how narrow.
uniform float fur_shine : hint_range(0.0, 1.0) = 0.3;
uniform float fur_gloss = 40.0;

// For light(), in the camera's space: the hair's direction; how deep under the tips, from 0 to 1;
// 1 on hair, 0 on an eye.
varying vec3 v_hair;
varying vec2 v_fur;

struct Gathered {
	vec3 color;
	vec3 along;
	vec3 normal;
	float high;
	float cover;
	// Where half of it is gathered.
	float t;
	bool eye;
};

// A number for each pixel, 0 to 1, evenly spread over those next to each other. With TAA or FSR 2,
// which move the picture by a part of a pixel each frame, it is another one each frame, and they
// make a soft edge of it. Without them it stands still.
float fur_chance(vec2 pixel_at, mat4 projection) {
	vec2 moved = projection[2].xy;
	pixel_at += 5.588238 * floor(64.0 * fract(moved * 4096.0));
	return fract(52.9829189 * fract(dot(pixel_at, vec2(0.06711056, 0.00583715))));
}

// From `t` on along the ray, in units of the life's own metres. `pixel` is a pixel's width at a
// distance of 1, and `before` how far the ray had come at t = 0.
Gathered fur_gather(vec3 from, vec3 rd, float t, float last, float pixel, float before, float chance) {
	Gathered got = Gathered(vec3(0.0), vec3(0.0), vec3(0.0), 0.0, 0.0, -1.0, false);
	vec3 half_size = fur_half();
	vec3 middle = fur_middle();
	float size = 1.0;
#ifdef FUR_ARM
	mat3 turn;
	from = fur_into(from, size, turn);
	rd = turn * rd;
	middle = vec3(0.0);
#endif
	float left = 1.0;
	bool within = false;
	float even = fur_length / 12.0;
	// Where hairs are asked for how dense they are, rays do not all start at the same depth, or the
	// steps would show as rings.
	float eyes = fur_skin(from + rd * t - middle, half_size, size).eyes;
	t += min(even * chance * smoothstep(0.1, 0.4, pixel * (before + t) * fur_count / body_half.x), max(eyes, 0.0));
	bool back = false;
	for (int i = 0; i < fur_steps; i++) {
		vec3 q = from + rd * t - middle;
		float fine = pixel * (before + t);
		Skin its = fur_skin(q, half_size, size);
		float skin = its.away;
		float len = its.len;
		eyes = its.eyes;
		if (eyes < 0.5 * fine) {
			got.eye = left > 0.5;
			got.t = got.t < 0.0 ? t : got.t;
			if (!got.eye) {
				got.color += left * leaf_color * 0.5;
				got.normal += left * its.n;
			}
			got.cover += left;
			left = 0.0;
			break;
		}
		vec3 n = its.n;
		if (skin < 0.5 * fine) {
			// The skin itself.
			got.color += left * body_color;
			got.normal += left * n;
			got.along += left * n;
			got.high += left * clamp(skin / len, 0.0, 1.0);
			got.cover += left;
			got.t = got.t < 0.0 ? t : got.t;
			left = 0.0;
			break;
		}
		float next;
		within = skin <= len;
		if (!within) {
#if defined(FUR_ARM) || defined(FUR_FLAT)
			// A ring of longer hair may stand next to here. A ray that runs along the layer for long has to
			// get on, or it would end there.
			next = max(0.5 * (skin - len), 0.3 * even * (1.0 + 0.1 * max(float(i - 12), 0.0)));
#else
			next = max(skin - len, 0.3 * even);
#endif
		} else {
			Hair hair = fur_hair(its, size, fine);
			float h = skin / len;
			// How far they are met one by one.
			float single = 1.0 - smoothstep(0.25, 0.7, fine / hair.gap);
			float slant = length(cross(rd, hair.along));
			float deep = (hair.radius - hair.away) / max(slant, 0.3);
			if (single > 0.5 && !back && deep > 0.5 * fine) {
				// A step ended in the middle of a hair: back to its outside.
				t -= min(deep, 0.35 * hair.gap);
				back = true;
				continue;
			}
			back = false;
			// Never thinner than a pixel, but the thinner the fainter.
			float wide = max(hair.radius, 0.5 * fine);
			// The longer it is on its way, the longer its least step: along the outline a ray would run
			// out of them among the hairs.
			float least = 1.0 + 0.06 * max(float(i - 24), 0.0);
			float hop = min(max((hair.away - wide) * 0.9, 0.5 * wide * least), max(hair.others - wide, 0.2 * hair.gap * least));
			next = min(mix(even, max(hop / max(slant, 0.3), hair.above), single), even);
			float faint = min(hair.radius / wide, 1.0);
			float cover = single * faint * clamp(0.5 - (hair.away - wide) / fine, 0.0, 1.0);
			// How much hair there is on the way to the next step, and of the soft hair between the roots.
			float thick = 1.4 * fur_thick / hair.gap * hair.dense * slant;
			float soft = 2.4 * fur_under / fur_length * smoothstep(0.55, 0.0, h);
			cover = 1.0 - (1.0 - cover) * exp(-((1.0 - single) * thick + soft) * next);
			if (cover > 0.0) {
				float had = got.cover;
				float gets = left * cover;
				// Dark at the root, and in patches of the other colour.
				vec3 color = mix(leaf_color, leaf_tip_color, smoothstep(0.1, 1.0, h));
				color = mix(color, leaf_other_color, leaf_other * hair.other);
				color *= (1.0 + 0.35 * hair.lock) * hair.ring * (1.0 + single * 0.5 * (hair.tint - 0.5));
				got.color += gets * color;
				got.along += gets * hair.along;
				got.normal += gets * normalize(n + single * 0.8 * hair.across);
				got.high += gets * h;
				got.cover += gets;
				left -= gets;
				if (had < 0.5 && got.cover >= 0.5) {
					got.t = t;
				}
				if (left < 0.03) {
					got.cover = 1.0;
					break;
				}
			}
		}
		t += min(next, max(eyes, 0.5 * fine));
		if (t > last) {
			break;
		}
	}
	if (within && left > 0.03 && t <= last) {
		Skin its = fur_skin(from + rd * t - middle, half_size, size);
#if defined(FUR_ARM) || defined(FUR_FLAT)
		// Out of steps among the hairs, along the edge of a hump: the rest is as light as it is there,
		// and the nearer to the tips, the likelier the ray would have come out.
		float h = clamp(its.away / its.len, 0.2, 1.0);
		left *= smoothstep(1.0, 0.4, h);
		got.color += left * mix(leaf_color, leaf_tip_color, h);
		got.high += left * h;
#else
		// Out of steps among the hairs: the rest is as dark as their roots.
		got.color += left * leaf_color;
		got.high += left * 0.2;
#endif
		got.normal += left * its.n;
		got.cover += left;
	}
	got.t = got.t < 0.0 ? t : got.t;
	got.color /= max(got.cover, 1e-4);
	got.high /= max(got.cover, 1e-4);
	got.normal = normalize(got.normal + 1e-6);
	got.along = normalize(got.along + 1e-6);
#ifdef FUR_ARM
	got.normal = got.normal * turn;
	got.along = got.along * turn;
#endif
	return got;
}

// An eye at `q` from the body's middle, or the head's, in the frame of its face: its colour, and in `n` which way it faces. It looks at `camera`.
vec3 fur_eye(vec3 q, vec3 camera, float open, out vec3 n) {
	vec3 way = normalize(vec3(sin(eye_place.x), sin(eye_place.y), cos(eye_place.x)));
	way.x *= q.x < 0.0 ? -1.0 : 1.0;
	vec3 middle = fur_half() * way;
	n = normalize(q - middle);
	// Not further round than an eye can turn.
	vec3 look = normalize(camera - middle);
	look = normalize(look + way * max(0.6 - dot(look, way), 0.0) * 2.0);
	float off = acos(clamp(dot(n, look), -1.0, 1.0));
	vec3 color = mix(glow_color * (0.5 + 0.8 * smoothstep(0.4, 0.8, off)), vec3(0.9, 0.88, 0.84), smoothstep(0.8, 0.86, off));
	color = mix(vec3(0.01), color, smoothstep(0.42, 0.48, off));
	// Lids, from above and below, and now and then they blink.
	float blink = smoothstep(0.985, 0.995, sin(0.9 * now_life.y) * sin(0.37 * now_life.y + 1.0));
	float lid = mix(-0.1, 1.05, open * (1.0 - blink));
	return mix(color, body_color, smoothstep(-0.02, 0.02, n.y - lid) + smoothstep(-0.02, 0.02, -n.y - lid * 0.8 - 0.1));
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	if (v_fur.y < 0.5) {
		float lit = max(facing, 0.0);
		DIFFUSE_LIGHT += lit * ATTENUATION * LIGHT_COLOR / PI;
		SPECULAR_LIGHT += lit * pow(max(dot(NORMAL, normalize(LIGHT + VIEW)), 0.0), 400.0) * 4.0 * SPECULAR_AMOUNT * ATTENUATION * LIGHT_COLOR;
	} else {
		// After Kajiya and Kay: a hair is lit from all sides across it, and shines in a cone round it.
		vec3 hair = normalize(v_hair);
		float to_light = dot(hair, LIGHT);
		float to_view = dot(hair, VIEW);
		float across = sqrt(max(1.0 - to_light * to_light, 0.0));
		// The hair above it takes some of the light, more the lower that comes in.
		float through = exp(-1.6 * v_fur.x / (0.25 + max(facing, 0.0))) * smoothstep(-0.35, 0.5, facing);
		vec3 light = through * ATTENUATION * LIGHT_COLOR / PI;
		DIFFUSE_LIGHT += light * mix(max(facing, 0.0), across, 0.6);
		float shine = across * sqrt(max(1.0 - to_view * to_view, 0.0)) - to_light * to_view;
		SPECULAR_LIGHT += light * fur_shine * pow(max(shine, 0.0), fur_gloss);
	}
}
