// The distance to a head of like parts that reads one picture of a part in place of the loop over ever smaller ones in
// part_shape() (sdf_head.gdshaderinc). After sdf_life and life_pose, with LIFE_HEAD. It offers what granule_buds.gdshaderinc does.
//
// The picture is of a whole part, as seen from its middle in every direction but down (granule_head_draw.gdshader): how far its
// surface reaches there, its slopes, and how far up on its own parts that is. So steep sides have as many texels as the top, and
// nothing repeats: each part is turned, sized and tinted its own way, and the same picture still fits it.

uniform sampler2D granule : filter_linear_mipmap, repeat_disable;
// The occlusion within the part, and the seams between its own parts.
uniform sampler2D granule_shade : filter_linear_mipmap, repeat_disable;
// What shades a place from farther off is asked of the distance, so many times of the three.
uniform int granule_asks = 1;
uniform float granule_reach = 0.12;
// The part of the way in to the picture's surface to step: it is measured to the part's middle, not to the nearest place.
uniform float granule_step = 0.8;
// Where one of its texels is wider than so many pixels, a part's own parts are found by their formula, and the picture is read for those.
uniform float granule_blur = 1.5;
// How dark the seams between parts are.
uniform float granule_seam = 0.2;
// RayMarchGranule tells it; here nothing reaches out of the part's ball.
uniform float granule_most = 0.0;

// A texel's width, seen from the part's middle, in radians.
float granule_texel() {
	return 2.0 * sqrt(2.0 * (1.0 - picture_low())) / float(textureSize(granule, 0).x);
}

// The distance to a part, in its frame and units, from the picture. `seen` is the picture there, `place` where in it and how blurred
// that is: less than 0 where there is only the ball under the parts.
float granule_part(vec3 q, float fine, out vec4 seen, out vec3 place) {
	float away = length(q);
	seen = vec4(0.0);
	place = vec3(0.0, 0.0, -1.0);
	if (away > 1.2) {
		return away - 1.0;
	}
	vec3 u = q / max(away, 1e-6);
	float out_to = sqrt((1.0 - u.y) / (1.0 - picture_low()));
	if (out_to >= 0.995) {
		float rim;
		float ball = part_ball(u, rim);
		seen.w = part_ball_top(rim);
		return away - ball;
	}
	place = vec3(u.xz / max(length(u.xz), 1e-6) * out_to * 0.5 + 0.5, max(log2(max(fine / (granule_texel() * max(away, 0.3)), 1e-3)), 0.0));
	seen = textureLod(granule, place.xy, place.z);
	return max(away - 1.0, (away - 1.0 - seen.x) * granule_step * (part_rim > 0.0 ? 0.7 : 1.0));
}

// From a normal as the picture has it, by the direction `u` it was seen in, to the part's frame.
vec3 granule_normal(vec2 slope, vec3 u) {
	float over = 1.0 / (1.0 + max(u.y, -0.99));
	return vec3(1.0 - u.x * u.x * over, -u.x, -u.x * u.z * over) * slope.x + vec3(-u.x * u.z * over, -u.z, 1.0 - u.z * u.z * over) * slope.y
			+ u * sqrt(max(1.0 - dot(slope, slope), 0.0));
}

// As head(), and the normal there if it is asked for. `occ` is less than 0 where no part is seen: there it is to be asked for.
float granule_head(vec3 p, float footprint, float near, bool ask, out vec4 trap, out vec4 at, out vec3 n, out float occ, out float dark) {
	n = vec3(0.0, 1.0, 0.0);
	occ = -1.0;
	dark = 0.0;
	trap = vec4(BODY, 0.0, FAR, 0.0);
	at = vec4(0.0);
	if (head_body == ON_DISC) {
		p = into_disc(p);
	}
	float bound = head_bound(p);
	if (bound < FAR && bound > head_bound_near()) {
		return bound;
	}
	float best = FAR;
	float fine = near < FAR * 0.5 ? near : footprint;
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
		vec3 whole = q;
		float whole_size = size;
		mat3 axes = of.axes;
		float cores = FAR;
		float core_top = 0.0;
		vec3 core_place = vec3(0.0, 1.0, 0.0);
		mat3 core_axes = axes;
		// Closer up, down to the part whose picture is fine enough.
		if (of.open > 0.0) {
			for (int level = 0; level < 6; level++) {
				float away = length(q);
				if (granule_texel() * size < granule_blur * fine || away > 1.3) {
					break;
				}
				float rim;
				float core = part_ball_distance(q, rim) * size;
				if (core < cores) {
					cores = core;
					core_top = part_ball_top(rim);
					core_place = q;
					core_axes = axes;
				}
				Part part;
				Part beside;
				vec2 far;
				nearest_parts(q, part, beside, far);
				q = into_part(q, part);
				size *= part.place.w;
				axes = axes * axes_of(part);
			}
		}
		vec4 seen = vec4(0.0);
		vec3 place = vec3(0.0, 0.0, -1.0);
		float d = 0.0;
		if (of.open > 0.0) {
			d = granule_part(q, fine / size, seen, place) * size;
		}
		float top = d < cores ? seen.w : core_top;
		bool from_core = cores <= d;
		d = min(d, cores);
		float shut = 1.0 - of.open;
		if (shut > 0.0) {
			d = mix(d, shut_part(whole, whole_size), shut);
			top = mix(top, 0.5 + 0.5 * whole.y, shut);
		}
		if (d < best) {
			best = d;
			head_marks(of, top, trap, at);
			if (ask) {
				vec3 u = normalize(q + vec3(0.0, 1e-6, 0.0));
				n = from_core ? core_axes * part_ball_normal(core_place) : axes * (place.z < 0.0 ? u : granule_normal(seen.yz, u));
				vec2 shade = from_core || place.z < 0.0 ? vec2(0.5, 0.0) : textureLod(granule_shade, place.xy, place.z).rg;
				// A petal's own hollows are in no picture.
				occ = from_core && part_form != 0 ? -1.0 : shade.r * (1.0 - shut);
				dark = granule_seam * shade.g * (1.0 - shut);
				if (shut > 0.0) {
					vec3 slope = vec3(0.0);
					for (int i = 0; i < 4; i++) {
						vec3 way = vec3(ivec3(i & 1, i >> 1, (i ^ (i >> 1)) & 1)) * 2.0 - 1.0;
						slope += way * shut_part(whole + way * 1e-3, 1.0);
					}
					n = normalize(mix(n, of.axes * normalize(slope + 1e-12), shut));
				}
			}
		}
	}
	bool on_rest = head_with_rest(p, best, trap, at);
	if (ask) {
		if (on_rest) {
			occ = -1.0;
			dark = 0.0;
			vec4 unused;
			vec4 nowhere;
			vec2 k = vec2(1.0, -1.0);
			float e = max(0.5 * fine, 2e-4);
			n = normalize(k.xyy * head_rest(p + k.xyy * e, unused, nowhere) + k.yyx * head_rest(p + k.yyx * e, unused, nowhere)
					+ k.yxy * head_rest(p + k.yxy * e, unused, nowhere) + k.xxx * head_rest(p + k.xxx * e, unused, nowhere) + 1e-12);
		}
		if (head_body == ON_DISC) {
			// Out of the disc's frame.
			float c = cos(disc_lean);
			float s = sin(disc_lean);
			n = vec3(n.x, n.y * c - n.z * s, n.z * c + n.y * s);
		}
	}
	return best;
}

float granule_distance(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	vec3 n;
	float occ;
	float dark;
	return granule_head(p, footprint, near, false, trap, at, n, occ, dark);
}

// In place of life_normal() and life_occlusion(), which ask the distance seven times.
// `dark` is how much of the light is lost in a seam.
vec3 granule_look(vec3 hit, float eps, float detail, float near, out float occ, out float dark) {
	vec4 trap;
	vec4 at;
	vec3 n;
	float s = life_scale * max(grown, 1e-3);
	hit.y += hull_half.y;
	granule_head(hit / s, detail, near, true, trap, at, n, occ, dark);
	// The farthest of the three that life_occlusion() asks, with its weight there: the picture knows nothing of the parts beside
	// its own. All three where there is no picture.
	int asks = occ < 0.0 ? 3 : granule_asks;
	float left = 1.0;
	float w = 0.5625 / 2.3125;
	float more = 0.0;
	for (int i = 3; i > 3 - asks; i--) {
		float h = granule_reach * s * float(i * i) / 9.0 + eps;
		vec3 unused;
		float no;
		float none;
		more += w * max(h - granule_head((hit + n * h) / s, detail, FAR, false, trap, at, unused, no, none) * s, 0.0) / h;
		left -= w;
		w /= 0.75;
	}
	occ = clamp(max(occ, 0.0) * left + more, 0.0, 1.0);
	return n;
}
