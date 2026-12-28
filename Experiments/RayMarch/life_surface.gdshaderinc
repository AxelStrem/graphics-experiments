// The surface of a living thing: how far it is, its normal, what shades it, and its colours. For
// raymarch_life.gdshaderinc, which draws it, and life_capture.gdshaderinc, which draws the picture that
// stands for it far away. After sdf_life.gdshaderinc and life_pose.gdshaderinc.

// A stem or strand from its root to its tip, and how much its rings or bark show.
uniform vec3 stem_color : source_color = vec3(0.3, 0.25, 0.12);
uniform vec3 stem_tip_color : source_color = vec3(0.4, 0.5, 0.15);
// Leaves, and arms, from the root to the tip, and the colour others of them take.
uniform vec3 leaf_color : source_color = vec3(0.15, 0.35, 0.08);
uniform vec3 leaf_tip_color : source_color = vec3(0.4, 0.55, 0.15);
uniform vec3 leaf_other_color : source_color = vec3(0.3, 0.4, 0.1);
uniform float leaf_other : hint_range(0.0, 1.0) = 0.5;
uniform vec3 body_color : source_color = vec3(0.6, 0.3, 0.3);
uniform vec3 body_tip_color : source_color = vec3(0.9, 0.6, 0.5);
// The light that goes through what is thin.
uniform vec3 through_color : source_color = vec3(0.5, 0.7, 0.1);
uniform float through_energy = 1.0;
uniform float life_roughness : hint_range(0.0, 1.0) = 0.5;
uniform vec3 glow_color : source_color = vec3(0.2, 0.9, 1.0);
uniform float glow_energy = 0.0;
// Spots along an arm or a leaf's vein, and what of their light stays between two pulses.
uniform float glow_spots = 9.0;
uniform float glow_rest : hint_range(0.0, 1.0) = 0.25;
#ifdef LIFE_CREATURE
// Of scales: how many bands of leaf_other_color are on an arm, and of body_tip_color on the body.
uniform float scale_bands = 0.0;
// How far the colour changes where one looks along them, and to which.
uniform float scale_shine : hint_range(0.0, 1.0) = 0.0;
uniform vec3 scale_shine_color : source_color = vec3(0.1, 0.7, 0.6);

// How much of the other colour is `along` a scaled arm or body. Each scale is a little early or late.
float scale_band(float along, float tint) {
	return scale_bands <= 0.0 ? tint : smoothstep(-0.25, 0.25, sin((along * scale_bands + 0.2 * (tint - 0.5)) * TAU));
}
#endif

uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float ao_direct : hint_range(0.0, 1.0) = 0.3;
// How far it looks for what shades a place, in metres.
uniform float ao_reach = 0.12;

float carved(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	float s = life_scale * max(grown, 1e-3);
	p.y += hull_half.y;
#ifdef GRANULE
	float d = granule_distance(p / s, footprint, near, trap, at) * s;
#else
	float d = life_distance(p / s, footprint, near, trap, at) * s;
#endif
	trap.z *= s;
	return d;
}

// A row of soft round spots, 1 in their middles, with `count` of them for each unit of `x`;
// `across` is the place across the row in the same units. `fade` is how many a pixel covers:
// where it covers one, only their mean is left.
float spots(float x, float across, float count, float wide, float fade) {
	float off = length(vec2(abs(fract(x * count) - 0.5), across * count)) * 2.0;
	return mix(1.0 - smoothstep(wide * 0.6, wide, off), 0.6 * wide * wide, clamp(fade * 1.5, 0.0, 1.0));
}

#ifdef LIFE_CHAIN
// Bands of leaf_other_color, one on every so many rings, or 0 for none; and whether what glows is the
// knobs, 0, or the hollows between the rings, 1.
uniform float spine_bands = 0.0;
uniform float glow_deep : hint_range(0.0, 1.0) = 0.0;

// The same as paint() for a chain of rings.
void paint(vec4 trap, vec4 at, float fine, out vec3 color, out float thin, out float glow, out float rough) {
	float along = trap.w;
	rough = life_roughness;
	glow = 0.0;
	thin = 0.2;
	float pulse = 0.5 + 0.5 * sin(now_life.y * 1.3 - along * 6.0 + trap.y * 1.5);
	if (trap.x == EYE) {
		// at.x is how far from the middle: a black slit, a ring that shines, and dark round it.
		color = mix(vec3(0.005), glow_color, smoothstep(0.42, 0.5, at.x) * (1.0 - smoothstep(0.85, 1.0, at.x)) * (0.6 + 0.4 * sin(at.x * 40.0)));
		rough = 0.05;
		thin = 0.0;
		return;
	}
	if (trap.x == LEAF) {
		color = mix(leaf_color, leaf_tip_color, at.x);
		color = mix(color, leaf_other_color, leaf_other * (1.0 - smoothstep(0.0, 0.25, abs(at.y))) * at.w);
		color *= 0.8 + 0.4 * at.z * (1.0 - at.w) + 0.2 * trap.y;
		thin = 1.0;
		glow = smoothstep(0.7, 1.0, at.x);
	} else if (trap.x == FLESH) {
		color = mix(leaf_color, leaf_tip_color, clamp(along + 0.25 * at.z, 0.0, 1.0));
		color *= (0.5 + 0.7 * at.y) * (0.85 + 0.3 * at.w);
		thin = 0.4 + 0.5 * along;
		glow = max(smoothstep(0.7, 1.0, along), mix(0.0, 1.0 - at.y, glow_deep));
	} else if (trap.x == BODY) {
		color = mix(body_color, body_tip_color, along);
		if (spine_bands > 0.0) {
			// Each band's edge winds round the body.
			float band = sin((at.x + 0.35 * sin(at.y * 3.0) + 0.2 * sin(at.y * 7.0 + at.x)) / spine_bands * TAU);
			color = mix(color, leaf_other_color, (1.0 - at.w) * leaf_other * smoothstep(-0.25, 0.25, band));
		}
		color = mix(color, stem_tip_color, 0.45 * smoothstep(0.55, 1.0, at.z));
		color *= (0.35 + 1.0 * at.z) * (0.9 + 0.2 * trap.y);
		glow = mix(smoothstep(0.75, 1.0, at.z), pow(1.0 - at.z, 5.0), glow_deep);
		pulse = 0.5 + 0.5 * sin(now_life.y * 1.3 - abs(at.x) * 0.5);
	} else {
		color = mix(stem_color, stem_tip_color, at.x);
	}
	glow *= mix(glow_rest, 1.0, pulse * pulse * pulse);
}
#else
// The colour of a place, how much light goes through it, and how much it glows. `fine` is a
// pixel's width in metres.
void paint(vec4 trap, vec4 at, float fine, out vec3 color, out float thin, out float glow, out float rough) {
	float along = trap.w;
	// Light runs from the root to the tips.
	float pulse = 0.5 + 0.5 * sin(now_life.y * 1.3 - along * 6.0 + trap.y * 1.5);
	pulse = mix(glow_rest, 1.0, pulse * pulse * pulse);
	rough = life_roughness;
	glow = 0.0;
	if (trap.x == LEAF) {
		color = mix(leaf_color, leaf_tip_color, at.y > 0.0 ? smoothstep(0.1, 1.0, at.y) * 0.6 + 0.4 * along : along);
		color = mix(color, leaf_other_color, leaf_other * trap.y);
		thin = 1.0;
#ifdef LIFE_ROSETTE
		// at.x goes to the petal's tip here, and at.y across it.
		color = mix(leaf_color, leaf_tip_color, smoothstep(0.35, 1.0, at.x + 0.25 * at.y * at.y));
		color = mix(color, leaf_other_color, leaf_other * (1.0 - along));
		color *= 1.0 + 0.3 * trap.y;
		glow = max(spots(at.x, at.y * at.w, glow_spots, 0.4, fine * glow_spots / petal_length) * smoothstep(0.95, 0.6, at.x), smoothstep(0.88, 1.0, at.x));
		pulse = mix(glow_rest, 1.0, pow(0.5 + 0.5 * sin(now_life.y * 1.3 - at.x * 4.0 - along * 3.0), 3.0));
#else
		// A lighter vein down the middle.
		float vein = 1.0 - smoothstep(0.02, 0.16, abs(at.z));
		color *= 1.0 + 0.3 * vein * at.w;
		glow = vein * at.w * 0.6 + smoothstep(0.75, 1.0, at.y);
#endif
#ifdef ARMS
	} else if (trap.x == FLESH) {
		color = mix(leaf_color, leaf_tip_color, smoothstep(0.0, 1.0, along));
		color = mix(color, leaf_other_color, leaf_other * trap.y);
		thin = 0.35 + 0.5 * along;
		// Rows of spots on one side of it, and a tip that shines.
		float row = spots(at.x, at.y * at.w, glow_spots, 0.45, fine * glow_spots / arm_length);
		glow = max(row * smoothstep(0.0, 0.5, cos(at.y)), smoothstep(0.94, 0.985, along));
#ifdef LIFE_CREATURE
		// What grows on it up close: warts and suckers are lighter than what is between them, and the
		// light at its tip is theirs. Small arms shine at their tips.
		if (arm_detail == 3) {
			vec2 look = unpack_scale(at.z);
			color = mix(leaf_color, leaf_tip_color, along);
			color = mix(color, leaf_other_color, leaf_other * scale_band(along, look.y));
			color *= (0.75 + 0.5 * look.y) * (0.25 + 1.5 * look.x);
			glow *= look.x * 2.0;
			thin *= 0.5;
		} else if (arm_detail == 2) {
			color = mix(color, leaf_tip_color, 0.7 * at.z);
			thin = mix(thin, 1.0, at.z);
			glow = max(glow, smoothstep(0.75, 1.0, at.z));
		} else {
			color *= 1.0 + 0.45 * at.z;
			glow *= max(1.0 + 1.3 * at.z, 0.0);
		}
#endif
#endif
	} else if (trap.x == BODY) {
		color = mix(body_color, body_tip_color, along);
		thin = 0.5;
#ifdef LIFE_BUDS
		// Each bud's tip is lighter than what lies between them.
		float top = clamp(at.z, 0.0, 1.0);
		color = mix(body_color, body_tip_color, top * 0.75 + 0.25 * along);
		color = mix(color, leaf_other_color, leaf_other * trap.y);
		glow = smoothstep(0.55, 0.95, top);
		pulse = mix(glow_rest, 1.0, pow(0.5 + 0.5 * sin(now_life.y - at.x * 0.16), 4.0));
#elif defined(LIFE_HEAD)
		// As buds: what stands out is lighter than what lies between.
		float top = clamp(at.z, 0.0, 1.0);
		color = mix(body_color, body_tip_color, top);
		color = mix(color, leaf_other_color * (0.4 + 0.8 * top), leaf_other * trap.y);
		glow = smoothstep(0.7, 1.0, top);
		pulse = mix(glow_rest, 1.0, pow(0.5 + 0.5 * sin(now_life.y - at.x * 0.16), 4.0));
#elif defined(LIFE_CREATURE)
		float stripes = 0.5 + 0.5 * cos(at.y * body_ribs);
		color = mix(color, leaf_other_color, leaf_other * stripes * smoothstep(0.0, 0.5, 1.0 - along));
		// Dots in rows between its ribs.
		float turn = fract(at.y * body_ribs / TAU) - 0.5;
		float dots = spots(at.x, turn * PI * body_half.x / (body_ribs * body_half.y), glow_spots * 0.5, 0.35, fine * glow_spots * 0.25 / body_half.y);
		glow = max(dots * smoothstep(1.0, 0.8, at.x), smoothstep(0.5, 1.0, at.z) * 0.7);
		thin = body_bell ? 1.0 : 0.3;
		if (body_detail == 3) {
			vec2 look = unpack_scale(at.w);
			color = mix(body_color, body_tip_color, scale_bands > 0.0 ? scale_band(along, look.y) : along);
			color *= (0.75 + 0.5 * look.y) * (0.25 + 1.5 * look.x);
			thin *= 0.5;
		} else {
			// Its canals or warts up close: less light goes through them, and pulses run along them.
			color = mix(color, body_tip_color, 0.35 * at.w);
			thin *= 1.0 - 0.5 * at.w;
			glow = max(glow, 0.3 * at.w);
		}
		rough *= 0.7;
#endif
	} else {
		color = mix(stem_color, stem_tip_color, along);
		thin = 0.15;
#ifdef LIFE_VINE
		// Bark that winds along the strand, until the camera is near enough for its real cracks.
		color *= 1.0 - 0.35 * (1.0 - at.w) * clamp(0.004 / max(fine, 1e-5), 0.0, 1.0) * (0.5 + 0.5 * sin(at.y * 5.0 + at.x * 14.0));
		color *= 1.0 - 0.65 * at.z;
#endif
		rough = 0.85;
	}
	glow *= pulse;
}
#endif

// The normal at `hit`, from four places `e` around it.
vec3 life_normal(vec3 hit, float e, float detail, float near) {
	vec4 unused;
	vec4 nowhere;
	vec2 k = vec2(1.0, -1.0);
	return normalize(k.xyy * carved(hit + k.xyy * e, detail, near, unused, nowhere) + k.yyx * carved(hit + k.yyx * e, detail, near, unused, nowhere)
			+ k.yxy * carved(hit + k.yxy * e, detail, near, unused, nowhere) + k.xxx * carved(hit + k.xxx * e, detail, near, unused, nowhere) + 1e-12);
}

// Occlusion: how much closer something is than it would be over an open surface. `s` is local units a metre.
float life_occlusion(vec3 hit, vec3 n, float s, float eps, float detail) {
	vec4 unused;
	vec4 nowhere;
	float occ = 0.0;
	float w = 1.0;
	for (int i = 1; i <= 3; i++) {
		float h = ao_reach * s * float(i * i) / 9.0 + eps;
		occ += w * max(h - carved(hit + n * h, detail, FAR, unused, nowhere), 0.0) / h;
		w *= 0.75;
	}
	return clamp(occ / 2.31, 0.0, 1.0);
}

// paint(), and what changes with the way one looks at it: `rd` is the ray's.
void life_paint(vec4 trap, vec4 at, float fine, vec3 n, vec3 rd, out vec3 color, out float thin, out float glow, out float rough) {
	paint(trap, at, fine, color, thin, glow, rough);
#ifdef LIFE_CREATURE
	if (scale_shine > 0.0 && (trap.x == BODY ? body_detail : arm_detail) == 3) {
		// Another colour the more one looks along it, and each scale's a little its own.
		float slant = 1.0 - clamp(-dot(n, rd), 0.0, 1.0);
		float tint = unpack_scale(trap.x == BODY ? at.w : at.z).y;
		color = mix(color, scale_shine_color * (0.6 + 0.8 * tint), scale_shine * smoothstep(0.1, 1.0, slant + 0.3 * (tint - 0.5)));
	}
#endif
}
