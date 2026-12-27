// The shader of a fern, a creature or the like that stands free in a box, for a wrapper that
// defines one LIFE_* (sdf_life.gdshaderinc). It marches as raymarch_body.gdshaderinc does, from
// where a pixel's ray enters the box, and is a file of its own, as the trees' is, because:
//   - the thing grows from the middle of the box's floor, whatever the box's proportions;
//   - it opens or closes with the distance of the camera, by one number for all of it;
//   - each kind of its surface has colours of its own, light goes through what is thin, and
//     spots glow, along which pulses run from the root to the tips;
//   - with INSIDE it draws the box's back faces, for a camera in the box, which sees no front
//     of it. Such a pass draws nothing for a camera outside, and casts no shadow;
//   - with WRAP it crosses what is empty of the box on a grid made each frame (life_wrap.gdshaderinc).
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"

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

uniform int max_steps = 64;
uniform float relaxation : hint_range(0.1, 1.0) = 0.85;
uniform float hit_pixels = 0.5;
// How much more counts as a hit with each step after the first quarter of max_steps.
uniform float creep = 0.01;
uniform float view_scale = 1.0;

uniform int shadow_mode = 1;
uniform int shadow_steps = 40;
uniform float shadow_push = 0.02;
// A pixel's width at a distance of 1, for the shadow, which does not know the camera's lens.
uniform float shadow_pixel = 0.0011;

uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float ao_direct : hint_range(0.0, 1.0) = 0.3;
// How far it looks for what shades a place, in metres.
uniform float ao_reach = 0.12;
uniform int debug_view = 0;

#ifdef WRAP
// The grid, as life_wrap.gdshaderinc draws it, and how many reads one step of the march may take.
uniform sampler2D wrap : filter_linear, repeat_disable;
uniform vec3 wrap_grid = vec3(32.0);
uniform float wrap_columns = 6.0;
uniform int wrap_reads = 48;

// Whether the grid is of this pose, seen from here. It is not for a second camera in the same world, nor in
// the editor, nor before it is first drawn: then all is marched as without it.
bool wrap_fits(vec4 life, vec3 eye) {
	int row = textureSize(wrap, 0).y - 1;
	vec3 pose = texelFetch(wrap, ivec2(0, row), 0).xyz;
	vec3 from = texelFetch(wrap, ivec2(1, row), 0).xyz;
	float phase = mod(life.y, 1024.0);
	return texelFetch(wrap, ivec2(2, row), 0).g == 1.0 && abs(pose.x - life.x) < 2e-3 && abs(pose.y + pose.z - phase) < 4e-3
			&& distance(from, eye) < 0.01 + 0.01 * length(eye);
}

// How far a ray may go from `p`, by the points around it. Each says so for itself, so that much less
// the way to it is right for `p`: at most 0.87 of a cell, in the mean of the eight.
float wrap_room(vec3 p) {
	vec3 at = clamp(p / hull_half * 0.5 + 0.5, 0.0, 1.0) * (wrap_grid - 1.0);
	float slice = min(floor(at.y), wrap_grid.y - 2.0);
	vec2 texel = 1.0 / vec2(textureSize(wrap, 0));
	vec2 below = vec2(mod(slice, wrap_columns), floor(slice / wrap_columns)) * wrap_grid.xz;
	vec2 above = vec2(mod(slice + 1.0, wrap_columns), floor((slice + 1.0) / wrap_columns)) * wrap_grid.xz;
	float up = at.y - slice;
	vec3 part = vec3(fract(at.x), up, fract(at.z));
	vec3 cell = 2.0 * hull_half / (wrap_grid - 1.0);
	return mix(textureLod(wrap, (below + at.xz + 0.5) * texel, 0.0).r, textureLod(wrap, (above + at.xz + 0.5) * texel, 0.0).r, up)
			- sqrt(dot(part * (1.0 - part), cell * cell));
}
#endif

varying vec3 v_pos;
varying vec3 v_ray;

float carved(vec3 p, float footprint, float near, out vec4 trap, out vec4 at) {
	float s = life_scale * max(grown, 1e-3);
	p.y += hull_half.y;
	float d = life_distance(p / s, footprint, near, trap, at) * s;
	trap.z *= s;
	return d;
}

void vertex() {
	v_pos = VERTEX;
	mat4 to_local = inverse(MODEL_MATRIX);
	vec3 camera = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	vec3 eye = (to_local * vec4(camera, 1.0)).xyz;
	now_life = life_now(camera, MODEL_MATRIX[3].xyz, eye, TIME);
#ifdef INSIDE
	float away = now_life.w;
#endif
#ifdef ARMS
	vec4 made[SPINE_ENDS] = make_spines(now_life);
	for (int i = 0; i < SPINE_ENDS; i++) {
		spine[i] = made[i];
	}
#endif
#ifdef WRAP
	// There is no varying left for this: with no grid to go by, the distance is less than 0.
	if (!wrap_fits(now_life, eye)) {
		now_life.w = -1.0 - now_life.w;
	}
#endif

	mat4 inv_mv = inverse(MODELVIEW_MATRIX);
	if (PROJECTION_MATRIX[2][3] == 0.0) {
		v_ray = (inv_mv * vec4(0.0, 0.0, -1.0, 0.0)).xyz;
	} else {
		v_ray = VERTEX - (inv_mv * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	}
#ifdef INSIDE
	// Near the box too: its front would be cut open by the camera's near plane.
	if (away * length(MODEL_MATRIX[0].xyz) > 0.3) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	}
#endif
}

// A row of soft round spots, 1 in their middles, with `count` of them for each unit of `x`;
// `across` is the place across the row in the same units. `fade` is how many a pixel covers:
// where it covers one, only their mean is left.
float spots(float x, float across, float count, float wide, float fade) {
	float off = length(vec2(abs(fract(x * count) - 0.5), across * count)) * 2.0;
	return mix(1.0 - smoothstep(wide * 0.6, wide, off), 0.6 * wide * wide, clamp(fade * 1.5, 0.0, 1.0));
}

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

#ifdef LIFE_FUR
#include "res://Experiments/RayMarch/raymarch_fur.gdshaderinc"
#endif

void fragment() {
	if (grown <= 0.0) {
		discard;
	}
	vec3 rd = normalize(v_ray);
	vec3 from = v_pos;
	// A pixel's width at distance 1, and the distance the ray has come already.
	float pixel = 0.0;
	float along = 0.0;
	float s = life_scale * max(grown, 1e-3);
	int steps = max_steps;
	// One size of detail for all of it, so that its shadow has the same.
	float detail;
	float away = now_life.w;
#ifdef WRAP
	bool wrapped = away >= 0.0;
	away = wrapped ? away : -1.0 - away;
#endif
	if (IN_SHADOW_PASS) {
		detail = shadow_pixel * away / s;
		steps = shadow_mode == 0 ? max_steps : shadow_steps;
	} else {
		pixel = view_scale * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		along = length(v_ray);
		detail = pixel * away / s;
	}
	// Where the ray leaves the box.
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
#ifdef INSIDE
	// From the camera, or where it comes into the box.
	from = v_pos - rd * along;
	// The camera's near plane (Z is reversed), in local units.
	float near_plane = PROJECTION_MATRIX[3][2] / (1.0 + PROJECTION_MATRIX[2][2]) / length(MODEL_MATRIX[0].xyz);
	vec3 to_front = (-sign(safe) * hull_half - from) / safe;
	float start = max(max(to_front.x, max(to_front.y, to_front.z)), detail_levels > 0.0 ? min(near_plane, 0.03) : 0.03);
	from += rd * start;
	along = start;
	// Rays along the edge of an arm or a leaf creep past what grows on it: with too few steps, the
	// background shows there. The others gain little by more, and a vine's leaves get dark specks.
#if defined(LIFE_CREATURE) || defined(LIFE_FERN)
	if (detail_levels > 0.0) {
		steps *= 2;
	}
#endif
#endif
	vec3 to_back = (sign(safe) * hull_half - from) / safe;
	float last = min(to_back.x, min(to_back.y, to_back.z));
	float least = detail_levels > 0.0 ? 2e-5 : 1e-4;
	float eps = IN_SHADOW_PASS ? 0.0015 * s : max(pixel * along * hit_pixels, least * s);

	float t = 0.0;
	vec4 trap = vec4(0.0);
	vec4 at = vec4(0.0);
	int used = 0;
	float d = 0.0;
#ifdef WRAP
	// The shape goes by a pixel's width too: the shadow's is about the picture's, another view's need not be.
	float its_pixel = texelFetch(wrap, ivec2(2, textureSize(wrap, 0).y - 1), 0).r;
	float mine = IN_SHADOW_PASS ? shadow_pixel : pixel;
	wrapped = wrapped && mine < 2.0 * its_pixel && its_pixel < 2.0 * mine;
	// What the two widths may make different. And where so little room is left, the thing itself is asked.
	float unsure = 0.5 * abs(mine - its_pixel) * away;
	float little = 0.15 * 2.0 * hull_half.x / (wrap_grid.x - 1.0);
	if (wrapped) {
		// The way to it takes none of the steps, so fewer are as good, by the pictures against one of tiny
		// steps: two thirds of them from afar, and nearly all close by.
		steps = int(float(steps) * mix(0.67, 1.0, 1.0 / (1.0 + away / hull_half.x)));
	}
#endif
#ifdef COUNTING
	int reads = 0;
#endif
	// Thrown away after the loop only: a discard in it makes all of it slower.
	bool missed = false;
	for (int i = 0; i < steps; i++) {
#ifdef WRAP
		if (wrapped) {
			for (int k = 0; k < wrap_reads && t <= last; k++) {
				float room = wrap_room(from + rd * t) - unsure;
#ifdef COUNTING
				reads++;
#endif
				if (room < little) {
					break;
				}
				t += room;
			}
			if (t > last) {
				missed = true;
				break;
			}
			if (!IN_SHADOW_PASS) {
				eps = max(pixel * (along + t) * hit_pixels, least * s);
			}
		}
#endif
		d = carved(from + rd * t, detail, IN_SHADOW_PASS ? FAR : pixel * (along + t) / s, trap, at);
		used = i + 1;
		// A ray that creeps along something counts as a hit sooner and sooner: the few that need
		// very many steps would cost more than all the others, which wait for them.
		if (d < eps * (1.0 + creep * max(float(i) - 0.25 * float(steps), 0.0))) {
			break;
		}
		t += max(min(d * relaxation, trap.z), 0.5 * eps);
		if (t > last) {
			missed = true;
			break;
		}
		if (!IN_SHADOW_PASS) {
			eps = max(pixel * (along + t) * hit_pixels, least * s);
		}
	}
#ifdef COUNTING
	// For tools/life_test.gd: how many steps and reads of the grid each ray took, whether it hit or not.
	ALBEDO = vec3(0.0);
	SPECULAR = 0.0;
	EMISSION = vec3(float(used), float(reads), missed ? 1.0 : 2.0) / 256.0;
#else
	if (missed) {
		discard;
	}
	// Out of steps, with nothing here.
#ifdef LIFE_FUR
	// fur_gather() goes on from anywhere.
	if (IN_SHADOW_PASS && d > 3.0 * eps * (1.0 + creep * 0.75 * float(steps))) {
#else
	if (d > 3.0 * eps * (1.0 + creep * 0.75 * float(steps))) {
#endif
		discard;
	}
#ifdef LIFE_FUR
	// So far it is at the outside of the hairs, or at an eye.
	Gathered got;
	vec3 to_life = vec3(0.0, hull_half.y, 0.0);
	if (!IN_SHADOW_PASS) {
		float chance = fur_chance(FRAGCOORD.xy, PROJECTION_MATRIX);
		got = fur_gather((from + to_life) / s, rd, t / s, last / s, pixel, along / s, chance);
		if (got.cover < 0.02 + 0.96 * chance) {
			discard;
		}
		t = got.t * s;
	}
#endif
	vec3 hit = from + rd * t;
	if (IN_SHADOW_PASS) {
		t += shadow_push * s;
	}
	vec3 surf_view = (VIEW_MATRIX * (MODEL_MATRIX * vec4(from + rd * t, 1.0))).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(surf_view, 1.0);
#ifdef INSIDE
	DEPTH = clip.z / clip.w;
#else
	// Reverse Z: nearer is larger. Never nearer than the box, as depth_behind promises.
	DEPTH = min(clip.z / clip.w, FRAGCOORD.z);
#endif

#ifdef LIFE_FUR
	if (!IN_SHADOW_PASS) {
		vec3 n = got.normal;
#ifdef FUR_ARM
		float size;
		mat3 turn;
		vec3 q = fur_into((hit + to_life) / s, size, turn);
		vec3 up = fur_skin(q, fur_half(), size).n * turn;
#elif defined(FUR_FLAT)
		vec3 up = n;
#else
		vec3 q = (hit + to_life) / s - fur_middle();
		vec3 up = normalize(q);
#endif
		ALBEDO = got.color;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		// The deeper, the less of the sky is seen.
		AO = mix(0.25, 1.0, got.high);
		// The shadow is that of a body half as thick as with the hair.
		LIGHT_VERTEX = surf_view + (VIEW_MATRIX * MODEL_MATRIX * vec4(up * 0.5 * fur_length * s, 0.0)).xyz;
		if (got.eye) {
#ifdef FUR_ARM
			mat3 face = fur_face();
			vec3 head = vec3(spine[ARCS].xy * size, 0.0);
			vec3 camera = (fur_into((v_pos - v_ray + to_life) / s, size, turn) - head) * face;
			ALBEDO = fur_eye((q - head) * face, camera, now_life.x, n);
			n = (face * n) * turn;
#elif !defined(FUR_FLAT)
			vec3 camera = (v_pos - v_ray + to_life) / s - fur_middle();
			ALBEDO = fur_eye(q, camera, now_life.x, n);
#endif
			ROUGHNESS = 0.08;
			SPECULAR = 0.5;
			AO = 1.0;
		}
		mat4 to_view = VIEW_MATRIX * MODEL_MATRIX;
		NORMAL = normalize((to_view * vec4(n, 0.0)).xyz);
		v_hair = normalize((to_view * vec4(got.along, 0.0)).xyz);
		v_fur = vec2(1.0 - got.high, got.eye ? 0.0 : 1.0);
		if (debug_view == 1) {
			ALBEDO = vec3(0.0);
			EMISSION = vec3(float(used) / float(max_steps));
		} else if (debug_view == 2) {
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
			EMISSION = vec3(length(surf_view), got.eye ? EYE : BODY, 1.0);
		}
	}
#else
	if (!IN_SHADOW_PASS) {
		vec4 unused;
		vec4 nowhere;
		vec2 k = vec2(1.0, -1.0);
		float e = max(eps, detail_levels > 0.0 ? least * s : 3e-4 * s);
		float near = pixel * (along + t) / s;
		vec3 n = normalize(k.xyy * carved(hit + k.xyy * e, detail, near, unused, nowhere) + k.yyx * carved(hit + k.yyx * e, detail, near, unused, nowhere)
				+ k.yxy * carved(hit + k.yxy * e, detail, near, unused, nowhere) + k.xxx * carved(hit + k.xxx * e, detail, near, unused, nowhere) + 1e-12);
		// Occlusion: how much closer something is than it would be over an open surface.
		float occ = 0.0;
		float w = 1.0;
		for (int i = 1; i <= 3; i++) {
			float h = ao_reach * s * float(i * i) / 9.0 + eps;
			occ += w * max(h - carved(hit + n * h, detail, FAR, unused, nowhere), 0.0) / h;
			w *= 0.75;
		}
		occ = clamp(occ / 2.31, 0.0, 1.0);

		vec3 color;
		float thin;
		float glow;
		float rough;
		paint(trap, at, pixel * (along + t) / s, color, thin, glow, rough);
#ifdef LIFE_CREATURE
		if (scale_shine > 0.0 && (trap.x == BODY ? body_detail : arm_detail) == 3) {
			// Another colour the more one looks along it, and each scale's a little its own.
			float slant = 1.0 - clamp(-dot(n, rd), 0.0, 1.0);
			float tint = unpack_scale(trap.x == BODY ? at.w : at.z).y;
			color = mix(color, scale_shine_color * (0.6 + 0.8 * tint), scale_shine * smoothstep(0.1, 1.0, slant + 0.3 * (tint - 0.5)));
		}
#endif
		ALBEDO = color;
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		ROUGHNESS = rough;
		SPECULAR = 0.4;
		BACKLIGHT = through_color * through_energy * thin;
		EMISSION = glow_color * glow_energy * glow;
		AO = 1.0 - ao_strength * occ;
		AO_LIGHT_AFFECT = ao_direct;
		LIGHT_VERTEX = surf_view;
		if (debug_view == 1) {
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
			BACKLIGHT = vec3(0.0);
			float x = float(used) / float(max_steps);
			EMISSION = clamp(vec3(3.0 * x - 1.0, 2.0 - abs(4.0 * x - 2.0), 1.5 - 3.0 * x), vec3(0.0), vec3(1.0));
		} else if (debug_view == 2) {
			// How far the camera is, in metres, and the kind of surface, for tools/close_test.gd to aim by.
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
			BACKLIGHT = vec3(0.0);
			EMISSION = vec3(length(surf_view), trap.x, 1.0);
		}
	}
#endif
#endif
}
