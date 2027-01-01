// The shader of a fern, a creature or the like that stands free in a box, for a wrapper that
// defines one LIFE_* (sdf_life.gdshaderinc). It marches as raymarch_body.gdshaderinc does, from
// where a pixel's ray enters the box, and is a file of its own, as the trees' is, because:
//   - the thing grows from the middle of the box's floor, whatever the box's proportions;
//   - it opens or closes with the distance of the camera, by one number for all of it;
//   - each kind of its surface has colours of its own, light goes through what is thin, and
//     spots glow, along which pulses run from the root to the tips;
//   - with INSIDE it draws the box's back faces, for a camera in the box, which sees no front
//     of it. Such a pass draws nothing for a camera outside, and casts no shadow;
//   - with WRAP it crosses what is empty of the box on a grid made each frame (life_wrap.gdshaderinc);
//   - with FIRST_PASS rays start from where a pass of fewer rays found that nothing is nearer (life_first.gdshaderinc);
//   - with GRANULE it reads one picture of a bud in place of a cone's finer buds (granule_buds.gdshaderinc), or of a
//     head's finer parts (granule_head.gdshaderinc). That has FIRST_PASS too;
//   - a flower's or a creature's skin can have a small relief laid on it up close (life_relief.gdshaderinc).
#include "res://Experiments/RayMarch/sdf_life.gdshaderinc"
#include "res://Experiments/RayMarch/life_pose.gdshaderinc"
#ifdef GRANULE
#define FIRST_PASS
#ifdef LIFE_HEAD
#include "res://Experiments/RayMarch/granule_head.gdshaderinc"
#else
#include "res://Experiments/RayMarch/granule_buds.gdshaderinc"
#endif
#endif
#include "res://Experiments/RayMarch/life_surface.gdshaderinc"
#include "res://Experiments/RayMarch/impostor_view.gdshaderinc"
#if defined(LIFE_ROSETTE) || defined(LIFE_CREATURE)
#define RELIEF
#include "res://Experiments/RayMarch/life_relief.gdshaderinc"
#endif

uniform int max_steps = 64;
uniform float relaxation : hint_range(0.1, 1.0) = 0.85;
uniform float hit_pixels = 0.5;
// How much more counts as a hit with each step after the first quarter of max_steps.
uniform float creep = 0.01;
uniform float view_scale = 1.0;
// How much of it is left to its impostor (raymarch_impostors.gd), from 0 to 1.
uniform float faded = 0.0;

// As FractalObject.Shadows has it: 3 leaves the shadow to a simple mesh (raymarch_shadow.gd).
uniform int shadow_mode = 1;
uniform int shadow_steps = 40;
uniform float shadow_push = 0.02;
// A pixel's width at a distance of 1, for the shadow, which does not know the camera's lens.
uniform float shadow_pixel = 0.0011;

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

#ifdef FIRST_PASS
// What that pass found, in a picture that it shares with those of other things, and from where. RayMarchFirst.show_from() tells it.
uniform sampler2D first_pass : filter_nearest, repeat_disable;
uniform bool first_drawn = false;
uniform vec4 first_told[6];
// The camera in the box's own units, its axes (right, down, ahead), and half of the view's width at a distance of 1.
#define first_eye first_told[0].xyz
#define first_axes mat3(first_told[1].xyz, first_told[2].xyz, first_told[3].xyz)
#define first_wide vec2(first_told[1].w, first_told[2].w)
// Which texels of a pass of the whole view there are, how many that would have, and where they are in the picture.
#define first_from first_told[4].xy
#define first_whole first_told[4].zw
#define first_size first_told[5].xy
#define first_corner first_told[5].zw

// How far a ray from `eye` may go at once. It is looked up by its direction, so that a second camera takes nothing wrong from it.
float first_room(vec3 eye, vec3 rd) {
	vec3 q = rd * first_axes;
	vec2 uv = q.xy / (max(q.z, 1e-4) * first_wide) * 0.5 + 0.5;
	vec2 texel = floor(uv * first_whole) - first_from;
	// Beside its own texels are another thing's.
	if (!first_drawn || q.z <= 0.0 || any(lessThan(texel, vec2(0.0))) || any(greaterThanEqual(texel, first_size)) || distance(eye, first_eye) > 1e-4 * (1.0 + length(eye))) {
		return 0.0;
	}
	return texelFetch(first_pass, ivec2(first_corner + texel), 0).r;
}
#endif

varying vec3 v_pos;
varying vec3 v_ray;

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
	// There is no varying left for this on Metal: with no grid to go by, the distance is less than 0.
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
#else
	if (IN_SHADOW_PASS && shadow_mode == 3) {
		// All corners in one place cover nothing.
		VERTEX = vec3(0.0);
	}
#endif
}

#ifdef LIFE_FUR
#include "res://Experiments/RayMarch/raymarch_fur.gdshaderinc"
#endif

void fragment() {
	if (grown <= 0.0 || faded > fade_noise(FRAGCOORD.xy)) {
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
#ifdef FIRST_PASS
	if (!IN_SHADOW_PASS) {
		t = max(first_room(v_pos - v_ray, rd) - along, 0.0);
		eps = max(pixel * (along + t) * hit_pixels, least * s);
	}
#endif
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
		vec3 up = fur_surface(got, (hit + to_life) / s, (v_pos - v_ray + to_life) / s);
		ALBEDO = got.color;
		ROUGHNESS = got.eye ? 0.08 : 1.0;
		SPECULAR = got.eye ? 0.5 : 0.0;
		AO = fur_open(got);
		// The shadow is that of a body half as thick as with the hair.
		LIGHT_VERTEX = surf_view + (VIEW_MATRIX * MODEL_MATRIX * vec4(up * 0.5 * fur_length * s, 0.0)).xyz;
		mat4 to_view = VIEW_MATRIX * MODEL_MATRIX;
		NORMAL = normalize((to_view * vec4(got.normal, 0.0)).xyz);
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
		float near = pixel * (along + t) / s;
#ifdef GRANULE
		float occ;
		float dark;
		vec3 n = granule_look(hit, eps, detail, near, occ, dark);
#else
		float aside = max(eps, detail_levels > 0.0 ? least * s : 3e-4 * s);
#ifdef RELIEF
		vec3 n;
		vec2 place;
		vec3 along_it;
		vec3 round_it;
		if (relief_levels > 0) {
			place = relief_place(trap, at);
			n = relief_normal(hit, aside, detail, near, s, place, along_it, round_it);
#ifdef LIFE_CREATURE
			if (at.x <= 0.0 || at.x >= 1.0) {
				relief_end(hit / s, n, place, along_it, round_it);
			}
#endif
		} else {
			n = life_normal(hit, aside, detail, near);
		}
#else
		vec3 n = life_normal(hit, aside, detail, near);
#endif
		float occ = life_occlusion(hit, n, s, eps, detail);
#endif
		vec3 color;
		float thin;
		float glow;
		float rough;
		life_paint(trap, at, near, n, rd, color, thin, glow, rough);
#ifdef RELIEF
		float hollow = 0.0;
		if (relief_levels > 0) {
#ifdef LIFE_CREATURE
			float plain = 1.0 - 0.7 * clamp(trap.x == BODY ? at.w : at.z, 0.0, 1.0);
#else
			float plain = 1.0;
#endif
			hollow = relief_on(rd, place, along_it, round_it, near, plain, n, rough);
			color *= 1.0 - hollow;
		}
#endif
		ALBEDO = color;
		NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
		ROUGHNESS = rough;
		SPECULAR = 0.4;
		BACKLIGHT = through_color * through_energy * thin;
		EMISSION = glow_color * glow_energy * glow;
		AO = 1.0 - ao_strength * occ;
#ifdef RELIEF
		AO *= 1.0 - hollow;
#endif
		AO_LIGHT_AFFECT = ao_direct;
#ifdef GRANULE
		ALBEDO *= 1.0 - dark;
		BACKLIGHT *= 1.0 - dark;
		SPECULAR *= 1.0 - dark;
		EMISSION *= 1.0 - dark;
#endif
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
